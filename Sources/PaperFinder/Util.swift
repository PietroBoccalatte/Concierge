import Foundation

extension String {
    func firstMatch(_ pattern: String, group: Int = 0,
                    options: NSRegularExpression.Options = [.caseInsensitive]) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let ns = self as NSString
        guard let m = re.firstMatch(in: self, range: NSRange(location: 0, length: ns.length)),
              group < m.numberOfRanges,
              m.range(at: group).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: group))
    }

    func allMatches(_ pattern: String,
                    options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = self as NSString
        return re.matches(in: self, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
    }
}

/// Small text helpers. (Named Str so it can never clash with SwiftUI's Text.)
enum Str {
    static let stopwords: Set<String> = [
        "the", "and", "for", "with", "from", "that", "this", "are", "was", "into",
        "using", "use", "via", "its", "their", "over", "under", "based", "of", "in", "on"
    ]

    static func tokens(_ s: String) -> Set<String> {
        let lowered = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let parts = lowered.split { !$0.isLetter && !$0.isNumber }
        return Set(parts.map(String.init).filter { $0.count > 2 && !stopwords.contains($0) })
    }

    /// Jaccard similarity of word sets, 0...1.
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = tokens(a), y = tokens(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }

    /// How much of `sub`'s words appear in `whole`, 0...1.
    static func containment(_ sub: String, in whole: String) -> Double {
        let x = tokens(sub), y = tokens(whole)
        guard !x.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.count)
    }

    static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    static func stripTags(_ s: String) -> String {
        collapse(decodeEntities(s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)))
    }

    /// Letters and digits only, single-spaced: safe to drop into a search query.
    static func alnum(_ s: String) -> String {
        let cleaned = s.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return collapse(String(cleaned))
    }

    static func firstWords(_ s: String, _ n: Int) -> String {
        s.split(separator: " ").prefix(n).joined(separator: " ")
    }

    /// "Smith, John" -> "John Smith"
    static func naturalName(_ s: String) -> String {
        let parts = s.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.count == 2 ? parts[1] + " " + parts[0] : s
    }

    static func filename(for p: PaperMeta?) -> String {
        var parts: [String] = []
        if let s = p?.firstSurname { parts.append(s) }
        if let y = p?.year { parts.append(String(y)) }
        var base = parts.joined(separator: " ")
        if let t = p?.title { base += (base.isEmpty ? "" : " - ") + String(t.prefix(80)) }
        if base.isEmpty { base = p?.doi?.replacingOccurrences(of: "/", with: "_") ?? "paper" }
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let clean = base.components(separatedBy: bad).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "paper" : clean
    }
}
