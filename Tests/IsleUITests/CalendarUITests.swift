import XCTest

/// The calendar in the notch, on the synthetic week `--ui-test` opens with (no account,
/// no server). Launched that way the notch stays open on the calendar's day list.
@MainActor final class CalendarUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        await MainActor.run { app?.terminate() }
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test"]
        app.launch()
        self.app = app
        XCTAssertTrue(app.buttons["tab.calendar"].waitForExistence(timeout: 15), "The notch didn't open on the calendar")
        return app
    }

    private var today: String {
        let format = DateFormatter()
        format.calendar = Calendar(identifier: .gregorian)
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: .now)
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    /// An element whose name starts with this, as event rows read "Team sync, 15:00 – 15:30".
    private func named(_ prefix: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Text as macOS exposes it: SwiftUI text is the value, sometimes the label.
    private func text(_ element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    private func waitForText(_ element: XCUIElement, toBe expected: String, timeout: TimeInterval = 5) {
        let deadline = Date.now.addingTimeInterval(timeout)
        while text(element) != expected, Date.now < deadline { RunLoop.current.run(until: .now.addingTimeInterval(0.1)) }
        XCTAssertEqual(text(element), expected)
    }

    private func waitForChange(_ element: XCUIElement, from old: String, timeout: TimeInterval = 5) -> String {
        let deadline = Date.now.addingTimeInterval(timeout)
        while text(element) == old, Date.now < deadline { RunLoop.current.run(until: .now.addingTimeInterval(0.1)) }
        XCTAssertNotEqual(text(element), old)
        return text(element)
    }

    /// Clicks where the element is, as a person does, scrolling the day list to it first.
    /// (Rows in the list's scroll view fail XCTest's own hittability check, and its own
    /// scrolling then can't find the scroll view.)
    private func press(_ element: XCUIElement) {
        let list = app.descendants(matching: .any)["calendar.list"]
        if list.exists {
            let center = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            var step: CGFloat = -40
            for _ in 0..<20 {
                let bounds = list.frame.insetBy(dx: 0, dy: 8)
                let point = CGPoint(x: element.frame.midX, y: element.frame.midY)
                if bounds.contains(point) { break }
                let before = abs(point.y - bounds.midY)
                center.scroll(byDeltaX: 0, deltaY: point.y > bounds.maxY ? step : -step)
                RunLoop.current.run(until: .now.addingTimeInterval(0.2))
                // Scrolling the wrong way, for this Mac's scroll direction: turn round.
                if abs(element.frame.midY - bounds.midY) > before { step = -step }
            }
        }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDayListShowsTodaysWorkItemsAndEvents() throws {
        let app = launch()
        XCTAssertTrue(element("calendar.list", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("agenda.\(today)", in: app).waitForExistence(timeout: 5))
        // Overdue, due today, and started: each with its ring.
        for title in ["Send the invoice", "Fix the login bug", "Write the weekly update"] {
            XCTAssertTrue(app.buttons["Mark \(title) done"].waitForExistence(timeout: 5), "No ring for \(title)")
        }
        for title in ["Design review", "Lunch with Sam", "Team sync", "Writing seminar"] {
            XCTAssertTrue(named(title, in: app).exists, "No event \(title)")
        }
        XCTAssertTrue(element("calendar.next", in: app).exists)
        attach("Day list with synthetic data", app)
    }

    func testRingMarksAWorkItemDoneAndReopensIt() throws {
        let app = launch()
        let mark = app.buttons["Mark Fix the login bug done"]
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        press(mark)
        let reopen = app.buttons["Reopen Fix the login bug"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 5))
        press(reopen)
        XCTAssertTrue(app.buttons["Mark Fix the login bug done"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Reopen Fix the login bug"].exists)
    }

    func testClickingAgainOpensTheFullCalendarAndBack() throws {
        let app = launch()
        let tab = app.buttons["tab.calendar"]
        tab.click()
        let range = element("calendar.range", in: app)
        XCTAssertTrue(range.waitForExistence(timeout: 5), "The full calendar didn't open")
        XCTAssertTrue(app.buttons["mode.week"].isSelected)
        for mode in ["day", "fiveDay", "week", "month"] { XCTAssertTrue(app.buttons["mode.\(mode)"].exists) }
        XCTAssertTrue(app.buttons["Next month"].exists)
        XCTAssertTrue(element("agenda.\(today)", in: app).exists)
        attach("Full calendar, week", app)

        tab.click()
        XCTAssertTrue(element("calendar.list", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(range.exists)
    }

    func testEscapeGoesBackToTheDayList() throws {
        let app = launch()
        app.buttons["tab.calendar"].click()
        let range = element("calendar.range", in: app)
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("calendar.list", in: app).waitForExistence(timeout: 5), "Esc didn't go back to the day list")
        XCTAssertFalse(range.exists)
    }

    func testViewsPageAndComeBackToToday() throws {
        let app = launch()
        app.buttons["tab.calendar"].click()
        let range = element("calendar.range", in: app)
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        let thisWeek = text(range)

        app.buttons["Next week"].click()
        let nextWeek = waitForChange(range, from: thisWeek)
        app.buttons["Previous week"].click()
        waitForText(range, toBe: thisWeek)
        app.buttons["Next week"].click()
        _ = waitForChange(range, from: thisWeek)
        XCTAssertEqual(text(range), nextWeek)
        app.buttons["Today"].click()
        waitForText(range, toBe: thisWeek)

        app.buttons["mode.month"].click()
        XCTAssertTrue(app.buttons["mode.month"].isSelected)
        XCTAssertTrue(element("month.\(today)", in: app).waitForExistence(timeout: 5))
        let thisMonth = text(range)
        // In month view the mini month has a "Next month" of its own.
        let next = app.buttons["toolbar.next"]
        XCTAssertEqual(next.label, "Next month")
        next.click()
        _ = waitForChange(range, from: thisMonth)
        XCTAssertFalse(element("month.\(today)", in: app).exists)
        app.buttons["Today"].click()
        waitForText(range, toBe: thisMonth)
        attach("Full calendar, month", app)

        app.buttons["mode.day"].click()
        XCTAssertTrue(app.buttons["mode.day"].isSelected)
        let day = waitForChange(range, from: thisMonth)
        app.buttons["Next day"].click()
        _ = waitForChange(range, from: day)
        app.buttons["mode.fiveDay"].click()
        XCTAssertTrue(app.buttons["mode.fiveDay"].isSelected)
        XCTAssertTrue(app.buttons["Next week"].exists)
        app.buttons["mode.week"].click()
        app.buttons["Today"].click()
        waitForText(range, toBe: thisWeek)
    }

    func testMiniMonthPagesOnItsOwn() throws {
        let app = launch()
        app.buttons["tab.calendar"].click()
        let month = element("calendar.month", in: app)
        XCTAssertTrue(month.waitForExistence(timeout: 5))
        let range = element("calendar.range", in: app)
        let week = text(range)
        let thisMonth = text(month)
        // The mini month's buttons are the only ones named for months while the grid shows a week.
        app.buttons["Next month"].click()
        let nextMonth = waitForChange(month, from: thisMonth)
        XCTAssertNotEqual(nextMonth, thisMonth)
        XCTAssertEqual(text(range), week, "Paging the mini month moved the grid")
        app.buttons["Previous month"].click()
        waitForText(month, toBe: thisMonth)
    }

    func testClickingAnEventShowsItsDetails() throws {
        let app = launch()
        let event = named("Team sync", in: app)
        XCTAssertTrue(event.waitForExistence(timeout: 5))
        press(event)
        let card = element("calendar.event", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5), "The event's details didn't show")
        XCTAssertTrue(element("calendar.range", in: app).exists)
        attach("Event details", app)
        press(app.buttons["Close event"])
        XCTAssertFalse(card.waitForExistence(timeout: 1))
    }
}
