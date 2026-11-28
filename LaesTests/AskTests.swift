import Foundation
import Testing
@testable import Laes

private let cal = Calendar.current
private let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 12))!
private func day(_ offset: Int, _ hour: Int = 0) -> Date {
    cal.date(byAdding: .hour, value: hour, to: cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now))!)!
}
private func event(_ id: String, _ title: String, _ start: Date, redacted: Bool = false) -> CalendarEvent {
    CalendarEvent(id: id, title: title, start: start, end: start.addingTimeInterval(3600), attendees: ["Ana"], isRedacted: redacted)
}
private let sources = AskSources(
    tasks: [TodoTask(id: "t1", title: "Review budget draft", listName: "Work", due: day(1)),
            TodoTask(id: "t2", title: "Renew parking permit", listName: "Personal", due: day(0)),
            TodoTask(id: "t3", title: "Pay rent", listName: "Personal", due: day(2))],   // the midnight that ends tomorrow
    completed: [TodoTask(id: "d1", title: "Draft budget questions", listName: "Work", completed: day(-2, 9))],
    notes: [Note(name: "Budget.md", text: "# Budget\n\nWe agreed the **budget** is 40k for Q1.", modified: day(-1, 15))],
    events: [event("e1", "Budget review", day(1, 10)), event("e2", "Weekly sync", day(0, 9)),
             event("e3", "Doctor budget", day(1, 14), redacted: true), event("e4", "Pricing workshop", day(8, 11))])

private func ids(_ plan: AskPlan) -> [String] { askRetrieve(plan, in: sources, now: now).map(\.hit.id) }

@Test func askFindsEachKeywordOnceAcrossKinds() {
    let found = ids(AskPlan(keywords: ["budget", "budgte"]))   // the typo finds the same items again
    #expect(Set(found) == ["task:t1", "task:d1", "note:Budget.md", "event:e1"])
    #expect(found.count == Set(found).count)
    #expect(ids(AskPlan(keywords: ["budget"], kinds: [.notes])) == ["note:Budget.md"])
    #expect(askRetrieve(AskPlan(keywords: ["budget"]), in: sources, now: now).first { $0.hit.id == "note:Budget.md" }?.body.contains("40k") == true)
}

@Test func askKeepsToTheTimeAskedAbout() {
    #expect(Set(ids(AskPlan(keywords: ["budget"], range: .tomorrow))) == ["task:t1", "event:e1"])
    #expect(ids(AskPlan(keywords: ["budget"], start: day(-2), end: day(-1))).sorted() == ["note:Budget.md", "task:d1"])
    // No keywords: what that time holds, in order. A private meeting's stand-in never shows.
    #expect(ids(AskPlan(range: .tomorrow)) == ["task:t1", "event:e1"])   // not t3, due at the next midnight
    #expect(ids(AskPlan(start: day(1), end: day(1))) == ["task:t1", "event:e1"])
    #expect(ids(AskPlan(keywords: ["doctor"])).isEmpty)
    #expect(ids(AskPlan()).isEmpty)
    let explicit = AskPlan(start: day(1), end: day(2)).interval(now: now)
    #expect(explicit == DateInterval(start: day(1), end: day(3)))
}

@Test func askPacksNumberedLinesWithinBudget() {
    let items = askRetrieve(AskPlan(keywords: ["budget"]), in: sources, now: now)
    let all = askPack(items, tokens: 4000)
    #expect(all.items.count == items.count)
    #expect(all.text.split(separator: "\n").enumerated().allSatisfy { $1.hasPrefix("[\($0 + 1)] ") })
    let small = askPack(items, tokens: 40)
    #expect(small.text.count <= 120 && !small.items.isEmpty && small.items.count < items.count)
    #expect(askPack(items, tokens: 0).items.isEmpty)
    #expect(askCitations("Tomorrow [2], and [1, 3]; again [2].") == [2, 1, 3])
}

@Test func askPackGivesTheBestItemsTheirTextWithinBudget() {
    let long = String(repeating: "filler words here. ", count: 200) + "The parking spot is P3." + String(repeating: " more text", count: 200)
    let note = Note(name: "Long.md", text: "# Office\n\n" + long, modified: day(-1))
    let items = [askItem(NoteHit(note: note, score: 1, snippet: ""), keywords: ["parking"], now: now)]
        + (1...30).map { askItem(TodoTask(id: "x\($0)", title: "Task \($0)", listName: "Work", notes: String(repeating: "n", count: 500)), now: now) }
    for tokens in [0, 30, 200, 1000, 5000] {
        let packed = askPack(items, tokens: tokens)
        #expect(packed.text.count <= tokens * 3, "\(tokens)")
        #expect(packed.items.map(\.hit.id) == items.prefix(packed.items.count).map(\.hit.id))
    }
    let packed = askPack(items, tokens: 2000)
    let lines = packed.text.split(separator: "\n")
    #expect(lines[0].contains("P3") && lines[0].count > 1000)   // the best note, around its match
    #expect(packed.items.count > 10)   // and the rest still in, with a snippet
    #expect(lines[5].count < 300)
}

@Test func askDatesReadNaturally() {
    #expect(askDay(day(1, 14), time: true, now: now).hasSuffix("(tomorrow), 14:00"))
    #expect(!askDay(day(3), now: now).contains("2026") && !askDay(day(3), now: now).contains("("))
    #expect(askToday(now).hasPrefix("Wednesday 25 November 2026"))
    #expect(askItem(event("e", "Sync", day(1, 14)), now: now).line.contains("(tomorrow), 14:00–15:00"))
}

@Test func askSkipsPlanningForATimeAlone() {
    #expect(AskPlan.quick("What is happening tomorrow?") == AskPlan(range: .tomorrow))
    #expect(AskPlan.quick("what's on my plate this week") == AskPlan(range: .thisWeek))
    #expect(AskPlan.quick("Meetings next week") == AskPlan(range: .nextWeek, kinds: [.meetings]))
    #expect(AskPlan.quick("Which tasks are due today?") == AskPlan(range: .today, kinds: [.tasks]))
    #expect(AskPlan.quick("When is the budget review tomorrow?") == nil)   // a topic: the model plans
    #expect(AskPlan.quick("What did I finish lately?") == nil)
    #expect(AskPlan.quick("today or tomorrow") == nil)
}

@Test func askMarkersBecomeLinks() {
    let titles = ["Weekly Movie Night", "Right of Withdrawal", "Budget*draft"]
    #expect(askMarkdown("Tomorrow you have [1] at 14:30.", titles: titles) == "Tomorrow you have [Weekly Movie Night](laes-ask:1) at 14:30.")
    // The title already written: linked where it stands, not twice.
    #expect(askMarkdown("Weekly Movie Night [1] at 14:30.", titles: titles) == "[Weekly Movie Night](laes-ask:1) at 14:30.")
    #expect(askMarkdown("- “weekly movie night” meeting [1]", titles: titles) == "- “[weekly movie night](laes-ask:1)” meeting")
    #expect(askMarkdown("Due: [2, 3] and [9].", titles: titles) == "Due: [Right of Withdrawal](laes-ask:2), [Budget\\*draft](laes-ask:3) and.")
    // Streaming: a marker cut off at the end doesn't show.
    #expect(askMarkdown("You have [1] and [", titles: titles) == "You have [Weekly Movie Night](laes-ask:1) and ")
    #expect(askMarkdown("You have [1", titles: titles) == "You have ")
    #expect(askMarkdown("Plain [2].", titles: titles, links: false) == "Plain Right of Withdrawal.")
    // Rendered, each is a link with its number.
    let rendered = renderMarkdown(askMarkdown("- **[1]** tomorrow", titles: titles))
    #expect(String(rendered.characters) == "• Weekly Movie Night tomorrow")
    #expect(rendered.runs.compactMap(\.link) == [URL(string: "laes-ask:1")!])
}
