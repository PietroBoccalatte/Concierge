import AppKit
import Foundation

// MARK: - What is stored
//
// The library is a normal folder on disk (default: ~/Documents/Paper Finder Library).
// Sub-folders are your collections. A starred paper is a small "<name>.paper.json" file holding
// its DOI and details; its PDF, when there is one, sits next to it as "<name>.pdf".
// You can reorganise everything in Finder; the app just re-reads the folder.

struct LibraryEntry: Codable, Equatable {
    var doi: String?
    var arxivID: String?
    var title: String
    var authors: [String]
    var year: Int?
    var venue: String?
    var added: Date
    var pdf: String?          // file name of the linked PDF, in the same folder
    var pdfSource: String?    // where that PDF was downloaded from
}

struct LibraryItem: Identifiable, Equatable, Sendable {
    var entry: LibraryEntry
    var jsonURL: URL
    var pdfExists: Bool

    var id: String { jsonURL.path }
    var folderURL: URL { jsonURL.deletingLastPathComponent() }
    var baseName: String {
        let n = jsonURL.lastPathComponent
        return n.hasSuffix(".paper.json") ? String(n.dropLast(".paper.json".count)) : n
    }
    var pdfURL: URL? {
        guard pdfExists, let p = entry.pdf else { return nil }
        return folderURL.appendingPathComponent(p)
    }
    var doiURL: URL? {
        guard let d = entry.doi else { return nil }
        return URL(string: "https://doi.org/" + d)
    }
}

struct FolderNode: Identifiable, Sendable {
    var url: URL
    var name: String
    var folders: [FolderNode]
    var items: [LibraryItem]

    var id: String { url.path }
    var count: Int { items.count + folders.reduce(0) { $0 + $1.count } }
}

struct LibraryFolder: Identifiable {
    let label: String
    let url: URL
    var id: String { url.path }
}

// MARK: - Reading the folder

enum LibraryScanner {
    static func scan(_ dir: URL) -> FolderNode {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var folders: [FolderNode] = []
        var items: [LibraryItem] = []
        let contents = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                    options: [.skipsHiddenFiles])) ?? []
        for u in contents {
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                folders.append(scan(u))
            } else if u.lastPathComponent.hasSuffix(".paper.json"),
                      let data = try? Data(contentsOf: u),
                      let entry = try? decoder.decode(LibraryEntry.self, from: data) {
                var exists = false
                if let p = entry.pdf { exists = fm.fileExists(atPath: dir.appendingPathComponent(p).path) }
                items.append(LibraryItem(entry: entry, jsonURL: u, pdfExists: exists))
            }
        }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        items.sort { $0.entry.title.localizedStandardCompare($1.entry.title) == .orderedAscending }
        return FolderNode(url: dir, name: dir.lastPathComponent, folders: folders, items: items)
    }
}

// MARK: - The store

@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var tree = FolderNode(url: URL(fileURLWithPath: "/"), name: "", folders: [], items: [])
    @Published var filter = ""
    @Published private var index: [String: LibraryItem] = [:]

    private init() {
        reloadNow()
    }

    // MARK: Locations

    var rootURL: URL {
        if let p = UserDefaults.standard.string(forKey: "libraryFolder"), !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Paper Finder Library", isDirectory: true)
    }

    /// The collection used the last time you starred something.
    var lastFolder: URL {
        get {
            if let p = UserDefaults.standard.string(forKey: "libraryLastFolder"),
               p.hasPrefix(rootURL.path), FileManager.default.fileExists(atPath: p) {
                return URL(fileURLWithPath: p, isDirectory: true)
            }
            return rootURL
        }
        set { UserDefaults.standard.set(newValue.path, forKey: "libraryLastFolder") }
    }

    var folders: [LibraryFolder] {
        var out = [LibraryFolder(label: "Library (top level)", url: rootURL)]
        collect(tree, prefix: [], into: &out)
        return out
    }

    private func collect(_ node: FolderNode, prefix: [String], into out: inout [LibraryFolder]) {
        for f in node.folders {
            let p = prefix + [f.name]
            out.append(LibraryFolder(label: p.joined(separator: " / "), url: f.url))
            collect(f, prefix: p, into: &out)
        }
    }

    var allItems: [LibraryItem] {
        var out: [LibraryItem] = []
        func walk(_ n: FolderNode) {
            out.append(contentsOf: n.items)
            n.folders.forEach(walk)
        }
        walk(tree)
        return out.sorted { $0.entry.title.localizedStandardCompare($1.entry.title) == .orderedAscending }
    }

    var filteredItems: [LibraryItem] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return allItems }
        return allItems.filter { i in
            let hay = [i.entry.title, i.entry.authors.joined(separator: " "), i.entry.doi ?? "",
                       i.entry.venue ?? "", i.entry.year.map(String.init) ?? ""].joined(separator: " ").lowercased()
            return hay.contains(q)
        }
    }

    // MARK: Loading

    /// Re-reads the folder in the background (used when the menu opens, in case you changed things in Finder).
    func reload() {
        let root = rootURL
        Task { [weak self] in
            let node = await Task.detached(priority: .utility) { LibraryScanner.scan(root) }.value
            self?.apply(node)
        }
    }

    /// Re-reads immediately (used right after the app itself changes something).
    func reloadNow() {
        apply(LibraryScanner.scan(rootURL))
    }

    private func apply(_ node: FolderNode) {
        tree = node
        var idx: [String: LibraryItem] = [:]
        for item in allItems {
            for k in LibraryStore.keys(item.entry) { idx[k] = item }
        }
        index = idx
    }

    // MARK: Lookup

    private static func titleKey(_ t: String) -> String { "title:" + Str.alnum(t).lowercased() }

    private static func keys(_ e: LibraryEntry) -> [String] {
        var k: [String] = []
        if let d = e.doi { k.append("doi:" + d.lowercased()) }
        if let a = e.arxivID { k.append("arxiv:" + a.lowercased()) }
        k.append(titleKey(e.title))
        return k
    }

    func item(for meta: PaperMeta) -> LibraryItem? {
        if let d = meta.doi, let i = index["doi:" + d.lowercased()] { return i }
        if let a = meta.arxivID, let i = index["arxiv:" + a.lowercased()] { return i }
        // Fall back to the title only when the paper has no identifier at all.
        if meta.doi == nil && meta.arxivID == nil, let t = meta.title { return index[LibraryStore.titleKey(t)] }
        return nil
    }

    // MARK: Changing things

    private func write(_ entry: LibraryEntry, to url: URL) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(entry).write(to: url, options: .atomic)
    }

    private func uniqueBase(_ base: String, in dir: URL) -> String {
        let fm = FileManager.default
        var name = base
        var n = 2
        while fm.fileExists(atPath: dir.appendingPathComponent(name + ".paper.json").path)
                || fm.fileExists(atPath: dir.appendingPathComponent(name + ".pdf").path) {
            name = "\(base) (\(n))"
            n += 1
        }
        return name
    }

    /// Stars a paper: writes its DOI and details into a collection.
    @discardableResult
    func add(_ meta: PaperMeta, in folder: URL?) throws -> LibraryItem {
        if let existing = item(for: meta) { return existing }
        let dir = folder ?? lastFolder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = uniqueBase(Str.filename(for: meta), in: dir)
        let url = dir.appendingPathComponent(base + ".paper.json")
        let entry = LibraryEntry(doi: meta.doi, arxivID: meta.arxivID,
                                 title: meta.title ?? meta.doi ?? meta.arxivID ?? "Untitled",
                                 authors: meta.authors, year: meta.year, venue: meta.venue,
                                 added: Date(), pdf: nil, pdfSource: nil)
        try write(entry, to: url)
        lastFolder = dir
        reloadNow()
        return item(for: meta) ?? LibraryItem(entry: entry, jsonURL: url, pdfExists: false)
    }

    /// Un-stars: the details file goes to the Bin. A PDF that was linked to it stays where it is.
    func remove(_ item: LibraryItem) {
        try? FileManager.default.trashItem(at: item.jsonURL, resultingItemURL: nil)
        reloadNow()
    }

    /// Connects a downloaded PDF to a starred paper's DOI.
    func link(_ item: LibraryItem, pdf: URL, source: URL?) {
        var e = item.entry
        e.pdf = pdf.lastPathComponent
        e.pdfSource = source?.absoluteString
        try? write(e, to: item.jsonURL)
        LibraryStore.tag(pdf, doi: e.doi, source: source)
        reloadNow()
    }

    /// Fills in details that weren't known at the moment of starring (the title usually arrives a second later).
    func refresh(_ item: LibraryItem, with meta: PaperMeta) {
        var e = item.entry
        var changed = false
        if let t = meta.title, !t.isEmpty, t != e.title, e.title == e.doi || e.title == e.arxivID {
            e.title = t
            changed = true
        }
        if e.authors.isEmpty, !meta.authors.isEmpty { e.authors = meta.authors; changed = true }
        if e.year == nil, let y = meta.year { e.year = y; changed = true }
        if e.venue == nil, let v = meta.venue { e.venue = v; changed = true }
        if e.doi == nil, let d = meta.doi { e.doi = d; changed = true }
        guard changed else { return }
        try? write(e, to: item.jsonURL)
        reloadNow()
    }

    func move(_ item: LibraryItem, to dest: URL) {
        guard dest.path != item.folderURL.path else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let base = uniqueBase(item.baseName, in: dest)
        let newJSON = dest.appendingPathComponent(base + ".paper.json")
        var e = item.entry
        do {
            if let pdf = item.entry.pdf, item.pdfExists {
                let newPDF = base + ".pdf"
                try fm.moveItem(at: item.folderURL.appendingPathComponent(pdf),
                                to: dest.appendingPathComponent(newPDF))
                e.pdf = newPDF
            }
            try fm.moveItem(at: item.jsonURL, to: newJSON)
            try write(e, to: newJSON)
        } catch {
            reloadNow()
            return
        }
        lastFolder = dest
        reloadNow()
    }

    /// Asks for a name and creates a sub-folder. Returns it, or nil if cancelled.
    func promptNewFolder(in parent: URL) -> URL? {
        let alert = NSAlert()
        alert.messageText = "New folder"
        alert.informativeText = "It will be created inside \"\(parent.lastPathComponent)\"."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue
            .components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        let url = parent.appendingPathComponent(name, isDirectory: true)
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        catch { return nil }
        reloadNow()
        return url
    }

    // MARK: Finder

    func reveal(_ item: LibraryItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.pdfURL ?? item.jsonURL])
    }

    func revealRoot() {
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(rootURL)
    }

    /// Writes the DOI into the PDF's Finder metadata, so the link survives even if the file leaves the library:
    /// the DOI becomes the Finder comment (searchable in Spotlight) and the "Where from" address.
    nonisolated static func tag(_ file: URL, doi: String?, source: URL?) {
        func set(_ name: String, _ value: Any) {
            guard let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
            else { return }
            _ = data.withUnsafeBytes { setxattr(file.path, name, $0.baseAddress, data.count, 0, 0) }
        }
        if let d = doi { set("com.apple.metadata:kMDItemFinderComment", "doi:" + d) }
        var from: [String] = []
        if let s = source { from.append(s.absoluteString) }
        if let d = doi { from.append("https://doi.org/" + d) }
        if !from.isEmpty { set("com.apple.metadata:kMDItemWhereFroms", from) }
    }
}
