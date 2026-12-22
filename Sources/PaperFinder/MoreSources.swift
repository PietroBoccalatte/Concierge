import Foundation

// MARK: - CORE (optional API key)

struct CORESource: PaperSource {
    let name = "CORE"
    let coverage = "The world's largest aggregator of open-access repositories (needs a free API key)"

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        let key = (UserDefaults.standard.string(forKey: "coreKey") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw SourceError.skipped("add a CORE API key in Settings") }

        // Try the DOI first, then the title, in case CORE doesn't index the DOI field for this record.
        var queries: [(String, Bool)] = []
        if let doi = p.doi { queries.append(("doi:\"\(doi)\"", true)) }
        if let t = p.title { queries.append(("title:\"\(Str.firstWords(Str.alnum(t), 12))\"", false)) }
        guard !queries.isEmpty else { throw SourceError.skipped("needs a DOI or title") }

        for (q, isDOIQuery) in queries {
            let raw = try await Net.jsonOrNil(
                Net.url("https://api.core.ac.uk/v3/search/works", [("q", q), ("limit", "5")]),
                headers: ["Authorization": "Bearer " + key])
            guard let results = dict(raw)?["results"] as? [[String: Any]] else { continue }

            var out: [Candidate] = []
            for r in results {
                if isDOIQuery, let want = p.doi {
                    // Make sure we got the right paper, not just a fuzzy text match.
                    let got = ((r["doi"] as? String) ?? "").lowercased()
                    if !got.isEmpty && !got.contains(want.lowercased()) { continue }
                } else if let t = p.title, Str.similarity((r["title"] as? String) ?? "", t) < 0.6 {
                    continue
                }
                let links = (r["links"] as? [[String: Any]]) ?? []
                func link(_ type: String) -> String? {
                    for l in links where (l["type"] as? String) == type { return l["url"] as? String }
                    return nil
                }
                let pdf = (r["downloadUrl"] as? String) ?? link("download")
                let src = r["sourceFulltextUrls"]
                let page = (src as? String) ?? (src as? [String])?.first ?? link("reader") ?? link("display")
                if let c = Candidate.make(foundBy: name, host: "CORE", pdf: pdf, page: page, version: .unknown) {
                    out.append(c)
                }
            }
            if !out.isEmpty { return out }
        }
        return []
    }
}

// MARK: - TechRxiv / figshare

struct TechRxivSource: PaperSource {
    let name = "TechRxiv"
    let coverage = "TechRxiv (IEEE's engineering preprint server) and other figshare-hosted papers"

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        var body: [String: Any] = ["page_size": 3]
        if let doi = p.doi { body["doi"] = doi }
        else if let t = p.title { body["search_for"] = ":title: \"\(Str.firstWords(Str.alnum(t), 10))\"" }
        else { throw SourceError.skipped("needs a DOI or title") }

        let raw = try await Net.postJSON(Net.url("https://api.figshare.com/v2/articles/search"), body: body)
        guard let hits = raw as? [[String: Any]] else { return [] }

        var out: [Candidate] = []
        for h in hits.prefix(2) {
            let title = (h["title"] as? String) ?? ""
            let hitDOI = ((h["doi"] as? String) ?? "").lowercased()
            let doiMatch = p.doi.map { hitDOI == $0.lowercased() } ?? false
            let titleMatch = p.title.map { Str.similarity(title, $0) >= 0.6 } ?? false
            guard doiMatch || titleMatch, let id = stringID(h["id"]) else { continue }

            let page = h["url_public_html"] as? String
            var pdf: String?
            if let detail = dict(try await Net.jsonOrNil(Net.url("https://api.figshare.com/v2/articles/\(id)"))) {
                for f in (detail["files"] as? [[String: Any]]) ?? [] {
                    let fname = ((f["name"] as? String) ?? "").lowercased()
                    if fname.hasSuffix(".pdf"), let d = f["download_url"] as? String { pdf = d; break }
                }
            }
            let isTechrxiv = hitDOI.contains("techrxiv")
            if let c = Candidate.make(foundBy: name, host: isTechrxiv ? "TechRxiv" : "figshare",
                                      pdf: pdf, page: page, version: isTechrxiv ? .preprint : .unknown) {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - Internet Archive Scholar (fatcat)

struct InternetArchiveSource: PaperSource {
    let name = "Internet Archive"
    let coverage = "Scholar Archive: millions of papers preserved by the Internet Archive"
    func applies(_ p: PaperMeta) -> Bool { p.doi != nil }

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        guard let doi = p.doi else { throw SourceError.skipped("needs a DOI") }
        let raw = try await Net.jsonOrNil(Net.url("https://api.fatcat.wiki/v0/release/lookup", [
            ("doi", doi), ("expand", "files"), ("hide", "abstracts,refs"),
        ]))
        guard let files = dict(raw)?["files"] as? [[String: Any]] else { return [] }

        var out: [Candidate] = []
        for f in files.prefix(3) {
            let mime = ((f["mimetype"] as? String) ?? "application/pdf").lowercased()
            guard mime.contains("pdf") else { continue }
            let urls = (f["urls"] as? [[String: Any]]) ?? []
            let archived = urls.first { ($0["rel"] as? String) == "webarchive" }
            let repo = urls.first { ($0["rel"] as? String) == "repository" }
            guard let pick = repo ?? archived, let u = pick["url"] as? String else { continue }
            if let c = Candidate.make(foundBy: name, host: "Internet Archive", pdf: u, page: nil,
                                      version: .unknown) {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - DOAJ

struct DOAJSource: PaperSource {
    let name = "DOAJ"
    let coverage = "Directory of Open Access Journals: articles in fully open-access journals"

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        let q: String
        if let doi = p.doi { q = "doi:\"\(doi)\"" }
        else if let t = p.title { q = "bibjson.title:\"\(Str.firstWords(Str.alnum(t), 12))\"" }
        else { throw SourceError.skipped("needs a DOI or title") }

        // DOAJ takes the query in the URL path, so every special character is escaped (including "/").
        let enc = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? q
        let raw = try await Net.jsonOrNil(URL(string: "https://doaj.org/api/search/articles/\(enc)?pageSize=3"))
        guard let results = dict(raw)?["results"] as? [[String: Any]] else { return [] }

        var out: [Candidate] = []
        for r in results {
            guard let bib = dict(r["bibjson"]) else { continue }
            if p.doi == nil, let t = p.title, Str.similarity((bib["title"] as? String) ?? "", t) < 0.6 { continue }
            let journal = dict(bib["journal"])?["title"] as? String
            for l in (bib["link"] as? [[String: Any]]) ?? [] where (l["type"] as? String) == "fulltext" {
                let isPDF = ((l["content_type"] as? String) ?? "").uppercased() == "PDF"
                let u = l["url"] as? String
                if let c = Candidate.make(foundBy: name, host: journal, pdf: isPDF ? u : nil,
                                          page: isPDF ? nil : u, version: .published,
                                          note: "Open access journal") {
                    out.append(c)
                }
            }
        }
        return out
    }
}

// MARK: - bioRxiv / medRxiv

struct BioRxivSource: PaperSource {
    let name = "bioRxiv"
    let coverage = "bioRxiv and medRxiv preprints (biomedical engineering, bioengineering)"
    func applies(_ p: PaperMeta) -> Bool { (p.doi ?? "").hasPrefix("10.1101/") }

    func find(_ p: PaperMeta) async throws -> [Candidate] {
        guard let doi = p.doi, doi.hasPrefix("10.1101/") else { throw SourceError.skipped("bioRxiv/medRxiv DOIs only") }
        for server in ["biorxiv", "medrxiv"] {
            let raw = try await Net.jsonOrNil(Net.url("https://api.biorxiv.org/details/\(server)/\(doi)/na/json"))
            guard let list = dict(raw)?["collection"] as? [[String: Any]],
                  let latest = list.last, let version = stringID(latest["version"]) else { continue }
            let host = server == "biorxiv" ? "bioRxiv" : "medRxiv"
            if let c = Candidate.make(foundBy: name, host: host,
                                      pdf: "https://www.\(server).org/content/\(doi)v\(version).full.pdf",
                                      page: "https://www.\(server).org/content/\(doi)v\(version)",
                                      version: .preprint) {
                return [c]
            }
        }
        return []
    }
}
