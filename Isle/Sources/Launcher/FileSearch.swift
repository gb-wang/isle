import AppKit
import Observation

struct FoundFile: Identifiable, Hashable {
    var url: URL
    var name: String
    var modified: Date?
    var id: String { url.path }
}

/// Spotlight's index, by file name, newest first. One query at a time: typing again stops
/// the last one. Apps are left out, since the launcher lists them on their own.
@Observable
final class FileSearch {
    private(set) var results: [FoundFile] = []
    private(set) var isSearching = false
    private(set) var query = ""

    @ObservationIgnored private var metadata: NSMetadataQuery?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var icons: [String: NSImage] = [:]

    static let limit = 40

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
        let notApp = NSPredicate(format: "NOT (%K == 'com.apple.application-bundle')", NSMetadataItemContentTypeKey)
        query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: parts + [notApp])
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
        let count = min(query.resultCount, Self.limit * 3)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for index in 0..<count {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            // Caches and app internals clutter the list; files you made live elsewhere.
            if path.contains("/Library/") && path.hasPrefix(home + "/Library") { continue }
            if path.contains(".app/") || path.contains("/node_modules/") || path.contains("/.git/") { continue }
            let url = URL(filePath: path)
            found.append(FoundFile(
                url: url,
                name: item.value(forAttribute: NSMetadataItemFSNameKey) as? String ?? url.lastPathComponent,
                modified: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
            ))
            if found.count == Self.limit { break }
        }
        results = found
        if finished { isSearching = false }
        query.enableUpdates()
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
