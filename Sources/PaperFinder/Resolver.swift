import Foundation

struct Resolved: Sendable {
    var meta: PaperMeta
    var extras: [Candidate]
}

enum ResolveError: LocalizedError {
    case notFound(String)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let s): return "Couldn't find \(s)."
        case .unreadable(let s): return s
        }
    }
}

/// Turns whatever the user pasted into paper metadata (title, authors, DOI...) so the finders have something to search with.
enum Resolver {
    static func resolve(_ input: ParsedInput) async throws -> Resolved {
        switch input {
        case .doi(let d): return try await fromDOI(d)
        case .arxiv(let id): return try await fromArxiv(id)
        case .url(let u): return try await fromURL(u)
        case .text(let t): return try await fromText(t)
        }
    }

    // MARK: DOI

    static func fromDOI(_ raw: String, fallback: PaperMeta? = nil) async throws -> Resolved {
        let doi = raw.lowercased()
        var meta = fallback ?? PaperMeta()
        meta.doi = doi
        var extras: [Candidate] = []

        if let msg = await crossrefWork(doi) {
            meta = merge(primary: metaFromCrossref(msg), fallback: meta)
            extras = crossrefOA(msg)
        } else if let dc = try? await dataCite(doi) {
            meta = merge(primary: dc, fallback: meta)
        }
        return Resolved(meta: meta, extras: extras)
    }

    /// Fetches just the fields we need. The plain /works/{doi} route also returns the full
    /// reference list, which can be hundreds of KB for a single paper.
    private static func crossrefWork(_ doi: String) async -> [String: Any]? {
        let fields = "DOI,title,author,issued,container-title,license,link"
        let listURL = Net.url("https://api.crossref.org/works",
                              mailtoQuery() + [("filter", "doi:" + doi), ("rows", "1"), ("select", fields)])
        if let raw = try? await Net.jsonOrNil(listURL) {
            let items = ((raw as? [String: Any])?["message"] as? [String: Any])?["items"] as? [[String: Any]]
            // Answered but empty means "not a Crossref DOI": no need to ask again.
            return items?.first
        }
        // The request itself failed (odd characters in the DOI, a hiccup): try the plain route.
        if let raw = try? await Net.jsonOrNil(
            Net.url("https://api.crossref.org/works/" + Net.pathEncode(doi), mailtoQuery())) {
            return (raw as? [String: Any])?["message"] as? [String: Any]
        }
        return nil
    }

    private static func mailtoQuery() -> [(String, String)] {
        Net.contactEmail.isEmpty ? [] : [("mailto", Net.contactEmail)]
    }

    private static func merge(primary: PaperMeta, fallback: PaperMeta) -> PaperMeta {
        var m = primary
        m.doi = primary.doi ?? fallback.doi
        m.arxivID = primary.arxivID ?? fallback.arxivID
        m.title = primary.title ?? fallback.title
        if m.authors.isEmpty { m.authors = fallback.authors }
        m.year = primary.year ?? fallback.year
        m.venue = primary.venue ?? fallback.venue
        return m
    }

    static func metaFromCrossref(_ m: [String: Any]) -> PaperMeta {
        var meta = PaperMeta()
        meta.doi = (m["DOI"] as? String)?.lowercased()
        if let t = (m["title"] as? [String])?.first { meta.title = Str.stripTags(t) }
        meta.authors = ((m["author"] as? [[String: Any]]) ?? []).compactMap { a in
            let given = (a["given"] as? String) ?? ""
            let family = (a["family"] as? String) ?? (a["name"] as? String) ?? ""
            let full = (given + " " + family).trimmingCharacters(in: .whitespaces)
            return full.isEmpty ? nil : full
        }
        let issued = (m["issued"] as? [String: Any])?["date-parts"] as? [[Any]]
        if let y = issued?.first?.first as? Int { meta.year = y }
        meta.venue = (m["container-title"] as? [String])?.first.map(Str.stripTags)
        return meta
    }

    /// Publisher PDFs Crossref lists, but only when the licence is an open (Creative Commons) one.
    static func crossrefOA(_ m: [String: Any]) -> [Candidate] {
        let licenses = ((m["license"] as? [[String: Any]]) ?? []).compactMap { $0["URL"] as? String }
        guard let cc = licenses.first(where: { $0.lowercased().contains("creativecommons.org") }) else { return [] }

        var note = "Creative Commons"
        if let tail = cc.lowercased().components(separatedBy: "/licenses/").last {
            let bits = tail.split(separator: "/").map(String.init)
            if let kind = bits.first { note = "CC " + kind.uppercased() + (bits.count > 1 ? " " + bits[1] : "") }
        }

        var out: [Candidate] = []
        for l in (m["link"] as? [[String: Any]]) ?? [] {
            let type = ((l["content-type"] as? String) ?? "").lowercased()
            guard type.contains("pdf") else { continue }
            let version: Version = (l["content-version"] as? String) == "am" ? .accepted : .published
            if let c = Candidate.make(foundBy: "Crossref", host: "Publisher (open licence)",
                                      pdf: l["URL"] as? String, page: nil, version: version, note: note) {
                out.append(c)
            }
        }
        return out
    }

    /// DataCite covers DOIs Crossref doesn't (Zenodo, figshare, TechRxiv, many university repositories).
    private static func dataCite(_ doi: String) async throws -> PaperMeta? {
        let raw = try await Net.jsonOrNil(Net.url("https://api.datacite.org/dois/" + Net.pathEncode(doi)))
        guard let attrs = (raw as? [String: Any]).flatMap({ $0["data"] as? [String: Any] })
            .flatMap({ $0["attributes"] as? [String: Any] }) else { return nil }
        var meta = PaperMeta()
        meta.doi = doi
        meta.title = ((attrs["titles"] as? [[String: Any]])?.first?["title"] as? String).map(Str.stripTags)
        meta.authors = ((attrs["creators"] as? [[String: Any]]) ?? []).compactMap { c in
            if let n = c["name"] as? String { return Str.naturalName(n) }
            return nil
        }
        meta.year = attrs["publicationYear"] as? Int
        meta.venue = attrs["publisher"] as? String
        return meta
    }

    // MARK: arXiv

    static func fromArxiv(_ id: String) async throws -> Resolved {
        guard let e = try await ArxivAPI.byID(id).first else { throw ResolveError.notFound("arXiv:\(id)") }
        var meta = PaperMeta()
        meta.arxivID = e.id
        meta.title = e.title
        meta.authors = e.authors
        meta.year = e.year
        meta.doi = e.doi
        meta.venue = "arXiv"
        return Resolved(meta: meta, extras: [])
    }

    // MARK: Free text (title or full citation)

    static func fromText(_ text: String) async throws -> Resolved {
        var q = mailtoQuery()
        q += [("query.bibliographic", text), ("rows", "3"),
              ("select", "DOI,title,author,issued,container-title,license,link")]
        let raw = try? await Net.jsonOrNil(Net.url("https://api.crossref.org/works", q))
        let items = (((raw as? [String: Any])?["message"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []

        var best: ([String: Any], Double)?
        for it in items {
            guard let t = (it["title"] as? [String])?.first else { continue }
            let score = Str.containment(t, in: text)
            if Str.tokens(t).count >= 2, score >= 0.6, score > (best?.1 ?? 0) { best = (it, score) }
        }
        if let (item, _) = best {
            return Resolved(meta: metaFromCrossref(item), extras: crossrefOA(item))
        }
        // No confident match: still search the finders using the text as a title.
        var meta = PaperMeta()
        meta.title = text
        return Resolved(meta: meta, extras: [])
    }

    // MARK: Web page

    /// Asks the scholarly indexes about a publisher link before touching the page itself.
    /// They already know most IEEE / ScienceDirect / Springer URLs, so this works even when
    /// the publisher blocks automated page reads, and it needs no scraping.
    static func lookupByURL(_ url: URL) async -> Resolved? {
        await withTaskGroup(of: Resolved?.self) { group in
            group.addTask { await viaSemanticScholar(url) }
            group.addTask { await viaOpenAlex(url) }
            for await r in group {
                if let found = r {
                    group.cancelAll()
                    return found
                }
            }
            return nil
        }
    }

    private static func viaSemanticScholar(_ url: URL) async -> Resolved? {
        let raw = try? await Net.withTimeout(5) {
            try await Net.jsonOrNil(Net.url(
                "https://api.semanticscholar.org/graph/v1/paper/URL:" + url.absoluteString,
                [("fields", "title,year,authors,venue,externalIds")]))
        }
        guard let obj = (raw ?? nil) as? [String: Any] else { return nil }
        var meta = PaperMeta()
        meta.title = obj["title"] as? String
        meta.year = obj["year"] as? Int
        meta.venue = (obj["venue"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        meta.authors = ((obj["authors"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
        if let d = (obj["externalIds"] as? [String: Any])?["DOI"] as? String,
           let doi = InputParser.doi(in: d) {
            return try? await fromDOI(doi, fallback: meta)
        }
        return meta.title == nil ? nil : Resolved(meta: meta, extras: [])
    }

    private static func viaOpenAlex(_ url: URL) async -> Resolved? {
        var q: [(String, String)] = [("filter", "locations.landing_page_url:" + url.absoluteString),
                                     ("per-page", "1")]
        if !Net.contactEmail.isEmpty { q.append(("mailto", Net.contactEmail)) }
        let raw = try? await Net.withTimeout(5) {
            try await Net.jsonOrNil(Net.url("https://api.openalex.org/works", q))
        }
        guard let root = (raw ?? nil) as? [String: Any],
              let work = (root["results"] as? [[String: Any]])?.first else { return nil }
        var meta = PaperMeta()
        meta.title = work["display_name"] as? String
        meta.year = work["publication_year"] as? Int
        if let d = work["doi"] as? String, let doi = InputParser.doi(in: d) {
            return try? await fromDOI(doi, fallback: meta)
        }
        return meta.title == nil ? nil : Resolved(meta: meta, extras: [])
    }

    static func fromURL(_ url: URL) async throws -> Resolved {
        if let known = await lookupByURL(url) { return known }
        let data: Data
        do {
            data = try await Net.data(url, accept: "text/html,application/xhtml+xml", ua: Net.browserUA, timeout: 6)
        } catch {
            throw ResolveError.unreadable("Couldn't read that page (\(error.localizedDescription)). Paste the DOI or the paper title instead.")
        }
        let html = String(decoding: data.prefix(700_000), as: UTF8.self)
        let m = metaMap(html)

        func first(_ keys: [String]) -> String? {
            for k in keys {
                if let v = m[k]?.first, !v.isEmpty { return v }
            }
            return nil
        }

        var doi: String?
        outer: for k in ["citation_doi", "dc.identifier", "dc.identifier.doi", "prism.doi", "bepress_citation_doi"] {
            for v in m[k] ?? [] {
                if let d = InputParser.doi(in: v) { doi = d; break outer }
            }
        }
        if doi == nil, let d = html.firstMatch(#""doi"\s*:\s*"(10\.[^"\\]+)""#, group: 1) {
            doi = InputParser.doi(in: d)
        }

        var page = PaperMeta()
        page.title = first(["citation_title", "dc.title", "og:title", "twitter:title"])
            ?? html.firstMatch(#"<title[^>]*>(.*?)</title>"#, group: 1,
                               options: [.caseInsensitive, .dotMatchesLineSeparators])
                .map { Str.stripTags($0) }
        page.authors = (m["citation_author"] ?? m["dc.creator"] ?? []).map(Str.naturalName)
        if let d = first(["citation_publication_date", "citation_date", "citation_online_date", "dc.date"]) {
            page.year = Int(String(d.prefix(4)))
        }
        page.venue = first(["citation_journal_title", "citation_conference_title", "og:site_name"])
        if let a = first(["citation_arxiv_id"]) { page.arxivID = a }

        if let d = doi { return try await fromDOI(d, fallback: page) }
        guard page.title != nil else {
            throw ResolveError.unreadable("Couldn't find a DOI or title on that page. Paste the DOI or the paper title instead.")
        }
        return Resolved(meta: page, extras: [])
    }

    private static func attr(_ name: String, in tag: String) -> String? {
        tag.firstMatch(name + #"\s*=\s*"([^"]*)""#, group: 1)
            ?? tag.firstMatch(name + #"\s*=\s*'([^']*)'"#, group: 1)
    }

    static func metaMap(_ html: String) -> [String: [String]] {
        var map: [String: [String]] = [:]
        for tag in html.allMatches(#"<meta\b[^>]*>"#) {
            guard let key = (attr("name", in: tag) ?? attr("property", in: tag))?.lowercased(),
                  let val = attr("content", in: tag) else { continue }
            map[key, default: []].append(Str.decodeEntities(Str.collapse(val)))
        }
        return map
    }
}
