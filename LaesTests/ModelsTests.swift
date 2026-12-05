import Testing
import Foundation
@testable import Laes

@Test func weekStartsOnSaturday() {
    let cal = Calendar.laes
    let wed = cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 15))!
    let start = cal.weekStart(for: wed)
    #expect(cal.dateComponents([.year, .month, .day], from: start) == DateComponents(year: 2026, month: 11, day: 14))
    #expect(cal.weekStart(for: start) == start)
}

@Test func quickAddReadsDueDaysAndStars() {
    let cal = Calendar.laes
    let mon = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 15))!   // a Monday
    func day(_ d: Int, _ m: Int = 11) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d))! }

    let a = QuickAdd("Call mom today", now: mon)
    #expect(a.title == "Call mom" && a.due == day(23) && !a.isImportant)
    #expect(QuickAdd("Pay rent next month", now: mon).due == day(1, 12))
    #expect(QuickAdd("Review next week", now: mon).due == day(30))
    #expect(QuickAdd("Standup on Monday", now: mon).due == day(30))   // the next one, not today
    #expect(QuickAdd("Standup on Monday", now: mon).title == "Standup")
    let b = QuickAdd("tomorrow file taxes star", now: mon)
    #expect(b.title == "file taxes" && b.due == day(24) && b.isImportant)
    #expect(QuickAdd("Read today's paper", now: mon).due == nil)
    #expect(QuickAdd("Starting priorities", now: mon).isImportant == false)
    let c = QuickAdd("Plan Friday party", now: mon, ignoring: ["friday"])
    #expect(c.due == nil && c.title == "Plan Friday party")
}

@Test func quickAddReadsDates() {
    let cal = Calendar.laes
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 15))!
    func day(_ d: Int, _ m: Int = 12, _ y: Int = 2026) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }
    func due(_ text: String, monthFirst: Bool = true) -> Date? { QuickAdd(text, now: now, monthFirst: monthFirst).due }

    let a = QuickAdd("Call my dad on Dec 24", now: now)
    #expect(a.due == day(24) && a.title == "Call my dad")
    #expect(due("Pay rent December 24th, 2027") == day(24, 12, 2027))
    #expect(due("Pay rent 24 Dec") == day(24))
    #expect(due("Pay rent 24. Dezember") == nil)   // English month names only
    #expect(due("Pay rent 2026-12-24") == day(24))
    #expect(due("Pay rent 12/24") == day(24))
    #expect(due("Pay rent 3/4") == day(4, 3, 2027))   // gone this year: next year's
    #expect(due("Pay rent 3/4", monthFirst: false) == day(3, 4, 2027))
    #expect(due("Pay rent 24/12", monthFirst: true) == day(24))   // only a day can be over 12
    #expect(due("Pay rent 12/24/27") == day(24, 12, 2027))
    #expect(due("Pay rent 24.12.") == day(24))
    #expect(due("Pay rent 24.12.2026") == day(24))
    #expect(due("Pay rent 31/2") == nil)
    #expect(due("Meet at 9.30") == nil)
    #expect(due("Buy 2 apples") == nil)
    #expect(QuickAdd("Prep on Friday for Dec 24", now: now).due == day(24))   // a date wins over a weekday
    #expect(QuickAdd("Pay rent 12/24", now: now, ignoring: ["12/24"]).due == nil)
}

@Test func everyIconDesignHasAnIPhoneIcon() {
    let catalog = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("LaesiOS/Assets.xcassets")
    // Every way to fill the corners by the rules, reached by placing stickers one at a time.
    var designs: Set<String> = [IconDesign(stickers: [:]).code], frontier = [IconDesign(stickers: [:])]
    while let design = frontier.popLast() {
        for sticker in Sticker.allCases where design.corner(of: sticker) == nil {
            for corner in sticker.corners where design.stickers[corner] == nil {
                var next = design
                next.place(sticker, at: corner)
                if designs.insert(next.code).inserted { frontier.append(next) }
            }
        }
    }
    #expect(designs.count == 143)
    for code in designs {
        let design = IconDesign(code: code)!
        #expect(design.code == code)
        let icon = catalog.appendingPathComponent("\(design.iconName ?? "AppIcon").appiconset/icon.png")
        #expect(FileManager.default.fileExists(atPath: icon.path), "no icon for \(code)")
    }
}

@Test func placingAStickerSwapsAndKeepsOneTilde() {
    var design = IconDesign.standard
    design.place(.page, at: .bottomLeft, from: .topRight)   // onto the tick: they swap
    #expect(design.stickers[.bottomLeft] == .page && design.stickers[.topRight] == .tick)
    design.place(.whiteTilde, at: .bottomRight)   // replaces the name and takes the yellow tilde away
    #expect(design.stickers[.bottomRight] == .whiteTilde && design.stickers[.topLeft] == nil)
    #expect(IconDesign(code: "ynl") == nil)   // a design saved before corners
}

@Test func aRedactedMeetingKeepsOnlyItsTime() {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    var event = CalendarEvent(id: "e", title: "Doctor", start: start, end: start + 3600, location: "Clinic",
                              categories: ["Private"], response: .accepted, isPrivate: true, isOnlineMeeting: true,
                              webLink: URL(string: "https://outlook.office.com/e"), attendees: ["Dr. A"], joinURL: URL(string: "https://teams.microsoft.com/j"))
    event = event.redacted
    #expect(event.isRedacted && event.start == start && event.end == start + 3600 && event.response == .accepted)
    #expect(event.title.isEmpty && event.location == nil && event.categories.isEmpty && event.attendees.isEmpty)
    #expect(event.webLink == nil && event.joinURL == nil && !event.isOnlineMeeting && !event.isOwn)
}

@Test func meetingSearchMatchesTitlePlaceAndPeople() {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let event = CalendarEvent(id: "e", title: "1:1 Julian / Peter", start: start, end: start + 1800, location: "Café Müller",
                              attendees: ["Peter Schmidt", "Ana Lópes"])
    #expect(event.matches("") && event.matches("peter 1:1") && event.matches("cafe muller") && event.matches("ana lopes"))
    #expect(!event.matches("peter budget"))
}

@Test func toDoAlertsCountTodayAndOverdue() {
    let calendar = Calendar.laes, today = calendar.startOfDay(for: .now)
    let day = { calendar.date(byAdding: .day, value: $0, to: today)! }
    let tasks = [day(-2), day(0), day(0), day(1), nil].enumerated().map { TodoTask(id: "\($0)", title: "t", listName: "L", due: $1) }
    #expect(TodoAlerts.count(tasks, on: today) == (today: 2, overdue: 1))
    #expect(TodoAlerts.count(tasks, on: day(1)) == (today: 1, overdue: 3))   // tomorrow, today's are overdue too
    #expect(TodoAlerts.summary((today: 2, overdue: 1)) == "2 to-dos due today, 1 overdue")
    #expect(TodoAlerts.summary((today: 1, overdue: 0)) == "1 to-do due today")
    #expect(TodoAlerts.summary((today: 0, overdue: 3)) == "3 to-dos are overdue")
}
