import Foundation
import Testing
@testable import Laes

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return c
}()
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

@Test func snapshotKeepsTodayTomorrowAndOverdue() {
    let now = at(26, 9)
    let events = [
        CalendarEvent(id: "today", title: "Standup", start: at(26, 10), end: at(26, 10, 15)),
        CalendarEvent(id: "tomorrow", title: "Review", start: at(27, 14), end: at(27, 15)),
        CalendarEvent(id: "later", title: "Offsite", start: at(28, 9), end: at(28, 17)),
        CalendarEvent(id: "cancelled", title: "Gone", start: at(26, 11), end: at(26, 12), isCancelled: true),
        CalendarEvent(id: "declined", title: "No", start: at(26, 12), end: at(26, 13), response: .declined),
        CalendarEvent(id: "allday", title: "Holiday", start: at(26, 0), end: at(27, 0), isAllDay: true),
    ]
    let tasks = [
        TodoTask(id: "overdue", title: "Invoice", listName: "Work", due: at(20, 0)),
        TodoTask(id: "due", title: "Call", listName: "Home", due: at(26, 0), isImportant: true),
        TodoTask(id: "tomorrow", title: "Train", listName: "Home", due: at(27, 0)),
        TodoTask(id: "later", title: "Taxes", listName: "Home", due: at(28, 0)),
        TodoTask(id: "undated", title: "Someday", listName: "Home"),
    ]
    let s = TodaySnapshot.make(tasks: tasks, events: events, now: now, calendar: cal)
    #expect(s.meetings.map(\.id) == ["allday", "today", "tomorrow"])
    #expect(s.todos.map(\.id) == ["overdue", "due", "tomorrow"])
    #expect(s.todos[1].isImportant && s.todos[1].listName == "Home")
    #expect(s.isSignedIn && s.generated == now)
}

@Test func entriesAdvanceThroughTheDay() {
    let snapshot = TodaySnapshot(generated: at(26, 9), isSignedIn: true, meetings: [
        .init(id: "a", title: "Standup", start: at(26, 10), end: at(26, 10, 30)),
        .init(id: "b", title: "Review", start: at(26, 14), end: at(26, 15)),
        .init(id: "c", title: "Tomorrow", start: at(27, 9), end: at(27, 10)),
    ], todos: [
        .init(id: "x", title: "Overdue", due: at(25, 0), listName: "Work"),
        .init(id: "y", title: "Today", due: at(26, 0), listName: "Work"),
        .init(id: "z", title: "Tomorrow", due: at(27, 0), listName: "Work"),
    ])
    let list = entries(from: snapshot, now: at(26, 9), calendar: cal)
    #expect(list.map(\.date) == [at(26, 9), at(26, 10), at(26, 10, 30), at(26, 11).addingTimeInterval(1), at(26, 14), at(26, 15), at(27, 0)])

    let first = list[0]
    #expect(first.next?.id == "a" && !first.isNow(first.next!))
    #expect(first.todos.map(\.id) == ["x", "y"] && first.overdue == 1 && !first.isStale)
    #expect(list[1].next?.id == "a" && list[1].isNow(list[1].next!))   // running: "Now"
    #expect(list[2].next?.id == "b")                                    // the standup is over
    #expect(list[3].isStale)                                            // more than 2 hours old: "as of 09:00"
    #expect(list[5].next == nil)                                        // no more meetings today
    let midnight = list[6]                                              // tomorrow takes over
    #expect(midnight.next?.id == "c")
    #expect(midnight.todos.map(\.id) == ["x", "y", "z"] && midnight.overdue == 2)
}

@Test func signedOutHasNothingToShow() {
    let list = entries(from: nil, now: at(26, 9), calendar: cal)
    #expect(list.map(\.date) == [at(26, 9), at(27, 0)])
    #expect(list.allSatisfy { !$0.isSignedIn && $0.meetings.isEmpty && $0.todos.isEmpty })
}

@Test func deepLinksRoundTrip() {
    let id = "AAMkAGI2T/x+y=="
    #expect(DeepLink(DeepLink.task(id).url) == .task(id))
    #expect(DeepLink(DeepLink.event(id).url) == .event(id))
    #expect(DeepLink(DeepLink.calendar.url) == .calendar)
    #expect(DeepLink(URL(string: "laes://tasks")!) == .tasks)
    #expect(DeepLink(URL(string: "https://laes.app/task/1")!) == nil)
}

@Test func snapshotFileRoundTrips() {
    TodaySnapshot.url = FileManager.default.temporaryDirectory.appending(path: "today-\(UUID().uuidString).json")
    let s = TodaySnapshot.sample(now: at(26, 9), calendar: cal)
    s.write()
    #expect(TodaySnapshot.read() == s)
    TodaySnapshot.remove()
    #expect(TodaySnapshot.read() == nil)
}

@Test func meetingLinksAreKeptOnlyForTheWeb() {
    let events = [
        CalendarEvent(id: "teams", title: "Sync", start: at(26, 10), end: at(26, 11), joinURL: URL(string: "https://teams.microsoft.com/l/1")),
        CalendarEvent(id: "other", title: "Call", start: at(26, 12), end: at(26, 13), joinURL: URL(string: "tel:+491234")),
    ]
    let s = TodaySnapshot.make(tasks: [], events: events, now: at(26, 9), calendar: cal)
    #expect(s.meetings.map(\.joinURL) == [URL(string: "https://teams.microsoft.com/l/1"), nil])
    let link = URL(string: "https://teams.microsoft.com/l/meetup-join/19%3Ameeting_x%40thread.v2/0?context=%7B%22Tid%22%7D")!
    #expect(DeepLink(DeepLink.join(link).url) == .join(link))
    #expect(DeepLink(URL(string: "laes://join/javascript%3Aalert(1)")!) == nil)
}

@Test func liveActivitiesCoverTheNextTimedMeetingsNotYetOver() {
    let meeting = { (id: String, start: Date, end: Date, allDay: Bool) in
        TodaySnapshot.Meeting(id: id, title: id, start: start, end: end, isAllDay: allDay)
    }
    let meetings = [
        meeting("later", at(26, 15), at(26, 16), false),
        meeting("over", at(26, 8), at(26, 9), false),
        meeting("now", at(26, 9), at(26, 10), false),
        meeting("allday", at(26, 0), at(27, 0), true),
        meeting("next", at(26, 11), at(26, 12), false),
        meeting("tomorrow", at(27, 9), at(27, 10), false),
        meeting("tomorrow2", at(27, 11), at(27, 12), false),
    ]
    #expect(MeetingActivity.upcoming(meetings, now: at(26, 9, 30)).map(\.id) == ["now", "next", "later", "tomorrow"])
}
