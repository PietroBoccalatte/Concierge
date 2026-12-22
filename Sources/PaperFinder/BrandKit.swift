import AppKit
import SwiftUI

// MARK: - Schema (mirrors brandkit.json)

struct BrandKit: Codable {
    var app: AppBrand
    var window: WindowBrand
    var typography: TypographyBrand
    var colors: ColorBrand
    var icons: IconBrand
    var text: TextBrand
    var features: FeatureBrand
}

struct AppBrand: Codable {
    var name: String
    var menuBarIcon: String
    var menuBarTitle: String
}

struct WindowBrand: Codable {
    var width: Double
    var height: Double
    var padding: Double
    var rowSpacing: Double
    var cornerRadius: Double
    var appearance: String
}

struct TypographyBrand: Codable {
    var design: String
    var titleSize: Double
    var bodySize: Double
    var captionSize: Double
    var microSize: Double
}

struct ColorBrand: Codable {
    var accent: String
    var success: String
    var warning: String
    var danger: String
    var muted: String
    var rowBackground: String
    var rowOpacity: Double
}

struct IconBrand: Codable {
    var search: String
    var clear: String
    var paste: String
    var open: String
    var download: String
    var downloaded: String
    var copyLink: String
    var copyDOI: String
    var library: String
    var settings: String
    var closeSettings: String
    var recent: String
    var verified: String
    var pdf: String
    var page: String
    var blocked: String
    var unreachable: String
    var summaryDone: String
    var expand: String
    var collapse: String
    var noResults: String
    var error: String
    var chipHit: String
    var chipEmpty: String
    var chipSkipped: String
    var chipFailed: String
    var chipRunning: String
    var star: String
    var starFilled: String
    var folder: String
    var newFolder: String
    var libraryTab: String
    var linkedPDF: String
    var noPDF: String
    var more: String
}

struct TextBrand: Codable {
    var searchPlaceholder: String
    var findButton: String
    var idleHint: String
    var recentHeader: String
    var clearRecents: String
    var readingReference: String
    var searching: String
    var searchedSummary: String
    var unavailableSuffix: String
    var skippedSuffix: String
    var stoppedSuffix: String
    var pdfsHeader: String
    var pagesHeader: String
    var deadHeader: String
    var noResults: String
    var moreMenu: String
    var moreMenuEmpty: String
    var moreMenuHeader: String
    var quit: String
    var libraryButton: String
    var versionPublished: String
    var versionAccepted: String
    var versionPreprint: String
    var libraryFilter: String
    var libraryEmpty: String
}

struct MoreLink: Codable {
    var name: String
    var url: String
}

struct FeatureBrand: Codable {
    var showVersionBadges: Bool
    var showSourceSummary: Bool
    var showRecents: Bool
    var recentsLimit: Int
    var showMoreMenu: Bool
    var showLibraryButton: Bool
    var showLibrary: Bool
    var sourceTimeoutSeconds: Double
    var fastFinishSeconds: Double
    var sourceTimeouts: [String: Double]
    var showTimings: Bool
    var sources: [String: Bool]
    var moreLinks: [MoreLink]
}

// MARK: - Derived values used by the views

enum FontRole {
    case title, body, caption, micro
}

extension BrandKit {
    var panelWidth: CGFloat { CGFloat(min(max(window.width, 320), 900)) }
    var panelHeight: CGFloat { CGFloat(min(max(window.height, 240), 900)) }

    var accent: Color { Color(hex: colors.accent) ?? .accentColor }
    var success: Color { Color(hex: colors.success) ?? .green }
    var warning: Color { Color(hex: colors.warning) ?? .orange }
    var danger: Color { Color(hex: colors.danger) ?? .red }
    var muted: Color { Color(hex: colors.muted) ?? .secondary }
    var rowFill: Color {
        (Color(hex: colors.rowBackground) ?? .primary).opacity(min(max(colors.rowOpacity, 0), 1))
    }

    var scheme: ColorScheme? {
        switch window.appearance.lowercased() {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var fontDesign: Font.Design {
        switch typography.design.lowercased() {
        case "rounded": return .rounded
        case "serif": return .serif
        case "monospaced", "mono": return .monospaced
        default: return .default
        }
    }

    func font(_ role: FontRole, _ weight: Font.Weight = .regular) -> Font {
        let size: Double
        switch role {
        case .title: size = typography.titleSize
        case .body: size = typography.bodySize
        case .caption: size = typography.captionSize
        case .micro: size = typography.microSize
        }
        return .system(size: CGFloat(min(max(size, 8), 32)), weight: weight, design: fontDesign)
    }

    func versionLabel(_ v: Version) -> String {
        switch v {
        case .published: return text.versionPublished
        case .accepted: return text.versionAccepted
        case .preprint: return text.versionPreprint
        case .unknown: return ""
        }
    }

    static let builtIn: BrandKit = {
        do {
            return try JSONDecoder().decode(BrandKit.self, from: Data(BrandDefaults.json.utf8))
        } catch {
            fatalError("The built-in brandkit.json is invalid: \(error)")
        }
    }()
}

extension Color {
    /// "#RRGGBB" or "#RRGGBBAA". Anything else (including "system") gives nil.
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let r: Double, g: Double, b: Double, a: Double
        if s.count == 6 {
            r = Double((v >> 16) & 255) / 255
            g = Double((v >> 8) & 255) / 255
            b = Double(v & 255) / 255
            a = 1
        } else {
            r = Double((v >> 24) & 255) / 255
            g = Double((v >> 16) & 255) / 255
            b = Double((v >> 8) & 255) / 255
            a = Double(v & 255) / 255
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

// MARK: - Icons (SF Symbols or image files)

enum BrandPaths {
    static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PaperFinder", isDirectory: true)
    }()
    static let file: URL = directory.appendingPathComponent("brandkit.json")
}

enum BrandImage {
    private static let fileExtensions = [".png", ".pdf", ".svg", ".jpg", ".jpeg", ".tiff", ".heic"]

    static func make(_ name: String, points: CGFloat = 15) -> Image {
        let lower = name.lowercased()
        if fileExtensions.contains(where: { lower.hasSuffix($0) }) {
            var path = (name as NSString).expandingTildeInPath
            if !path.hasPrefix("/") {
                path = BrandPaths.directory.appendingPathComponent(name).path
            }
            if let img = NSImage(contentsOfFile: path) {
                if img.size.height > 0 {
                    let ratio = img.size.width / img.size.height
                    img.size = NSSize(width: points * ratio, height: points)
                }
                img.isTemplate = true
                return Image(nsImage: img)
            }
            return Image(systemName: "questionmark.square.dashed")
        }
        return Image(systemName: name)
    }
}

// MARK: - Loading, merging and reloading the file

@MainActor
final class BrandStore: ObservableObject {
    static let shared = BrandStore()

    @Published private(set) var kit: BrandKit = BrandKit.builtIn
    @Published private(set) var loadError: String?

    private var lastModified: Date?

    var fileURL: URL { BrandPaths.file }

    private init() {
        seedIfNeeded()
        load()
    }

    /// First run: write the default brandkit.json so there is something to edit.
    private func seedIfNeeded() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: fileURL.path) else { return }
        writeDefaults()
    }

    private func writeDefaults() {
        let fm = FileManager.default
        try? fm.createDirectory(at: BrandPaths.directory, withIntermediateDirectories: true)
        try? BrandDefaults.json.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    private func modificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    func reloadIfChanged() {
        if modificationDate() != lastModified { load() }
    }

    /// Reads the file and lays it over the built-in defaults, so missing keys never break anything.
    /// If the file has a mistake, the last good look stays and the problem is shown in Settings.
    func load() {
        lastModified = modificationDate()
        do {
            let data = try Data(contentsOf: fileURL)
            guard let user = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                loadError = "brandkit.json: the top level must be an object { … }"
                return
            }
            let base = try JSONSerialization.jsonObject(with: Data(BrandDefaults.json.utf8))
            let merged = BrandStore.merge(base, user)
            let bytes = try JSONSerialization.data(withJSONObject: merged)
            kit = try JSONDecoder().decode(BrandKit.self, from: bytes)
            loadError = nil
        } catch let e as DecodingError {
            loadError = BrandStore.describe(e)
        } catch {
            loadError = "brandkit.json: " + error.localizedDescription
        }
    }

    func reset() {
        writeDefaults()
        load()
    }

    func openFile() {
        NSWorkspace.shared.open(fileURL)
    }

    func revealFile() {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    private static func merge(_ base: Any, _ over: Any) -> Any {
        if over is NSNull { return base }
        if let b = base as? [String: Any], let o = over as? [String: Any] {
            var out = b
            for (k, v) in o {
                if let existing = b[k] { out[k] = merge(existing, v) } else { out[k] = v }
            }
            return out
        }
        return over
    }

    private static func describe(_ e: DecodingError) -> String {
        switch e {
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx), .keyNotFound(_, let ctx), .dataCorrupted(let ctx):
            let path = ctx.codingPath.map { $0.stringValue }.joined(separator: ".")
            return "brandkit.json: problem at \(path.isEmpty ? "top level" : path). \(ctx.debugDescription)"
        @unknown default:
            return "brandkit.json couldn't be read"
        }
    }
}
