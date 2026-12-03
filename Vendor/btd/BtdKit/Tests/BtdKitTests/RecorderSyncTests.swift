import Foundation
import Testing
@testable import BtdKit

@Suite struct RecorderSyncTests {
    @Test func serverSettingsOverrideOnlyWhatTheyName() throws {
        var local = TrackerSettings()
        local.recordTitles = true; local.idleMinutes = 5; local.excludedApps = ["com.synthetic.local"]
        let json = #"{"recordWebsites":true,"matchGitRepos":true,"idleMinutes":90,"aiReports":true,"somethingNewer":{"x":1}}"#
        let server = try JSONDecoder().decode(RecorderServerSettings.self, from: Data(json.utf8))
        #expect(server.recording == nil)
        let next = server.applied(to: local)
        #expect(next.recordTitles == true)
        #expect(next.recordWebsites == true)
        #expect(next.matchGitRepos == true)
        #expect(next.idleMinutes == 60)
        #expect(next.excludedApps == ["com.synthetic.local"])
    }

    @Test func recordingIsTriState() throws {
        let off = try JSONDecoder().decode(RecorderServerSettings.self, from: Data(#"{"recording":false}"#.utf8))
        let unset = try JSONDecoder().decode(RecorderServerSettings.self, from: Data(#"{"recording":null}"#.utf8))
        #expect(off.recording == false)
        #expect(unset.recording == nil)
    }
}
