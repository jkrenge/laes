import XCTest

/// The flows lães must never break, clicked through on the sample data (`-demo`: no account, nothing leaves the
/// simulator). Each test starts the app afresh, so the sample data is the same every time.
/// Run them all with Scripts/uitest.sh.
final class CriticalFlowsTests: XCTestCase {
    @MainActor private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
    }

    /// Capture: a date typed into a new task is read, shown as a badge, and becomes the task's due day.
    @MainActor func testAddTaskWithTypedDate() {
        launch()
        openPlanned()
        let field = app.textFields["Add a task due today"]
        tapWhenReady(field)
        field.typeText("Pay rent Dec 24")
        XCTAssert(element(containing: "Dec 24").waitForExistence(timeout: 5), "the typed date shows as a badge")

        field.typeText("\n")
        // The new task opens in its drawer, due on the 24th, its title without the date.
        XCTAssert(element(exactly: "Pay rent").waitForExistence(timeout: 5), "the task opens, titled without the date")
        XCTAssert(element(containing: "Dec 24", "December 24").exists, "the task is due on the typed day")
    }

    /// Doing: completing a task from its drawer takes it off the list.
    @MainActor func testCompleteTask() {
        launch()
        openPlanned()
        let task = element(containing: "Send meeting notes")   // overdue whatever the day, so always in Planned
        tapWhenReady(task)
        tapWhenReady(app.buttons["Mark as Completed"])
        XCTAssert(waitForAbsence(of: element(containing: "Send meeting notes")), "the completed task leaves Planned")
    }

    /// Notes: a new note gets its title and text, and is listed by that title.
    @MainActor func testWriteNote() {
        launch()
        tapWhenReady(app.tabBars.buttons["Notes"])
        tapWhenReady(app.buttons["New Note"])
        let editor = app.textViews.firstMatch
        XCTAssert(editor.waitForExistence(timeout: 5), "a new note opens to edit")
        editor.typeText("Launch checklist\nBook the venue")
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to the list
        XCTAssert(element(containing: "Launch checklist").waitForExistence(timeout: 5), "the note is listed by its title")
    }

    // MARK: - Helpers

    /// Tasks › Planned, with every planned task showing.
    @MainActor private func openPlanned() {
        tapWhenReady(app.tabBars.buttons["Tasks"])
        tapWhenReady(element(containing: "Planned"))
    }

    /// The first element whose label or value contains one of `texts`: rows combine their texts into one label,
    /// and fields and date pickers show theirs as the value.
    @MainActor private func element(containing texts: String...) -> XCUIElement {
        let any = texts.map { NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", $0, $0) }
        return app.descendants(matching: .any).matching(NSCompoundPredicate(orPredicateWithSubpredicates: any)).firstMatch
    }

    /// The first element showing exactly `text`, as its label or, for a text field, its value.
    @MainActor private func element(exactly text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", text, text)).firstMatch
    }

    @MainActor private func tapWhenReady(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssert(element.waitForExistence(timeout: 10), "\(element) never appeared", file: file, line: line)
        element.tap()
    }

    @MainActor private func waitForAbsence(of element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [gone], timeout: timeout) == .completed
    }
}
