import Foundation

/// What the server says the Mac recorder should record (`GET /api/v1/screen-time/settings`).
/// The recorder ships rarely (docs/adr/0004-stable-recorder.md), so every field is optional
/// and unknown fields are ignored: a newer server never breaks an older recorder.
public struct RecorderServerSettings: Codable, Equatable, Sendable {
    /// Whether to record. `nil` until set on the web; the recorder then keeps its own choice.
    public var recording: Bool?
    public var idleMinutes: Int?
    public var recordTitles: Bool?
    public var recordWebsites: Bool?
    public var excludedApps: [String]?
    public var recordPagePaths: Bool?
    public var recordObsidianNotes: Bool?
    public var findOpenDocuments: Bool?
    public var matchGitRepos: Bool?
    public var recordFullURLs: Bool?
    public var recordFocusedElement: Bool?
    public init() {}

    /// The tracker settings these name, keeping `local` for anything the server leaves out.
    public func applied(to local: TrackerSettings) -> TrackerSettings {
        var next = local
        if let idleMinutes { next.idleMinutes = min(60, max(1, idleMinutes)) }
        if let recordTitles { next.recordTitles = recordTitles }
        if let recordWebsites { next.recordWebsites = recordWebsites }
        if let excludedApps { next.excludedApps = excludedApps }
        if let recordPagePaths { next.recordPagePaths = recordPagePaths }
        if let recordObsidianNotes { next.recordObsidianNotes = recordObsidianNotes }
        if let findOpenDocuments { next.findOpenDocuments = findOpenDocuments }
        if let matchGitRepos { next.matchGitRepos = matchGitRepos }
        if let recordFullURLs { next.recordFullURLs = recordFullURLs }
        if let recordFocusedElement { next.recordFocusedElement = recordFocusedElement }
        return next
    }
}

extension BtdAPIClient {
    /// Readable with a `recorder` token, which can do nothing else but upload.
    public func recorderSettings() async throws -> RecorderServerSettings { try await get("screen-time/settings") }
}
