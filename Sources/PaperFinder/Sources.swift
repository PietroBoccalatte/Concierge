import Foundation

enum SourceError: Error {
    case skipped(String)
    case timedOut(Double)
}

protocol PaperSource: Sendable {
    var name: String { get }
    var coverage: String { get }
    func find(_ p: PaperMeta) async throws -> [Candidate]
    /// True if this source can't work from a DOI alone and must wait for the paper's title.
    func needsTitle(_ p: PaperMeta) -> Bool
    /// False if this source can never help with this paper; it is then left out of the search and the report.
    func applies(_ p: PaperMeta) -> Bool
}

extension PaperSource {
    func needsTitle(_ p: PaperMeta) -> Bool { false }
    func applies(_ p: PaperMeta) -> Bool { true }
}

/// Ordered roughly by how useful each is for engineering literature.
enum AllSources {
    static let all: [PaperSource] = [
        UnpaywallSource(),
        OpenAlexSource(),
        CORESource(),
        ArxivSource(),
        NTRSSource(),
        OSTISource(),
        EngrxivSource(),
        TechRxivSource(),
        SemanticScholarSource(),
        InternetArchiveSource(),
        DOAJSource(),
        EuropePMCSource(),
        HALSource(),
        ZenodoSource(),
        BioRxivSource(),
    ]
}

// MARK: - Helpers

func versionFrom(_ s: String?) -> Version {
    switch (s ?? "").lowercased() {
    case "publishedversion": return .published
    case "acceptedversion": return .accepted
    case "submittedversion": return .preprint
    default: return .unknown
    }
}

func licenseNote(_ v: Any?) -> String? {
    guard let s = v as? String, !s.isEmpty else { return nil }
    return s.uppercased().replacingOccurrences(of: "-", with: " ")
}

func stringID(_ v: Any?) -> String? {
    if let n = v as? NSNumber { return n.stringValue }
    return v as? String
}

func dict(_ v: Any?) -> [String: Any]? { v as? [String: Any] }

/// Best title match at or above `min`, or nil.
func pickByTitle(_ items: [[String: Any]], _ title: String, key: String = "title",
                         min: Double = 0.6) -> [String: Any]? {
    var best: ([String: Any], Double)?
    for item in items {
        let t: String
        if let s = item[key] as? String { t = s }
        else if let arr = item[key] as? [String], let s = arr.first { t = s }
        else { continue }
        let score = Str.similarity(t, title)
        if score >= min, score > (best?.1 ?? 0) { best = (item, score) }
    }
    return best?.0
}

/// True if the DOI appears anywhere in this JSON record.
func containsDOI(_ obj: Any, _ doi: String) -> Bool {
    guard JSONSerialization.isValidJSONObject(obj),
          let d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]),
          let s = String(data: d, encoding: .utf8) else { return false }
    return s.lowercased().contains(doi.lowercased())
}

// MARK: - Unpaywall

struct UnpaywallSource: PaperSource {
    let name = "Unpaywall"
    let coverage = "Open-access copies of DOI-registered papers: publisher OA, repositories, preprints"
    func applies(_ p: PaperMeta) -> Bool { p.doi != nil }

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        guard let doi = p.doi else { throw SourceError.skipped("needs a DOI") }
        let email = Net.contactEmail
        guard !email.isEmpty else { throw SourceError.skipped("add your email in Settings (Unpaywall requires one)") }
        let raw = try await Net.jsonOrNil(Net.url("https://api.unpaywall.org/v2/" + Net.pathEncode(doi), [("email", email)]))
        guard let obj = dict(raw) else { return [] }
        var out: [Candidate] = []
        for loc in (obj["oa_locations"] as? [[String: Any]]) ?? [] {
            let hostType = loc["host_type"] as? String
            let fallbackHost = hostType == "publisher"
                ? "Publisher (open access)"
                : (loc["repository_institution"] as? String)
            if let c = Candidate.make(foundBy: name, host: fallbackHost,
                                      pdf: loc["url_for_pdf"] as? String,
                                      page: loc["url"] as? String,
                                      version: versionFrom(loc["version"] as? String),
                                      note: licenseNote(loc["license"])) {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - OpenAlex

struct OpenAlexSource: PaperSource {
    let name = "OpenAlex"
    let coverage = "Every OA location OpenAlex knows about, including institutional repositories"

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        var q: [(String, String)] = []
        if !Net.contactEmail.isEmpty { q.append(("mailto", Net.contactEmail)) }
        q.append(("select", "display_name,doi,locations,open_access"))

        var work: [String: Any]?
        if let doi = p.doi {
            let raw = try await Net.jsonOrNil(Net.url("https://api.openalex.org/works/doi:" + Net.pathEncode(doi), q))
            work = dict(raw)
        } else if let t = p.title {
            let raw = try await Net.jsonOrNil(Net.url("https://api.openalex.org/works", q + [("search", t), ("per-page", "5")]))
            let results = (dict(raw)?["results"] as? [[String: Any]]) ?? []
            work = pickByTitle(results, t, key: "display_name")
        } else {
            throw SourceError.skipped("needs a DOI or title")
        }
        guard let w = work else { return [] }

        var out: [Candidate] = []
        for loc in (w["locations"] as? [[String: Any]]) ?? [] {
            guard (loc["is_oa"] as? Bool) ?? false else { continue }
            let src = dict(loc["source"])?["display_name"] as? String
            if let c = Candidate.make(foundBy: name, host: src,
                                      pdf: loc["pdf_url"] as? String,
                                      page: loc["landing_page_url"] as? String,
                                      version: versionFrom(loc["version"] as? String),
                                      note: licenseNote(loc["license"])) {
                out.append(c)
            }
        }
        if let oa = dict(w["open_access"])?["oa_url"] as? String,
           let c = Candidate.make(foundBy: name, host: nil,
                                  pdf: oa.lowercased().hasSuffix(".pdf") ? oa : nil,
                                  page: oa, version: .unknown) {
            out.append(c)
        }
        return out
    }
}

// MARK: - arXiv

struct ArxivEntry {
    var id: String
    var title: String
    var authors: [String]
    var year: Int?
    var doi: String?
}

final class ArxivParser: NSObject, XMLParserDelegate {
    private var entries: [ArxivEntry] = []
    private var current: ArxivEntry?
    private var text = ""
    private var inAuthor = false

    func parse(_ data: Data) -> [ArxivEntry] {
        let p = XMLParser(data: data)
        p.delegate = self
        p.parse()
        return entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        if elementName == "entry" {
            current = ArxivEntry(id: "", title: "", authors: [], year: nil, doi: nil)
        } else if elementName == "author" {
            inAuthor = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        defer { text = "" }
        guard current != nil else { return }
        let t = Str.collapse(text)
        switch elementName {
        case "id":
            if current!.id.isEmpty { current!.id = ArxivParser.extractID(t) }
        case "title":
            current!.title = t
        case "name":
            if inAuthor { current!.authors.append(t) }
        case "published":
            current!.year = Int(t.prefix(4))
        case "arxiv:doi":
            current!.doi = t.lowercased()
        case "author":
            inAuthor = false
        case "entry":
            if let c = current { entries.append(c) }
            current = nil
        default:
            break
        }
    }

    /// "http://arxiv.org/abs/2301.00001v2" -> "2301.00001". Returns "" if not an abs URL (e.g. an API error entry).
    static func extractID(_ s: String) -> String {
        guard let r = s.range(of: "/abs/") else { return "" }
        let id = String(s[r.upperBound...])
        return id.replacingOccurrences(of: #"v\d+$"#, with: "", options: .regularExpression)
    }
}

enum ArxivAPI {
    static func entries(_ query: [(String, String)]) async throws -> [ArxivEntry] {
        let data = try await Net.data(Net.url("https://export.arxiv.org/api/query", query),
                                      accept: "application/atom+xml")
        return ArxivParser().parse(data).filter { !$0.id.isEmpty }
    }

    static func byID(_ id: String) async throws -> [ArxivEntry] {
        try await entries([("id_list", id), ("max_results", "1")])
    }

    static func byTitle(_ title: String) async throws -> [ArxivEntry] {
        let words = Str.firstWords(Str.alnum(title), 14)
        return try await entries([("search_query", "ti:\"\(words)\""), ("max_results", "5")])
    }
}

struct ArxivSource: PaperSource {
    let name = "arXiv"
    let coverage = "Preprints in physics, maths, CS and electrical engineering & systems science (eess)"
    func needsTitle(_ p: PaperMeta) -> Bool { p.arxivID == nil }

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        var hits: [ArxivEntry] = []
        if let id = p.arxivID {
            hits = try await ArxivAPI.byID(id)
        } else if let t = p.title {
            hits = try await ArxivAPI.byTitle(t)
                .filter { Str.similarity($0.title, t) >= 0.6 }
                .sorted { Str.similarity($0.title, t) > Str.similarity($1.title, t) }
            hits = Array(hits.prefix(1))
        } else {
            throw SourceError.skipped("needs a title or arXiv id")
        }
        return hits.compactMap {
            Candidate.make(foundBy: name, host: "arXiv",
                           pdf: "https://arxiv.org/pdf/\($0.id)",
                           page: "https://arxiv.org/abs/\($0.id)",
                           version: .preprint, note: "arXiv:\($0.id)")
        }
    }
}

// MARK: - NASA NTRS

struct NTRSSource: PaperSource {
    let name = "NASA NTRS"
    let coverage = "NASA technical reports: aerospace, propulsion, structures, controls"
    func needsTitle(_ p: PaperMeta) -> Bool { true }

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        guard p.title != nil || p.doi != nil else { throw SourceError.skipped("needs a title or DOI") }
        let q = p.title.map { Str.firstWords(Str.alnum($0), 14) } ?? p.doi!
        let raw = try await Net.jsonOrNil(Net.url("https://ntrs.nasa.gov/api/citations/search",
                                                  [("q", q), ("page.size", "3")]))
        guard let results = dict(raw)?["results"] as? [[String: Any]] else { return [] }

        var out: [Candidate] = []
        for r in results {
            let title = (r["title"] as? String) ?? ""
            let doiMatch = p.doi.map { containsDOI(r, $0) } ?? false
            let titleMatch = p.title.map { Str.similarity(title, $0) >= 0.6 } ?? false
            guard doiMatch || titleMatch else { continue }

            let page = stringID(r["id"]).map { "https://ntrs.nasa.gov/citations/\($0)" }
            var pdf: String?
            for d in (r["downloads"] as? [[String: Any]]) ?? [] {
                if let l = dict(d["links"])?["pdf"] as? String {
                    pdf = l.hasPrefix("http") ? l : "https://ntrs.nasa.gov" + l
                    break
                }
            }
            if let c = Candidate.make(foundBy: name, host: "NASA NTRS", pdf: pdf, page: page, version: .unknown) {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - OSTI.gov

struct OSTISource: PaperSource {
    let name = "OSTI.gov"
    let coverage = "US Department of Energy reports and accepted manuscripts: energy, materials, nuclear, power"

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        var q: [(String, String)] = [("rows", "3")]
        if let doi = p.doi { q.append(("doi", doi)) }
        else if let t = p.title { q.append(("title", Str.firstWords(Str.alnum(t), 14))) }
        else { throw SourceError.skipped("needs a DOI or title") }

        let raw = try await Net.jsonOrNil(Net.url("https://www.osti.gov/api/v1/records", q))
        guard let records = raw as? [[String: Any]] else { return [] }

        var out: [Candidate] = []
        for r in records {
            if p.doi == nil, let t = p.title, Str.similarity((r["title"] as? String) ?? "", t) < 0.6 { continue }
            guard let id = stringID(r["osti_id"]) else { continue }
            var full: String?
            for l in (r["links"] as? [[String: Any]]) ?? [] where (l["rel"] as? String) == "fulltext" {
                full = l["href"] as? String
                break
            }
            guard let f = full else { continue }
            if let c = Candidate.make(foundBy: name, host: "OSTI.gov", pdf: f,
                                      page: "https://www.osti.gov/biblio/\(id)", version: .unknown) {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - engrXiv (OSF)

struct EngrxivSource: PaperSource {
    let name = "engrXiv"
    let coverage = "The open engineering preprint server (hosted on OSF)"
    func needsTitle(_ p: PaperMeta) -> Bool { true }

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        guard let t = p.title else { throw SourceError.skipped("needs a title") }
        let raw = try await Net.jsonOrNil(Net.url("https://api.osf.io/v2/preprints/", [
            ("filter[provider]", "engrxiv"),
            ("filter[title]", Str.firstWords(Str.alnum(t), 8)),
            ("page[size]", "3"),
        ]))
        guard let data = dict(raw)?["data"] as? [[String: Any]] else { return [] }

        var out: [Candidate] = []
        for item in data {
            let title = (dict(item["attributes"])?["title"] as? String) ?? ""
            guard Str.similarity(title, t) >= 0.6, let id = item["id"] as? String else { continue }
            if let c = Candidate.make(foundBy: name, host: "engrXiv",
                                      pdf: "https://osf.io/preprints/engrxiv/\(id)/download",
                                      page: "https://osf.io/preprints/engrxiv/\(id)",
                                      version: .preprint) {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - Semantic Scholar

struct SemanticScholarSource: PaperSource {
    let name = "Semantic Scholar"
    let coverage = "Open-access PDFs linked from Semantic Scholar's index"

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        let fields = ("fields", "title,year,openAccessPdf,externalIds")
        var paper: [String: Any]?
        let base = "https://api.semanticscholar.org/graph/v1/paper/"
        if let doi = p.doi {
            paper = dict(try await Net.jsonOrNil(Net.url(base + "DOI:" + Net.pathEncode(doi), [fields])))
        } else if let a = p.arxivID {
            paper = dict(try await Net.jsonOrNil(Net.url(base + "ARXIV:" + a, [fields])))
        } else if let t = p.title {
            let raw = try await Net.jsonOrNil(Net.url(base + "search", [("query", t), ("limit", "3"), fields]))
            let results = (dict(raw)?["data"] as? [[String: Any]]) ?? []
            paper = pickByTitle(results, t)
        } else {
            throw SourceError.skipped("needs a DOI or title")
        }
        guard let pp = paper else { return [] }

        var out: [Candidate] = []
        if let oa = dict(pp["openAccessPdf"]),
           let c = Candidate.make(foundBy: name, host: nil, pdf: oa["url"] as? String, page: nil,
                                  version: .unknown, note: licenseNote(oa["license"])) {
            out.append(c)
        }
        if let ax = dict(pp["externalIds"])?["ArXiv"] as? String,
           let c = Candidate.make(foundBy: name, host: "arXiv", pdf: "https://arxiv.org/pdf/\(ax)",
                                  page: "https://arxiv.org/abs/\(ax)", version: .preprint,
                                  note: "arXiv:\(ax)") {
            out.append(c)
        }
        return out
    }
}

// MARK: - Europe PMC

struct EuropePMCSource: PaperSource {
    let name = "Europe PMC"
    let coverage = "Free full text for biomedical engineering, biomaterials, medical devices"
    func applies(_ p: PaperMeta) -> Bool { p.doi != nil }

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        guard let doi = p.doi else { throw SourceError.skipped("needs a DOI") }
        let raw = try await Net.jsonOrNil(Net.url("https://www.ebi.ac.uk/europepmc/webservices/rest/search", [
            ("query", "DOI:\"\(doi)\""), ("resultType", "core"), ("format", "json"), ("pageSize", "1"),
        ]))
        guard let first = (dict(dict(raw)?["resultList"])?["results"] as? [[String: Any]])?.first else { return [] }
        let list = (dict(first["fullTextUrlList"])?["fullTextUrl"] as? [[String: Any]]) ?? []

        var out: [Candidate] = []
        for e in list {
            let availability = ((e["availability"] as? String) ?? "").lowercased()
            guard availability == "open access" || availability == "free" else { continue }
            let style = ((e["documentStyle"] as? String) ?? "").lowercased()
            if style == "doi" { continue }
            let u = e["url"] as? String
            if let c = Candidate.make(foundBy: name, host: e["site"] as? String,
                                      pdf: style == "pdf" ? u : nil,
                                      page: style == "pdf" ? nil : u, version: .unknown) {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - HAL

struct HALSource: PaperSource {
    let name = "HAL"
    let coverage = "French national open archive: strong in engineering, mechanics, electronics"

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        let q: String
        if let doi = p.doi { q = "doiId_s:\"\(doi)\"" }
        else if let t = p.title { q = "title_t:\"\(Str.firstWords(Str.alnum(t), 10))\"" }
        else { throw SourceError.skipped("needs a DOI or title") }

        let raw = try await Net.jsonOrNil(Net.url("https://api.archives-ouvertes.fr/search/", [
            ("q", q), ("fl", "title_s,uri_s,fileMain_s,halId_s"), ("wt", "json"), ("rows", "3"),
        ]))
        guard let docs = dict(dict(raw)?["response"])?["docs"] as? [[String: Any]] else { return [] }

        var out: [Candidate] = []
        for d in docs {
            if p.doi == nil, let t = p.title {
                let title = (d["title_s"] as? [String])?.first ?? ""
                if Str.similarity(title, t) < 0.6 { continue }
            }
            if let c = Candidate.make(foundBy: name, host: "HAL", pdf: d["fileMain_s"] as? String,
                                      page: d["uri_s"] as? String, version: .unknown) {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - Zenodo

struct ZenodoSource: PaperSource {
    let name = "Zenodo"
    let coverage = "CERN's open repository: preprints, theses, reports, datasets"

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        let q: String
        if let doi = p.doi { q = "\"\(doi)\"" }
        else if let t = p.title { q = "title:\"\(Str.firstWords(Str.alnum(t), 12))\"" }
        else { throw SourceError.skipped("needs a DOI or title") }

        let raw = try await Net.jsonOrNil(Net.url("https://zenodo.org/api/records", [("q", q), ("size", "3")]))
        guard let hits = dict(dict(raw)?["hits"])?["hits"] as? [[String: Any]] else { return [] }

        var out: [Candidate] = []
        for h in hits {
            let md = dict(h["metadata"]) ?? [:]
            guard (md["access_right"] as? String) == "open" else { continue }
            let title = (md["title"] as? String) ?? ""
            let doiMatch = p.doi.map { containsDOI(h, $0) } ?? false
            let titleMatch = p.title.map { Str.similarity(title, $0) >= 0.6 } ?? false
            guard doiMatch || titleMatch else { continue }

            var pdf: String?
            for f in (h["files"] as? [[String: Any]]) ?? [] {
                if ((f["key"] as? String) ?? "").lowercased().hasSuffix(".pdf") {
                    pdf = dict(f["links"])?["self"] as? String
                    break
                }
            }
            let links = dict(h["links"])
            let page = (links?["self_html"] as? String) ?? (links?["html"] as? String)
            if let c = Candidate.make(foundBy: name, host: "Zenodo", pdf: pdf, page: page, version: .unknown) {
                out.append(c)
            }
        }
        return out
    }
}
