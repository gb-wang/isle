// Recorder signals for project rules (docs/PROJECTS.md, Recorder). Each has its own
// switch in Settings › Screen time, off by default. Everything here reads local files
// or this user's own processes; nothing leaves the Mac except the cleaned result.
// The recorder runs only on the Mac.
#if os(macOS)
import Foundation
import Darwin
import CoreServices

/// Which optional signals the recorder collects. Mirrors `TrackerSettings`.
public struct RecorderSignalOptions: Equatable, Sendable {
    public var pagePaths = false
    public var obsidianNotes = false
    public var openDocuments = false
    public var gitRepos = false
    public var fullURLs = false
    public var focusedElement = false
    public init(pagePaths: Bool = false, obsidianNotes: Bool = false, openDocuments: Bool = false, gitRepos: Bool = false,
                fullURLs: Bool = false, focusedElement: Bool = false) {
        self.pagePaths = pagePaths; self.obsidianNotes = obsidianNotes; self.openDocuments = openDocuments; self.gitRepos = gitRepos
        self.fullURLs = fullURLs; self.focusedElement = focusedElement
    }
    public init(_ settings: TrackerSettings) {
        pagePaths = settings.recordWebsites == true && settings.recordPagePaths == true
        obsidianNotes = settings.recordObsidianNotes == true
        openDocuments = settings.findOpenDocuments == true
        gitRepos = settings.matchGitRepos == true
        // These two follow their parent switch unless the owner turned them off.
        fullURLs = settings.recordWebsites == true && settings.recordFullURLs != false
        focusedElement = settings.recordTitles == true && settings.recordFocusedElement != false
    }
}

extension ScreenLocation {
    /// A browser URL as host and path: http(s) only, no `www.`, query or fragment.
    public static func page(fromURL url: String) -> String? {
        guard let parsed = URLComponents(string: url), let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
              var host = parsed.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let port = parsed.port.map { ":\($0)" } ?? ""
        return clean(host + port + parsed.percentEncodedPath)
    }
}

// MARK: Obsidian

/// The note open in Obsidian, from `obsidian.json` (the vault list) and the vault's
/// `.obsidian/workspace.json`. No plugin; read only.
public enum ObsidianNotes {
    public static let bundleID = "md.obsidian"
    public static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/obsidian/obsidian.json")
    }

    /// Open vault folders, most recently used first.
    public static func vaults(config: URL = configURL) -> [URL] {
        struct Config: Decodable { struct Vault: Decodable { var path: String; var ts: Double?; var open: Bool? }; var vaults: [String: Vault] }
        guard let data = try? Data(contentsOf: config), let value = try? JSONDecoder().decode(Config.self, from: data) else { return [] }
        let vaults = value.vaults.values.sorted { ($0.open == true ? 1 : 0, $0.ts ?? 0) > ($1.open == true ? 1 : 0, $1.ts ?? 0) }
        return vaults.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }

    /// The vault a window belongs to: Obsidian titles read "Note - Vault - Obsidian v1.8".
    public static func vault(for title: String?, among vaults: [URL]) -> URL? {
        if let title {
            let parts = title.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }
            if let match = vaults.first(where: { parts.dropFirst().contains($0.lastPathComponent) }) { return match }
        }
        return vaults.first
    }

    /// The active note's absolute path: the workspace's active leaf, else the last opened file.
    public static func activeNote(vault: URL) -> String? {
        guard let data = try? Data(contentsOf: vault.appendingPathComponent(".obsidian/workspace.json")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func leaf(_ node: Any?, id: String) -> String? {
            guard let node = node as? [String: Any] else { return nil }
            if node["id"] as? String == id, let state = node["state"] as? [String: Any], let inner = state["state"] as? [String: Any] {
                return inner["file"] as? String
            }
            for child in node["children"] as? [Any] ?? [] { if let file = leaf(child, id: id) { return file } }
            return nil
        }
        let relative = (root["active"] as? String).flatMap { leaf(root["main"], id: $0) } ?? (root["lastOpenFiles"] as? [String])?.first
        guard let relative, !relative.isEmpty, !relative.hasPrefix("/"), !relative.contains("..") else { return nil }
        return vault.appendingPathComponent(relative).path
    }
}

// MARK: git

/// The git remote of a file or folder: walks up to the nearest `.git`, follows
/// worktrees, and reads `remote "origin"` (or the first remote) from its config.
public final class GitRemotes: @unchecked Sendable {
    private var cache: [String: (repo: String?, at: Date)] = [:]
    private let lock = NSLock()
    private let lifetime: TimeInterval
    public init(lifetime: TimeInterval = 300) { self.lifetime = lifetime }

    public func repo(for path: String) -> String? {
        var directory = URL(fileURLWithPath: path)
        var isFolder: ObjCBool = false
        if !FileManager.default.fileExists(atPath: directory.path, isDirectory: &isFolder) || !isFolder.boolValue { directory.deleteLastPathComponent() }
        let key = directory.standardizedFileURL.path
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[key], Date.now.timeIntervalSince(hit.at) < lifetime { return hit.repo }
        let repo = Self.lookup(from: directory)
        if cache.count > 500 { cache.removeAll() }
        cache[key] = (repo, .now)
        return repo
    }

    static func lookup(from start: URL) -> String? {
        var directory = start.standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.deletingLastPathComponent().standardizedFileURL.path
        for _ in 0..<40 {
            let git = directory.appendingPathComponent(".git")
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: git.path, isDirectory: &isFolder) {
                return config(gitDirectory: isFolder.boolValue ? git : resolved(gitFile: git, in: directory)).flatMap(remote(in:))
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path || directory.path == home || directory.path == "/" { return nil }
            directory = parent
        }
        return nil
    }

    /// A `.git` file holds `gitdir: <path>`; a worktree's gitdir has `commondir`.
    private static func resolved(gitFile: URL, in directory: URL) -> URL? {
        guard let text = try? String(contentsOf: gitFile, encoding: .utf8), let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
        let value = line.dropFirst(7).trimmingCharacters(in: .whitespaces)
        return value.hasPrefix("/") ? URL(fileURLWithPath: value) : directory.appendingPathComponent(value).standardizedFileURL
    }
    private static func config(gitDirectory: URL?) -> String? {
        guard var git = gitDirectory else { return nil }
        if let common = try? String(contentsOf: git.appendingPathComponent("commondir"), encoding: .utf8) {
            let value = common.trimmingCharacters(in: .whitespacesAndNewlines)
            git = value.hasPrefix("/") ? URL(fileURLWithPath: value) : git.appendingPathComponent(value).standardizedFileURL
        }
        return try? String(contentsOf: git.appendingPathComponent("config"), encoding: .utf8)
    }
    /// The origin URL, else the first remote's, cleaned to host and path.
    static func remote(in config: String) -> String? {
        var section: String?, remotes: [(String, String)] = []
        for raw in config.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { section = line; continue }
            guard let section, section.hasPrefix("[remote \""), line.lowercased().hasPrefix("url") else { continue }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let name = String(section.dropFirst(9).prefix { $0 != "\"" })
            remotes.append((name, line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)))
        }
        guard let url = (remotes.first { $0.0 == "origin" } ?? remotes.first)?.1 else { return nil }
        let cleaned = ScreenLocation.clean(url)
        return cleaned.isEmpty || cleaned.hasPrefix("/") ? nil : cleaned
    }
}

// MARK: editors and terminals

/// The folder open in an editor or terminal window, so its git remote can be found.
public enum WorkFolders {
    /// VS Code family apps keep their open windows in `storage.json`.
    public static let editors: [String: String] = [
        "com.microsoft.VSCode": "Code", "com.microsoft.VSCodeInsiders": "Code - Insiders", "com.vscodium": "VSCodium",
        "com.vscodium.VSCodium": "VSCodium", "com.todesktop.230313mzl4w4u92": "Cursor",
    ]
    public static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "io.alacritty"]

    public static func storageURL(for bundleID: String) -> URL? {
        editors[bundleID].map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/\($0)/User/globalStorage/storage.json") }
    }

    /// Title parts: VS Code joins "file — folder — app" with an em dash, others use " - ".
    static func parts(_ title: String) -> [String] {
        title.components(separatedBy: " — ").flatMap { $0.components(separatedBy: " - ") }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The open folder whose name appears in the window title, from the editor's saved windows.
    public static func editorFolder(title: String?, storage: URL) -> String? {
        guard let title, let data = try? Data(contentsOf: storage), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let windows = root["windowsState"] as? [String: Any] else { return nil }
        var folders: [String] = []
        for window in [windows["lastActiveWindow"]] + (windows["openedWindows"] as? [Any] ?? []) {
            guard let window = window as? [String: Any] else { continue }
            for key in ["folder", "folderUri", "workspaceIdentifier"] {
                if let value = window[key] as? String, let url = URL(string: value), url.isFileURL { folders.append(url.path(percentEncoded: false)) }
                if let value = window[key] as? [String: Any], let path = value["configURIPath"] as? String, let url = URL(string: path), url.isFileURL {
                    folders.append(url.deletingLastPathComponent().path(percentEncoded: false))
                }
            }
        }
        let names = Set(parts(title))
        return folders.first { names.contains(URL(fileURLWithPath: $0).lastPathComponent) }
    }

    /// A path written in a terminal title, such as "~/Developer/btd" or "user@host:/srv/app".
    public static func pathInTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for token in parts(title).flatMap({ $0.split(separator: " ").map(String.init) }) {
            var value = token
            if let colon = value.firstIndex(of: ":"), value[..<colon].contains("@") { value = String(value[value.index(after: colon)...]) }
            if value == "~" { return home }
            if value.hasPrefix("~/") { return home + value.dropFirst(1) }
            if value.hasPrefix("/"), value.count > 1 { return value }
        }
        return nil
    }

    /// The shell folder of a terminal: the child shell's working directory whose name
    /// appears in the title, else the only one.
    public static func terminalFolder(title: String?, cwds: [String]) -> String? {
        if let path = pathInTitle(title) { return path }
        let names = Set(parts(title ?? "").flatMap { $0.split(separator: " ").map(String.init) })
        let unique = Array(Set(cwds))
        return unique.first { names.contains(URL(fileURLWithPath: $0).lastPathComponent) } ?? (unique.count == 1 ? unique[0] : nil)
    }
}

// MARK: open documents

/// Apps such as UPDF report only a title. Find the file behind it among the process's
/// open files, then by name in Spotlight.
public enum OpenDocuments {
    static let extensions: Set<String> = ["pdf", "epub", "doc", "docx", "pages", "key", "ppt", "pptx", "xls", "xlsx", "numbers", "txt", "md", "rtf", "tex", "csv", "fdx", "fountain", "djvu"]

    /// A document file name in a title, such as "Problem Set 7.pdf" in "Problem Set 7.pdf - UPDF".
    public static func fileName(in title: String?) -> String? {
        guard let title else { return nil }
        return WorkFolders.parts(title).first { extensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
    }

    /// The open file the title names: same file name, or the same name without its extension.
    public static func match(title: String?, among paths: [String]) -> String? {
        guard let title = title?.lowercased(), !title.isEmpty else { return nil }
        let candidates = paths.filter { path in
            let url = URL(fileURLWithPath: path)
            guard extensions.contains(url.pathExtension.lowercased()), !path.contains("/Library/Caches/"), !path.hasPrefix("/System/"),
                  !path.hasPrefix("/private/var/"), !path.hasPrefix("/var/folders/"), !path.hasPrefix("/private/tmp/") else { return false }
            let name = url.lastPathComponent.lowercased(), stem = url.deletingPathExtension().lastPathComponent.lowercased()
            return stem.count >= 3 && (title.contains(name) || title.contains(stem))
        }
        return candidates.max { URL(fileURLWithPath: $0).lastPathComponent.count < URL(fileURLWithPath: $1).lastPathComponent.count }
    }

    #if os(macOS)
    /// Regular files a process of this user has open.
    public static func openFiles(pid: pid_t) -> [String] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, size)
        guard used > 0 else { return [] }
        var paths: [String] = []
        for fd in fds.prefix(Int(used) / MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let read = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            guard read == Int32(MemoryLayout<vnode_fdinfowithpath>.size) else { continue }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !path.isEmpty { paths.append(path) }
        }
        return paths
    }

    /// The current folders of a process's child processes (a terminal's shells).
    public static func childFolders(pid: pid_t) -> [String] {
        var children = [pid_t](repeating: 0, count: 256)
        let count = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        return children.prefix(Int(count)).compactMap(folder(of:))
    }
    public static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size)) == Int32(MemoryLayout<proc_vnodepathinfo>.size) else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    /// The most recently used file with exactly this name, from Spotlight. At most a few
    /// results are read, synchronously, off the main thread.
    public static func spotlight(fileName: String) -> String? {
        let escaped = fileName.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        guard let query = MDQueryCreate(kCFAllocatorDefault, "kMDItemFSName == \"\(escaped)\"" as CFString, nil, nil) else { return nil }
        MDQuerySetMaxCount(query, 8)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return nil }
        var best: (path: String, used: Date)?
        for index in 0..<MDQueryGetResultCount(query) {
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, !path.contains("/Library/") else { continue }
            let used = (MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date) ?? .distantPast
            if best.map({ used > $0.used }) ?? true { best = (path, used) }
        }
        return best?.path
    }
    #endif
}

/// Resolves a window's file path and git repo from the enabled signals, with caches so
/// a sample every two seconds costs little. Called off the main thread.
public final class RecorderSignals: @unchecked Sendable {
    public let git = GitRemotes()
    private var documents: [String: (path: String?, at: Date)] = [:]
    private var notes: [String: (path: String?, modified: Date?)] = [:]
    private let lock = NSLock()
    private let obsidianConfig: URL
    public init(obsidianConfig: URL = ObsidianNotes.configURL) { self.obsidianConfig = obsidianConfig }

    public struct Result: Equatable, Sendable {
        public var path: String?
        public var repo: String?
        public init(path: String?, repo: String?) { self.path = path; self.repo = repo }
    }

    public func resolve(bundleID: String, pid: Int32, title: String?, path: String?, options: RecorderSignalOptions) -> Result {
        var path = path
        if path == nil, options.obsidianNotes, bundleID == ObsidianNotes.bundleID { path = obsidianNote(title: title) }
        #if os(macOS)
        if path == nil, options.openDocuments, title != nil, !WorkFolders.terminals.contains(bundleID), WorkFolders.editors[bundleID] == nil {
            path = document(pid: pid, title: title)
        }
        #endif
        var repo: String?
        if options.gitRepos {
            var folder = path
            if folder == nil, let storage = WorkFolders.storageURL(for: bundleID) { folder = WorkFolders.editorFolder(title: title, storage: storage) }
            #if os(macOS)
            if folder == nil, WorkFolders.terminals.contains(bundleID) { folder = WorkFolders.terminalFolder(title: title, cwds: OpenDocuments.childFolders(pid: pid)) }
            #endif
            repo = folder.flatMap(git.repo(for:))
        }
        return Result(path: path, repo: repo)
    }

    private func obsidianNote(title: String?) -> String? {
        guard let vault = ObsidianNotes.vault(for: title, among: ObsidianNotes.vaults(config: obsidianConfig)) else { return nil }
        let workspace = vault.appendingPathComponent(".obsidian/workspace.json")
        let modified = (try? FileManager.default.attributesOfItem(atPath: workspace.path))?[.modificationDate] as? Date
        let key = (title ?? "") + "\u{0}" + vault.path
        lock.lock()
        if let hit = notes[key], hit.modified == modified { lock.unlock(); return hit.path }
        lock.unlock()
        let path = ObsidianNotes.activeNote(vault: vault)
        lock.lock(); if notes.count > 200 { notes.removeAll() }; notes[key] = (path, modified); lock.unlock()
        return path
    }

    #if os(macOS)
    private func document(pid: Int32, title: String?) -> String? {
        let key = "\(pid)\u{0}\(title ?? "")"
        lock.lock()
        if let hit = documents[key], Date.now.timeIntervalSince(hit.at) < 60 { lock.unlock(); return hit.path }
        lock.unlock()
        let path = OpenDocuments.match(title: title, among: OpenDocuments.openFiles(pid: pid)) ?? OpenDocuments.fileName(in: title).flatMap(OpenDocuments.spotlight(fileName:))
        lock.lock(); if documents.count > 200 { documents.removeAll() }; documents[key] = (path, .now); lock.unlock()
        return path
    }
    #endif
}
#endif
