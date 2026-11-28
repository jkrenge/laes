import Testing
import Foundation
@testable import Laes

private let cal = Calendar.laes
private func at(_ d: Int, _ h: Int = 0, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))! }
private let time = Date.FormatStyle(date: .omitted, time: .shortened)

@Test func todayIntentSaysNextMeetingAndToDos() {
    let now = at(23, 9)
    let tasks = [TodoTask(id: "1", title: "A", listName: "Tasks", due: at(23)), TodoTask(id: "2", title: "B", listName: "Tasks", due: at(23)),
                 TodoTask(id: "3", title: "C", listName: "Tasks", due: at(23)), TodoTask(id: "4", title: "D", listName: "Tasks", due: at(20)),
                 TodoTask(id: "5", title: "E", listName: "Tasks", due: at(24))]
    let events = [CalendarEvent(id: "s", title: "Standup", start: at(23, 10, 30), end: at(23, 11)),
                  CalendarEvent(id: "r", title: "Review", start: at(23, 14), end: at(23, 15)),
                  CalendarEvent(id: "p", title: "Planning", start: at(23, 16), end: at(23, 17)),
                  CalendarEvent(id: "e", title: "Ended", start: at(23, 7), end: at(23, 8))]
    #expect(IntentText.today(isSignedIn: true, tasks: tasks, events: events, now: now, calendar: cal)
            == "Standup at \(at(23, 10, 30).formatted(time)), then 2 more meetings. 3 to-dos due today, 1 overdue.")
    #expect(IntentText.today(isSignedIn: true, tasks: [], events: Array(events.prefix(1)), now: at(23, 10, 45), calendar: cal)
            == "Standup now, until \(at(23, 11).formatted(time)). Nothing due.")
    #expect(IntentText.today(isSignedIn: true, tasks: [], events: events, now: at(23, 18), calendar: cal) == "No more meetings today. Nothing due.")
    #expect(IntentText.today(isSignedIn: false, tasks: tasks, events: events, now: now, calendar: cal) == "Open lães to sign in.")
}

@Test func addTaskIntentNamesTheDay() {
    let now = at(23, 9)
    #expect(IntentText.added("Call mom", due: nil, now: now, calendar: cal) == "Added “Call mom”")
    #expect(IntentText.added("Call mom", due: at(23), now: now, calendar: cal) == "Added “Call mom” for today")
    #expect(IntentText.added("Call mom", due: at(24), now: now, calendar: cal) == "Added “Call mom” for tomorrow")
    let quick = QuickAdd("Call mom on Friday", now: now, calendar: cal)
    #expect(quick.title == "Call mom" && quick.due != nil)
}

@Test func meetingReminderGetsJoinOnlyWithAWebLink() {
    let note = Note(name: "a.md", text: "# Prep")
    var event = CalendarEvent(id: "m", title: "Sync", start: at(23, 10), end: at(23, 11))
    #expect(NoteReminders.content(for: event, notes: [note]).categoryIdentifier.isEmpty)
    event.joinURL = URL(string: "https://teams.microsoft.com/l/meetup-join/x")
    let content = NoteReminders.content(for: event, notes: [note])
    #expect(content.categoryIdentifier == NoteReminders.joinCategory)
    #expect(content.userInfo["join"] as? String == "https://teams.microsoft.com/l/meetup-join/x")
    #expect(content.userInfo["note"] as? String == "a.md")
    event.joinURL = URL(string: "msteams://x")
    #expect(NoteReminders.content(for: event, notes: [note]).userInfo["join"] == nil)
}
