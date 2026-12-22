import Foundation

struct PaperMeta: Equatable, Sendable {
    var doi: String?
    var arxivID: String?
    var title: String?
    var authors: [String] = []
    var year: Int?
    var venue: String?

    var firstSurname: String? {
        guard let a = authors.first else { return nil }
        return a.split(separator: " ").last.map(String.init)
    }

    var authorLine: String {
        var parts: [String] = []
        if !authors.isEmpty {
            let names = authors.prefix(3).joined(separator: ", ")
            parts.append(authors.count > 3 ? names + " et al." : names)
        }
        if let y = year { parts.append(String(y)) }
        if let v = venue, !v.isEmpty { parts.append(v) }
        return parts.joined(separator: " · ")
    }
}

enum Version: Int, Sendable {
    case published = 0, accepted, preprint, unknown

    var rank: Int { rawValue }

    var short: String {
        switch self {
        case .published: return "Published"
        case .accepted: return "Accepted"
        case .preprint: return "Preprint"
        case .unknown: return ""
        }
    }
}

enum PDFStatus: Equatable, Sendable {
    case unchecked      // not verified (verification off, or not started)
    case checking
    case verified       // link really returns a PDF
    case landingPage    // link opens a web page, not a PDF
    case blocked        // 401/403: usually bot protection, often fine in a browser
    case unreachable
}

struct Candidate: Identifiable, Equatable, Sendable {
    let id = UUID()
    var host: String            // where the copy lives (arXiv, NASA NTRS, ...)
    var foundBy: [String]       // which finders reported it
    var url: URL
    var isPDFLink: Bool
    var version: Version
    var note: String?
    var status: PDFStatus = .unchecked

    /// Lower sorts first.
    var sortKey: (Int, Int, Int) {
        let tier: Int
        switch status {
        case .verified: tier = 0
        case .unchecked, .checking: tier = 1
        case .blocked: tier = 2
        case .landingPage: tier = 3
        case .unreachable: tier = 4
        }
        return (tier, version.rank, -foundBy.count)
    }

    static func make(foundBy: String, host: String?, pdf: String?, page: String?,
                     version: Version, note: String? = nil) -> Candidate? {
        func valid(_ s: String?) -> URL? {
            guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty,
                  let u = URL(string: s), let sc = u.scheme?.lowercased(),
                  sc == "http" || sc == "https", u.host != nil else { return nil }
            return u
        }
        let url: URL
        let isPDF: Bool
        if let u = valid(pdf) { url = u; isPDF = true }
        else if let u = valid(page) { url = u; isPDF = false }
        else { return nil }
        let hostName = friendlyHost(url)
            ?? host
            ?? (url.host ?? "").replacingOccurrences(of: "www.", with: "")
        return Candidate(host: hostName, foundBy: [foundBy], url: url, isPDFLink: isPDF,
                         version: version, note: note)
    }

    static func friendlyHost(_ url: URL) -> String? {
        let h = (url.host ?? "").lowercased()
        let table: [(String, String)] = [
            ("arxiv.org", "arXiv"),
            ("ntrs.nasa.gov", "NASA NTRS"),
            ("osti.gov", "OSTI.gov"),
            ("osf.io", "OSF Preprints"),
            ("zenodo.org", "Zenodo"),
            ("hal.science", "HAL"),
            ("archives-ouvertes.fr", "HAL"),
            ("europepmc.org", "Europe PMC"),
            ("ncbi.nlm.nih.gov", "PubMed Central"),
            ("semanticscholar.org", "Semantic Scholar"),
            ("core.ac.uk", "CORE"),
            ("techrxiv.org", "TechRxiv"),
            ("figshare.com", "figshare"),
            ("dtic.mil", "DTIC"),
            ("archive.org", "Internet Archive"),
            ("doaj.org", "DOAJ"),
            ("biorxiv.org", "bioRxiv"),
            ("medrxiv.org", "medRxiv"),
        ]
        for (needle, label) in table where h == needle || h.hasSuffix("." + needle) {
            return label
        }
        return nil
    }

    /// Two URLs that point at the same document get the same key.
    static func dedupeKey(_ url: URL) -> String {
        var s = url.absoluteString.lowercased()
        if let h = s.firstIndex(of: "#") { s = String(s[..<h]) }
        s = s.replacingOccurrences(of: "http://", with: "https://")
        s = s.replacingOccurrences(of: "://www.", with: "://")
        s = s.replacingOccurrences(of: "export.arxiv.org", with: "arxiv.org")
        if s.contains("arxiv.org/") {
            s = s.replacingOccurrences(of: "/abs/", with: "/pdf/")
            if s.hasSuffix(".pdf") { s.removeLast(4) }
            s = s.replacingOccurrences(of: #"v\d+$"#, with: "", options: .regularExpression)
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}
