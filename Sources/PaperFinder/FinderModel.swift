import AppKit
import ServiceManagement
import SwiftUI

struct SourceReport: Identifiable {
    enum State {
        case running
        case done(Int)
        case skipped(String)
        case failed(String)
    }
    let id = UUID()
    let name: String
    var state: State
    var seconds: Double? = nil
}

private enum SearchOutcome: Sendable {
    case resolved(Result<Resolved, Error>)
    case source(Int, Result<[Candidate], Error>, Double)
}

struct RecentItem: Codable, Identifiable, Equatable {
    var id: String      // what to search again (DOI or the original text)
    var title: String
    var date: Date
}

@MainActor
final class FinderModel: ObservableObject {
    enum Phase: Equatable {
        case idle, resolving, searching, done
        case failed(String)
    }

    @Published var input = ""
    @Published var phase: Phase = .idle
    @Published var paper: PaperMeta?
    @Published var candidates: [Candidate] = []
    @Published var reports: [SourceReport] = []
    @Published var notice: String?
    @Published var busyDownload: UUID?
    @Published var saved: Set<UUID> = []
    @Published var recents: [RecentItem] = []
    @Published var showSettings = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var showSources = false
    @Published var showLibrary = false

    private var task: Task<Void, Never>?
    private var cutShort = false
    private var verifyTasks: [Task<Void, Never>] = []
    private var lastClipboardCount = -1
    /// Sources switched on in brandkit.json (all of them by default).
    private var sources: [PaperSource] {
        let on = BrandStore.shared.kit.features.sources
        return AllSources.all.filter { on[$0.name] ?? true }
    }

    init() {
        recents = Self.loadRecents()
    }

    // MARK: Settings

    private var defaults: UserDefaults { .standard }

    private var verifyEnabled: Bool {
        (defaults.object(forKey: "verifyLinks") as? Bool) ?? true
    }

    private var revealAfterDownload: Bool {
        (defaults.object(forKey: "revealAfterDownload") as? Bool) ?? true
    }

    private var downloadFolder: URL {
        if let p = defaults.string(forKey: "downloadFolder"), !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads", isDirectory: true)
    }

    // MARK: Searching

    func search(_ override: String? = nil) {
        if let o = override { input = o }
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        task?.cancel()
        verifyTasks.forEach { $0.cancel() }
        verifyTasks = []
        candidates = []
        reports = []
        paper = nil
        notice = nil
        saved = []
        cutShort = false
        showLibrary = false
        showSettings = false
        phase = .resolving
        task = Task { [weak self] in await self?.run(raw) }
    }

    func clear() {
        task?.cancel()
        verifyTasks.forEach { $0.cancel() }
        verifyTasks = []
        input = ""
        phase = .idle
        paper = nil
        candidates = []
        reports = []
        notice = nil
    }

    private func run(_ raw: String) async {
        let parsed = InputParser.parse(raw)

        // A DOI or arXiv id is enough for most sources to start right away,
        // so don't make them wait for Crossref to look up the title first.
        var early: PaperMeta?
        switch parsed {
        case .doi(let d):
            var m = PaperMeta()
            m.doi = d
            early = m
        case .arxiv(let id):
            var m = PaperMeta()
            m.arxivID = id
            m.doi = "10.48550/arxiv." + id
            early = m
        default:
            break
        }

        let resolver = Task { () -> Result<Resolved, Error> in
            do { return .success(try await Net.withTimeout(10) { try await Resolver.resolve(parsed) }) }
            catch { return .failure(error) }
        }
        defer { resolver.cancel() }

        var meta: PaperMeta
        if let e = early {
            meta = e
            paper = e
        } else {
            let r = await resolver.value
            if Task.isCancelled { return }
            switch r {
            case .failure(let err):
                phase = .failed(err.localizedDescription)
                return
            case .success(let res):
                meta = res.meta
                paper = res.meta
                remember(res.meta, raw: raw)
                add(res.extras)
            }
        }
        phase = .searching

        let list = sources.filter { $0.applies(meta) }
        let kit = BrandStore.shared.kit
        let defaultTimeout = max(kit.features.sourceTimeoutSeconds, 2)
        reports = list.map { SourceReport(name: $0.name, state: .running) }
        let initial = meta
        let isEarly = early != nil

        // After a few seconds, if a verified PDF is already on screen, stop waiting for slow sources.
        let fastFinish = BrandStore.shared.kit.features.fastFinishSeconds
        let ticker = Task { [weak self] in
            guard fastFinish > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(fastFinish * 1_000_000_000))
            while !Task.isCancelled {
                guard let self else { return }
                if self.hasUsablePDF {
                    self.cutShort = true
                    self.task?.cancel()
                    return
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        defer { ticker.cancel() }

        await withTaskGroup(of: SearchOutcome.self) { group in
            if isEarly {
                group.addTask { .resolved(await resolver.value) }
            }
            for (i, s) in list.enumerated() {
                let timeout = max(kit.features.sourceTimeouts[s.name] ?? defaultTimeout, 2)
                group.addTask {
                    let t0 = Date()
                    let m: PaperMeta
                    if isEarly && s.needsTitle(initial), case .success(let r) = await resolver.value {
                        m = r.meta
                    } else {
                        m = initial
                    }
                    do {
                        let found = try await Net.withTimeout(timeout) { try await s.find(m) }
                        return .source(i, .success(found), Date().timeIntervalSince(t0))
                    } catch {
                        return .source(i, .failure(error), Date().timeIntervalSince(t0))
                    }
                }
            }
            for await out in group {
                if Task.isCancelled { break }
                switch out {
                case .resolved(let r):
                    if case .success(let res) = r {
                        paper = res.meta
                        remember(res.meta, raw: raw)
                        add(res.extras)
                        if let starred = LibraryStore.shared.item(for: res.meta) {
                            LibraryStore.shared.refresh(starred, with: res.meta)
                        }
                    } else {
                        remember(initial, raw: raw)
                    }
                case .source(let i, let result, let secs):
                    reports[i].seconds = secs
                    switch result {
                    case .success(let found):
                        reports[i].state = .done(found.count)
                        add(found)
                    case .failure(let err):
                        if case SourceError.skipped(let why) = err {
                            reports[i].state = .skipped(why)
                        } else if case SourceError.timedOut(let limit) = err {
                            reports[i].state = .failed("no answer after \(Int(limit))s")
                        } else {
                            reports[i].state = .failed(err.localizedDescription)
                        }
                    }
                }
            }
        }
        if Task.isCancelled && !cutShort { return }
        if cutShort {
            for i in reports.indices where reports[i].isRunning {
                reports[i].state = .skipped("stopped early: a PDF was already found")
            }
            remember(paper ?? initial, raw: raw)
        }
        phase = .done
    }

    private var hasUsablePDF: Bool {
        candidates.contains {
            $0.isPDFLink && ($0.status == .verified || (!verifyEnabled && $0.status == .unchecked))
        }
    }

    // MARK: Results

    private func add(_ new: [Candidate]) {
        for var c in new {
            let key = Candidate.dedupeKey(c.url)
            if let idx = candidates.firstIndex(where: { Candidate.dedupeKey($0.url) == key }) {
                for f in c.foundBy where !candidates[idx].foundBy.contains(f) {
                    candidates[idx].foundBy.append(f)
                }
                if c.version.rank < candidates[idx].version.rank { candidates[idx].version = c.version }
                if candidates[idx].note == nil { candidates[idx].note = c.note }
                if c.isPDFLink && !candidates[idx].isPDFLink {
                    candidates[idx].url = c.url
                    candidates[idx].isPDFLink = true
                    candidates[idx].status = .unchecked
                    verify(candidates[idx])
                }
            } else {
                if !c.isPDFLink { c.status = .landingPage }
                candidates.append(c)
                verify(c)
            }
        }
    }

    private func verify(_ c: Candidate) {
        guard c.isPDFLink, verifyEnabled else { return }
        setStatus(c.id, .checking)
        let t = Task { [weak self] in
            let s = await PDFVerifier.check(c)
            if Task.isCancelled { return }
            self?.setStatus(c.id, s)
        }
        verifyTasks.append(t)
    }

    private func setStatus(_ id: UUID, _ s: PDFStatus) {
        if let i = candidates.firstIndex(where: { $0.id == id }) { candidates[i].status = s }
    }

    private var ranked: [Candidate] {
        candidates.sorted { $0.sortKey < $1.sortKey }
    }

    /// Direct PDF links that work or might work.
    var pdfs: [Candidate] {
        ranked.filter { $0.isPDFLink && $0.status != .landingPage && $0.status != .unreachable }
    }

    /// Free copies that sit behind a web page.
    var pages: [Candidate] {
        ranked.filter { !$0.isPDFLink || $0.status == .landingPage }
    }

    var dead: [Candidate] {
        ranked.filter { $0.isPDFLink && $0.status == .unreachable }
    }

    // MARK: Actions

    func open(_ c: Candidate) {
        NSWorkspace.shared.open(c.url)
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func copy(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.absoluteString, forType: .string)
        lastClipboardCount = pb.changeCount   // don't auto-search our own copied link
        notice = "Link copied"
    }

    func copyText(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
        lastClipboardCount = pb.changeCount
        notice = "Copied"
    }

    func download(_ c: Candidate) {
        busyDownload = c.id
        notice = nil
        let meta = paper
        let reveal = revealAfterDownload
        let lib = LibraryStore.shared
        // A starred paper's PDF goes into its library folder, named like its details file, and is linked to the DOI.
        let starred = meta.flatMap { lib.item(for: $0) }
        let folder = starred?.folderURL ?? downloadFolder
        let name = starred?.baseName ?? Str.filename(for: meta)
        Task { [weak self] in
            guard let self else { return }
            do {
                let dest = try await Downloader.download(from: c.url, folder: folder, name: name)
                self.saved.insert(c.id)
                if let item = starred {
                    lib.link(item, pdf: dest, source: c.url)
                    self.notice = "Saved to your library and linked to the DOI"
                } else {
                    LibraryStore.tag(dest, doi: meta?.doi, source: c.url)
                    self.notice = "Saved to \(folder.lastPathComponent)"
                }
                if reveal { NSWorkspace.shared.activateFileViewerSelecting([dest]) }
            } catch {
                self.notice = error.localizedDescription + ". Try Open to use your browser instead."
            }
            self.busyDownload = nil
        }
    }

    // MARK: Library

    func toggleStar() {
        guard let meta = paper else { return }
        let lib = LibraryStore.shared
        if let item = lib.item(for: meta) {
            lib.remove(item)
            notice = "Removed from your library"
        } else {
            star(in: nil)
        }
    }

    /// Stars the current paper into a collection (the last one used if nil), and saves the best PDF found so far.
    func star(in folder: URL?) {
        guard let meta = paper else { return }
        do {
            let item = try LibraryStore.shared.add(meta, in: folder)
            notice = "Starred in \(item.folderURL.lastPathComponent)"
        } catch {
            notice = "Couldn't save to the library: \(error.localizedDescription)"
            return
        }
        let saveOnStar = (defaults.object(forKey: "saveOnStar") as? Bool) ?? true
        if saveOnStar,
           let c = pdfs.first(where: { $0.status == .verified || (!verifyEnabled && $0.status == .unchecked) }) {
            download(c)
        }
    }

    func pasteAndSearch() {
        let pb = NSPasteboard.general
        lastClipboardCount = pb.changeCount
        if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            search(s)
        }
    }

    /// When the menu opens, pick up a freshly copied DOI / link and search it.
    func checkClipboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastClipboardCount else { return }
        lastClipboardCount = pb.changeCount
        let auto = (defaults.object(forKey: "autoSearchClipboard") as? Bool) ?? true
        guard auto,
              let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty, s.count < 600,
              InputParser.parse(s).isIdentifier,
              s != input else { return }
        search(s)
    }

    // MARK: Library & other sites

    /// Link through your university library's proxy, e.g. EZproxy or OpenAthens.
    var libraryURL: URL? {
        let proxy = (defaults.string(forKey: "libraryProxy") ?? "").trimmingCharacters(in: .whitespaces)
        guard !proxy.isEmpty, let doi = paper?.doi else { return nil }
        let target = "https://doi.org/" + doi
        let s: String
        if proxy.contains("{url}") {
            let enc = target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? target
            s = proxy.replacingOccurrences(of: "{url}", with: enc)
        } else {
            s = proxy + target
        }
        return URL(string: s)
    }

    /// The "More" menu: links come from brandkit.json, with {query} and {doi} filled in.
    func elsewhere() -> [(String, URL)] {
        let term = paper?.title ?? paper?.doi ?? input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let q = term.addingPercentEncoding(withAllowedCharacters: allowed) ?? term
        let doi = paper?.doi.flatMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) }
        return BrandStore.shared.kit.features.moreLinks.compactMap { link in
            if link.url.contains("{doi}") && doi == nil { return nil }
            let s = link.url
                .replacingOccurrences(of: "{query}", with: q)
                .replacingOccurrences(of: "{doi}", with: doi ?? "")
            return URL(string: s).map { (link.name, $0) }
        }
    }

    // MARK: Recents

    private func remember(_ meta: PaperMeta, raw: String) {
        let key = meta.doi ?? raw
        let item = RecentItem(id: key, title: meta.title ?? raw, date: Date())
        recents.removeAll { $0.id == key }
        recents.insert(item, at: 0)
        if recents.count > 12 { recents = Array(recents.prefix(12)) }
        if let data = try? JSONEncoder().encode(recents) {
            defaults.set(data, forKey: "recents")
        }
    }

    func clearRecents() {
        recents = []
        defaults.removeObject(forKey: "recents")
    }

    private static func loadRecents() -> [RecentItem] {
        guard let data = UserDefaults.standard.data(forKey: "recents"),
              let items = try? JSONDecoder().decode([RecentItem].self, from: data) else { return [] }
        return items
    }
}
