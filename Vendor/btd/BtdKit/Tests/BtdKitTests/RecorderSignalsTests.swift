#if os(macOS)
import Foundation
import Testing
@testable import BtdKit

/// Recorder signals against generated files in a temporary folder: vaults, git
/// repositories, editor state and files this process holds open. Nothing of the
/// owner's is read.
struct RecorderSignalsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("btd-signals-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: settings

    @Test func savedSettingsWithoutTheSwitchesKeepRulesOffAndDetailOn() throws {
        // Whoever already records titles and websites gets the whole address and the focused control with them.
        let old = try JSONDecoder().decode(TrackerSettings.self, from: Data(#"{"idleMinutes":5,"recordTitles":true,"recordWebsites":true}"#.utf8))
        #expect(old.recordPagePaths == nil && RecorderSignalOptions(old) == RecorderSignalOptions(fullURLs: true, focusedElement: true))
        var settings = TrackerSettings()
        // Nothing is recorded in detail until its parent switch is on.
        #expect(settings.idleMinutes == 15 && RecorderSignalOptions(settings) == RecorderSignalOptions())
        settings.recordPagePaths = true
        #expect(!RecorderSignalOptions(settings).pagePaths) // page paths also need website hosts
        settings.recordWebsites = true; settings.matchGitRepos = true
        #expect(RecorderSignalOptions(settings) == RecorderSignalOptions(pagePaths: true, gitRepos: true, fullURLs: true))
        settings.recordTitles = true
        #expect(RecorderSignalOptions(settings) == RecorderSignalOptions(pagePaths: true, gitRepos: true, fullURLs: true, focusedElement: true))
        settings.recordFullURLs = false; settings.recordFocusedElement = false
        #expect(RecorderSignalOptions(settings) == RecorderSignalOptions(pagePaths: true, gitRepos: true))
    }

    // MARK: whole addresses and focused controls

    @Test func wholeAddressesKeepTheQueryButNeverCredentials() {
        #expect(ScreenLocation.address("https://user:hunter2@github.com/jhu-ip/hw3/issues?q=is%3Aopen&page=2#top") == "https://github.com/jhu-ip/hw3/issues?q=is%3Aopen&page=2#top")
        #expect(ScreenLocation.address("  http://localhost:3000/app?tab=1 ") == "http://localhost:3000/app?tab=1")
        #expect(ScreenLocation.address("file:///Users/synthetic/notes.html") == "file:///Users/synthetic/notes.html")
        for refused in ["javascript:alert(1)", "chrome://settings", "about:blank", "data:text/html,x", "https://", ""] {
            #expect(ScreenLocation.address(refused) == nil)
        }
        #expect(ScreenLocation.address("https://example.com/" + String(repeating: "a", count: 5000))?.count == 4000)
    }

    @Test func focusedControlsAreOneLineOfRoleAndName() {
        #expect(ScreenLocation.element(role: "text field", name: "Search") == "text field: Search")
        #expect(ScreenLocation.element(role: "button", name: nil) == "button")
        #expect(ScreenLocation.element(role: "text  area", name: "Message\n\tbody ") == "text area: Message body")
        #expect(ScreenLocation.element(role: nil, name: "Orphan") == nil)
        #expect(ScreenLocation.element(role: " ", name: "Orphan") == nil)
        #expect(ScreenLocation.element(role: "group", name: String(repeating: "x", count: 500))?.count == 300)
    }

    @Test func aChangedAddressOrControlStartsANewSpan() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func span(_ url: String?, _ element: String?) -> ActivitySpan {
            ActivitySpan(start: start, end: start.addingTimeInterval(2), bundleID: "com.apple.Safari", appName: "Safari", domain: "example.com", url: url, element: element)
        }
        #expect(span("https://example.com/?q=1", "text field: Search").continues(span("https://example.com/?q=1", "text field: Search")))
        #expect(!span("https://example.com/?q=1", nil).continues(span("https://example.com/?q=2", nil)))
        #expect(!span(nil, "text field: Search").continues(span(nil, "button: Go")))
        let upload = ScreenSpan(span("https://example.com/?q=1", "button: Go"))
        #expect(upload.url == "https://example.com/?q=1" && upload.element == "button: Go")
    }

    // MARK: pages

    @Test func pagesKeepHostAndPathOnly() {
        #expect(ScreenLocation.page(fromURL: "https://www.GitHub.com/jhu-ip/hw3?tab=files#readme") == "github.com/jhu-ip/hw3")
        #expect(ScreenLocation.page(fromURL: "https://webwork.jhu.edu/webwork2/calc3/hw/?user=synthetic&key=secret") == "webwork.jhu.edu/webwork2/calc3/hw")
        #expect(ScreenLocation.page(fromURL: "http://localhost:3000/app") == "localhost:3000/app")
        #expect(ScreenLocation.page(fromURL: "https://example.com") == "example.com")
        #expect(ScreenLocation.page(fromURL: "https://user:pass@example.com/a") == "example.com/a")
        #expect(ScreenLocation.page(fromURL: "file:///Users/synthetic/index.html") == nil)
        #expect(ScreenLocation.page(fromURL: "about:blank") == nil)
    }

    // MARK: Obsidian

    @Test func obsidianFindsTheActiveNoteOfTheTitledVault() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let calc = root.appendingPathComponent("Calc"), fys = root.appendingPathComponent("FYS")
        try write(#"{"vaults":{"a":{"path":"\#(calc.path)","ts":1,"open":true},"b":{"path":"\#(fys.path)","ts":2,"open":true},"c":{"path":"/missing","ts":3}}}"#,
                  root.appendingPathComponent("obsidian.json"))
        try write(#"""
        {"main":{"id":"m","type":"split","children":[{"id":"t","type":"tabs","children":[
          {"id":"other","type":"leaf","state":{"type":"markdown","state":{"file":"Week 1/Old.md"}}},
          {"id":"leaf","type":"leaf","state":{"type":"markdown","state":{"file":"Week 4/Lecture 4.md","mode":"source"}}}]}]},
         "active":"leaf","lastOpenFiles":["Week 1/Old.md"]}
        """#, calc.appendingPathComponent(".obsidian/workspace.json"))
        try write(#"{"main":{"id":"m","children":[]},"active":"gone","lastOpenFiles":["Seminar notes.md"]}"#, fys.appendingPathComponent(".obsidian/workspace.json"))
        let vaults = ObsidianNotes.vaults(config: root.appendingPathComponent("obsidian.json"))
        #expect(vaults.map(\.lastPathComponent) == ["FYS", "Calc", "missing"])
        #expect(ObsidianNotes.vault(for: "Lecture 4 - Calc - Obsidian v1.8.9", among: vaults)?.lastPathComponent == "Calc")
        #expect(ObsidianNotes.vault(for: "Untitled", among: vaults)?.lastPathComponent == "FYS") // most recent open vault
        #expect(ObsidianNotes.activeNote(vault: calc) == calc.appendingPathComponent("Week 4/Lecture 4.md").path)
        #expect(ObsidianNotes.activeNote(vault: fys) == fys.appendingPathComponent("Seminar notes.md").path) // last opened file
        try write(#"{"active":"x","lastOpenFiles":["../escape.md"]}"#, fys.appendingPathComponent(".obsidian/workspace.json"))
        #expect(ObsidianNotes.activeNote(vault: fys) == nil)
        #expect(ObsidianNotes.activeNote(vault: root.appendingPathComponent("missing")) == nil)
    }

    // MARK: git

    @Test func gitRemotesFollowFoldersAndWorktrees() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let main = root.appendingPathComponent("hw3")
        try write("""
        [core]
        \tbare = false
        [remote "upstream"]
        \turl = https://github.com/upstream/hw3.git
        [remote "origin"]
        \turl = git@github.com:jhu-ip/hw3.git
        \tfetch = +refs/heads/*:refs/remotes/origin/*
        """, main.appendingPathComponent(".git/config"))
        try write("int main(void) { return 0; }\n", main.appendingPathComponent("src/deep/main.c"))
        let git = GitRemotes()
        #expect(git.repo(for: main.appendingPathComponent("src/deep/main.c").path) == "github.com/jhu-ip/hw3")
        #expect(git.repo(for: main.appendingPathComponent("src").path) == "github.com/jhu-ip/hw3")
        // A worktree's .git file points into the main repository, whose config it shares.
        let worktree = root.appendingPathComponent("hw3-review")
        try write("gitdir: ../hw3/.git/worktrees/hw3-review\n", worktree.appendingPathComponent(".git"))
        try write("../..\n", main.appendingPathComponent(".git/worktrees/hw3-review/commondir"))
        #expect(git.repo(for: worktree.appendingPathComponent("notes.md").path) == "github.com/jhu-ip/hw3")
        // The first remote without an origin; a local remote is not a repository host.
        let fork = root.appendingPathComponent("fork")
        try write("[remote \"mine\"]\n\turl = https://token@gitlab.com/synthetic/fork\n", fork.appendingPathComponent(".git/config"))
        #expect(git.repo(for: fork.path) == "gitlab.com/synthetic/fork")
        let local = root.appendingPathComponent("local")
        try write("[remote \"origin\"]\n\turl = /srv/repos/local.git\n", local.appendingPathComponent(".git/config"))
        #expect(git.repo(for: local.path) == nil)
        let plain = root.appendingPathComponent("plain/file.txt")
        try write("synthetic\n", plain)
        #expect(git.repo(for: plain.path) == nil)
        #expect(GitRemotes.remote(in: "[core]\n\tbare = true\n") == nil)
    }

    // MARK: editors and terminals

    @Test func editorAndTerminalFoldersComeFromStateAndTitles() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("storage.json")
        try write(#"""
        {"windowsState":{"lastActiveWindow":{"folder":"file:///Users/synthetic/Developer/btd"},
         "openedWindows":[{"folder":"file:///Users/synthetic/School/hw3"},{"workspaceIdentifier":{"configURIPath":"file:///Users/synthetic/School/calc.code-workspace"}}]}}
        """#, storage)
        #expect(WorkFolders.editorFolder(title: "main.c — hw3", storage: storage) == "/Users/synthetic/School/hw3")
        #expect(WorkFolders.editorFolder(title: "● README.md - btd - VSCodium", storage: storage) == "/Users/synthetic/Developer/btd")
        #expect(WorkFolders.editorFolder(title: "Welcome", storage: storage) == nil)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(WorkFolders.pathInTitle("~/Developer/btd") == home + "/Developer/btd")
        #expect(WorkFolders.pathInTitle("synthetic@mac:/srv/app — zsh") == "/srv/app")
        #expect(WorkFolders.pathInTitle("btd — -zsh — 80×24") == nil)
        #expect(WorkFolders.terminalFolder(title: "btd — -zsh — 80×24", cwds: ["/Users/synthetic/School/hw3", "/Users/synthetic/Developer/btd"]) == "/Users/synthetic/Developer/btd")
        #expect(WorkFolders.terminalFolder(title: "zsh", cwds: ["/a/one", "/a/one"]) == "/a/one")
        #expect(WorkFolders.terminalFolder(title: "zsh", cwds: ["/a/one", "/a/two"]) == nil)
    }

    // MARK: open documents

    @Test func documentsAreFoundFromTitlesAndOpenFiles() throws {
        #expect(OpenDocuments.fileName(in: "Problem Set 7.pdf - UPDF") == "Problem Set 7.pdf")
        #expect(OpenDocuments.fileName(in: "UPDF") == nil)
        let paths = ["/Users/synthetic/Library/Caches/UPDF/Problem Set 7.pdf", "/Users/synthetic/Downloads/Problem Set 7.pdf", "/Users/synthetic/Downloads/Set.pdf", "/usr/lib/libz.dylib"]
        #expect(OpenDocuments.match(title: "Problem Set 7.pdf - UPDF", among: paths) == "/Users/synthetic/Downloads/Problem Set 7.pdf")
        #expect(OpenDocuments.match(title: "Problem Set 7 — Viewer", among: paths) == "/Users/synthetic/Downloads/Problem Set 7.pdf")
        #expect(OpenDocuments.match(title: "Something else", among: paths) == nil)
        #if os(macOS)
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Synthetic Reading.pdf")
        try write("%PDF-1.4 synthetic\n", file)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        // The kernel reports /private/var; Foundation resolves that to /var.
        let open = OpenDocuments.openFiles(pid: getpid()).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        #expect(open.contains(file.path))
        // Temporary files are never taken for a document.
        #expect(OpenDocuments.match(title: "Synthetic Reading.pdf", among: open) == nil)
        #expect(OpenDocuments.folder(of: getpid()) == FileManager.default.currentDirectoryPath)
        // A child process's folder, as a terminal's shell would have.
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep"); child.arguments = ["5"]; child.currentDirectoryURL = root
        try child.run()
        defer { child.terminate() }
        #expect(OpenDocuments.childFolders(pid: getpid()).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }.contains(root.path))
        // Spotlight answers nothing for a name no file has.
        #expect(OpenDocuments.spotlight(fileName: "btd-no-such-file-\(UUID().uuidString).pdf") == nil)
        #endif
    }

    @Test func resolveCombinesTheEnabledSignals() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appendingPathComponent("School")
        try write(#"{"vaults":{"a":{"path":"\#(vault.path)","ts":1,"open":true}}}"#, root.appendingPathComponent("obsidian.json"))
        try write(#"{"active":"x","lastOpenFiles":["Calc III/Lecture 4.md"]}"#, vault.appendingPathComponent(".obsidian/workspace.json"))
        try write("[remote \"origin\"]\n\turl = https://github.com/synthetic/school.git\n", vault.appendingPathComponent(".git/config"))
        let signals = RecorderSignals(obsidianConfig: root.appendingPathComponent("obsidian.json"))
        let all = RecorderSignalOptions(pagePaths: true, obsidianNotes: true, openDocuments: true, gitRepos: true)
        let note = signals.resolve(bundleID: ObsidianNotes.bundleID, pid: getpid(), title: "Lecture 4 - School - Obsidian v1.8", path: nil, options: all)
        #expect(note == .init(path: vault.appendingPathComponent("Calc III/Lecture 4.md").path, repo: "github.com/synthetic/school"))
        #expect(signals.resolve(bundleID: ObsidianNotes.bundleID, pid: getpid(), title: "Lecture 4 - School - Obsidian v1.8", path: nil, options: .init()) == .init(path: nil, repo: nil))
        // An app's own document wins, and its repo still resolves.
        let file = vault.appendingPathComponent("Calc III/Problem Set.tex")
        try write("synthetic\n", file)
        #expect(signals.resolve(bundleID: "com.apple.dt.Xcode", pid: getpid(), title: "Problem Set.tex", path: file.path, options: RecorderSignalOptions(gitRepos: true))
                == .init(path: file.path, repo: "github.com/synthetic/school"))
        // The workspace changing is seen on the next sample.
        try write(#"{"active":"x","lastOpenFiles":["FYS/Seminar.md"]}"#, vault.appendingPathComponent(".obsidian/workspace.json"))
        let attributes: [FileAttributeKey: Any] = [.modificationDate: Date.now.addingTimeInterval(5)]
        try FileManager.default.setAttributes(attributes, ofItemAtPath: vault.appendingPathComponent(".obsidian/workspace.json").path)
        #expect(signals.resolve(bundleID: ObsidianNotes.bundleID, pid: getpid(), title: "Lecture 4 - School - Obsidian v1.8", path: nil, options: all).path?.hasSuffix("FYS/Seminar.md") == true)
    }

    // MARK: spans

    private func span(_ start: Double, _ end: Double, title: String = "Synthetic") -> ActivitySpan {
        ActivitySpan(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end), bundleID: "com.apple.Preview", appName: "Preview", title: title)
    }

    @Test func spannerJoinsSamplesAndSplitsIdle() {
        var spanner = ActivitySpanner(sampleInterval: 2)
        #expect(spanner.record(span(0, 2)) == nil)
        #expect(spanner.record(span(0, 4)) == nil)
        #expect(spanner.current?.end == Date(timeIntervalSince1970: 4))
        // No input since 100, noticed at 1000: activity ends at 100, the window goes idle.
        spanner = ActivitySpanner(current: span(0, 100), sampleInterval: 2)
        let active = spanner.idle(since: Date(timeIntervalSince1970: 100), now: Date(timeIntervalSince1970: 1000))
        #expect(active?.start == Date(timeIntervalSince1970: 0) && active?.end == Date(timeIntervalSince1970: 100) && active?.isIdle == false)
        #expect(spanner.current?.isIdle == true && spanner.current?.start == Date(timeIntervalSince1970: 100))
        #expect(spanner.idle(since: Date(timeIntervalSince1970: 100), now: Date(timeIntervalSince1970: 1002)) == nil)
        #expect(spanner.current?.end == Date(timeIntervalSince1970: 1002))
        // Input returns: the idle span ends and activity starts again.
        let quiet = spanner.record(span(1004, 1004))
        #expect(quiet?.isIdle == true && quiet?.start == Date(timeIntervalSince1970: 100) && quiet?.end == Date(timeIntervalSince1970: 1004))
        #expect(spanner.current?.isIdle == false)
        // A different window, or a long gap, starts a new span.
        #expect(spanner.record(span(1006, 1006, title: "Other"))?.title == "Synthetic")
        #expect(spanner.record(span(2000, 2000, title: "Other"))?.end == Date(timeIntervalSince1970: 1008))
        // A window that saw no input at all becomes idle from its start; nothing empty is stored.
        var fresh = ActivitySpanner(current: span(500, 510), sampleInterval: 2)
        #expect(fresh.idle(since: Date(timeIntervalSince1970: 400), now: Date(timeIntervalSince1970: 1400)) == nil)
        #expect(fresh.current?.start == Date(timeIntervalSince1970: 500) && fresh.current?.isIdle == true)
        #expect(fresh.close(at: Date(timeIntervalSince1970: 1500))?.duration == 1000)
        var empty = ActivitySpanner()
        #expect(empty.idle(since: .now, now: .now) == nil && empty.close(at: .now) == nil)
    }

    @Test func idleSpansFromTheRecorderReachTheUploadApart() {
        var spanner = ActivitySpanner(sampleInterval: 2)
        var stored: [ActivitySpan] = []
        let day = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        _ = spanner.record(span(day + 3600, day + 3700))
        if let done = spanner.idle(since: Date(timeIntervalSince1970: day + 3700), now: Date(timeIntervalSince1970: day + 5000)) { stored.append(done) }
        if let done = spanner.close(at: Date(timeIntervalSince1970: day + 5000)) { stored.append(done) }
        let upload = ScreenUpload(deviceId: "synthetic", deviceName: "Synthetic Mac", date: Date(timeIntervalSince1970: day + 3600), spans: stored)
        #expect(upload.spans.map { $0.end - $0.start } == [100])
        #expect(upload.idle?.map { $0.end - $0.start } == [1300])
        #expect(ScreenDay.local(date: Date(timeIntervalSince1970: day + 3600), spans: stored).summary?.total == 100)
    }
}
#endif
