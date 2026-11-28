import AppIntents
import BoringKit
import Foundation

// Siri, Spotlight and Shortcuts. The intents run in the app's process, so they work on its store.

extension AppStore {
    /// The app's store once the app has made it (it loads the saved copy as it does): an intent can launch the app
    /// in the background and run a moment before that.
    static func ready() async throws -> AppStore {
        for _ in 0..<50 {
            if let shared { return shared }
            try? await Task.sleep(for: .milliseconds(100))
        }
        throw IntentError.notReady
    }

    /// Only which shortcut ran, as with the app's other usage counts.
    static func countIntent(_ name: String) {
        Aptabase.shared.trackEvent("intent_run", with: ["intent": name])
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case notReady, notAdded, notOpen
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: "Open lães and try again."
        case .notAdded: "Couldn't add the task."
        case .notOpen: "That task isn't open anymore."
        }
    }
}

private let signInFirst = "Open lães to sign in."

enum IntentText {
    /// "Added “Call mom” for tomorrow".
    static func added(_ title: String, due: Date?, now: Date, calendar: Calendar = .laes) -> String {
        guard let due else { return "Added “\(title)”" }
        let today = calendar.startOfDay(for: now)
        let day = due == today ? "today"
            : due == calendar.date(byAdding: .day, value: 1, to: today) ? "tomorrow"
            : due.formatted(.dateTime.weekday(.wide).month(.wide).day())
        return "Added “\(title)” for \(day)"
    }

    /// "Standup at 10:30, then 2 more meetings. 3 to-dos due today, 1 overdue." From the visible collections,
    /// so what the eye hides stays out.
    static func today(isSignedIn: Bool, tasks: [TodoTask], events: [CalendarEvent], now: Date, calendar: Calendar = .laes) -> String {
        guard isSignedIn else { return signInFirst }
        let model = TodayPanelModel.make(tasks: tasks, events: events, now: now, calendar: calendar)
        let meetings = model.running + model.later
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        var said = "No more meetings today."
        if let first = meetings.first {
            said = first.start <= now ? "\(first.title) now, until \(first.end.formatted(time))" : "\(first.title) at \(first.start.formatted(time))"
            let more = meetings.count - 1
            said += more == 0 ? "." : more == 1 ? ", then 1 more meeting." : ", then \(more) more meetings."
        }
        let count = TodoAlerts.count(tasks, on: now, calendar: calendar)
        return said + " " + (count.today + count.overdue == 0 ? "Nothing due." : TodoAlerts.summary(count) + ".")
    }
}

struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription("Adds a to-do to your default list. Words like “tomorrow” or “on Friday” set its day.")

    @Parameter(title: "Task", requestValueDialog: "What's the task?")
    var title: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        AppStore.countIntent("add_task")
        let store = try await AppStore.ready()
        guard store.isSignedIn else { return .result(dialog: "\(signInFirst)") }
        // The add bars' words: "tomorrow", "on Friday", "star". No day unless the words name one.
        let quick = QuickAdd(title, now: .now)
        guard let task = store.addTask(quick, otherwise: nil, listID: nil) else { throw IntentError.notAdded }
        return .result(dialog: "\(IntentText.added(task.title, due: task.due, now: .now))")
    }
}

struct TodayIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Next Today"
    static let description = IntentDescription("Tells you your next meeting and how many to-dos are due today.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        AppStore.countIntent("today")
        let store = try await AppStore.ready()
        let text = IntentText.today(isSignedIn: store.isSignedIn, tasks: store.visibleTasks, events: store.visibleEvents, now: .now)
        return .result(value: text, dialog: "\(text)")
    }
}

/// An open to-do, as Siri and Shortcuts offer it.
struct TaskEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Task"
    static let defaultQuery = TaskQuery()
    let id: String
    let title: String
    let listName: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(listName)") }

    init(_ task: TodoTask) { (id, title, listName) = (task.id, task.title, task.listName) }
}

struct TaskQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [TaskEntity] {
        try await openTasks().filter { identifiers.contains($0.id) }.map(TaskEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [TaskEntity] {
        try await openTasks().filter { $0.title.localizedStandardContains(string) }.map(TaskEntity.init)
    }

    /// Due today and overdue, oldest first.
    @MainActor func suggestedEntities() async throws -> [TaskEntity] {
        let model = TodayPanelModel.make(tasks: try await openTasks(), events: [], now: .now)
        return (model.overdue + model.today).map(TaskEntity.init)
    }

    @MainActor private func openTasks() async throws -> [TodoTask] {
        let store = try await AppStore.ready()
        return store.isSignedIn ? store.visibleTasks : []
    }
}

struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let description = IntentDescription("Ticks off an open to-do.")

    @Parameter(title: "Task", requestValueDialog: "Which task?")
    var task: TaskEntity

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        AppStore.countIntent("complete_task")
        let store = try await AppStore.ready()
        guard let open = store.visibleTasks.first(where: { $0.id == task.id }) else { throw IntentError.notOpen }
        store.complete(open)
        return .result(dialog: "Completed “\(open.title)”")
    }
}

enum LaesView: String, AppEnum {
    case calendar, tasks, notes
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "View"
    static let caseDisplayRepresentations: [LaesView: DisplayRepresentation] = [.calendar: "Calendar", .tasks: "Tasks", .notes: "Notes"]
}

struct OpenLaesIntent: AppIntent {
    static let title: LocalizedStringResource = "Open lães"
    static let description = IntentDescription("Opens lães, on Calendar, Tasks or Notes.")
    static let openAppWhenRun = true

    @Parameter(title: "View")
    var view: LaesView?

    @MainActor func perform() async throws -> some IntentResult {
        AppStore.countIntent("open")
        guard let view else { return .result() }
        #if os(macOS)
        UserDefaults.standard.set(view == .calendar ? "weeks" : view.rawValue, forKey: "mainView")   // ContentView's view switch
        #else
        try await AppStore.ready().openTab = view == .calendar ? 0 : view == .tasks ? 1 : 2
        #endif
        return .result()
    }
}

struct LaesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTaskIntent(), phrases: [
            "Add a task to \(.applicationName)",
            "Add a to-do to \(.applicationName)",
            "New \(.applicationName) task",
        ], shortTitle: "Add Task", systemImageName: "plus.circle")
        AppShortcut(intent: TodayIntent(), phrases: [
            "What's next in \(.applicationName)",
            "What's next today in \(.applicationName)",
            "What's on today in \(.applicationName)",
        ], shortTitle: "What's Next", systemImageName: "calendar.day.timeline.left")
        AppShortcut(intent: CompleteTaskIntent(), phrases: [
            "Complete a task in \(.applicationName)",
            "Tick off a task in \(.applicationName)",
        ], shortTitle: "Complete Task", systemImageName: "checkmark.circle")
        AppShortcut(intent: OpenLaesIntent(), phrases: [
            "Open \(.applicationName)",
            "Open \(\.$view) in \(.applicationName)",
            "Show \(\.$view) in \(.applicationName)",
        ], shortTitle: "Open", systemImageName: "rectangle.stack")
    }
}
