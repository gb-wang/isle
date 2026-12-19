import AppKit
import Observation

struct FoundFile: Identifiable, Hashable {
    var url: URL
    var name: String
    var modified: Date?
    var id: String { url.path }
}

/// Spotlight's index, by file name, newest first. One query at a time: typing again stops
/// the last one. Apps are left out, since the launcher lists them on their own. Pinyin
/// finds Chinese names too: "bili" also asks Spotlight for names with 哔, 比, 笔… and keeps
/// those whose pinyin matches.
@Observable
final class FileSearch {
    private(set) var results: [FoundFile] = []
    private(set) var isSearching = false
    private(set) var query = ""

    @ObservationIgnored private var metadata: NSMetadataQuery?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    /// The words of the running query, and whether its Chinese hits need their pinyin checked.
    @ObservationIgnored private var words: [String] = []
    @ObservationIgnored private var byPinyin = false

    static let limit = 40

    init() {
        // Reading GB 2312 takes a moment; do it before the first search needs it.
        Task.detached(priority: .utility) { _ = Pinyin.characters.count }
    }

    func search(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text != query else { return }
        query = text
        debounce?.cancel()
        guard text.count >= 2 else {
            stop()
            results = []
            return
        }
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            self?.start(text)
        }
    }

    private func start(_ text: String) {
        stop()
        let query = NSMetadataQuery()
        // Every word must appear in the name, ignoring case and accents.
        let words = text.split(separator: " ").map(String.init)
        let parts = words.map { NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\($0)*") }
        // Spotlight refuses an AND or OR of one.
        var name: NSPredicate = parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
        let han = Pinyin.candidates(for: text)
        if !han.isEmpty {
            let chinese = han.map { NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*\($0)*") }
            name = NSCompoundPredicate(orPredicateWithSubpredicates: [name] + chinese)
        }
        self.words = words.map(FuzzyMatch.fold)
        byPinyin = !han.isEmpty
        let notApp = NSPredicate(format: "NOT (%K == 'com.apple.application-bundle')", NSMetadataItemContentTypeKey)
        query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [name, notApp])
        query.searchScopes = [NSMetadataQueryUserHomeScope, NSMetadataQueryLocalComputerScope]
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        query.notificationBatchingInterval = 0.15
        let center = NotificationCenter.default
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(center.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.collect(finished: name == .NSMetadataQueryDidFinishGathering) }
            })
        }
        metadata = query
        isSearching = true
        query.start()
    }

    private func collect(finished: Bool) {
        guard let query = metadata else { return }
        query.disableUpdates()
        var found: [FoundFile] = []
        // Pinyin brings in every name with one of its characters; most are dropped below.
        let count = min(query.resultCount, byPinyin ? 2000 : Self.limit * 3)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for index in 0..<count {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            // Caches and app internals clutter the list; files you made live elsewhere.
            if path.contains("/Library/") && path.hasPrefix(home + "/Library") { continue }
            if path.contains(".app/") || path.contains("/node_modules/") || path.contains("/.git/") { continue }
            let url = URL(filePath: path)
            let name = item.value(forAttribute: NSMetadataItemFSNameKey) as? String ?? url.lastPathComponent
            if byPinyin, !matches(name) { continue }
            found.append(FoundFile(
                url: url,
                name: name,
                modified: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
            ))
            if found.count == Self.limit { break }
        }
        results = found
        if finished { isSearching = false }
        query.enableUpdates()
    }

    /// The query's words are in the name, or its pinyin matches the name's.
    private func matches(_ name: String) -> Bool {
        let folded = FuzzyMatch.fold(name)
        if words.allSatisfy(folded.contains) { return true }
        let readings = Pinyin.names(for: (name as NSString).deletingPathExtension)
        return !readings.isEmpty && FuzzyMatch.best(query, in: readings) != nil
    }

    func stop() {
        metadata?.stop()
        metadata = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        isSearching = false
    }

    func icon(for file: FoundFile) -> NSImage {
        if let icon = icons[file.id] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: file.url.path)
        icons[file.id] = icon
        return icon
    }

    func open(_ file: FoundFile) { NSWorkspace.shared.open(file.url) }
    func reveal(_ file: FoundFile) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
}
