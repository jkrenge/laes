import Foundation
import BoringKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// Quick capture: what is typed in the search field, read as a task, a meeting or a note to add.
// Rules first, at once and without the model; the on-device model refines that after a pause in typing.

/// What the search's Create row would add.
struct Capture: Equatable {
    enum Kind: String, CaseIterable {
        case task, meeting, note
        var title: String { rawValue.capitalized }
        var icon: String { [Kind.task: "circle", .meeting: "calendar", .note: "note.text"][self]! }
    }
    var kind = Kind.task
    var title: String
    var day: Date?            // a task's due day, a meeting's day: local midnight
    var time: Int?            // minutes after midnight: a meeting's start, a task's reminder
    var minutes: Int?         // a meeting's length
    var repeats: RepeatRule?  // tasks only
    var listID: String?       // tasks only
    var isImportant = false
    var body = ""             // notes only

    /// A meeting's start: its day (today if none) at its time, the next whole hour without one; 09:00 on a later day.
    /// A time already gone today, with no day named, is tomorrow's.
    func start(now: Date, calendar: Calendar = .laes) -> Date {
        let today = calendar.startOfDay(for: now)
        guard let time else {
            guard let day, day > today else { return calendar.dateInterval(of: .hour, for: now)!.end }
            return calendar.date(byAdding: .minute, value: 9 * 60, to: day)!
        }
        let start = calendar.date(byAdding: .minute, value: time, to: day ?? today)!
        return day == nil && start < now ? calendar.date(byAdding: .day, value: 1, to: start)! : start
    }
}

extension Capture {
    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]   // Calendar's order
    private static let months = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"#
    private static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    /// Words left hanging once a date or time is taken out: "Lunch next" from "Lunch next Friday".
    private static let dangling: Set<String> = ["at", "on", "by", "for", "due", "from", "in", "every", "next", "this", "and", "-", "–"]

    /// Reads `text` by rules: its day, time, length, repeat, list and kind, each taken out of the title.
    /// `lists`: the lists a task may go in; it goes in the one named, else the default one.
    init(_ text: String, lists: [TaskList] = [], now: Date, calendar: Calendar = .laes) {
        let original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(title: original)
        var rest = original
        let today = calendar.startOfDay(for: now)

        // A note: "note: …", "notes on …", "note to self …"; what follows a colon is its text.
        if Self.take(#"^(?:notes?\s*:|notes?\s+(?:on|about|from|for)\b|note to self\b:?)"#, from: &rest) != nil {
            kind = .note
            let parts = rest.split(separator: ":", maxSplits: 1)
            title = Self.tidy(parts.first.map(String.init) ?? "", or: original)
            body = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
            return
        }

        // Repeats: "every 2 weeks", "every other month", "every Thursday", "on Thursdays", "daily".
        func next(_ weekday: String, orToday: Bool) -> Date {
            let number = Self.weekdays.firstIndex(of: weekday.lowercased())! + 1
            if orToday, calendar.component(.weekday, from: today) == number { return today }
            return calendar.nextDate(after: today, matching: DateComponents(weekday: number), matchingPolicy: .nextTime)!
        }
        let weekday = "(" + Self.weekdays.joined(separator: "|") + ")"
        if let m = Self.take(#"\bevery\s+(?:(other)\s+|(\d+)\s+)?(day|weekday|week|month|year|\#(weekday.dropFirst().dropLast()))s?\b"#, from: &rest) {
            let interval = !m[1].isEmpty ? 2 : max(Int(m[2]) ?? 1, 1)
            switch m[3].lowercased() {
            case "day": repeats = RepeatRule(unit: .daily, interval: interval)
            case "weekday": repeats = RepeatRule(unit: .weekdays)
            case "week": repeats = RepeatRule(unit: .weekly, interval: interval)
            case "month": repeats = RepeatRule(unit: .monthly, interval: interval)
            case "year": repeats = RepeatRule(unit: .yearly, interval: interval)
            case let name: (repeats, day) = (RepeatRule(unit: .weekly, interval: interval), next(name, orToday: true))
            }
        } else if let m = Self.take(#"\b(?:on\s+)?\#(weekday)s\b"#, from: &rest) {
            (repeats, day) = (RepeatRule(unit: .weekly), next(m[1], orToday: true))
        } else if let m = Self.take(#"\b(?:on\s+)?(daily|weekly|monthly|yearly|annually|weekdays)\b"#, from: &rest) {
            let units: [String: RepeatRule.Unit] = ["daily": .daily, "weekly": .weekly, "monthly": .monthly, "yearly": .yearly, "annually": .yearly, "weekdays": .weekdays]
            repeats = RepeatRule(unit: units[m[1].lowercased()]!)
        }

        // A date: "on 12 Dec", "December 12th, 2027". Without a year, the next one to come.
        func date(_ dayText: String, _ monthText: String, _ yearText: String) -> Date? {
            guard let d = Int(dayText), let month = Self.monthNames.firstIndex(of: String(monthText.lowercased().prefix(3))) else { return nil }
            let year = Int(yearText) ?? calendar.component(.year, from: today)
            guard let date = calendar.date(from: DateComponents(year: year, month: month + 1, day: d)) else { return nil }
            return yearText.isEmpty && date < today ? calendar.date(byAdding: .year, value: 1, to: date) : date
        }
        if let m = Self.take(#"\b(?:(?:on|by|due)\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+\#(Self.months)\b(?:\s+(\d{4})\b)?"#, from: &rest) {
            day = date(m[1], m[2], m[3]) ?? day
        } else if let m = Self.take(#"\b(?:(?:on|by|due)\s+)?\#(Self.months)\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(\d{4})\b)?"#, from: &rest) {
            day = date(m[2], m[1], m[3]) ?? day
        }

        // A time: "3pm", "3:30 pm", "15:00", "noon", "at 9". A bare "at 1" to "at 7" is the afternoon.
        if let m = Self.take(#"\b(?:at\s+)?(1[0-2]|0?[1-9])(?:[:.]([0-5]\d))?\s*(am|pm)\b"#, from: &rest) {
            time = (Int(m[1])! % 12 + (m[3].lowercased() == "pm" ? 12 : 0)) * 60 + (Int(m[2]) ?? 0)
        } else if let m = Self.take(#"\b(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)\b"#, from: &rest) {
            time = Int(m[1])! * 60 + Int(m[2])!
        } else if Self.take(#"\b(?:at\s+)?noon\b"#, from: &rest) != nil {
            time = 12 * 60
        } else if let m = Self.take(#"\bat\s+([01]?\d|2[0-3])\b"#, from: &rest) {
            let hour = Int(m[1])!
            time = (1...7 ~= hour ? hour + 12 : hour) * 60
        }

        // A meeting: one at a time, called a meeting or a call, or with someone. Its length: "30 min", "1h", "for 1.5 hours".
        if time != nil, rest.firstMatch(of: try! Regex(#"\b(meeting|meet|call|sync|with)\b"#).ignoresCase()) != nil {
            kind = .meeting
            if let m = Self.take(#"\b(?:for\s+)?(\d+(?:\.\d+)?)\s*(?:h|hrs?|hours?)\b(?:\s*(\d+)\s*(?:m|mins?|minutes?)?\b)?"#, from: &rest) {
                minutes = Int(Double(m[1])! * 60) + (Int(m[2]) ?? 0)
            } else if let m = Self.take(#"\b(?:for\s+)?(\d+)\s*(?:m|mins?|minutes?)\b"#, from: &rest) {
                minutes = Int(m[1])
            }
            repeats = nil   // shortcut: meetings are made one-off; addEvent has no recurrence yet
        }

        // A list, for a task: "#Finance" or "in/to Finance (list)" is taken out of the title; the name alone picks it too.
        if kind == .task {
            let lists = lists.filter { !$0.isFlagged }
            for list in lists.sorted(by: { $0.name.count > $1.name.count }) {
                let name = NSRegularExpression.escapedPattern(for: list.name)
                if Self.take(#"(?:#\#(name)|\b(?:in|to|on)\s+(?:the\s+|my\s+)?\#(name)(?:\s+list)?)\b"#, from: &rest) != nil
                    || (try? Regex(#"\b\#(name)\b"#).ignoresCase()).flatMap({ rest.firstMatch(of: $0) }) != nil {
                    listID = list.id
                    break
                }
            }
            listID = listID ?? lists.first(where: \.isDefault)?.id ?? lists.first?.id
        }

        // The add bars' own words: "today", "tomorrow", "on Friday", "next week", "star".
        let quick = QuickAdd(rest, now: now, calendar: calendar)
        rest = quick.title
        day = day ?? quick.due
        isImportant = quick.isImportant
        if repeats != nil, day == nil { day = today }   // a repeat needs a day to start on
        title = Self.tidy(rest, or: original)
    }

    /// Takes the first match of `pattern` (case ignored) out of `text`: its groups, the whole match first, "" for one
    /// that didn't take part. Nil if there is none.
    private static func take(_ pattern: String, from text: inout String) -> [String]? {
        guard let regex = try? Regex(pattern).ignoresCase(), let match = text.firstMatch(of: regex) else { return nil }
        let groups = match.output.map { $0.substring.map(String.init) ?? "" }
        text.replaceSubrange(match.range, with: " ")
        return groups
    }

    /// One space between words, no connecting words or punctuation left at either end, a capital first; `or` if nothing is left.
    private static func tidy(_ text: String, or fallback: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        while let first = words.first, dangling.contains(first.lowercased()) { words.removeFirst() }
        let joined = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-–"))
        guard let first = joined.first else { return fallback }
        return first.uppercased() + joined.dropFirst()
    }
}

extension AppStore {
    /// The lists a capture may go in: not Flagged Emails, nor a private list while private items are hidden.
    var captureLists: [TaskList] {
        taskLists.filter { !$0.isFlagged && (showPrivate || !privateListIDs.contains($0.id)) }
    }

    /// Adds `capture`: a task with its repeat, star and reminder, a meeting, or a note, which opens as a search hit does.
    func add(_ capture: Capture, byModel: Bool, now: Date = .now) {
        switch capture.kind {
        case .task:
            guard let task = addTask(title: capture.title, due: capture.day, listID: capture.listID) else { return }
            if let rule = capture.repeats { setRepeat(task, rule) }
            if capture.isImportant { setImportant(task, true) }
            if let time = capture.time {
                setReminder(task, Calendar.laes.date(byAdding: .minute, value: time, to: capture.day ?? Calendar.laes.startOfDay(for: now)))
            }
        case .meeting:
            let start = capture.start(now: now)
            Task { await addEvent(title: capture.title, start: start, minutes: capture.minutes ?? 60) }
        case .note:
            openNote = addNote(title: capture.title, body: capture.body).name
        }
        Aptabase.shared.trackEvent("capture_created", with: ["kind": capture.kind.rawValue, "model": byModel])
    }
}

/// The Create row's suggestion for what is typed: the rules' at once, the model's once typing pauses.
@MainActor @Observable final class CaptureModel {
    private(set) var text = ""   // what `capture` was read from
    private(set) var capture: Capture?
    private(set) var byModel = false
    @ObservationIgnored private var edited = false   // changed in the row: the model's reading no longer replaces it
    @ObservationIgnored private var warm: (instructions: String, session: AnyObject)?   // a session ready for the next reading

    /// Reads `text`: by rules now, then, with Ask on, by the model after a pause. Cancel it (typing again) to stop.
    func read(_ text: String, lists: [TaskList], now: Date = .now) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != self.text || capture == nil else { return }   // the same text: keep it, and any change made in the row
        set(text.isEmpty ? nil : Capture(text, lists: lists, now: now), byModel: false)
        self.text = text
        guard let rule = capture, AskModel.isOn else { return }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let instructions = Self.instructions(lists: lists, now: now)
            let session = warm.flatMap { $0.instructions == instructions ? $0.session as? LanguageModelSession : nil } ?? {
                let session = LanguageModelSession(instructions: instructions)
                session.prewarm()
                return session
            }()
            warm = nil
            do { try await Task.sleep(for: .milliseconds(400)) } catch { warm = (instructions, session); return }   // still typing
            guard let made = try? await session.respond(to: text, generating: GeneratedCapture.self).content,
                  !Task.isCancelled, !edited, self.text == text else { return }
            set(rule.refined(by: made, lists: lists, now: now), byModel: true)
        }
        #endif
    }

    /// A change made in the row: its kind, list or day.
    func edit(_ change: (inout Capture) -> Void) {
        guard var capture else { return }
        change(&capture)
        (self.capture, edited) = (capture, true)
    }

    private func set(_ capture: Capture?, byModel: Bool) {
        (self.capture, self.byModel, edited) = (capture, byModel, false)
    }
}

#if canImport(FoundationModels)
extension CaptureModel {
    @available(macOS 26.0, iOS 26.0, *)
    static func instructions(lists: [TaskList], now: Date) -> String {
        """
        Turn what the user typed into one item for their planner. Today is \(askToday(now)).
        kind: meeting for a meeting or call at a time, note for something to write down, else task.
        title: short, in the user's own words and language, without the day, time, repeat or list.
        list: for a task, the one of these lists that fits it by name or meaning, written exactly as here, or none: \
        \(lists.map(\.name).joined(separator: ", ")).
        """
    }
}

extension Capture {
    /// The model's reading over the rules': its kind, title, list and note text. The days, times and repeats the
    /// rules found stay, as rules read them reliably; the model's fill in what they missed.
    @available(macOS 26.0, iOS 26.0, *)
    func refined(by made: GeneratedCapture, lists: [TaskList], now: Date, calendar: Calendar = .laes) -> Capture {
        var capture = self
        capture.kind = Kind(rawValue: made.kind) ?? kind
        let title = made.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { capture.title = title }
        if let name = made.list, let list = lists.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            capture.listID = list.id
        }
        if capture.kind == .task, capture.listID == nil { capture.listID = lists.first(where: \.isDefault)?.id ?? lists.first?.id }
        if capture.kind == .note { capture.body = made.body ?? body; return capture }
        capture.day = day ?? made.date.flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()) }
        capture.time = time ?? made.time.flatMap { text in
            let parts = text.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 && (0..<24).contains(parts[0]) && (0..<60).contains(parts[1]) ? parts[0] * 60 + parts[1] : nil
        }
        capture.minutes = minutes ?? made.minutes.flatMap { (5...24 * 60).contains($0) ? $0 : nil }
        if capture.kind == .task {
            capture.repeats = repeats ?? RepeatRule.Unit(rawValue: made.repeats).map { RepeatRule(unit: $0) }
            if capture.repeats != nil, capture.day == nil { capture.day = calendar.startOfDay(for: now) }
        } else {
            capture.repeats = nil
        }
        return capture
    }
}

@available(macOS 26.0, iOS 26.0, *)
@Generable struct GeneratedCapture {
    @Guide(description: "What to add", .anyOf(Capture.Kind.allCases.map(\.rawValue)))
    var kind: String
    @Guide(description: "A short title, without the day, time, repeat or list")
    var title: String
    @Guide(description: "For a task: the list it fits, one of the given names exactly")
    var list: String?
    @Guide(description: "The day, yyyy-MM-dd, only if the text names one")
    var date: String?
    @Guide(description: "The time, HH:mm in 24 hours, only if the text names one")
    var time: String?
    @Guide(description: "How often a task repeats", .anyOf(["none"] + RepeatRule.Unit.allCases.map(\.rawValue)))
    var repeats: String
    @Guide(description: "A meeting's length in minutes, only if the text names one")
    var minutes: Int?
    @Guide(description: "For a note: the text after its title, if any")
    var body: String?
}
#endif
