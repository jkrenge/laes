import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Ask: a question answered on this device from the tasks, notes and meetings the search sees.
// Plan (the model turns the question into a search) → retrieve (ours, below) → answer (the model, from numbered items).

/// What a question is searched for.
struct AskPlan: Equatable {
    enum Range: String, CaseIterable { case none, today, tomorrow, thisWeek, nextWeek, lastWeek, lastMonth }
    enum Kind: String, CaseIterable { case tasks, notes, meetings }
    var keywords: [String] = []
    var range = Range.none
    var start: Date?, end: Date?   // explicit days, the end inclusive; they win over `range`
    var kinds = Set(Kind.allCases)

    /// The time asked about, if any. Weeks as the app's calendar has them.
    func interval(now: Date, calendar: Calendar = .laes) -> DateInterval? {
        if let start {
            let last = calendar.startOfDay(for: max(end ?? start, start))
            return DateInterval(start: calendar.startOfDay(for: start), end: calendar.date(byAdding: .day, value: 1, to: last)!)
        }
        func shifted(_ unit: Calendar.Component, _ by: Int) -> DateInterval? {
            calendar.dateInterval(of: unit, for: calendar.date(byAdding: unit, value: by, to: now)!)
        }
        switch range {
        case .none: return nil
        case .today: return shifted(.day, 0)
        case .tomorrow: return shifted(.day, 1)
        case .thisWeek: return shifted(.weekOfYear, 0)
        case .nextWeek: return shifted(.weekOfYear, 1)
        case .lastWeek: return shifted(.weekOfYear, -1)
        case .lastMonth: return shifted(.month, -1)
        }
    }
}

extension AskPlan {
    /// Words that ask about a time and nothing else: "what is happening tomorrow", "my meetings next week".
    private static let timeOnlyWords: Set<String> = [
        "what", "whats", "what's", "is", "are", "am", "s", "do", "does", "i", "have", "got", "my", "me", "for", "on", "the", "a",
        "any", "anything", "there", "happening", "going", "planned", "coming", "up", "due", "agenda", "schedule", "calendar",
        "show", "list", "tell", "which", "meeting", "meetings", "task", "tasks", "todo", "todos", "to-do", "to-dos", "to", "plate",
    ]

    /// The plan for a question that only names a time, or nil if the model should read the question.
    static func quick(_ question: String) -> AskPlan? {
        let words = question.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && $0 != "'" && $0 != "-" }
        let text = " " + words.joined(separator: " ") + " "
        let ranges: [(String, Range)] = [("tomorrow", .tomorrow), ("today", .today), ("tonight", .today), ("this week", .thisWeek),
                                         ("next week", .nextWeek), ("last week", .lastWeek), ("last month", .lastMonth)]
        let named = ranges.filter { text.contains(" \($0.0) ") }
        guard named.count == 1, let (phrase, range) = named.first else { return nil }
        let rest = text.replacingOccurrences(of: " \(phrase) ", with: " ").split(separator: " ").map(String.init)
        guard rest.allSatisfy(timeOnlyWords.contains) else { return nil }
        let meetings = rest.contains { ["meeting", "meetings", "calendar"].contains($0) }
        let tasks = rest.contains { ["task", "tasks", "todo", "todos", "to-do", "to-dos", "due"].contains($0) }
        return AskPlan(range: range, kinds: meetings == tasks ? Set(Kind.allCases) : meetings ? [.meetings] : [.tasks])
    }
}

/// What the search may look through: the store's visible collections, so private items hidden with the eye stay hidden.
struct AskSources {
    var tasks: [TodoTask] = [], completed: [TodoTask] = [], notes: [Note] = [], events: [CalendarEvent] = []
    var steps: [String: [ChecklistItem]] = [:]   // by task id, for the tasks whose steps are loaded
    var describe: (@MainActor @Sendable (CalendarEvent) async -> String?)?   // a meeting's description, when online
}

extension AppStore {
    var askSources: AskSources {
        var sources = AskSources(tasks: visibleTasks, completed: visibleCompleted, notes: visibleNotes.filter { !$0.isSettings },
                                 events: visibleSearchEvents, steps: checklists)
        if isSignedIn, !isOffline {
            let auth = auth
            sources.describe = { @MainActor event in
                await askWithin(.seconds(1)) { try? await GraphClient(auth: auth).eventDetails(id: event.id).description }
            }
        }
        return sources
    }
}

/// `work`'s result, or nil if it takes longer than `limit`.
func askWithin(_ limit: Duration, _ work: @escaping @MainActor () async -> String?) async -> String? {
    let task = Task { await work() }
    let timer = Task { try await Task.sleep(for: limit); task.cancel() }   // URLSession stops when cancelled
    defer { timer.cancel() }
    return await task.value
}

/// One thing found: the search row it opens as, its date, the line the model reads, and its text, of which the model
/// gets as much as there is room for, around `focus` (a character offset: where it matches the question).
struct AskItem {
    var hit: SearchResults.Hit
    var date: Date?
    var line: String
    var body = ""
    var focus = 0
}

/// "Sun 29 Nov (tomorrow), 14:30": in English, as the model writes, with the year only if it isn't this one's.
func askDay(_ date: Date, time: Bool = false, now: Date? = nil) -> String {
    let cal = Calendar.current
    let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
    let weekday = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][c.weekday! - 1]
    let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][c.month! - 1]
    var text = "\(weekday) \(c.day!) \(month)"
    if c.year != cal.component(.year, from: now ?? .now) { text += " \(c.year!)" }
    if let now, let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day,
       let word = [-1: "yesterday", 0: "today", 1: "tomorrow"][days] {
        text += " (\(word))"
    }
    return text + (time ? String(format: ", %02d:%02d", c.hour!, c.minute!) : "")
}

/// "Saturday 28 November 2026 (2026-11-28)", for the model.
func askToday(_ now: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day, .weekday], from: now)
    let weekday = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][c.weekday! - 1]
    let month = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][c.month! - 1]
    return "\(weekday) \(c.day!) \(month) \(c.year!)" + String(format: " (%04d-%02d-%02d)", c.year!, c.month!, c.day!)
}

func askItem(_ task: TodoTask, steps: [ChecklistItem] = [], now: Date) -> AskItem {
    let date = task.completed.map { "completed " + askDay($0, now: now) } ?? task.due.map { "due " + askDay($0, now: now) }
    let parts = [task.completed == nil ? "To-do" : "Done to-do", "“\(task.title)”", date, "list " + task.listName]
    let stepsText = steps.isEmpty ? "" : " Steps: " + steps.map { $0.title + ($0.isChecked ? " (done)" : "") }.joined(separator: "; ") + "."
    return AskItem(hit: .task(task), date: task.completed ?? task.due, line: parts.compactMap { $0 }.joined(separator: ", "),
                   body: (askOneLine(task.notes) + stepsText).trimmingCharacters(in: .whitespaces))
}

func askItem(_ event: CalendarEvent, now: Date) -> AskItem {
    let when = askDay(event.start, time: !event.isAllDay, now: now) + (event.isAllDay ? ", all day" : "–" + askDay(event.end, time: true).suffix(5))
    let with = event.attendees.isEmpty ? nil : "with " + event.attendees.prefix(8).joined(separator: ", ")
    let parts = ["Meeting “\(event.title)”", when, event.location.map { "at " + $0 }, with, event.isCancelled ? "cancelled" : nil]
    return AskItem(hit: .event(event), date: event.start, line: parts.compactMap { $0 }.joined(separator: ", "))
}

/// A note, its text centred on the first keyword found as typed, or from its start.
func askItem(_ found: NoteHit, keywords: [String] = [], label: String = "Note", now: Date) -> AskItem {
    let text = askText(found.note)
    let match = keywords.lazy.compactMap { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }.first
    return AskItem(hit: .note(found), date: found.note.modified, line: "\(label) “\(found.note.title)”, edited \(askDay(found.note.modified, now: now))",
                   body: text, focus: match.map { text.distance(from: text.startIndex, to: $0.lowerBound) } ?? 0)
}

/// A note's body as plain text on one line, without its title.
func askText(_ note: Note) -> String {
    note.body.components(separatedBy: "\n").filter { !$0.hasPrefix("# ") }.map(plainMarkdown).filter { !$0.isEmpty }.joined(separator: " ")
}

/// Text on one line, its runs of spaces and line breaks as one space.
func askOneLine(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

/// A meeting's description without the join details Teams and others append after a rule of underscores.
func askDescription(_ text: String) -> String {
    askOneLine(String(text.split(separator: "____", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""))
}

/// Each keyword through the search's own typo-tolerant functions, kept to the time asked about (meetings by start,
/// tasks by due or completed day, notes by last edit). Found by several keywords, or higher in a list, ranks higher.
/// With no keywords, or none found, a time asked about lists its meetings and tasks instead.
func askRetrieve(_ plan: AskPlan, in sources: AskSources, now: Date, limit: Int = 12) -> [AskItem] {
    let range = plan.interval(now: now)
    // Half-open: DateInterval.contains takes in its end, the next day's midnight, where the next day's tasks are due.
    func inRange(_ date: Date?) -> Bool { range.map { range in date.map { range.start <= $0 && $0 < range.end } ?? false } ?? true }
    let tasks = plan.kinds.contains(.tasks) ? sources.tasks + sources.completed : []
    let events = plan.kinds.contains(.meetings) ? sources.events.filter { !$0.isRedacted } : []
    func task(_ task: TodoTask) -> AskItem { askItem(task, steps: sources.steps[task.id] ?? [], now: now) }
    func event(_ event: CalendarEvent) -> AskItem { askItem(event, now: now) }

    var found: [String: (item: AskItem, score: Double)] = [:]
    func add(_ items: [AskItem]) {
        for (rank, item) in items.filter({ inRange($0.date) }).enumerated() {
            found[item.hit.id, default: (item, 0)].score += 1 / Double(rank + 1)
        }
    }
    for word in plan.keywords where !word.trimmingCharacters(in: .whitespaces).isEmpty {
        add(searchTasks(tasks, word).map(task))
        if plan.kinds.contains(.notes) { add(searchNotes(sources.notes, word, limit: 50).map { askItem($0, keywords: plan.keywords, now: now) }) }
        add(searchEvents(events, word, now: now).map(event))
    }
    if found.isEmpty, range != nil {
        let listed = events.map(event) + tasks.map(task)
        return Array(listed.filter { inRange($0.date) }.sorted { $0.date! < $1.date! }.prefix(limit))
    }
    func distance(_ item: AskItem) -> Double { item.date.map { abs($0.timeIntervalSince(now)) } ?? .infinity }
    return Array(found.values.sorted {
        $0.score != $1.score ? $0.score > $1.score : distance($0.item) != distance($1.item) ? distance($0.item) < distance($1.item) : $0.item.hit.id < $1.item.hit.id
    }.prefix(limit).map(\.item))
}

/// The first two meetings among `items` with their descriptions, fetched side by side; the others as they were.
func askDescribed(_ items: [AskItem], with describe: (@MainActor @Sendable (CalendarEvent) async -> String?)?) async -> [AskItem] {
    guard let describe else { return items }
    var items = items
    let meetings = items.indices.compactMap { index -> (Int, CalendarEvent)? in
        if case .event(let event) = items[index].hit.target { (index, event) } else { nil }
    }.prefix(2)
    let fetches = meetings.map { index, event in (index, Task { await describe(event) }) }   // started side by side
    for (index, fetch) in fetches { if let text = await fetch.value { items[index].body = askDescription(text) } }
    return items
}

/// Up to `length` characters of `text` around the character offset `focus`, cuts marked with "…".
func askExcerpt(_ text: String, around focus: Int, length: Int) -> String {
    guard text.count > length else { return text }
    guard length > 2 else { return "" }
    let start = max(0, min(focus - length / 4, text.count - length + 2))
    let piece = text.dropFirst(start).prefix(length - 2)
    return (start > 0 ? "…" : "") + piece + (start + piece.count < text.count ? "…" : "")
}

/// The items numbered [1]…[n], best first, as many as fit `tokens` (at about three characters a token, on the safe side).
/// The first `rich` with more text get up to `long` characters of it, the others `short`, so the best are read in full.
func askPack(_ items: [AskItem], tokens: Int, short: Int = 200, long: Int = 1200, rich: Int = 3) -> (text: String, items: [AskItem]) {
    var lines: [String] = [], kept: [AskItem] = [], used = 0, richLeft = rich
    func line(_ item: AskItem, _ length: Int) -> String {
        let excerpt = askExcerpt(item.body, around: item.focus, length: length)
        return "[\(kept.count + 1)] " + item.line + (excerpt.isEmpty ? "" : ": " + excerpt)
    }
    for item in items {
        let isRich = richLeft > 0 && item.body.count > short
        let room = tokens * 3 - used - 1
        guard let next = [line(item, isRich ? min(long, room) : short), line(item, short)].first(where: { $0.count <= room }) else { break }
        if isRich { richLeft -= 1 }
        (used, lines, kept) = (used + next.count + 1, lines + [next], kept + [item])
    }
    return (lines.joined(separator: "\n"), kept)
}

/// The item numbers an answer cites, in order, once each: "[2]", "[1, 3]".
func askCitations(_ answer: String) -> [Int] {
    var seen: [Int] = []
    for match in answer.matches(of: /\[([\d,\s]+)\]/) {
        for number in match.1.split(separator: ",").compactMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) where !seen.contains(number) {
            seen.append(number)
        }
    }
    return seen
}

/// An answer as Markdown for reading: each [n] becomes item n's title, as a laes-ask:n link unless `links` is off.
/// A title the model wrote itself just before the marker becomes the link instead of appearing twice; numbers
/// without an item are dropped, and so is a marker still being written at the end.
func askMarkdown(_ answer: String, titles: [String], links: Bool = true) -> String {
    func escaped(_ text: some StringProtocol) -> String {
        text.reduce(into: "") { out, c in if "\\[]*_`".contains(c) { out.append("\\") }; out.append(c) }
    }
    func name(_ number: Int, _ text: some StringProtocol) -> String { links ? "[\(escaped(text))](laes-ask:\(number))" : String(text) }
    var rest = answer.replacing(/\[[\d,\s]*$/, with: "")[...]
    var out = ""
    while let match = rest.firstMatch(of: /\[([\d,\s]+)\]/) {
        var before = rest[..<match.range.lowerBound]
        rest = rest[match.range.upperBound...]
        let numbers = match.1.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { titles.indices.contains($0 - 1) }
        // The model's own mention of the title, a few characters back at most ("“Budget review” meeting [2]").
        let window = before.index(before.endIndex, offsetBy: -(numbers.first.map { titles[$0 - 1].count } ?? 0) - 12, limitedBy: before.startIndex) ?? before.startIndex
        if numbers.count == 1, let own = before[window...].range(of: titles[numbers[0] - 1], options: [.caseInsensitive, .backwards]) {
            out += before[..<own.lowerBound] + name(numbers[0], before[own]) + before[own.upperBound...].replacing(/\s+$/, with: "")
            continue
        }
        if numbers.isEmpty { before = before.replacing(/[ \t]+$/, with: "")[...] }
        out += before + numbers.map { name($0, titles[$0 - 1]) }.joined(separator: ", ")
    }
    return out + rest
}

/// How answers and briefings are written, for the model. A small model writes a marker more reliably than it copies a
/// title, so it writes only the marker and the app puts the title, as a link, in its place.
let askWritingRules = """
    Write for a person, in plain English. Start with the direct answer in one sentence. Then, only if it helps, up to five \
    short Markdown bullets ("- "), meetings first, then to-dos, then notes. \
    Refer to an item only by its marker, such as [3], in place of its name: the app shows the name. Never write a marker \
    that is not in the items. \
    Say days and times the way people do: "tomorrow", "on Sunday", "at 14:30". Never write dates like 2026-11-29. \
    No numbered lists unless the order matters, no headings, and no filler such as "the details are not given".
    """

/// The answer being written, for the search panel.
@MainActor @Observable final class AskModel {
    private(set) var question: String?   // an answer is showing while set
    private(set) var answer = ""
    private(set) var isWorking = false
    private(set) var failed = false
    private(set) var items: [AskItem] = []   // numbered as the model saw them
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var warm: AnyObject?   // a session ready for the next answer

    /// The rows the answer cites, in the order it cites them.
    var sources: [SearchResults.Hit] {
        askCitations(answer).filter { items.indices.contains($0 - 1) }.map { items[$0 - 1].hit }
    }

    /// The answer as Markdown, each cited item's title a link (laes-ask:n).
    var markdown: String { askMarkdown(answer, titles: items.map(\.hit.title)) }

    /// Whether Ask is offered: the setting on, and the model usable.
    static var isOn: Bool { (UserDefaults.standard.object(forKey: "askEnabled") as? Bool ?? true) && unavailableReason == nil }

    /// Why the model can't be used here, or nil if it can. Asked of the system at most every 10 seconds: the search
    /// asks on each letter typed, and the answer only changes when Apple Intelligence is turned on or done downloading.
    static var unavailableReason: String? {
        if let known = availability, known.at.timeIntervalSinceNow > -10 { return known.reason }
        let reason = systemUnavailableReason
        availability = (reason, .now)
        return reason
    }

    private static var availability: (reason: String?, at: Date)?

    private static var systemUnavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return "This Mac can't run Apple Intelligence."
            case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to use this."
            case .unavailable(.modelNotReady): return "Apple Intelligence is still downloading."
            case .unavailable: return "Apple Intelligence isn't available."
            }
        }
        #endif
        return "Needs macOS 26 or later."
    }

    /// Loads the model ahead of a question, once until an answer uses it.
    func prewarm() {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *), warm == nil, Self.isOn {
            let session = Self.answerSession()
            session.prewarm()
            warm = session
        }
        #endif
    }

    /// Answers `question`, cancelling one still running.
    func start(_ question: String, from sources: AskSources, now: Date = .now) {
        let session = warm
        warm = nil
        begin(question, nothing: "Nothing in your tasks, notes or meetings matches that.") { found, text in
            try await Self.run(question, from: sources, now: now, session: session, found: found, text: text)
        }
    }

    /// Shows `question` while `work` numbers its items and writes the answer; `nothing` if it finds none.
    func begin(_ question: String, nothing: String,
               _ work: @escaping @MainActor (_ found: ([AskItem]) -> Void, _ text: (String) -> Void) async throws -> [AskItem]) {
        task?.cancel()
        (self.question, answer, failed, items, isWorking) = (question, "", false, [], true)
        task = Task {
            do {
                let found = try await work({ self.items = $0 }, { self.answer = $0 })
                if found.isEmpty { answer = nothing }
            } catch {
                if !Task.isCancelled { failed = true }
            }
            if !Task.isCancelled { isWorking = false }
        }
    }

    /// Back to the search's own results.
    func stop() {
        guard question != nil else { return }
        task?.cancel()
        (task, question, answer, failed, items, isWorking) = (nil, nil, "", false, [], false)
    }

    /// Plan (skipped when the question only names a time), retrieve, answer. Returns what was found; `planned`,
    /// `found` and `text` hear of each step as it happens. `session`, if given, is a prewarmed answer session.
    static func run(_ question: String, from sources: AskSources, now: Date, session: AnyObject? = nil, planned: (AskPlan) -> Void = { _ in },
                    found: ([AskItem]) -> Void = { _ in }, text: (String) -> Void = { _ in }) async throws -> [AskItem] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let session = session as? LanguageModelSession ?? answerSession()
            let plan: AskPlan
            if let quick = AskPlan.quick(question) {
                plan = quick
            } else {
                session.prewarm()   // while the plan is made
                plan = try await Self.plan(question, now: now)
            }
            planned(plan)
            try Task.checkCancellation()
            let items = await askDescribed(askRetrieve(plan, in: sources, now: now), with: sources.describe)
            let packed = askPack(items, tokens: SystemLanguageModel.default.contextSize - 1400)   // room for instructions, question and answer
            found(packed.items)
            guard !packed.items.isEmpty else { return [] }
            let prompt = "Today is \(askToday(now)).\n\nItems:\n\(packed.text)\n\nQuestion: \(question)"
            for try await snapshot in session.streamResponse(to: prompt) { text(snapshot.content) }
            return packed.items
        }
        #endif
        throw CancellationError()   // not reached: Ask isn't offered without the model
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, iOS 26.0, *)
    static func answerSession() -> LanguageModelSession {
        LanguageModelSession(instructions: """
            Answer the user's question about their own tasks, notes and meetings using only the numbered items. \
            If the items don't answer it, say so in one sentence.
            \(askWritingRules)
            """)
    }

    @available(macOS 26.0, iOS 26.0, *)
    static func plan(_ question: String, now: Date) async throws -> AskPlan {
        let weekStart = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][Calendar.laes.firstWeekday - 1]
        let session = LanguageModelSession(instructions: """
            Turn a question about the user's own tasks, notes and meetings into a search. Today is \(askToday(now)); weeks start on \(weekStart).
            keywords: up to 5 words to search for, taken from the question: names, topics, places. Leave out words like \
            meeting, task, note, today, what, when, who. None if the question only asks about a time.
            range: the time the question is about, or none.
            start and end: only if the question names exact dates, as yyyy-MM-dd.
            kinds: where the answer could be; all three if unsure.
            """)
        let plan = try await session.respond(to: question, generating: GeneratedPlan.self).content
        func day(_ text: String?) -> Date? {
            guard let text else { return nil }
            return try? Date(text, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        }
        let kinds = Set(plan.kinds.compactMap(AskPlan.Kind.init))
        return AskPlan(keywords: Array(plan.keywords.prefix(5)), range: AskPlan.Range(rawValue: plan.range) ?? .none,
                       start: day(plan.start), end: day(plan.end), kinds: kinds.isEmpty ? Set(AskPlan.Kind.allCases) : kinds)
    }
    #endif
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Generable struct GeneratedPlan {
    @Guide(description: "Words to search for", .maximumCount(5))
    var keywords: [String]
    @Guide(description: "The time asked about", .anyOf(AskPlan.Range.allCases.map(\.rawValue)))
    var range: String
    @Guide(description: "First day asked about, yyyy-MM-dd, only if the question names a date")
    var start: String?
    @Guide(description: "Last day asked about, yyyy-MM-dd, only if the question names a date")
    var end: String?
    @Guide(description: "Where the answer could be", .element(.anyOf(AskPlan.Kind.allCases.map(\.rawValue))), .count(1...3))
    var kinds: [String]
}
#endif

#if DEBUG
extension AskModel {
    /// `-demo -askCheck`: asks fixed questions of the sample data and prints the plan, what was found and the answer, timed.
    static func check(_ store: AppStore) async {
        let questions = [
            "What meetings do I have tomorrow?", "When is the budget review?", "What's on my plate this week?",
            "Which tasks are due next week?", "What did I finish lately?", "Where is the pricing workshop?",
            "When is the team offsite?", "What do my notes say about the agenda?", "Do I have anything about parking?",
            "Who is in the weekly sync?",
        ]
        print("askCheck: \(unavailableReason ?? "model available")")
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, iOS 26.0, *), unavailableReason == nil else { return }
        for question in questions {
            let clock = ContinuousClock(), began = clock.now
            print("\nQ: \(question)")
            do {
                var answer = ""
                _ = try await run(question, from: store.askSources, now: .now, planned: { plan in
                    print("  plan (\(clock.now - began)): \(plan.keywords) \(plan.range) \(plan.start.map { askDay($0) } ?? "-")…\(plan.end.map { askDay($0) } ?? "-") \(plan.kinds.map(\.rawValue).sorted())")
                }, found: { print("  found (\(clock.now - began)): \($0.map(\.hit.title))") }, text: { answer = $0 })
                print("  answer (\(clock.now - began) in all): \(answer)")
            } catch {
                print("  failed (\(clock.now - began)): \(error)")
            }
        }
        #endif
    }
}
#endif
