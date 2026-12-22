import AppKit
import ServiceManagement
import SwiftUI

extension SourceReport {
    var isRunning: Bool { if case .running = state { return true }; return false }
    var isSkipped: Bool { if case .skipped = state { return true }; return false }
    var isFailed: Bool { if case .failed = state { return true }; return false }
    var isStopped: Bool { if case .skipped(let why) = state { return why.hasPrefix("stopped early") }; return false }
    var reason: String? {
        switch state {
        case .skipped(let why), .failed(let why): return why
        default: return nil
        }
    }
    var hitCount: Int { if case .done(let n) = state { return n }; return 0 }
}

extension String {
    /// Fills "{name}" placeholders in brandkit.json text.
    func filled(_ values: [String: Int]) -> String {
        var s = self
        for (k, v) in values { s = s.replacingOccurrences(of: "{\(k)}", with: String(v)) }
        return s
    }
}

// MARK: - Root: a fixed-size panel, so the window never resizes or jumps

struct ContentView: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore

    var body: some View {
        let kit = brand.kit
        VStack(spacing: 0) {
            SearchBar()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: CGFloat(kit.window.rowSpacing)) {
                    if model.showSettings {
                        SettingsView()
                    } else if model.showLibrary {
                        LibraryView()
                    } else {
                        ResultsView()
                    }
                }
                .padding(CGFloat(kit.window.padding))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            Divider()
            FooterBar()
        }
        .frame(width: kit.panelWidth, height: kit.panelHeight)
        .font(kit.font(.body))
        .tint(kit.accent)
        .preferredColorScheme(kit.scheme)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refresh()
        }
        .onChange(of: model.phase) { _ in
            if model.phase != .idle { model.showSettings = false; model.showLibrary = false }
        }
    }

    private func refresh() {
        brand.reloadIfChanged()
        LibraryStore.shared.reload()
        model.checkClipboard()
    }
}

// MARK: - Search bar

struct SearchBar: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore

    var body: some View {
        let kit = brand.kit
        HStack(spacing: 8) {
            BrandImage.make(kit.icons.search).foregroundStyle(kit.muted)
            TextField(kit.text.searchPlaceholder, text: $model.input)
                .textFieldStyle(.plain)
                .onSubmit { model.search() }
            if !model.input.isEmpty {
                Button { model.clear() } label: { BrandImage.make(kit.icons.clear) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(kit.muted)
            }
            Button { model.pasteAndSearch() } label: { BrandImage.make(kit.icons.paste) }
                .buttonStyle(.borderless)
                .help("Paste from clipboard and search")
            Button(kit.text.findButton) { model.search() }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
        }
        .font(kit.font(.body))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

// MARK: - Results

struct ResultsView: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore

    var body: some View {
        let kit = brand.kit
        switch model.phase {
        case .idle:
            IdleView()
        case .failed(let msg):
            MessageCard(icon: kit.icons.error, text: msg)
        case .resolving:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(kit.text.readingReference)
                    .font(kit.font(.caption))
                    .foregroundStyle(kit.muted)
            }
        case .searching, .done:
            FoundView()
        }
    }
}

struct IdleView: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore

    var body: some View {
        let kit = brand.kit
        VStack(alignment: .leading, spacing: 6) {
            Text(kit.text.idleHint)
                .font(kit.font(.caption))
                .foregroundStyle(kit.muted)
            if kit.features.showRecents && !model.recents.isEmpty {
                HStack {
                    SectionHeader(kit.text.recentHeader)
                    Spacer()
                    Button(kit.text.clearRecents) { model.clearRecents() }
                        .buttonStyle(.borderless)
                        .font(kit.font(.caption))
                }
                .padding(.top, 4)
                ForEach(Array(model.recents.prefix(max(kit.features.recentsLimit, 0)))) { r in
                    Button { model.search(r.id) } label: {
                        HStack(spacing: 6) {
                            BrandImage.make(kit.icons.recent).foregroundStyle(kit.muted)
                            Text(r.title).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(kit.font(.body))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct FoundView: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore

    var body: some View {
        let kit = brand.kit
        if let p = model.paper { PaperCard(paper: p) }
        if kit.features.showSourceSummary { SourceSummary() }
        ForEach(model.reports.filter { ($0.reason ?? "").contains("Settings") }) { r in
            Button { model.showSettings = true } label: {
                Text("\(r.name): \(r.reason ?? "")").lineLimit(2)
            }
            .buttonStyle(.plain)
            .font(kit.font(.caption))
            .foregroundStyle(kit.warning)
        }
        if let n = model.notice {
            Text(n).font(kit.font(.caption)).foregroundStyle(kit.muted).lineLimit(2)
        }

        if !model.pdfs.isEmpty {
            SectionHeader(kit.text.pdfsHeader)
            ForEach(model.pdfs) { CandidateRow(c: $0) }
        }
        if !model.pages.isEmpty {
            SectionHeader(kit.text.pagesHeader)
            ForEach(model.pages) { CandidateRow(c: $0) }
        }
        if !model.dead.isEmpty {
            DisclosureGroup(kit.text.deadHeader.filled(["n": model.dead.count])) {
                VStack(spacing: 4) {
                    ForEach(model.dead) { CandidateRow(c: $0) }
                }
                .padding(.top, 4)
            }
            .font(kit.font(.caption))
        }
        if model.phase == .done && model.candidates.isEmpty {
            MessageCard(icon: kit.icons.noResults, text: kit.text.noResults)
        }
    }
}

struct PaperCard: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore
    let paper: PaperMeta

    var body: some View {
        let kit = brand.kit
        VStack(alignment: .leading, spacing: 2) {
            Text(paper.title ?? paper.doi ?? "Untitled")
                .font(kit.font(.title, .semibold))
                .lineLimit(2)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                Text(paper.authorLine.isEmpty ? (paper.doi ?? "") : paper.authorLine)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if kit.features.showLibrary { StarButton() }
                if let d = paper.doi {
                    Button { model.copyText(d) } label: { BrandImage.make(kit.icons.copyDOI) }
                        .buttonStyle(.borderless)
                        .help("Copy DOI (\(d))")
                }
                if kit.features.showLibraryButton, let lib = model.libraryURL {
                    Button { model.open(lib) } label: {
                        HStack(spacing: 3) {
                            BrandImage.make(kit.icons.library)
                            Text(kit.text.libraryButton)
                        }
                    }
                    .buttonStyle(.borderless)
                    .help("Open through your library proxy")
                }
            }
            .font(kit.font(.caption))
            .foregroundStyle(kit.muted)
        }
    }
}

// MARK: - Source status

struct SourceSummary: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore

    var body: some View {
        let kit = brand.kit
        let total = model.reports.count
        let running = model.reports.filter { $0.isRunning }.count
        VStack(alignment: .leading, spacing: 6) {
            Button { model.showSources.toggle() } label: {
                HStack(spacing: 6) {
                    if running > 0 {
                        ProgressView().controlSize(.small)
                        Text(kit.text.searching.filled(["done": total - running, "total": total]))
                    } else {
                        BrandImage.make(kit.icons.summaryDone)
                        Text(summary(kit))
                    }
                    BrandImage.make(model.showSources ? kit.icons.collapse : kit.icons.expand)
                }
                .font(kit.font(.caption))
                .foregroundStyle(kit.muted)
            }
            .buttonStyle(.plain)
            .help(slowestHelp)

            if model.showSources {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 5, alignment: .leading)],
                          alignment: .leading, spacing: 5) {
                    ForEach(model.reports) { SourceChip(report: $0) }
                }
                ForEach(model.reports.filter { $0.reason != nil && !$0.isStopped }) { r in
                    Text("\(r.name): \(r.reason ?? "")")
                        .font(kit.font(.micro))
                        .foregroundStyle(kit.muted)
                        .lineLimit(2)
                }
            }
        }
    }

    private var slowestHelp: String {
        let timed = model.reports.compactMap { r in r.seconds.map { (r.name, $0) } }
        guard let slow = timed.max(by: { $0.1 < $1.1 }) else { return "Show which sources were searched" }
        return "Slowest: \(slow.0), \(String(format: "%.1f", slow.1))s. Click for per-source details."
    }

    private func summary(_ kit: BrandKit) -> String {
        let stopped = model.reports.filter { $0.isStopped }.count
        let skipped = model.reports.filter { $0.isSkipped && !$0.isStopped }.count
        let failed = model.reports.filter { $0.isFailed }.count
        let secs = model.reports.compactMap { $0.seconds }.max() ?? 0
        var s = kit.text.searchedSummary
            .filled(["n": model.reports.count - skipped - stopped])
            .replacingOccurrences(of: "{secs}", with: String(format: "%.1f", secs))
        if failed > 0 { s += kit.text.unavailableSuffix.filled(["n": failed]) }
        if stopped > 0 { s += kit.text.stoppedSuffix.filled(["n": stopped]) }
        if skipped > 0 { s += kit.text.skippedSuffix.filled(["n": skipped]) }
        return s
    }
}

struct SourceChip: View {
    @EnvironmentObject var brand: BrandStore
    let report: SourceReport

    var body: some View {
        let kit = brand.kit
        let color = chipColor(kit)
        HStack(spacing: 3) {
            BrandImage.make(chipIcon(kit), points: 10)
            Text(report.name).lineLimit(1)
            if report.hitCount > 0 { Text("\(report.hitCount)") }
            if kit.features.showTimings, let s = report.seconds {
                Text(String(format: "%.1fs", s)).opacity(0.7)
            }
        }
        .font(kit.font(.micro))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.15)))
        .foregroundStyle(color)
        .help(help)
    }

    private func chipIcon(_ kit: BrandKit) -> String {
        switch report.state {
        case .running: return kit.icons.chipRunning
        case .done(let n): return n > 0 ? kit.icons.chipHit : kit.icons.chipEmpty
        case .skipped: return kit.icons.chipSkipped
        case .failed: return kit.icons.chipFailed
        }
    }

    private func chipColor(_ kit: BrandKit) -> Color {
        switch report.state {
        case .running: return kit.muted
        case .done(let n): return n > 0 ? kit.success : kit.muted
        case .skipped: return kit.muted
        case .failed: return kit.warning
        }
    }

    private var help: String {
        switch report.state {
        case .running: return "Searching…"
        case .done(let n): return n > 0 ? "\(n) possible cop\(n == 1 ? "y" : "ies") found" : "Nothing found here"
        case .skipped(let why): return "Skipped: \(why)"
        case .failed(let why): return "Unavailable right now: \(why)"
        }
    }
}

// MARK: - Result rows (one line each)

struct CandidateRow: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore
    let c: Candidate

    var body: some View {
        let kit = brand.kit
        HStack(spacing: 8) {
            StatusIcon(status: c.status, isPDF: c.isPDFLink)
            Text(c.host)
                .font(kit.font(.body, .medium))
                .lineLimit(1)
            if kit.features.showVersionBadges && c.version != .unknown {
                Pill(text: kit.versionLabel(c.version))
            }
            Spacer(minLength: 4)
            Button { model.open(c) } label: { BrandImage.make(kit.icons.open) }
                .help("Open in your browser")
            if canDownload {
                if model.busyDownload == c.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button { model.download(c) } label: {
                        BrandImage.make(model.saved.contains(c.id) ? kit.icons.downloaded : kit.icons.download)
                    }
                    .help("Download the PDF")
                }
            }
            Button { model.copy(c.url) } label: { BrandImage.make(kit.icons.copyLink) }
                .help("Copy link")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: CGFloat(kit.window.cornerRadius)).fill(kit.rowFill))
        .help(subtitle)
    }

    private var canDownload: Bool {
        c.isPDFLink && (c.status == .verified || c.status == .unchecked || c.status == .checking)
    }

    private var subtitle: String {
        var s = "Found via " + c.foundBy.joined(separator: ", ")
        if let n = c.note, !n.isEmpty { s += " · " + n }
        return s
    }
}

struct StatusIcon: View {
    @EnvironmentObject var brand: BrandStore
    let status: PDFStatus
    let isPDF: Bool

    var body: some View {
        let kit = brand.kit
        Group {
            switch status {
            case .verified:
                BrandImage.make(kit.icons.verified).foregroundStyle(kit.success)
            case .checking:
                ProgressView().controlSize(.small)
            case .landingPage:
                BrandImage.make(kit.icons.page).foregroundStyle(kit.muted)
            case .blocked:
                BrandImage.make(kit.icons.blocked).foregroundStyle(kit.warning)
            case .unreachable:
                BrandImage.make(kit.icons.unreachable).foregroundStyle(kit.danger)
            case .unchecked:
                BrandImage.make(isPDF ? kit.icons.pdf : kit.icons.page).foregroundStyle(kit.muted)
            }
        }
        .frame(width: 18)
        .help(tip)
    }

    private var tip: String {
        switch status {
        case .verified: return "Verified: this link returns a PDF"
        case .checking: return "Checking the link…"
        case .landingPage: return "Opens a web page rather than a direct PDF"
        case .blocked: return "The site blocks automated checks. It usually works in a browser."
        case .unreachable: return "This link didn't respond"
        case .unchecked: return isPDF ? "PDF link (not checked)" : "Web page"
        }
    }
}

struct Pill: View {
    @EnvironmentObject var brand: BrandStore
    let text: String

    var body: some View {
        let kit = brand.kit
        Text(text)
            .font(kit.font(.micro))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(kit.accent.opacity(0.15)))
            .foregroundStyle(kit.accent)
    }
}

struct SectionHeader: View {
    @EnvironmentObject var brand: BrandStore
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        let kit = brand.kit
        Text(title)
            .font(kit.font(.micro, .semibold))
            .foregroundStyle(kit.muted)
            .textCase(.uppercase)
    }
}

struct MessageCard: View {
    @EnvironmentObject var brand: BrandStore
    let icon: String
    let text: String

    var body: some View {
        let kit = brand.kit
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            BrandImage.make(icon)
            Text(text).lineLimit(3)
        }
        .font(kit.font(.caption))
        .foregroundStyle(kit.muted)
    }
}

// MARK: - Footer

struct FooterBar: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore

    var body: some View {
        let kit = brand.kit
        HStack(spacing: 10) {
            if kit.features.showMoreMenu {
                let links = model.elsewhere()
                Menu(kit.text.moreMenu) {
                    if links.isEmpty {
                        Text(kit.text.moreMenuEmpty)
                    } else {
                        Section(kit.text.moreMenuHeader) {
                            ForEach(links, id: \.0) { item in
                                Button(item.0) { model.open(item.1) }
                            }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Spacer()

            if kit.features.showLibrary {
                Button { model.showLibrary.toggle(); model.showSettings = false } label: {
                    BrandImage.make(kit.icons.libraryTab)
                        .foregroundStyle(model.showLibrary ? kit.accent : kit.muted)
                }
                .buttonStyle(.borderless)
                .help("Your starred papers")
            }

            Button { model.showSettings.toggle(); model.showLibrary = false } label: {
                BrandImage.make(model.showSettings ? kit.icons.closeSettings : kit.icons.settings)
            }
            .buttonStyle(.borderless)
            .help(model.showSettings ? "Close settings" : "Settings")

            Button(kit.text.quit) { NSApplication.shared.terminate(nil) }
                .buttonStyle(.borderless)
                .keyboardShortcut("q")
        }
        .font(kit.font(.caption))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore
    @AppStorage("contactEmail") private var email = ""
    @AppStorage("libraryProxy") private var proxy = ""
    @AppStorage("coreKey") private var coreKey = ""
    @AppStorage("autoSearchClipboard") private var autoSearch = true
    @AppStorage("verifyLinks") private var verify = true
    @AppStorage("revealAfterDownload") private var reveal = true
    @AppStorage("downloadFolder") private var folder = ""
    @AppStorage("libraryFolder") private var libraryFolder = ""
    @AppStorage("saveOnStar") private var saveOnStar = true

    var body: some View {
        let kit = brand.kit
        field("Email", hint: "Unlocks Unpaywall, the biggest source",
              help: "Unpaywall requires an email to answer queries. OpenAlex and Crossref use it for faster service. It's only sent to those APIs.") {
            TextField("you@university.ac.uk", text: $email)
        }
        field("Library proxy", hint: "Adds a Library button. Use {url} if needed",
              help: "Paste your library's proxy prefix, e.g. https://ezproxy.example.ac.uk/login?url=  If the link must be encoded in the middle of the address, put {url} where it goes.") {
            TextField("https://ezproxy.your-library.ac.uk/login?url=", text: $proxy)
        }
        field("CORE API key", hint: "Optional. Free at core.ac.uk/services/api",
              help: "Turns on CORE, a large aggregator of open-access repositories.") {
            SecureField("Key", text: $coreKey)
        }

        HStack {
            Text("Library").font(kit.font(.caption, .semibold))
            Text(libraryFolder.isEmpty ? "Documents/Paper Finder Library" : URL(fileURLWithPath: libraryFolder).lastPathComponent)
                .font(kit.font(.caption))
                .foregroundStyle(kit.muted)
                .lineLimit(1)
            Spacer()
            Button("Choose…") { chooseLibraryFolder() }.controlSize(.small)
        }

        HStack {
            Text("Downloads").font(kit.font(.caption, .semibold))
            Text(folder.isEmpty ? "Downloads" : URL(fileURLWithPath: folder).lastPathComponent)
                .font(kit.font(.caption))
                .foregroundStyle(kit.muted)
            Spacer()
            Button("Choose…") { chooseFolder() }.controlSize(.small)
        }

        VStack(alignment: .leading, spacing: 4) {
            Toggle("Search clipboard when the menu opens", isOn: $autoSearch)
            Toggle("Check that links return a PDF", isOn: $verify)
            Toggle("Show in Finder after download", isOn: $reveal)
            Toggle("Save the PDF when I star a paper", isOn: $saveOnStar)
            Toggle("Open at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() }
                        else { try SMAppService.mainApp.unregister() }
                    } catch {}
                    model.launchAtLogin = SMAppService.mainApp.status == .enabled
                }))
        }
        .toggleStyle(.checkbox)
        .font(kit.font(.caption))

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Brand kit").font(kit.font(.caption, .semibold))
                Text("Look, icons, text, sources").font(kit.font(.micro)).foregroundStyle(kit.muted)
            }
            HStack(spacing: 6) {
                Button("Edit") { brand.openFile() }
                    .help("Open brandkit.json in your editor. Changes load when you reopen the menu.")
                Button("Reload") { brand.load() }
                Button("Show") { brand.revealFile() }
                    .help("Show brandkit.json in Finder")
                Button("Reset") { brand.reset() }
                    .help("Restore the default brandkit.json")
            }
            .controlSize(.small)
            if let e = brand.loadError {
                Text(e)
                    .font(kit.font(.micro))
                    .foregroundStyle(kit.danger)
                    .lineLimit(3)
            }
        }
    }

    @ViewBuilder
    private func field<Content: View>(_ title: String, hint: String, help: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        let kit = brand.kit
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title).font(kit.font(.caption, .semibold))
                Text(hint).font(kit.font(.micro)).foregroundStyle(kit.muted).lineLimit(1)
            }
            content()
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
        }
        .help(help)
    }

    private func chooseLibraryFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url {
            libraryFolder = u.path
            LibraryStore.shared.reloadNow()
        }
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { folder = u.path }
    }
}

// MARK: - Library

struct StarButton: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        let kit = brand.kit
        let item = model.paper.flatMap { library.item(for: $0) }
        let starred = item != nil
        Menu {
            if let item {
                Button("Remove from library") { model.toggleStar() }
                Button("Show in Finder") { library.reveal(item) }
            } else {
                Button("Star") { model.star(in: nil) }
                Button("New folder…") {
                    if let url = library.promptNewFolder(in: library.rootURL) { model.star(in: url) }
                }
                Section("Star in…") {
                    ForEach(library.folders) { f in
                        Button(f.label) { model.star(in: f.url) }
                    }
                }
            }
        } label: {
            BrandImage.make(starred ? kit.icons.starFilled : kit.icons.star)
                .foregroundStyle(starred ? kit.accent : kit.muted)
        } primaryAction: {
            model.toggleStar()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(starred ? "In your library. Click to remove." : "Star: save this DOI to your library")
    }
}

struct LibraryView: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        let kit = brand.kit
        HStack(spacing: 8) {
            BrandImage.make(kit.icons.search).foregroundStyle(kit.muted)
            TextField(kit.text.libraryFilter, text: $library.filter)
                .textFieldStyle(.plain)
            Button { _ = library.promptNewFolder(in: library.rootURL) } label: {
                BrandImage.make(kit.icons.newFolder)
            }
            .help("New folder")
            Button { library.revealRoot() } label: { BrandImage.make(kit.icons.folder) }
                .help("Open the library in Finder")
        }
        .buttonStyle(.borderless)
        .font(kit.font(.body))

        if library.tree.count == 0 {
            MessageCard(icon: kit.icons.star, text: kit.text.libraryEmpty)
        } else if !library.filter.trimmingCharacters(in: .whitespaces).isEmpty {
            ForEach(library.filteredItems) { LibraryRow(item: $0) }
        } else {
            ForEach(library.tree.items) { LibraryRow(item: $0) }
            ForEach(library.tree.folders) { FolderView(node: $0) }
        }
    }
}

struct FolderView: View {
    @EnvironmentObject var brand: BrandStore
    let node: FolderNode

    var body: some View {
        let kit = brand.kit
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(node.folders) { FolderView(node: $0) }
                ForEach(node.items) { LibraryRow(item: $0) }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                BrandImage.make(kit.icons.folder).foregroundStyle(kit.muted)
                Text(node.name).lineLimit(1)
                Text("\(node.count)").foregroundStyle(kit.muted)
            }
        }
        .font(kit.font(.body))
    }
}

struct LibraryRow: View {
    @EnvironmentObject var model: FinderModel
    @EnvironmentObject var brand: BrandStore
    @EnvironmentObject var library: LibraryStore
    let item: LibraryItem

    var body: some View {
        let kit = brand.kit
        HStack(spacing: 8) {
            Button { primary() } label: {
                HStack(spacing: 8) {
                    BrandImage.make(item.pdfExists ? kit.icons.linkedPDF : kit.icons.noPDF)
                        .foregroundStyle(item.pdfExists ? kit.success : kit.muted)
                    Text(item.entry.title)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .help(detail + (item.pdfExists ? "\nClick to open the PDF" : "\nNo PDF yet. Click to search for one"))

            Menu {
                if let pdf = item.pdfURL {
                    Button("Open PDF") { NSWorkspace.shared.open(pdf) }
                }
                Button(item.pdfExists ? "Search again" : "Find a PDF") { search() }
                if let url = item.doiURL {
                    Button("Open DOI page") { NSWorkspace.shared.open(url) }
                }
                if let d = item.entry.doi {
                    Button("Copy DOI") { model.copyText(d) }
                }
                Button("Show in Finder") { library.reveal(item) }
                Menu("Move to") {
                    ForEach(library.folders) { f in
                        Button(f.label) { library.move(item, to: f.url) }
                    }
                }
                Divider()
                Button("Remove from library", role: .destructive) { library.remove(item) }
            } label: {
                BrandImage.make(kit.icons.more).foregroundStyle(kit.muted)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .font(kit.font(.body))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: CGFloat(kit.window.cornerRadius)).fill(kit.rowFill))
    }

    private var detail: String {
        var parts: [String] = []
        if !item.entry.authors.isEmpty { parts.append(item.entry.authors.prefix(3).joined(separator: ", ")) }
        if let y = item.entry.year { parts.append(String(y)) }
        if let v = item.entry.venue { parts.append(v) }
        if let d = item.entry.doi { parts.append("doi:" + d) }
        return parts.joined(separator: " · ")
    }

    private func primary() {
        if let pdf = item.pdfURL { NSWorkspace.shared.open(pdf) } else { search() }
    }

    private func search() {
        model.search(item.entry.doi ?? item.entry.arxivID.map { "arXiv:" + $0 } ?? item.entry.title)
    }
}
