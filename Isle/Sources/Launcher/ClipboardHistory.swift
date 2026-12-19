import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Observation
import OSLog

/// One thing that was copied.
struct ClipEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case text, image, files }

    var id = UUID()
    var kind: Kind
    /// The text, or the file paths one per line.
    var text: String?
    /// The image's file in the history folder, by name.
    var imageFile: String?
    var copiedAt: Date
    /// The app it was copied from, by name.
    var source: String?
    var pinned = false

    var preview: String {
        switch kind {
        case .text: text?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ⏎ ") ?? ""
        case .image: "Image"
        case .files:
            (text ?? "").split(separator: "\n").map { URL(filePath: String($0)).lastPathComponent }.joined(separator: ", ")
        }
    }

    var fileURLs: [URL] { (text ?? "").split(separator: "\n").map { URL(filePath: String($0)) } }
}

/// What an entry is, as the launcher shows it: copied text can be a link or a color.
enum ClipLook {
    case text
    case link(URL)
    case color(NSColor, String)
    case image
    case files([URL])

    init(_ entry: ClipEntry) {
        switch entry.kind {
        case .image: self = .image
        case .files: self = .files(entry.fileURLs)
        case .text:
            let text = (entry.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let color = Self.color(text) {
                self = .color(color, text.uppercased())
            } else if let url = Self.link(text) {
                self = .link(url)
            } else {
                self = .text
            }
        }
    }

    /// "#9452FF" or "#94F".
    private static func color(_ text: String) -> NSColor? {
        guard text.hasPrefix("#") else { return nil }
        var hex = String(text.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        return NSColor(hex: hex)
    }

    private static func link(_ text: String) -> URL? {
        guard text.count < 2000, !text.contains(where: \.isWhitespace) else { return nil }
        if text.hasPrefix("www.") { return URL(string: "https://" + text) }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto", "ftp"].contains(scheme) else { return nil }
        return url
    }

    var title: String {
        switch self {
        case .text: "Text"
        case .link: "Link"
        case .color: "Color"
        case .image: "Image"
        case .files(let urls): urls.count == 1 ? "File" : "\(urls.count) Files"
        }
    }
}

/// Clipboard History's "All Types" menu.
enum ClipFilter: String, CaseIterable, Identifiable {
    case all, text, links, colors, images, files

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All Types"
        case .text: "Text"
        case .links: "Links"
        case .colors: "Colors"
        case .images: "Images"
        case .files: "Files"
        }
    }

    var symbol: String {
        switch self {
        case .all: "list.bullet"
        case .text: "doc.text"
        case .links: "link"
        case .colors: "paintpalette"
        case .images: "photo"
        case .files: "doc"
        }
    }

    func includes(_ look: ClipLook) -> Bool {
        switch (self, look) {
        case (.all, _), (.text, .text), (.links, .link), (.colors, .color), (.images, .image), (.files, .files): true
        default: false
        }
    }
}

/// What was copied, newest first: text, images and files, read off the pasteboard twice
/// a second. Passwords that password managers mark concealed or transient are skipped.
/// Kept in Application Support, so it lasts across launches; pinned entries stay put.
@Observable
final class ClipboardHistory {
    private(set) var entries: [ClipEntry] = []
    var isEnabled = true {
        didSet { isEnabled ? start() : stop() }
    }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var changeCount = NSPasteboard.general.changeCount
    @ObservationIgnored private var thumbnails: [UUID: NSImage] = [:]
    @ObservationIgnored private let log = Logger(subsystem: "com.gbwang.isle", category: "clipboard")

    /// How many to keep, pinned ones aside from being removed. Lowering it removes the
    /// oldest unpinned entries at once.
    var limit = ClipboardHistory.defaultLimit {
        didSet {
            guard limit < oldValue else { return }
            let count = entries.count
            trim()
            if entries.count != count { save() }
        }
    }

    static let defaultLimit = 200
    /// The sizes Settings offers.
    static let limits = [25, 50, 100, 200, 500, 1000]

    /// How many entries keeping only `limit` would delete: the oldest unpinned past it.
    func removedByLimit(_ limit: Int) -> Int {
        min(max(0, entries.count - limit), entries.count(where: { !$0.pinned }))
    }
    /// Larger images are skipped: a screenshot is fine, a camera RAW isn't.
    static let maxImageBytes = 12_000_000

    /// nspasteboard.org's markers for passwords and other things not to keep.
    private static let skipped: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType"),
        .init("org.nspasteboard.AutoGeneratedType"), .init("com.apple.is-sensitive"),
        .init("com.agilebits.onepassword"), ClipboardHistory.marker,
        .init("com.typeit4me.clipping"), .init("Pasteboard generator type"),
    ]

    /// Isle's own writes carry this, so pasting an entry or an emoji doesn't come back as new.
    static let marker = NSPasteboard.PasteboardType("com.gbwang.isle.internal")
    /// Apps whose copies are never kept.
    private static let ignoredApps: Set<String> = ["com.apple.keychainaccess", "com.apple.Passwords"]

    static var folder: URL {
        let id = Bundle.main.bundleIdentifier ?? "com.gbwang.isle"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(id).appendingPathComponent("clipboard")
    }

    private static var indexURL: URL { folder.appendingPathComponent("history.json") }

    init() {
        if let data = try? Data(contentsOf: Self.indexURL),
           let saved = try? JSONDecoder().decode([ClipEntry].self, from: data) {
            entries = saved
        }
    }

    func start() {
        guard timer == nil, isEnabled else { return }
        changeCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != changeCount else { return }
        changeCount = pasteboard.changeCount
        let types = Set(pasteboard.types ?? [])
        guard types.isDisjoint(with: Self.skipped) else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if let id = front?.bundleIdentifier, Self.ignoredApps.contains(id) { return }
        let source = front?.localizedName

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(ClipEntry(kind: .files, text: urls.map(\.path).joined(separator: "\n"), copiedAt: .now, source: source))
        } else if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add(ClipEntry(kind: .text, text: text, copiedAt: .now, source: source))
        } else if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff), data.count <= Self.maxImageBytes,
                  let image = NSImage(data: data), let png = Self.png(image) {
            let name = UUID().uuidString + ".png"
            do {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try png.write(to: Self.folder.appendingPathComponent(name), options: .atomic)
                add(ClipEntry(kind: .image, imageFile: name, copiedAt: .now, source: source))
            } catch {
                log.error("couldn't keep a copied image: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func png(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    /// The same text copied again moves to the top instead of showing twice.
    private func add(_ entry: ClipEntry) {
        var entry = entry
        if entry.kind != .image, let old = entries.firstIndex(where: { $0.kind == entry.kind && $0.text == entry.text }) {
            entry.pinned = entries[old].pinned
            entries.remove(at: old)
        }
        entries.insert(entry, at: 0)
        trim()
        save()
    }

    private func trim() {
        while entries.count > limit, let last = entries.lastIndex(where: { !$0.pinned }) {
            removeFiles(of: entries[last])
            entries.remove(at: last)
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: Self.indexURL, options: .atomic)
        } catch {
            log.error("couldn't save the clipboard history: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func removeFiles(of entry: ClipEntry) {
        guard let name = entry.imageFile else { return }
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(name))
        thumbnails[entry.id] = nil
    }

    func image(for entry: ClipEntry) -> NSImage? {
        guard let name = entry.imageFile else { return nil }
        if let image = thumbnails[entry.id] { return image }
        let image = NSImage(contentsOf: Self.folder.appendingPathComponent(name))
        thumbnails[entry.id] = image
        return image
    }

    func togglePin(_ entry: ClipEntry) {
        guard let index = entries.firstIndex(of: entry) else { return }
        entries[index].pinned.toggle()
        save()
    }

    func delete(_ entry: ClipEntry) {
        guard let index = entries.firstIndex(of: entry) else { return }
        removeFiles(of: entries[index])
        entries.remove(at: index)
        save()
    }

    /// Clears everything but pinned entries.
    func clear() {
        for entry in entries where !entry.pinned { removeFiles(of: entry) }
        entries.removeAll { !$0.pinned }
        save()
    }

    /// Puts an entry back on the pasteboard and moves it to the top.
    func copy(_ entry: ClipEntry) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        switch entry.kind {
        case .text: pasteboard.setString(entry.text ?? "", forType: .string)
        case .files: pasteboard.writeObjects(entry.fileURLs as [NSURL])
        case .image: if let image = image(for: entry) { pasteboard.writeObjects([image]) }
        }
        pasteboard.setData(Data(), forType: Self.marker)
        changeCount = pasteboard.changeCount
        if let index = entries.firstIndex(of: entry) {
            var moved = entries.remove(at: index)
            moved.copiedAt = .now
            entries.insert(moved, at: 0)
            save()
        }
    }

    /// Copies an entry and pastes it into the app in front, with ⌘V. Pasting needs
    /// Accessibility, which Isle asks for already for the media keys; without it the entry
    /// is only copied. Returns whether it pasted.
    @discardableResult
    func paste(_ entry: ClipEntry) -> Bool {
        copy(entry)
        return Self.pasteIntoFrontApp()
    }

    /// Copy a string without keeping it (a calculator's answer).
    static func copy(text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: marker)
    }

    /// Paste a string the same way (an emoji).
    @discardableResult
    static func paste(text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: marker)
        return pasteIntoFrontApp()
    }

    /// ⌘V into the app in front, once the notch has let go of the keyboard. Not while a
    /// password field has secure input on, and not if another app came forward meanwhile.
    static func pasteIntoFrontApp() -> Bool {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let target = NSWorkspace.shared.frontmostApplication, target.processIdentifier != getpid() else { return false }
        let expected = NSPasteboard.general.changeCount
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier,
                  NSPasteboard.general.changeCount == expected else { return }
            let source = CGEventSource(stateID: .combinedSessionState)
            let v: CGKeyCode = 9
            let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.postToPid(target.processIdentifier)
            up?.postToPid(target.processIdentifier)
        }
        return true
    }
}
