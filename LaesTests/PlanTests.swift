import Foundation
import Testing
@testable import Laes

private let cal = Calendar.laes
private let today = cal.startOfDay(for: cal.date(from: DateComponents(year: 2026, month: 11, day: 25))!)
private func at(_ hour: Double, day: Int = 0) -> Date { cal.date(byAdding: .day, value: day, to: today)!.addingTimeInterval(hour * 3600) }
private func meeting(_ start: Double, _ end: Double, _ title: String = "Meeting", showAs: ShowAs = .busy, cancelled: Bool = false,
                     declined: Bool = false, allDay: Bool = false, own: Bool = false) -> CalendarEvent {
    CalendarEvent(id: UUID().uuidString, title: title, start: at(start), end: at(end), isAllDay: allDay, categories: own ? [ownCategory] : [],
                  showAs: showAs, response: declined ? .declined : .none, isCancelled: cancelled)
}
private func task(_ id: String, due: Int = 0, important: Bool = false) -> TodoTask {
    TodoTask(id: id, title: "Task \(id)", listName: "Work", due: at(0, day: due), isImportant: important)
}
private func spans(_ gaps: [DateInterval]) -> [[Double]] { gaps.map { [$0.start, $0.end].map { $0.timeIntervalSince(today) / 3600 } } }

@Test func gapsMergeOverlapsAndIgnoreFreeTime() {
    let events = [meeting(9, 10), meeting(9.5, 11), meeting(13, 14, showAs: .free), meeting(14, 15, cancelled: true),
                  meeting(15, 16, declined: true), meeting(0, 24, allDay: true), meeting(16, 17)]
    #expect(spans(freeGaps(events: events, from: at(8), to: at(18))) == [[8, 9], [11, 16], [17, 18]])
}

@Test func gapsStartOnTheNextQuarterAndDropShortOnes() {
    #expect(spans(freeGaps(events: [], from: at(9 + 7.0 / 60), to: at(10))) == [[9.25, 10]])
    #expect(spans(freeGaps(events: [], from: at(9.25), to: at(10))) == [[9.25, 10]])
    #expect(spans(freeGaps(events: [meeting(9.25, 10), meeting(10.2, 11)], from: at(9), to: at(11.5))) == [[9, 9.25], [11, 11.5]])
    #expect(freeGaps(events: [meeting(8, 12)], from: at(9), to: at(11)).isEmpty)
}

@Test func planPlacesOverdueThenImportantFirstFit() {
    let gaps = [DateInterval(start: at(9), end: at(9.5)), DateInterval(start: at(11), end: at(13))]
    let tasks = [task("a"), task("b", important: true), task("c", due: -2), task("d")]
    let plan = planDay(tasks: tasks, durations: ["b": 60, "d": 120, "c": 7], gaps: gaps, now: at(8))
    // c (overdue, rounded to 15) takes 9:00; b (important, an hour) and a fit only after 11; d (two hours) nowhere.
    #expect(plan.blocks.map(\.id) == ["c", "b", "a"])
    #expect(plan.blocks.map(\.start) == [at(9), at(11), at(12)])
    #expect(plan.blocks.map(\.minutes) == [15, 60, 30])
    #expect(plan.leftOver.map(\.id) == ["d"])
    for (a, b) in zip(plan.blocks, plan.blocks.dropFirst()) { #expect(a.end <= b.start) }
    #expect(plan.blocks.allSatisfy { block in gaps.contains { $0.start <= block.start && block.end <= $0.end } })
}

@Test func planDurationsRoundAndClamp() {
    #expect([nil, 0, 7, 22, 40, 300].map(planMinutes) == [30, 15, 15, 15, 45, 120])
}

@Test func planSkipsTasksAlreadyBlockedToday() {
    let tasks = [task("a"), task("b"), task("c", due: 1), task("d", due: -1)]
    let inputs = planInputs(tasks: tasks, events: [meeting(9, 9.5, "Task a", own: true), meeting(10, 11, "Task b")],
                            now: at(8.9), firstHour: 7, lastHour: 12)
    #expect(inputs.tasks.map(\.id) == ["b", "d"])   // a is blocked; c is due tomorrow; a meeting not made here blocks nothing
    #expect(spans(inputs.gaps) == [[9.5, 10], [11, 12]])
}

private let weekly = CalendarEvent(id: "w4", title: "Weekly Budget", start: at(10), end: at(11), attendees: ["Ana Lopez"])
private func linkedNote(_ name: String, _ text: String, to id: String, _ title: String, _ start: Date) -> Note {
    var note = Note(name: name, text: text)
    note.link(to: CalendarEvent(id: id, title: title, start: start, end: start.addingTimeInterval(3600)))
    return note
}

@Test func prepGathersLinkedRecurringAndMentions() {
    let notes = [
        linkedNote("now.md", "# Agenda\n\nTalk about hiring.", to: "w4", "Weekly Budget", at(10)),
        linkedNote("w1.md", "# Week 1\n\nOld.", to: "w1", "Weekly Budget", at(10, day: -21)),
        linkedNote("w2.md", "# Week 2\n\nDecided 40k.", to: "w2", "weekly budget", at(10, day: -14)),
        linkedNote("w3.md", "# Week 3\n\nOpen: Q2 tiers.", to: "w3", "Weekly Budget", at(10, day: -7)),
        linkedNote("other.md", "# Standup\n\nNothing.", to: "s1", "Standup", at(9, day: -1)),
        Note(name: "ana.md", text: "# Call notes\n\nAna Lopez wants the forecast."),
    ]
    let tasks = [TodoTask(id: "t1", title: "Send budget forecast", listName: "Work"), TodoTask(id: "t2", title: "Buy milk", listName: "Home")]
    let ids = prepItems(for: weekly, in: AskSources(tasks: tasks, notes: notes), now: at(8)).map(\.hit.id)
    #expect(Array(ids.prefix(3)) == ["note:now.md", "note:w3.md", "note:w2.md"])   // its own, then the newest two before it
    #expect(Set(ids) == ["note:now.md", "note:w3.md", "note:w2.md", "note:ana.md", "task:t1"])
    #expect(ids.count == Set(ids).count)
    #expect(prepKeywords(weekly) == ["Budget", "Ana Lopez"])
}

@Test func prepReadsOnlyWhatIsVisible() {
    // With the private group hidden, the store's sources leave the private note and list out; prep never adds them back.
    let visible = AskSources(tasks: [], notes: [Note(name: "a.md", text: "# Groceries\n\nMilk.")])
    #expect(prepItems(for: weekly, in: visible, now: at(8)).isEmpty)
    let redacted = CalendarEvent(id: "w4", title: "", start: at(10), end: at(11), isRedacted: true)
    #expect(prepKeywords(redacted).isEmpty)
}
