import Testing
import Foundation
@testable import Laes

private let cal = Calendar.laes
private let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 15))!   // a Monday, 15:00
private func day(_ d: Int, _ m: Int = 11, _ y: Int = 2026) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }
private let lists = [TaskList(id: "inbox", name: "Tasks", isDefault: true), TaskList(id: "fin", name: "Finance"),
                     TaskList(id: "shop", name: "Groceries"), TaskList(id: "flag", name: "Flagged Emails", isFlagged: true)]
private func read(_ text: String) -> Capture { Capture(text, lists: lists, now: now, calendar: cal) }

@Test func captureReadsDays() {
    #expect(read("Pay rent today").day == day(23))
    #expect(read("Pay rent tomorrow").day == day(24))
    #expect(read("Pay rent on Friday").day == day(27))
    #expect(read("Pay rent on Monday").day == day(30))   // the next one, not today
    #expect(read("Pay rent next week").day == day(30))
    #expect(read("Pay rent on 12 Dec").day == day(12, 12))
    #expect(read("Pay rent December 3rd").day == day(3, 12))
    #expect(read("Pay rent on 1 Nov").day == day(1, 11, 2027))   // gone this year: next year's
    #expect(read("Pay rent 5 jan 2028").day == day(5, 1, 2028))
    #expect(read("Pay rent").day == nil)
    #expect(read("Pay rent 12/24").day == day(24, 12))
    let call = read("Call my Dad on Dec 24 at 3pm")
    #expect(call.day == day(24, 12) && call.time == 15 * 60 && call.title == "Call my Dad")
}

@Test func captureReadsTimesAndLengths() {
    #expect(read("Call Anna at 3pm").time == 15 * 60)
    #expect(read("Call Anna 9:30 am").time == 9 * 60 + 30)
    #expect(read("Call Anna 15:00").time == 15 * 60)
    #expect(read("Call Anna at 9").time == 9 * 60)
    #expect(read("Call Anna at 3").time == 15 * 60)   // a bare small hour is the afternoon
    #expect(read("Lunch with Ben at noon").time == 12 * 60)
    #expect(read("Meeting with Ben at 10 for 30 min").minutes == 30)
    #expect(read("Meeting with Ben at 10 1h").minutes == 60)
    #expect(read("Meeting with Ben at 10 for 1.5 hours").minutes == 90)
}

@Test func captureReadsRepeats() {
    let a = read("review invoices every Thursday")
    #expect(a.repeats == RepeatRule(unit: .weekly) && a.day == day(26) && a.title == "Review invoices")
    #expect(read("Standup every Monday").day == day(23))   // a repeat may start today
    #expect(read("water plants daily").repeats == RepeatRule(unit: .daily))
    #expect(read("water plants daily").day == day(23))   // a repeat needs a day
    #expect(read("Report weekly").repeats == RepeatRule(unit: .weekly))
    #expect(read("Pay rent every month").repeats == RepeatRule(unit: .monthly))
    #expect(read("Backup every 2 weeks").repeats == RepeatRule(unit: .weekly, interval: 2))
    #expect(read("Backup every other day").repeats == RepeatRule(unit: .daily, interval: 2))
    #expect(read("Gym on weekdays").repeats == RepeatRule(unit: .weekdays))
    let b = read("Yoga on Wednesdays")
    #expect(b.repeats == RepeatRule(unit: .weekly) && b.day == day(25) && b.title == "Yoga")
}

@Test func captureTellsTheKind() {
    let meeting = read("Call with Anna tomorrow at 3pm for 30 min")
    #expect(meeting.kind == .meeting && meeting.title == "Call with Anna" && meeting.minutes == 30)
    #expect(meeting.start(now: now) == cal.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 15)))
    #expect(read("Meeting about budget at 10").kind == .meeting)
    #expect(read("Call Anna").kind == .task)   // no time: a task
    #expect(read("Buy milk at 5pm").kind == .task)   // a time, but no meeting words
    #expect(read("Buy milk at 5pm").time == 17 * 60)   // its reminder
    #expect(read("Meeting with Ben at 10").start(now: now) == cal.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 10)))   // gone today
    let note = read("Notes on pricing: per seat, annual discount")
    #expect(note.kind == .note && note.title == "Pricing" && note.body == "per seat, annual discount")
    #expect(read("note: call the bank tomorrow").kind == .note)
    #expect(read("note: call the bank tomorrow").day == nil)   // a note has no day
    #expect(read("Note the date").kind == .task)
}

@Test func capturePicksAList() {
    #expect(read("Buy milk").listID == "inbox")
    let a = read("Buy milk to Groceries tomorrow")
    #expect(a.listID == "shop" && a.title == "Buy milk" && a.day == day(24))
    #expect(read("Invoices #finance").listID == "fin")
    #expect(read("Invoices #finance").title == "Invoices")
    let b = read("Ask Finance about the budget")   // named only: picked, and kept in the title
    #expect(b.listID == "fin" && b.title == "Ask Finance about the budget")
    #expect(read("Check flagged emails").listID == "inbox")   // never Flagged Emails
    #expect(read("Meeting with Finance at 3pm").listID == nil)
    let crm = Capture("call dad on dec 24 in CRM list with yearly repeat", lists: lists + [TaskList(id: "crm", name: "👥 CRM")], now: now, calendar: cal)
    #expect(crm.listID == "crm" && crm.repeats == RepeatRule(unit: .yearly) && crm.day == day(24, 12))
}

@Test func captureTidiesTheTitle() {
    #expect(read("lunch next Friday").title == "Lunch")
    #expect(read("file taxes tomorrow star").title == "File taxes")
    #expect(read("file taxes tomorrow star").isImportant)
    #expect(read("  tomorrow  ").title == "tomorrow")   // nothing left: the words as typed
    #expect(read("Read today's paper").title == "Read today's paper")
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Test func modelPicksAListWithAnIcon() {
    let crmLists = lists + [TaskList(id: "crm", name: "👥 CRM")]
    let made = GeneratedCapture(kind: "task", title: "Call dad", list: "CRM", date: nil, time: nil, repeats: "yearly", minutes: nil, body: nil)
    let refined = Capture("call dad", lists: crmLists, now: now, calendar: cal).refined(by: made, lists: crmLists, now: now, calendar: cal)
    #expect(refined.listID == "crm" && refined.title == "Call dad" && refined.repeats == RepeatRule(unit: .yearly))
}
#endif
