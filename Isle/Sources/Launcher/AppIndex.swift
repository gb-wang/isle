import AppKit
import Observation

/// An installed app the launcher can open.
struct LaunchableApp: Identifiable, Hashable, Sendable {
    var url: URL
    var name: String
    var bundleID: String?
    /// More to match it by: its pinyin when its name is Chinese, and the bundle's own name
    /// when the one shown is translated ("bilibili" for 哔哩哔哩).
    var aliases: [String] = []
    var id: String { url.path }
}

/// The installed apps, found by walking the usual app folders (two levels deep, so
/// Utilities and vendor folders count) and read again when one of them changes.
@Observable
final class AppIndex {
    private(set) var apps: [LaunchableApp] = []
    @ObservationIgnored private var isScanning = false
    @ObservationIgnored private var lastScan: Date?
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    /// How often each app was opened from the launcher, to rank it higher next time.
    @ObservationIgnored private var launches: [String: Int]

    private static let launchesKey = "launcher.appLaunches"

    nonisolated static let folders: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(filePath: "/Applications"),
            URL(filePath: "/System/Applications"),
            URL(filePath: "/System/Applications/Utilities"),
            URL(filePath: "/System/Library/CoreServices/Applications"),
            // Safari's real home.
            URL(filePath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications"),
            home.appending(path: "Applications"),
        ]
    }()

    init() {
        launches = UserDefaults.standard.dictionary(forKey: Self.launchesKey) as? [String: Int] ?? [:]
    }

    /// Scans in the background; at most once a minute unless forced.
    func refresh(force: Bool = false) {
        guard !isScanning else { return }
        if !force, let lastScan, Date.now.timeIntervalSince(lastScan) < 60 { return }
        isScanning = true
        Task {
            let found = await Self.scan()
            apps = found
            lastScan = .now
            isScanning = false
        }
    }

    @concurrent private static func scan() async -> [LaunchableApp] {
        var seen = Set<String>()
        var result: [LaunchableApp] = []
        let fm = FileManager.default
        func visit(_ folder: URL, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
            for item in items {
                if item.pathExtension == "app" {
                    let bundle = Bundle(url: item)
                    let id = bundle?.bundleIdentifier
                    // The same app in two folders (a Safari in /Applications and Cryptexes) shows once.
                    let key = id ?? item.path
                    guard seen.insert(key).inserted else { continue }
                    let name = fm.displayName(atPath: item.path).replacingOccurrences(of: ".app", with: "")
                    var aliases = Pinyin.names(for: name)
                    for key in ["CFBundleDisplayName", "CFBundleName"] {
                        if let other = bundle?.infoDictionary?[key] as? String, !other.isEmpty, other != name, !aliases.contains(other) {
                            aliases.append(other)
                            aliases += Pinyin.names(for: other).filter { !aliases.contains($0) }
                        }
                    }
                    result.append(LaunchableApp(url: item, name: name, bundleID: id, aliases: aliases))
                } else if depth > 0, (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    visit(item, depth: depth - 1)
                }
            }
        }
        for folder in folders { visit(folder, depth: 1) }
        // Finder lives in CoreServices, outside the folders above.
        let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
        if seen.insert("com.apple.finder").inserted, fm.fileExists(atPath: finder.path) {
            result.append(LaunchableApp(url: finder, name: "Finder", bundleID: "com.apple.finder"))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func icon(for app: LaunchableApp) -> NSImage {
        if let icon = icons[app.id] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: app.url.path)
        icons[app.id] = icon
        return icon
    }

    func launchCount(_ app: LaunchableApp) -> Int { launches[app.id] ?? 0 }

    func open(_ app: LaunchableApp) {
        launches[app.id, default: 0] += 1
        UserDefaults.standard.set(launches, forKey: Self.launchesKey)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
    }
}
