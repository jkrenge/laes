import Foundation

/// What the iPhone and iPad Today widgets show: today's and tomorrow's meetings and the open to-dos due by tomorrow.
/// The app writes it to the App Group container after each change; the widget extension only reads it.
/// Compiled into the apps and the extension, with Models.swift; nothing else.
struct TodaySnapshot: Codable, Equatable, Sendable {
    nonisolated struct Meeting: Codable, Hashable, Identifiable, Sendable {   // also a Live Activity's content
        var id: String
        var title: String
        var start: Date
        var end: Date
        var location: String?
        var isAllDay = false
        var joinURL: URL?   // web links only, as everywhere in the app
    }

    struct Todo: Codable, Hashable, Identifiable, Sendable {
        var id: String
        var title: String
        var due: Date   // start of the due day
        var listName: String
        var isImportant = false
    }

    var generated: Date
    var isSignedIn: Bool
    var meetings: [Meeting]   // today and tomorrow, by start
    var todos: [Todo]         // due by tomorrow, overdue included, earliest due first

    /// From the store's visible collections, so a hidden private group stays off the Home Screen.
    /// Leaves out cancelled and declined meetings.
    static func make(tasks: [TodoTask], events: [CalendarEvent], now: Date, calendar: Calendar) -> TodaySnapshot {
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 2, to: today)!
        let meetings = events
            .filter { !$0.isCancelled && $0.response != .declined && !$0.isRedacted && $0.start < end && $0.end > today }
            .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
            .map { Meeting(id: $0.id, title: $0.title, start: $0.start, end: $0.end, location: $0.location, isAllDay: $0.isAllDay,
                          joinURL: $0.joinURL?.scheme == "https" ? $0.joinURL : nil) }
        let todos = tasks
            .compactMap { task in task.due.flatMap { $0 < end && task.completed == nil ? Todo(id: task.id, title: task.title, due: $0, listName: task.listName, isImportant: task.isImportant) : nil } }
            .sorted { ($0.due, $0.title) < ($1.due, $1.title) }
        return TodaySnapshot(generated: now, isSignedIn: true, meetings: meetings, todos: todos)
    }

    nonisolated(unsafe) static var url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.app.laes.Laes")?
        .appending(path: "today.json")   // tests point it elsewhere

    func write() {
        guard let url = Self.url else { return }
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    static func read() -> TodaySnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TodaySnapshot.self, from: data)
    }

    static func remove() {
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    /// For the widget gallery and placeholders.
    static func sample(now: Date = .now, calendar: Calendar = .current) -> TodaySnapshot {
        let hour = calendar.dateInterval(of: .hour, for: now)!.end
        let today = calendar.startOfDay(for: now)
        return TodaySnapshot(generated: now, isSignedIn: true, meetings: [
            Meeting(id: "1", title: "Standup", start: hour, end: hour.addingTimeInterval(15 * 60), location: "Teams"),
            Meeting(id: "2", title: "Design review", start: hour.addingTimeInterval(7200), end: hour.addingTimeInterval(3 * 3600)),
            Meeting(id: "3", title: "1:1 with Alex", start: hour.addingTimeInterval(4 * 3600), end: hour.addingTimeInterval(4.5 * 3600)),
        ], todos: [
            Todo(id: "a", title: "Send the invoice", due: calendar.date(byAdding: .day, value: -1, to: today)!, listName: "Work", isImportant: true),
            Todo(id: "b", title: "Book train tickets", due: today, listName: "Personal"),
            Todo(id: "c", title: "Review the roadmap", due: today, listName: "Work"),
        ])
    }
}

/// What one timeline entry shows: the day of `date`, from that moment on.
struct TodayEntry: Equatable, Sendable {
    var date: Date
    var isSignedIn: Bool
    var generated: Date?
    var day: Date              // start of the day `date` falls on
    var meetings: [TodaySnapshot.Meeting]   // the day's meetings not yet over, by start
    var todos: [TodaySnapshot.Todo]         // due that day or before, overdue first

    var next: TodaySnapshot.Meeting? { meetings.first { !$0.isAllDay } }
    var overdue: Int { todos.filter(isOverdue).count }
    func isOverdue(_ todo: TodaySnapshot.Todo) -> Bool { todo.due < day }
    func isNow(_ meeting: TodaySnapshot.Meeting) -> Bool { meeting.start <= date }
    /// Written more than 2 hours before this entry shows: the widget says "as of" then.
    var isStale: Bool { generated.map { date.timeIntervalSince($0) > 2 * 3600 } ?? false }

    init(_ snapshot: TodaySnapshot?, at date: Date, calendar: Calendar) {
        self.date = date
        day = calendar.startOfDay(for: date)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: day)!
        isSignedIn = snapshot?.isSignedIn ?? false
        generated = snapshot?.generated
        meetings = snapshot?.meetings.filter { $0.start < dayEnd && $0.end > date } ?? []
        todos = snapshot?.todos.filter { $0.due < dayEnd } ?? []
    }
}

/// Now, then whenever what shows changes today: a meeting starts ("Now") or ends (the next one moves up),
/// the data turns 2 hours old, and midnight, when tomorrow's meetings and to-dos take over.
func entries(from snapshot: TodaySnapshot?, now: Date, calendar: Calendar) -> [TodayEntry] {
    let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
    var dates: Set<Date> = [now, midnight]
    for meeting in snapshot?.meetings ?? [] where !meeting.isAllDay {
        dates.formUnion([meeting.start, meeting.end])
    }
    if let generated = snapshot?.generated { dates.insert(generated.addingTimeInterval(2 * 3600 + 1)) }
    return dates.filter { $0 >= now && $0 <= midnight }.sorted().map { TodayEntry(snapshot, at: $0, calendar: calendar) }
}

/// The widgets' links into the app: laes://calendar, laes://tasks, laes://task/<id>, laes://event/<id>, and
/// laes://join/<meeting link>, which the Live Activity's Join opens through the app.
enum DeepLink: Equatable {
    case calendar, tasks, task(String), event(String), join(URL)

    var url: URL {
        // Microsoft's ids hold "/", "+" and "=": everything but letters and digits is escaped.
        let encode = { (id: String) in id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id }
        switch self {
        case .calendar: return URL(string: "laes://calendar")!
        case .tasks: return URL(string: "laes://tasks")!
        case .task(let id): return URL(string: "laes://task/\(encode(id))")!
        case .event(let id): return URL(string: "laes://event/\(encode(id))")!
        case .join(let link): return URL(string: "laes://join/\(encode(link.absoluteString))")!
        }
    }

    init?(_ url: URL) {
        guard url.scheme == "laes" else { return nil }
        let id = String(url.path(percentEncoded: true).dropFirst()).removingPercentEncoding ?? ""
        switch url.host() {
        case "calendar": self = .calendar
        case "tasks": self = .tasks
        case "task" where !id.isEmpty: self = .task(id)
        case "event" where !id.isEmpty: self = .event(id)
        case "join":
            guard let link = URL(string: id), link.scheme == "https" else { return nil }
            self = .join(link)
        default: return nil
        }
    }
}
