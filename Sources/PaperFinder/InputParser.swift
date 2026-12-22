import Foundation

enum ParsedInput: Equatable {
    case doi(String)
    case arxiv(String)
    case url(URL)
    case text(String)

    /// True when the input is a DOI, arXiv id or link (as opposed to a free-text title).
    var isIdentifier: Bool {
        if case .text = self { return false }
        return true
    }
}

enum InputParser {
    static func parse(_ raw: String) -> ParsedInput {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'“”"))
        let decoded = s.removingPercentEncoding ?? s

        if let id = arxivID(in: decoded) { return .arxiv(id) }

        if let d = doi(in: decoded) {
            let prefix = "10.48550/arxiv."
            if d.hasPrefix(prefix) { return .arxiv(String(d.dropFirst(prefix.count))) }
            return .doi(d)
        }

        if let u = URL(string: s), let sc = u.scheme?.lowercased(),
           sc == "http" || sc == "https", u.host != nil {
            return .url(u)
        }
        return .text(Str.collapse(s))
    }

    // MARK: arXiv

    static func arxivID(in s: String) -> String? {
        let idPattern = #"(\d{4}\.\d{4,5}|[a-z\-]+(?:\.[a-z]{2})?/\d{7})"#
        var found: String?
        if s.lowercased().contains("arxiv.org/") {
            found = s.firstMatch(#"arxiv\.org/(?:abs|pdf|html)/"# + idPattern, group: 1)
        } else {
            found = s.firstMatch(#"^\s*arxiv\s*:\s*"# + idPattern, group: 1)
        }
        if found == nil {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.firstMatch(#"^\d{4}\.\d{4,5}(?:v\d+)?$"#) != nil {
                found = t.firstMatch(#"^\d{4}\.\d{4,5}"#)
            }
        }
        return found
    }

    // MARK: DOI

    static func doi(in s: String) -> String? {
        guard var m = s.firstMatch(#"10\.\d{4,9}/[^\s"<>]+"#) else { return nil }
        let looksLikeURL = s.lowercased().hasPrefix("http")

        if looksLikeURL {
            if let i = m.firstIndex(where: { $0 == "?" || $0 == "#" }) { m = String(m[..<i]) }
            if m.lowercased().hasSuffix(".pdf") { m.removeLast(4) }
            for suffix in ["/pdf", "/full", "/abstract", "/epdf", "/fulltext", "/figures",
                           "/references", "/pdfdirect", "/meta", "/summary"] {
                if m.lowercased().hasSuffix(suffix) {
                    m.removeLast(suffix.count)
                    break
                }
            }
        }

        // Trailing punctuation from prose ("see 10.1000/xyz.") but keep balanced parentheses.
        while let last = m.last {
            if ".,;:".contains(last) {
                m.removeLast()
            } else if last == ")" && m.filter({ $0 == "(" }).count < m.filter({ $0 == ")" }).count {
                m.removeLast()
            } else if last == "]" || last == "}" {
                m.removeLast()
            } else {
                break
            }
        }
        return m.isEmpty ? nil : m.lowercased()
    }
}
