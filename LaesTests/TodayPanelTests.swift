import Testing
import Foundation
@testable import Laes

@Test func todayPanelListsDueTasksAndMeetingsLeftToday() {
    let cal = Calendar.laes
    func at(_ d: Int, _ h: Int = 0, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))! }
    let now = at(23, 14)
    func task(_ title: String, _ due: Date?) -> TodoTask { TodoTask(id: title, title: title, listName: "Tasks", due: due) }
    func event(_ title: String, _ start: Date, _ end: Date, _ change: (inout CalendarEvent) -> Void = { _ in }) -> CalendarEvent {
        var e = CalendarEvent(id: title, title: title, start: start, end: end)
        change(&e)
        return e
    }
    let tasks = [task("Today", at(23)), task("Last week", at(16)), task("Tomorrow", at(24)), task("No date", nil), task("Yesterday", at(22))]
    let events = [
        event("Later", at(23, 16), at(23, 17)),
        event("Running", at(23, 13, 30), at(23, 14, 30)),
        event("Ended", at(23, 9), at(23, 10)),
        event("Soon", at(23, 15), at(23, 15, 30)),
        event("All day", at(23), at(24)) { $0.isAllDay = true },
        event("Cancelled", at(23, 18), at(23, 19)) { $0.isCancelled = true },
        event("Declined", at(23, 18), at(23, 19)) { $0.response = .declined },
        event("Tomorrow", at(24, 9), at(24, 10)),
    ]
    let model = TodayPanelModel.make(tasks: tasks, events: events, now: now, calendar: cal)
    #expect(model.overdue.map(\.title) == ["Last week", "Yesterday"])   // oldest first
    #expect(model.today.map(\.title) == ["Today"])
    #expect(model.running.map(\.title) == ["Running"])
    #expect(model.later.map(\.title) == ["Soon", "Later"])
}

@MainActor private func at(_ h: Int, _ m: Int = 0) -> Date {
    Calendar.laes.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: h, minute: m))!
}
@MainActor private func meeting(_ title: String, _ start: Date, _ end: Date) -> CalendarEvent {
    CalendarEvent(id: title, title: title, start: start, end: end)
}

@Test func timelineRunsFromTheQuarterHourToTheLastMeetingWithGapsBetweenAndAfter() {
    let now = at(10, 22)
    let t = TodayTimeline(meetings: [meeting("Running", at(9, 30), at(10, 30)), meeting("Standup", at(11), at(11, 15)),
                                     meeting("Review", at(11, 20), at(12, 50))], now: now, lastHour: 20)
    #expect(t.start == at(10, 15))
    #expect(t.end == at(12, 50))
    #expect(t.gaps.map(\.start) == [at(10, 30), at(11, 15)])
    #expect(t.gaps.map(\.minutes) == [30, 5])
    #expect(t.freeFrom == at(12, 50))
    #expect(t.hours.map(\.hour) == [11, 12])
    // The running meeting is cut off at the top of the strip.
    let running = t.blocks[0]
    #expect(running.isRunning && running.isCutOff && running.top == 0)
    #expect(t.blocks[1...].allSatisfy { !$0.isRunning && !$0.isCutOff })
    #expect(t.nowY > 0 && t.nowY < running.height)
    #expect(t.height <= 300)
}

@Test func timelineFreeTextReadsInHoursAndMinutes() {
    #expect(freeText(minutes: 45) == "45 min free")
    #expect(freeText(minutes: 90) == "1 h 30 min free")
    #expect(freeText(minutes: 120) == "2 h free")
}

@Test func timelinePlacesOverlapsSideBySide() {
    let t = TodayTimeline(meetings: [meeting("A", at(11), at(12)), meeting("B", at(11, 30), at(12, 30)), meeting("C", at(13), at(14))],
                          now: at(10), lastHour: 20)
    #expect(t.blocks.map(\.column) == [0, 1, 0])
    #expect(t.blocks.map(\.columns) == [2, 2, 1])
    #expect(t.gaps.map(\.minutes) == [60, 30])   // now to A, and between B and C
}

@Test func timelineShortMeetingsNeverHideTheNextOnesTitle() {
    // Back-to-back five-minute meetings over a long day, so the scale is small.
    let short = (0..<6).map { meeting("S\($0)", at(9, $0 * 5), at(9, $0 * 5 + 5)) }
    let t = TodayTimeline(meetings: short + [meeting("Late", at(9, 35), at(19)), meeting("Side", at(9, 10), at(9, 12))],
                          now: at(9), lastHour: 20)
    #expect(t.blocks.allSatisfy { $0.height >= TodayTimeline.minBlock })
    for a in t.blocks {
        for b in t.blocks where a.event.end <= b.event.start {
            let disjoint = a.column * b.columns >= (b.column + 1) * a.columns || b.column * a.columns >= (a.column + 1) * b.columns
            #expect(disjoint || b.top >= a.top + a.height, "\(a.event.title) covers \(b.event.title)")
        }
    }
    #expect(t.gaps.allSatisfy { $0.height >= 0 })
}

@Test func timelineLabelledGapsGetRoomAndTheRangeIsClamped() {
    let t = TodayTimeline(meetings: [meeting("A", at(8), at(8, 5)), meeting("B", at(8, 20), at(8, 25)), meeting("Evening", at(21), at(22))],
                          now: at(8), lastHour: 20)
    #expect(t.end == at(22))   // past the last shown hour: a meeting runs later
    #expect(t.scale == 28)   // fourteen hours: the smallest scale
    let gap = t.gaps[0]
    #expect(gap.minutes == 15 && gap.height >= TodayTimeline.minGap)
    // At least an hour, but not past the last shown hour.
    #expect(TodayTimeline(meetings: [meeting("Quick", at(10), at(10, 10))], now: at(10), lastHour: 20).end == at(11))
    #expect(TodayTimeline(meetings: [meeting("Quick", at(19, 30), at(19, 40))], now: at(19, 30), lastHour: 20).end == at(20))
    #expect(TodayTimeline(meetings: [meeting("Quick", at(10), at(10, 10))], now: at(10), lastHour: 20).scale == 90)
}
