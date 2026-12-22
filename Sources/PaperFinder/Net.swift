import Foundation

enum NetError: LocalizedError {
    case status(Int)
    case badURL

    var errorDescription: String? {
        switch self {
        case .status(let c): return "HTTP \(c)"
        case .badURL: return "Bad URL"
        }
    }
}

enum Net {
    static var contactEmail: String {
        (UserDefaults.standard.string(forKey: "contactEmail") ?? "")
            .trimmingCharacters(in: .whitespaces)
    }

    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg)
    }()

    /// Long-running session for actual PDF downloads.
    static let downloadSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
        return URLSession(configuration: cfg)
    }()

    /// Identifies the app to scholarly APIs (they ask for a contact address).
    static var apiUserAgent: String {
        let mail = contactEmail
        return "PaperFinder/1.0 (macOS menu bar app; " + (mail.isEmpty ? "personal use" : "mailto:" + mail) + ")"
    }

    /// Used when fetching publisher pages and PDFs, which often reject unknown agents.
    static let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    static func url(_ base: String, _ query: [(String, String)] = []) -> URL? {
        guard var c = URLComponents(string: base) else { return nil }
        if !query.isEmpty {
            c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
            // URLComponents leaves "+" alone, but servers read it as a space.
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return c.url
    }

    static func pathEncode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }

    static func request(_ url: URL, accept: String? = nil, ua: String? = nil) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue(ua ?? apiUserAgent, forHTTPHeaderField: "User-Agent")
        if let a = accept { r.setValue(a, forHTTPHeaderField: "Accept") }
        return r
    }

    static func data(_ url: URL?, accept: String? = nil, ua: String? = nil,
                     headers: [String: String] = [:], timeout: TimeInterval? = nil) async throws -> Data {
        guard let url else { throw NetError.badURL }
        var req = request(url, accept: accept, ua: ua)
        if let t = timeout { req.timeoutInterval = t }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw NetError.status(h.statusCode)
        }
        return d
    }

    static func json(_ url: URL?, headers: [String: String] = [:]) async throws -> Any {
        let d = try await data(url, accept: "application/json", headers: headers)
        return try JSONSerialization.jsonObject(with: d)
    }

    /// Like json, but a 404 ("not in this database") comes back as nil instead of an error.
    static func jsonOrNil(_ url: URL?, headers: [String: String] = [:]) async throws -> Any? {
        do { return try await json(url, headers: headers) }
        catch NetError.status(404) { return nil }
    }

    static func postJSON(_ url: URL?, body: [String: Any]) async throws -> Any? {
        guard let url else { throw NetError.badURL }
        var req = request(url, accept: "application/json")
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            if h.statusCode == 404 { return nil }
            throw NetError.status(h.statusCode)
        }
        return try JSONSerialization.jsonObject(with: d)
    }
}

extension Net {
    /// Runs `op`, but gives up with SourceError.timedOut if it takes longer than `seconds`.
    static func withTimeout<T>(_ seconds: Double,
                               _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await op() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw SourceError.timedOut(seconds)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw SourceError.timedOut(seconds) }
            return first
        }
    }

    /// Link checks are quick: a link that hasn't answered in a few seconds is treated as unreachable.
    static let verifySession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        return URLSession(configuration: cfg)
    }()
}

// MARK: - PDF verification

enum PDFVerifier {
    /// Reads the first KB of the link and checks for a PDF header, without downloading the whole file.
    static func check(_ c: Candidate) async -> PDFStatus {
        guard c.isPDFLink else { return .landingPage }
        var req = Net.request(c.url, accept: "application/pdf,*/*;q=0.8", ua: Net.browserUA)
        req.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        do {
            let (bytes, resp) = try await Net.verifySession.bytes(for: req)
            guard let h = resp as? HTTPURLResponse else { return .unreachable }
            if h.statusCode == 401 || h.statusCode == 403 { return .blocked }
            guard (200..<300).contains(h.statusCode) else { return .unreachable }
            var head: [UInt8] = []
            for try await b in bytes {
                head.append(b)
                if head.count >= 1024 { break }
            }
            let text = String(decoding: head, as: UTF8.self)
            let latin = String(bytes: head, encoding: .isoLatin1) ?? text
            return latin.contains("%PDF-") ? .verified : .landingPage
        } catch {
            return Task.isCancelled ? .unchecked : .unreachable
        }
    }
}

// MARK: - Downloading

enum DownloadError: LocalizedError {
    case notPDF
    case status(Int)

    var errorDescription: String? {
        switch self {
        case .notPDF: return "That link returned a web page rather than a PDF (probably a login or cookie wall)"
        case .status(let c): return "The server answered HTTP \(c)"
        }
    }
}

enum Downloader {
    static func download(from url: URL, folder: URL, name: String) async throws -> URL {
        let req = Net.request(url, accept: "application/pdf,*/*;q=0.8", ua: Net.browserUA)
        let (tmp, resp) = try await Net.downloadSession.download(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw DownloadError.status(h.statusCode)
        }
        let fh = try FileHandle(forReadingFrom: tmp)
        let head = (try? fh.read(upToCount: 1024)) ?? Data()
        try? fh.close()
        guard head.range(of: Data("%PDF-".utf8)) != nil else {
            try? FileManager.default.removeItem(at: tmp)
            throw DownloadError.notPDF
        }

        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var dest = folder.appendingPathComponent(name + ".pdf")
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = folder.appendingPathComponent("\(name) (\(n)).pdf")
            n += 1
        }
        try fm.moveItem(at: tmp, to: dest)
        return dest
    }
}
