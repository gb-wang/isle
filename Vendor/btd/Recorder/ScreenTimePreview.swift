#if DEBUG
import Foundation
import BtdKit

/// Synthetic only. Never reads recordings, account caches or credentials.
enum ScreenTimePreview {
    static func day(_ date: Date) -> ScreenDay {
        let start = Calendar.current.startOfDay(for: date)
        let offset = Calendar.current.component(.day, from: date) % 4
        let schedule: [(Int, Int, String, String, String, String?)] = [
            (15, 42, "com.apple.Preview", "Preview", "Design research.pdf", nil),
            (42, 55, "com.apple.dt.Xcode", "Xcode", "ScreenTime.swift", nil),
            (55, 68, "com.apple.Safari", "Safari", "Swift Charts documentation", "developer.apple.com"),
            (68, 82, "com.apple.Music", "Music", "Evening playlist", nil),
            (9 * 60, 9 * 60 + 38, "com.apple.dt.Xcode", "Xcode", "Chart interactions.swift", nil),
            (9 * 60 + 38, 10 * 60 + 12, "com.apple.Safari", "Safari", "ChartProxy documentation", "developer.apple.com"),
            (10 * 60 + 12, 10 * 60 + 24, "com.apple.mail", "Mail", "Project discussion", nil),
            (11 * 60, 11 * 60 + 45, "com.apple.Preview", "Preview", "Interaction design.pdf", nil),
            (11 * 60 + 45, 12 * 60 + 24, "com.apple.dt.Xcode", "Xcode", "ScreenTimePage.swift", nil),
            (13 * 60 + 10, 13 * 60 + 32, "md.obsidian", "Obsidian", "Research notes", nil),
            (13 * 60 + 32, 14 * 60 + 5, "com.apple.Preview", "Preview", "Data visualization.pdf", nil),
            (14 * 60 + 5, 14 * 60 + 25, "com.apple.Music", "Music", "Afternoon playlist", nil),
            (15 * 60 + offset * 3, 15 * 60 + 35, "com.apple.dt.Xcode", "Xcode", "Timeline.swift", nil),
            (15 * 60 + 35, 15 * 60 + 45, "com.apple.finder", "Finder", "Downloads", nil),
        ]
        return ScreenDay.local(date: date, spans: schedule.map { from, to, bundle, name, title, domain in
            ActivitySpan(start: start.addingTimeInterval(Double(from * 60)), end: start.addingTimeInterval(Double(to * 60)), bundleID: bundle, appName: name, title: title, domain: domain)
        })
    }
}

/// Synthetic projects and rules that match the preview day; nothing is sent or saved.
enum ProjectsPreview {
    @MainActor static func model() -> ProjectsModel {
        let from = "2026-01-01", created = "2026-01-01T00:00:00.000Z"
        let state = ProjectsState(
            projects: [BtdProject(tag: "btd", color: "#4F6BED"), BtdProject(tag: "study", color: "#E0803A"), BtdProject(tag: "spring", color: "#7A6FD0", archivedOn: "2026-05-15")],
            rules: [
                ProjectRule(id: "preview-xcode", kind: .app, pattern: "com.apple.dt.Xcode", project: "btd", from: from, createdAt: created),
                ProjectRule(id: "preview-docs", kind: .site, pattern: "developer.apple.com", project: "btd", from: from, createdAt: created),
                ProjectRule(id: "preview-design", kind: .title, pattern: "design", project: "study", from: from, createdAt: created),
                ProjectRule(id: "preview-notes", kind: .app, pattern: "Obsidian", project: "study", from: from, countsWhileIdle: true, createdAt: created),
                ProjectRule(id: "preview-old", kind: .app, pattern: "com.apple.Preview", project: "spring", from: from, to: "2026-05-15", createdAt: created),
            ])
        // The week is the synthetic day, attributed by the same engine.
        let today = ProjectsModel(synthetic: state).attribute(day: ScreenTimePreview.day(.now), sessions: [])
        let week = ProjectAttribution.merge([today])
        let totals = ProjectRangeTotals(from: DayKey.string(for: .now), to: DayKey.string(for: .now), days: [], projects: week.projects, tasks: week.tasks,
                                        unassigned: week.unassigned, leftOut: week.leftOut, total: week.total)
        return ProjectsModel(synthetic: state, week: totals, suggestions: [
            RuleSuggestion(kind: .title, pattern: "Data visualization", project: "study", periods: 3, seconds: 5940, from: DayKey.string(for: .now)),
        ])
    }
}
#endif
