import BoringKit
import Foundation
import Network
import Observation
#if os(iOS)
import WidgetKit
#endif

@Observable
final class AppStore {
    var events: [CalendarEvent] = [] { didSet { keepTodayEvents() } }
    var tasks: [TodoTask] = [] { didSet { scheduleTodoAlerts(); todayChanged() } }
    var taskLists: [TaskList] = []
    /// Outlook category name -> "#RRGGBB"
    var categoryColors: [String: String] = [:]
    /// Saturday that starts the first of the two visible weeks.
    var weekStart = Calendar.laes.weekStart(for: .now)
    var isSignedIn = false
    var isSyncing = false
    /// Changes sent straight to Microsoft that the window waits on, for the toolbar's spinner.
    private(set) var working: [String] = []
    @ObservationIgnored private var spans: [(label: String, span: Trace.Span)] = []
    var errorMessage: String?
    var lastSync: Date?
    /// Subtasks by task id, filled in as tasks are opened.
    var checklists: [String: [ChecklistItem]] = [:]
    /// Files attached to tasks, by task id, filled in as tasks are opened; and names still uploading.
    var taskFiles: [String: [TaskFile]] = [:]
    var uploading: [String: [String]] = [:]
    @ObservationIgnored var sendingNoteFiles = false
    /// The notes list as last worked out, reused while the notes and query stay the same (see `noteRows`).
    @ObservationIgnored var noteRowsCache: (query: String, notes: [Note], rows: [NoteHit])?
    var profile: Profile?
    var isOffline = false
    /// Task edits not yet sent to Microsoft, oldest first.
    private(set) var pending: [PendingEdit] = []
    /// Tasks completed since `completedSince`, newest first: loaded when the Completed view or a search asks.
    private(set) var completedTasks: [TodoTask] = []
    private(set) var completedSince: Date?
    private(set) var isLoadingCompleted = false

    // The private group: hidden everywhere while `showPrivate` is off.
    var showPrivate = UserDefaults.standard.object(forKey: "showPrivate") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showPrivate, forKey: "showPrivate")
            shareSettings()
            todayChanged()
        }
    }
    var privateCategories = Set(UserDefaults.standard.stringArray(forKey: "privateCategories") ?? ["Private", "Privat"]) {
        didSet {
            UserDefaults.standard.set(privateCategories.sorted(), forKey: "privateCategories")
            shareSettings()
            todayChanged()
        }
    }
    var privateListIDs = Set(UserDefaults.standard.stringArray(forKey: "privateListIDs") ?? []) {
        didSet {
            UserDefaults.standard.set(privateListIDs.sorted(), forKey: "privateListIDs")
            shareSettings()
            todayChanged()
        }
    }
    var privateNoteFolders = Set(UserDefaults.standard.stringArray(forKey: "privateNoteFolders") ?? []) {
        didSet {
            UserDefaults.standard.set(privateNoteFolders.sorted(), forKey: "privateNoteFolders")
            shareSettings()
        }
    }

    // Layout preferences; `Calendar.laes` and `WeekRow` read the same defaults keys.
    var firstWeekday = UserDefaults.standard.object(forKey: "firstWeekday") as? Int ?? 7 {
        didSet {
            UserDefaults.standard.set(firstWeekday, forKey: "firstWeekday")
            goToToday()
            shareSettings()
        }
    }
    var firstHour = UserDefaults.standard.object(forKey: "firstHour") as? Int ?? 7 {
        didSet {
            UserDefaults.standard.set(firstHour, forKey: "firstHour")
            shareSettings()
        }
    }
    var lastHour = UserDefaults.standard.object(forKey: "lastHour") as? Int ?? 20 {
        didSet {
            UserDefaults.standard.set(lastHour, forKey: "lastHour")
            shareSettings()
        }
    }
    // Notifications are on until switched off, and belong to each device, so they aren't in the shared settings.
    var meetingReminders = UserDefaults.standard.object(forKey: "meetingReminders") as? Bool ?? true {
        didSet { UserDefaults.standard.set(meetingReminders, forKey: "meetingReminders"); scheduleReminders() }
    }
    var todoBadge = UserDefaults.standard.object(forKey: "todoBadge") as? Bool ?? true {
        didSet { UserDefaults.standard.set(todoBadge, forKey: "todoBadge"); scheduleTodoAlerts() }
    }
    var morningSummary = UserDefaults.standard.object(forKey: "morningSummary") as? Bool ?? true {
        didSet { UserDefaults.standard.set(morningSummary, forKey: "morningSummary"); scheduleTodoAlerts() }
    }
    var morningMinute = UserDefaults.standard.object(forKey: "morningMinute") as? Int ?? 9 * 60 {   // minutes after midnight
        didSet { UserDefaults.standard.set(morningMinute, forKey: "morningMinute"); scheduleTodoAlerts() }
    }
    @ObservationIgnored private var todoAlerts: Task<Void, Never>?

    #if os(macOS)
    /// The local MCP server for AI tools (off unless the user turns it on).
    var mcpEnabled = UserDefaults.standard.bool(forKey: "mcpEnabled") {
        didSet {
            UserDefaults.standard.set(mcpEnabled, forKey: "mcpEnabled")
            applyMCP()
        }
    }
    var mcpPort = Int(MCPServer.port) {
        didSet {
            UserDefaults.standard.set(mcpPort, forKey: "mcpPort")
            applyMCP()
        }
    }
    var mcpError: String?
    /// The AI tool that connected last (its own name for itself) and when any request last came in.
    var mcpLastClient = UserDefaults.standard.string(forKey: "mcpLastClient") {
        didSet { UserDefaults.standard.set(mcpLastClient, forKey: "mcpLastClient") }
    }
    var mcpLastUsed = UserDefaults.standard.object(forKey: "mcpLastUsed") as? Date {
        didSet { UserDefaults.standard.set(mcpLastUsed, forKey: "mcpLastUsed") }
    }
    /// The last 200 tool calls, newest first. Deleted with the rest of the local copy on sign out.
    private(set) var agentActivity = Disk.loadList(AgentActivity.self, from: "agent-activity.json") ?? []
    func logAgent(_ entry: AgentActivity) {
        guard isSignedIn else { return }
        agentActivity = Array(([entry] + agentActivity).prefix(200))
        try? Disk.save(agentActivity, to: "agent-activity.json")
    }
    func clearAgentActivity() {
        agentActivity = []
        try? Disk.save(agentActivity, to: "agent-activity.json")
    }
    @ObservationIgnored private var mcp: MCPServer?
    private func applyMCP() {
        mcp?.stop()
        mcp = nil
        mcpError = nil
        guard mcpEnabled else { return }
        do {
            mcp = try MCPServer(store: self)
        } catch {
            mcpError = error.localizedDescription
        }
    }
    #endif

    // Notes: Markdown files in OneDrive. On by default; Settings can switch them off.
    var notes: [Note] = []
    /// Folders in the notes folder, empty ones too, as OneDrive last listed them or as made here since.
    var noteFolders: [String] = UserDefaults.standard.stringArray(forKey: "noteFolders") ?? [] {
        didSet { UserDefaults.standard.set(noteFolders, forKey: "noteFolders") }
    }
    var notesEnabled = UserDefaults.standard.object(forKey: "notesEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notesEnabled, forKey: "notesEnabled") }
    }
    var notesError: String?
    /// File name of a note some view asked to show (a reminder, an event); the Notes view takes it.
    var openNote: String?
    /// A task and a meeting the search asked to show; the Tasks view and the meeting's block take them.
    var openTask: String?
    var openEvent: String?
    /// iPhone and iPad: the tab the Open lães shortcut asked for (0 Calendar, 1 Tasks, 2 Notes).
    var openTab: Int?
    /// Meetings from three months back to six ahead, loaded when a search starts: it finds more than the weeks on screen.
    private(set) var farEvents: [CalendarEvent] = []
    @ObservationIgnored private var farEventsLoaded: Date?
    @ObservationIgnored private var notesUpload: Task<Void, Never>?

    /// Task id -> the list it is being moved to, while the move is under way.
    private(set) var moving: [String: String] = [:]

    /// Temporary task id -> the id Microsoft assigned, for callers that created a task and want its real id.
    @ObservationIgnored private(set) var adopted: [String: String] = [:]

    /// What the calendar draws: with the private group hidden, its meetings stay as anonymous blocks of time.
    var calendarEvents: [CalendarEvent] {
        showPrivate ? events : events.map { hasCategory($0.categories, in: privateCategories) ? $0.redacted : $0 }
    }
    /// Without the private group while it is hidden: for reminders, and wherever a meeting's details would show.
    var visibleEvents: [CalendarEvent] {
        showPrivate ? events : events.filter { !hasCategory($0.categories, in: privateCategories) }
    }
    var visibleTasks: [TodoTask] {
        showPrivate ? tasks : tasks.filter { !privateListIDs.contains($0.listID) }
    }

    let auth = AuthService()
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var wantsFlush = false
    @ObservationIgnored private var wantsFetch = false
    @ObservationIgnored private var lastFetchFailed = false
    @ObservationIgnored private var refetchAfterCompleting: Set<String> = []
    @ObservationIgnored private let monitor = NWPathMonitor()

    /// The app's store, for Siri and Shortcuts: their intents run in the app's process, outside any view.
    static weak var shared: AppStore?

    init() {
        // `-demo` shows the sample data without touching the account, for screenshots.
        #if DEBUG
        let demo = ProcessInfo.processInfo.arguments.contains("-demo")
        #else
        let demo = false
        #endif
        isSignedIn = !demo && auth.hasSession   // demo first: no Keychain prompt
        if isSignedIn { loadCache() } else { loadSample() }
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.connectivityChanged(online: online) }
        }
        monitor.start(queue: .global(qos: .utility))
        NoteReminders.shared.start { [weak self] in self?.openNote = $0 }
        Self.shared = self
        #if os(macOS)
        applyMCP()
        if UserDefaults.standard.object(forKey: "firstLaunch") == nil { UserDefaults.standard.set(Date.now, forKey: "firstLaunch") }   // for the agent reminder
        #endif
    }

    /// Days of events loaded from `weekStart`. iOS scrolls day by day, so it keeps two more weeks at hand.
    #if os(macOS)
    static let rangeDays = 14
    #else
    static let rangeDays = 28
    #endif

    /// Makes sure `day` and the week after it are loaded (iOS, where the calendar scrolls freely).
    func show(day: Date) {
        let loadedEnd = Calendar.laes.date(byAdding: .day, value: 14, to: weekStart)!
        guard day < weekStart || day >= loadedEnd else { return }
        weekStart = Calendar.laes.weekStart(for: day)
        Task { await refresh() }
    }

    var visibleRange: DateInterval {
        DateInterval(start: weekStart, end: Calendar.laes.date(byAdding: .day, value: Self.rangeDays, to: weekStart)!)
    }

    func shiftWeeks(_ n: Int) {
        Trace.ui("Change week", n < 0 ? "back" : "forward")
        weekStart = Calendar.laes.date(byAdding: .day, value: 7 * n, to: weekStart)!
        Task { await refresh() }
    }

    func goToToday() {
        Trace.ui("Change week", "today")
        weekStart = Calendar.laes.weekStart(for: .now)
        Task { await refresh() }
    }

    func signIn() async {
        do {
            try await auth.signIn()
            isSignedIn = true
            Aptabase.shared.trackEvent("signed_in")
            (events, tasks, taskLists, checklists, categoryColors, notes, noteFolders) = ([], [], [], [:], [:], [], [])   // drop the sample data
            (completedTasks, completedSince) = ([], nil)
            (farEvents, farEventsLoaded) = ([], nil)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        auth.signOut()
        isSignedIn = false
        pending = []
        checklists = [:]
        taskFiles = [:]
        profile = nil
        Self.removeAttachmentCaches()
        (completedTasks, completedSince) = ([], nil)
        (farEvents, farEventsLoaded) = ([], nil)
        (notes, noteFolders) = ([], [])
        #if os(macOS)
        agentActivity = []
        #endif
        Disk.removeAll()
        loadSample()
    }

    // MARK: Sync

    /// Sends queued edits, then reloads from Microsoft. Returns when both are done (or it turned out to be offline).
    func refresh() async {
        guard isSignedIn else { return loadSample() }
        await kick(fetch: true).value
    }

    /// Sends queued edits without reloading. Returns when the queue is empty or sending had to stop.
    func sendPending() async {
        guard isSignedIn else { return }
        await kick(fetch: false).value
    }

    /// For coming back to the app: reloads unless it just did.
    func refreshIfStale() async {
        if lastSync.map({ $0.timeIntervalSinceNow < -60 }) ?? true { await refresh() }
    }

    /// One runner at a time, so a reload never overlaps sending: an edit made during a reload stays
    /// queued, is re-applied on top of the reloaded data, and goes out on the next pass.
    @discardableResult
    private func kick(fetch: Bool) -> Task<Void, Never> {
        wantsFlush = true
        wantsFetch = wantsFetch || fetch
        if let runner { return runner }
        let task = Task {
            while wantsFlush || wantsFetch {
                wantsFlush = false
                let sent = await Trace.measure("Sync", "send edits") { await flush() }
                if wantsFetch {
                    wantsFetch = false
                    if sent { await Trace.measure("Sync", "reload") { await reload() } }
                    if sent { await sendNoteFiles() }   // files added to notes while offline, or whose upload failed
                    if sent { await refreshProfile() }
                }
            }
            runner = nil
        }
        runner = task
        return task
    }

    /// Sends queued edits in order. False if it had to stop: offline, throttled, or signed out.
    private func flush() async -> Bool {
        let graph = GraphClient(auth: auth)
        while let edit = pending.first {
            let task = TodoTask(id: edit.taskID, title: "", listName: "", listID: edit.listID)
            do {
                switch edit.kind {
                case .create(let title, let due):
                    if let list = taskLists.first(where: { $0.id == edit.listID }) {
                        adopt(try await graph.createTask(title: title, due: due, in: list).id, for: edit.taskID)
                    }
                case .reopen:
                    try await graph.reopenTask(task)
                case .complete:
                    try await graph.completeTask(task)
                    if refetchAfterCompleting.remove(edit.taskID) != nil {
                        // Microsoft creates a repeating task's next occurrence a moment after the completion lands.
                        Task {
                            try? await Task.sleep(for: .seconds(4))
                            await refresh()
                        }
                    }
                case .setDue(let day):
                    try await graph.setDue(task, day: day)
                case .setTitle(let title):
                    try await graph.setTitle(task, title)
                case .setImportant(let important):
                    try await graph.setImportant(task, important)
                case .setReminder(let date):
                    try await graph.setReminder(task, date)
                case .setRepeat(let rule, let due):
                    try await graph.setRepeat(task, rule, due: due)
                case .setNotes(let text):
                    try await graph.setNotes(task, text)
                case .checkStep(let id, let checked):
                    try await graph.setChecked(ChecklistItem(id: id, title: ""), checked, in: task)
                case .renameStep(let id, let title):
                    try await graph.renameChecklistItem(ChecklistItem(id: id, title: ""), to: title, in: task)
                case .addStep(let id, let title):
                    adopt(try await graph.addChecklistItem(title, to: task).id, for: id)
                }
                isOffline = false
            } catch let error as GraphError where (400..<500).contains(error.status) && error.status != 401 && error.status != 429 {
                // Microsoft refused it (for example the task was deleted elsewhere). Retrying can't help:
                // drop the edit, say so, and reload what is really there.
                errorMessage = "A change couldn't be saved: \(error.localizedDescription)"
                Reporting.failed("change", error)
                wantsFetch = true
            } catch {
                if error is URLError {
                    isOffline = true
                } else {
                    errorMessage = error.localizedDescription
                    Reporting.failed("change", error)
                    isSignedIn = auth.hasSession   // an expired session clears the Keychain
                }
                return false
            }
            pending.removeFirst()   // still this edit: the queue only grows at the end while we wait
            persist()
        }
        return true
    }

    private func reload() async {
        isSyncing = true
        defer { isSyncing = false }
        let range = visibleRange
        let graph = GraphClient(auth: auth)
        do {
            async let e = graph.events(from: range.start, to: range.end)
            async let t = graph.tasks()
            async let c = graph.categoryColors()
            let (events, (lists, tasks), colors) = try await (e, t, c)
            // Navigated away meanwhile: that navigation already asked for another reload.
            guard range == visibleRange else { return }
            self.events = events
            self.taskLists = ordered(lists, by: listOrder)
            self.tasks = applying(pending, to: tasks, lists: lists)
            self.categoryColors = colors
            checklists = checklists.filter { id, _ in self.tasks.contains { $0.id == id } }
            if lastFetchFailed { errorMessage = nil }
            lastFetchFailed = false
            isOffline = false
            lastSync = .now
            persist()
            // Offline launches open on the current weeks, so only those are worth keeping.
            if weekStart == Calendar.laes.weekStart(for: .now) {
                try? Disk.save(EventSnapshot(weekStart: weekStart, events: events), to: "events.json")
            }
            await syncNotes()
            if let since = completedSince {   // keep the Completed view current, over the same days
                completedSince = nil
                await loadCompleted(days: Calendar.laes.dateComponents([.day], from: since, to: Calendar.laes.startOfDay(for: .now)).day ?? 30)
            }
        } catch is URLError {
            isOffline = true
        } catch {
            errorMessage = error.localizedDescription
            Reporting.failed("sync", error)
            lastFetchFailed = true
            isSignedIn = auth.hasSession
        }
    }

    private func connectivityChanged(online: Bool) {
        guard online else { return isOffline = true }
        // Back online: catch up. (Also called once at launch, when there is nothing to catch up on.)
        guard isSignedIn, isOffline || !pending.isEmpty else { return }
        Task { await refresh() }
    }

    /// A create has been sent: swap the temporary id for Microsoft's everywhere it is used.
    private func adopt(_ new: String, for old: String) {
        adopted[old] = new
        pending = replacingID(old, with: new, in: pending)
        if let index = tasks.firstIndex(where: { $0.id == old }) { tasks[index].id = new }
        if let steps = checklists.removeValue(forKey: old) { checklists[new] = steps }
        for (taskID, steps) in checklists {
            if let index = steps.firstIndex(where: { $0.id == old }) { checklists[taskID]![index].id = new }
        }
    }

    // MARK: Own meetings
    // shortcut: sent straight to Microsoft, not through the offline queue, so they need a connection; queue them if offline use matters.

    /// A one-hour private meeting in the lães category.
    @discardableResult
    func addEvent(title: String, start: Date, minutes: Int = 60) async -> CalendarEvent? {
        let end = start.addingTimeInterval(Double(minutes) * 60)
        var event = CalendarEvent(id: UUID().uuidString, title: title, start: start, end: end, categories: [ownCategory], isPrivate: true)
        begin("Creating meeting"); defer { finish("Creating meeting") }
        do {
            if isSignedIn { event = try await GraphClient(auth: auth).createEvent(title: title, start: start, end: end) }
            events.append(event)
            Aptabase.shared.trackEvent("meeting_created")
            return event
        } catch {
            errorMessage = "The meeting couldn't be created: \(error.localizedDescription)"
            return nil
        }
    }

    func setEnd(of event: CalendarEvent, to end: Date) async {
        guard event.isOwn, end != event.end, let index = events.firstIndex(where: { $0.id == event.id }) else { return }
        events[index].end = end
        guard isSignedIn else { return }
        do {
            try await GraphClient(auth: auth).setEnd(event, to: end)
        } catch {
            errorMessage = "The meeting couldn't be changed: \(error.localizedDescription)"
            if let index = events.firstIndex(where: { $0.id == event.id }) { events[index].end = event.end }
        }
    }

    func deleteEvent(_ event: CalendarEvent) async {
        guard event.isOwn else { return }
        begin("Deleting meeting"); defer { finish("Deleting meeting") }
        do {
            if isSignedIn { try await GraphClient(auth: auth).deleteEvent(event) }
            events.removeAll { $0.id == event.id }
        } catch {
            errorMessage = "The meeting couldn't be deleted: \(error.localizedDescription)"
        }
    }

    // MARK: Notes

    /// Asks Microsoft for the OneDrive folder (a sign-in with one more permission), then loads the notes.
    func enableNotes() async {
        notesEnabled = true
        do {
            try await auth.signIn()
            Aptabase.shared.trackEvent("notes_enabled")
            await refresh()
        } catch {
            notesEnabled = false
            errorMessage = "Notes couldn't be turned on: \(error.localizedDescription)"
        }
    }

    /// Without the notes of private meetings and private folders while the private group is hidden. A note knows its
    /// meeting's categories from its header; one linked before that was recorded is matched to the loaded meeting instead.
    var visibleNotes: [Note] {
        if showPrivate { return notes }
        return notes.filter { note in
            if note.isSettings { return false }   // it names the private lists, categories and folders
            // shortcut: by name, so a folder renamed outside lães leaves the private group; keep OneDrive's item ids if that bites.
            if privateNoteFolders.contains(note.folder) { return false }
            let categories = note.meta("event_categories") != nil ? note.eventCategories
                : (events + farEvents).first { $0.id == note.eventID }?.categories ?? []
            return !hasCategory(categories, in: privateCategories)
        }
    }

    func notes(for event: CalendarEvent) -> [Note] { visibleNotes.filter { $0.eventID == event.id } }

    /// A new note, its title as the first heading; one for a meeting is linked to it and named after its day.
    /// Without a title it starts as "# ", ready to be typed, and gets its file name on the first save.
    @discardableResult
    func addNote(title: String = "", body: String = "", event: CalendarEvent? = nil, in folder: String = "") -> Note {
        notes.removeAll { $0.isBlank && $0.tag.isEmpty }   // notes started earlier and left empty; the list hides them
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let day = event.map { $0.start.formatted(.iso8601.year().month().day()) + " " } ?? ""
        let name = noteFileName(for: title.isEmpty ? untitledNote : day + title, in: folder, taken: notes.map(\.name))
        var note = Note(name: name, text: body.hasPrefix("# ") ? body : title.isEmpty ? "# " + body : "# \(title)\n\n\(body)")
        note.link(to: event)
        keep(note)
        Aptabase.shared.trackEvent("note_created", with: ["from_meeting": event != nil])
        return note
    }

    /// Returns the note's file name, which changes when an untitled note gets its title.
    @discardableResult
    func saveNote(_ note: Note) -> String {
        guard !note.isSettings,   // read-only: lães writes it from the settings
              let old = notes.first(where: { $0.name == note.name }), old.text != note.text else { return note.name }
        var note = note
        // shortcut: only before the first upload, since OneDrive would need a rename after it; a second save racing that upload can leave an "Untitled" copy behind.
        if note.tag.isEmpty, note.fileName.hasPrefix(untitledNote), let heading = note.heading {
            notes.removeAll { $0.name == old.name }
            note.name = noteFileName(for: heading, in: note.folder, taken: notes.map(\.name))
        }
        keep(note)
        return note.name
    }

    /// Every folder, those only notes name included, A to Z.
    var allNoteFolders: [String] {
        Set(noteFolders + notes.map(\.folder)).filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The folders the notes list shows: not the private ones while the private group is hidden.
    var visibleNoteFolders: [String] {
        showPrivate ? allNoteFolders : allNoteFolders.filter { !privateNoteFolders.contains($0) }
    }

    /// A new folder for notes, made in OneDrive at once; nil if the name has nothing OneDrive accepts.
    @discardableResult
    func addNoteFolder(_ name: String) async -> String? {
        let name = oneDriveName(name)
        guard !name.isEmpty, name.caseInsensitiveCompare(noteAttachmentsFolder) != .orderedSame else { return nil }
        if let have = allNoteFolders.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { return have }
        noteFolders.append(name)
        if isSignedIn {
            do { try await GraphClient(auth: auth).createNoteFolder(name) } catch {
                errorMessage = "The folder couldn't be made in OneDrive: \(error.localizedDescription)"   // a note saved into it makes it
            }
        }
        return name
    }

    /// Moves the note's file to `folder` ("" for the notes folder itself); returns its new name.
    /// shortcut: a copy under the new name, then the old file deleted; OneDrive's version history stays with the old one.
    @discardableResult
    func moveNote(_ note: Note, to folder: String) -> String {
        guard note.folder != folder, !note.isSettings, let old = notes.first(where: { $0.name == note.name }) else { return note.name }
        notes.removeAll { $0.name == old.name }
        var moved = old
        moved.name = noteFileName(for: String(old.fileName.dropLast(old.fileName.hasSuffix(".md") ? 3 : 0)), in: folder, taken: notes.map(\.name))
        moved.tag = ""
        keep(moved)
        if isSignedIn, !old.tag.isEmpty {
            Task {
                await sendNotes()   // the new file first, so a failed upload can't lose the note
                guard !(notes.first { $0.name == moved.name }?.isDirty ?? true) else { return }
                try? await GraphClient(auth: auth).deleteNote(name: old.name)
            }
        }
        return moved.name
    }

    /// Kept here at once and marked unsent; uploading follows, now or when back online. The last writer wins.
    private func keep(_ note: Note) {
        var note = note
        note.modified = .now
        note.isDirty = isSignedIn
        notes.removeAll { $0.name == note.name }
        notes.insert(note, at: 0)
        persistNotes()
        uploadNotes()
        scheduleReminders()
    }

    func deleteNote(_ note: Note) async {
        guard !note.isSettings else { return }   // read-only; it would come back with the next change anyway
        begin("Deleting note"); defer { finish("Deleting note") }
        do {
            if isSignedIn, !note.tag.isEmpty { try await GraphClient(auth: auth).deleteNote(name: note.name) }
            notes.removeAll { $0.name == note.name }
            persistNotes()
            scheduleReminders()
        } catch {
            errorMessage = "The note couldn't be deleted: \(error.localizedDescription)"
        }
    }

    /// Returns when every changed note is in OneDrive, or uploading had to stop.
    func sendNotes() async { await uploadNotes().value }

    /// One upload pass after the other, so two saves of a note can't overtake each other.
    @discardableResult
    private func uploadNotes() -> Task<Void, Never> {
        let previous = notesUpload
        let task = Task {
            await previous?.value
            guard isSignedIn, notesEnabled else { return }
            let graph = GraphClient(auth: auth)
            for note in notes where note.isDirty && !note.isBlank {
                do {
                    let file = try await graph.saveNote(name: note.name, text: note.text)
                    guard let index = notes.firstIndex(where: { $0.name == note.name }) else { continue }
                    notes[index].tag = file.tag
                    if notes[index].text == note.text { notes[index].isDirty = false }
                    notesError = nil
                } catch let error as GraphError {
                    notesError = "Notes couldn't be saved to OneDrive: \(error.localizedDescription)"
                    break
                } catch {
                    break   // offline: they stay marked and go out with the next sync
                }
            }
            persistNotes()
        }
        notesUpload = task
        return task
    }

    /// Uploads what changed here, then takes over what changed in OneDrive (for example notes an AI tool or another device wrote).
    private func syncNotes() async {
        guard notesEnabled else { return }
        await sendNotes()
        do {
            let graph = GraphClient(auth: auth)
            var fresh: [Note] = []
            let listed = try await graph.noteFiles()
            noteFolders = listed.folders
            for file in listed.files {
                if let have = notes.first(where: { $0.name == file.name && $0.tag == file.tag }) {
                    fresh.append(have)
                } else {
                    fresh.append(Note(name: file.name, text: try await graph.noteText(file), modified: file.modified, tag: file.tag))
                }
            }
            let unsent = notes.filter(\.isDirty)
            notes = unsent + fresh.filter { file in !unsent.contains { $0.name == file.name } }
            notesError = nil
            persistNotes()
            // Not changed here since the last upload: the file as OneDrive has it wins, whichever device wrote it.
            if let note = notes.first(where: \.isSettings), !note.isDirty, let shared = SharedSettings(note) { adopt(shared) }
            shareSettings()   // writes it the first time, or with list names that changed
        } catch let error as GraphError {
            notesError = "Notes couldn't be loaded from OneDrive: \(error.localizedDescription)"
        } catch {}
        scheduleReminders()
    }

    // MARK: Settings shared through a note

    @ObservationIgnored private var adoptingSettings = false

    var sharedSettings: SharedSettings {
        SharedSettings(showPrivate: showPrivate, privateCategories: privateCategories, privateListIDs: privateListIDs, privateNoteFolders: privateNoteFolders,
                       listOrder: listOrder, firstWeekday: firstWeekday, firstHour: firstHour, lastHour: lastHour)
    }

    /// Writes the settings note when a shared setting changed here. Needs the OneDrive folder, so not with notes off.
    private func shareSettings() {
        guard !adoptingSettings, isSignedIn, notesEnabled else { return }
        var note = notes.first(where: \.isSettings) ?? Note(name: settingsNoteName, text: "")
        let text = sharedSettings.text(listNames: Dictionary(taskLists.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }))
        guard note.text != text else { return }
        note.text = text
        keep(note)
    }

    /// Takes over the settings another device wrote.
    private func adopt(_ shared: SharedSettings) {
        guard shared != sharedSettings else { return }
        adoptingSettings = true
        defer { adoptingSettings = false }
        (showPrivate, privateCategories, privateListIDs) = (shared.showPrivate, shared.privateCategories, shared.privateListIDs)
        if let folders = shared.privateNoteFolders, folders != privateNoteFolders { privateNoteFolders = folders }
        (firstHour, lastHour) = (shared.firstHour, shared.lastHour)
        if firstWeekday != shared.firstWeekday { firstWeekday = shared.firstWeekday }   // only then: it moves the calendar to today
        if listOrder != shared.listOrder {
            UserDefaults.standard.set(shared.listOrder, forKey: "listOrder")
            taskLists = ordered(taskLists, by: shared.listOrder)
            persist()
        }
    }

    /// Once things settle: a sync sets the tasks several times in a row.
    private func scheduleTodoAlerts() {
        todoAlerts?.cancel()
        todoAlerts = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            // Sample data counts nothing, and asks for no permission.
            await TodoAlerts.schedule(tasks, badge: isSignedIn && todoBadge, morning: isSignedIn && morningSummary ? morningMinute : nil)
        }
    }

    private func scheduleReminders() {
        guard isSignedIn else { return }   // no reminders for sample data
        let meetings = meetingReminders ? NoteReminders.meetings(for: visibleNotes, loaded: events) : []   // none clears them
        Task { await NoteReminders.shared.schedule(meetings) }
    }

    // MARK: Today widgets (iPhone and iPad)

    /// Today's and tomorrow's meetings, as last loaded: the weeks on screen may be elsewhere by now.
    @ObservationIgnored private var todayEvents: [CalendarEvent] = []
    @ObservationIgnored private var todayWrite: Task<Void, Never>?

    private func keepTodayEvents() {
        #if os(iOS)
        let today = Calendar.laes.startOfDay(for: .now)
        if visibleRange.start <= today, visibleRange.end >= Calendar.laes.date(byAdding: .day, value: 2, to: today)! { todayEvents = events }
        todayChanged()
        #endif
    }

    /// Once things settle, as with the to-do alerts: a sync sets the tasks several times in a row.
    private func todayChanged() {
        #if os(iOS)
        todayWrite?.cancel()
        todayWrite = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            writeToday()
        }
        #endif
    }

    /// What the widgets and the meetings' Live Activities show, from the visible collections: with the private group
    /// hidden it stays off the Home Screen and Lock Screen too. Signed out (sample data) there is no file, and the widgets ask to sign in.
    func writeToday() {
        #if os(iOS)
        if isSignedIn {
            let events = showPrivate ? todayEvents : todayEvents.filter { !hasCategory($0.categories, in: privateCategories) }
            let snapshot = TodaySnapshot.make(tasks: visibleTasks, events: events, now: .now, calendar: .laes)
            snapshot.write()
            Task { await MeetingActivity.sync(snapshot.meetings) }
        } else {
            TodaySnapshot.remove()
            Task { await MeetingActivity.sync([]) }
        }
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func persistNotes() {
        if isSignedIn { try? Disk.save(notes, to: "notes.json") }
    }

    // MARK: Lists
    // shortcut: sent straight to Microsoft like own meetings, so they need a connection; queue them if offline use matters.

    private var listOrder: [String] { UserDefaults.standard.stringArray(forKey: "listOrder") ?? [] }

    func addList(_ name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        begin("Creating list"); defer { finish("Creating list") }
        do {
            taskLists.append(isSignedIn ? try await GraphClient(auth: auth).createList(name: name) : TaskList(id: UUID().uuidString, name: name))
            persist()
        } catch {
            errorMessage = "The list couldn't be created: \(error.localizedDescription)"
        }
    }

    func renameList(_ list: TaskList, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != list.name else { return }
        begin("Renaming list"); defer { finish("Renaming list") }
        do {
            if isSignedIn { try await GraphClient(auth: auth).renameList(list, to: name) }
            if let index = taskLists.firstIndex(where: { $0.id == list.id }) { taskLists[index].name = name }
            for index in tasks.indices where tasks[index].listID == list.id { tasks[index].listName = name }
            persist()
        } catch {
            errorMessage = "The list couldn't be renamed: \(error.localizedDescription)"
        }
    }

    /// Deletes the list and all its tasks, here and at Microsoft.
    func deleteList(_ list: TaskList) async {
        begin("Deleting list"); defer { finish("Deleting list") }
        await sendPending()   // so no queued edit is left pointing at a list that is gone
        do {
            if isSignedIn { try await GraphClient(auth: auth).deleteList(list) }
            taskLists.removeAll { $0.id == list.id }
            tasks.removeAll { $0.listID == list.id }
            privateListIDs.remove(list.id)
            persist()
        } catch {
            errorMessage = "The list couldn't be deleted: \(error.localizedDescription)"
        }
    }

    /// An operation the UI waits on: shown as a spinner, and timed.
    private func begin(_ label: String) {
        working.append(label)
        spans.append((label, Trace.Span("Operation", label)))
    }

    private func finish(_ label: String) {
        if let index = working.firstIndex(of: label) { working.remove(at: index) }
        if let index = spans.firstIndex(where: { $0.label == label }) { spans.remove(at: index).span.end() }
    }

    /// Reorders the lists as shown (hidden private lists keep to the end). Shared through the settings note.
    func setListOrder(_ shown: [TaskList]) {
        taskLists = shown + taskLists.filter { !shown.contains($0) }
        UserDefaults.standard.set(taskLists.map(\.id), forKey: "listOrder")
        persist()
        shareSettings()
    }

    // MARK: Task edits (applied here at once, then queued for Microsoft)

    /// Adds a task, due on `day` if given, to the named list or else To Do's default list.
    @discardableResult
    func addTask(title: String, due day: Date?, listID: String? = nil) -> TodoTask? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let list = taskLists.first(where: { $0.id == listID })
                ?? taskLists.first(where: \.isDefault) ?? taskLists.first else { return nil }
        let task = TodoTask(id: temporaryIDPrefix + UUID().uuidString, title: title, listName: list.name, listID: list.id, due: day)
        tasks.append(task)
        enqueue(.create(title: title, due: day), for: task)
        Aptabase.shared.trackEvent("task_added", with: ["has_due": day != nil])
        return task
    }

    var visibleCompleted: [TodoTask] {
        showPrivate ? completedTasks : completedTasks.filter { !privateListIDs.contains($0.listID) }
    }

    /// Loads tasks completed in the last `days` days, unless as many are loaded already. Not kept offline:
    /// it is history, asked for now and then.
    func loadCompleted(days: Int = 30) async {
        let since = Calendar.laes.date(byAdding: .day, value: -days, to: Calendar.laes.startOfDay(for: .now))!
        guard isSignedIn, !isLoadingCompleted, (completedSince ?? .distantFuture) > since else { return }
        isLoadingCompleted = true
        defer { isLoadingCompleted = false }
        do {
            let loaded = try await GraphClient(auth: auth).completedTasks(in: taskLists, since: since)
            let reopened = Set(pending.filter { $0.kind == .reopen }.map(\.taskID))
            let open = Set(tasks.map(\.id))
            completedTasks = loaded.filter { !reopened.contains($0.id) && !open.contains($0.id) }
            completedSince = since
        } catch is URLError {
            isOffline = true
        } catch {
            errorMessage = error.localizedDescription
            Reporting.failed("completed", error)
        }
    }

    /// Meetings a search looks through, without the private group while it is hidden.
    var visibleSearchEvents: [CalendarEvent] {
        // The weeks on screen are the fresher copy: a meeting moved or deleted there must not come back from the months.
        let fresh = Set(events.map(\.id)), onScreen = visibleRange
        let all = events + farEvents.filter { !fresh.contains($0.id) && !onScreen.contains($0.start) }
        return showPrivate ? all : all.filter { !hasCategory($0.categories, in: privateCategories) }
    }

    /// At most every 15 minutes. If it fails, the search covers the weeks on screen only.
    func loadSearchEvents() async {
        guard isSignedIn, farEventsLoaded.map({ $0.timeIntervalSinceNow < -900 }) ?? true else { return }
        farEventsLoaded = .now
        let from = Calendar.laes.date(byAdding: .month, value: -3, to: .now)!, to = Calendar.laes.date(byAdding: .month, value: 6, to: .now)!
        let loaded = try? await GraphClient(auth: auth).events(from: from, to: to)
        guard isSignedIn else { return }   // signed out meanwhile: the sample data gets none of the account's meetings
        if let loaded { farEvents = loaded } else { farEventsLoaded = nil }
    }

    /// Goes to a meeting's week and opens its details.
    func show(event: CalendarEvent) {
        if !visibleRange.contains(event.start) {
            weekStart = Calendar.laes.weekStart(for: event.start)
            Task { await refresh() }
        }
        openEvent = event.id
        Task {   // never shown (cancelled meanwhile, say): don't pop up later
            try? await Task.sleep(for: .seconds(8))
            if openEvent == event.id { openEvent = nil }
        }
    }

    /// Reaches 90 days further back than what is loaded.
    func loadOlderCompleted() async {
        let loaded = completedSince.flatMap { Calendar.laes.dateComponents([.day], from: $0, to: Calendar.laes.startOfDay(for: .now)).day } ?? 30
        await loadCompleted(days: loaded + 90)
    }

    /// Marks a completed task as not completed: it goes back among the open ones.
    func reopen(_ task: TodoTask) {
        completedTasks.removeAll { $0.id == task.id }
        var open = task
        open.completed = nil
        tasks.append(open)
        enqueue(.reopen, for: task)
    }

    func complete(_ task: TodoTask) {
        if completedSince != nil || !isSignedIn {   // the Completed view shows it at once
            var done = task
            done.completed = .now
            completedTasks.insert(done, at: 0)
        }
        tasks.removeAll { $0.id == task.id }
        checklists[task.id] = nil
        if task.recurrence != nil { refetchAfterCompleting.insert(task.id) }
        enqueue(.complete, for: task)
        Aptabase.shared.trackEvent("task_completed")
    }

    /// Moves a task to another list. Sent at once, not queued: Microsoft gives the moved task a new id.
    /// Queued edits go out first, so they land on the old task and are copied along.
    func moveTask(_ task: TodoTask, to list: TaskList) async {
        guard isSignedIn else {   // sample data
            if let index = tasks.firstIndex(where: { $0.id == task.id }) { (tasks[index].listID, tasks[index].listName) = (list.id, list.name) }
            return
        }
        moving[task.id] = list.id
        await sendPending()
        let id = adopted[task.id] ?? task.id
        moving[id] = list.id   // a task created moments ago has Microsoft's id by now
        defer { moving[task.id] = nil; moving[id] = nil }
        guard let current = tasks.first(where: { $0.id == id }), current.listID != list.id else { return }
        do {
            guard !pending.contains(where: { $0.taskID == id }) else { throw GraphError("You're offline.") }
            let moved = try await GraphClient(auth: auth).moveTask(current, to: list)
            adopted[id] = moved.id
            tasks.removeAll { $0.id == id }
            tasks.append(moved)
            checklists[id] = nil
            persist()
            await loadChecklist(for: moved)
        } catch {
            errorMessage = "“\(current.title)” couldn't be moved to \(list.name): \(error.localizedDescription)"
        }
    }

    /// Changes the due date to `day` (a local midnight).
    func move(taskID: String, to day: Date) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }), tasks[index].due != day else { return }
        tasks[index].due = day
        enqueue(.setDue(day), for: tasks[index])
    }

    func rename(_ task: TodoTask, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        edit(task, .setTitle(title)) { $0.title = title }
    }

    func setImportant(_ task: TodoTask, _ important: Bool) {
        edit(task, .setImportant(important)) { $0.isImportant = important }
    }

    /// `day` is a local midnight; nil removes the due date (and the repeat, which needs one).
    /// A repeating task is re-sent with its rule, so the repeat falls on the new day's weekday or date.
    func setDue(_ task: TodoTask, _ day: Date?) {
        if let rule = tasks.first(where: { $0.id == task.id })?.repeats {
            if let day { return edit(task, .setRepeat(rule, due: day)) { $0.due = day } }
            setRepeat(task, nil)   // a repeat needs a due date, so it goes first
        }
        edit(task, .setDue(day)) { $0.due = day }
    }

    func setReminder(_ task: TodoTask, _ date: Date?) {
        edit(task, .setReminder(date)) { $0.reminder = date }
    }

    /// A repeating task needs a due date: one without gets today.
    func setRepeat(_ task: TodoTask, _ rule: RepeatRule?) {
        guard let current = tasks.first(where: { $0.id == task.id }), current.repeats != rule else { return }
        let due = current.due ?? Calendar.laes.startOfDay(for: .now)
        edit(task, .setRepeat(rule, due: due)) { ($0.repeats, $0.due) = (rule, due) }
    }

    /// Applies a change here and queues it for Microsoft, unless it changes nothing.
    private func edit(_ task: TodoTask, _ kind: PendingEdit.Kind, _ change: (inout TodoTask) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let before = tasks[index]
        change(&tasks[index])
        if tasks[index] != before { enqueue(kind, for: tasks[index]) }
    }

    func setNotes(_ task: TodoTask, _ text: String) {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }), tasks[index].notes != text else { return }
        tasks[index].notes = text
        enqueue(.setNotes(text), for: task)
    }

    /// Fetches a task's subtasks when it is opened. Offline, the saved copy (if any) stays.
    func loadChecklist(for task: TodoTask) async {
        guard isSignedIn, !task.id.hasPrefix(temporaryIDPrefix),
              let steps = try? await GraphClient(auth: auth).checklist(of: task) else { return }
        checklists[task.id] = applying(pending, toSteps: steps, of: task.id)
        persist()
    }

    func toggleStep(_ step: ChecklistItem, in task: TodoTask) {
        guard let index = checklists[task.id]?.firstIndex(where: { $0.id == step.id }) else { return }
        checklists[task.id]![index].isChecked.toggle()
        enqueue(.checkStep(stepID: step.id, checked: !step.isChecked), for: task)
    }

    func renameStep(_ step: ChecklistItem, to title: String, in task: TodoTask) {
        guard let index = checklists[task.id]?.firstIndex(where: { $0.id == step.id }),
              checklists[task.id]![index].title != title else { return }
        checklists[task.id]![index].title = title
        enqueue(.renameStep(stepID: step.id, title: title), for: task)
    }

    func addStep(_ title: String, to task: TodoTask) {
        let title = title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        let step = ChecklistItem(id: temporaryIDPrefix + UUID().uuidString, title: title)
        checklists[task.id, default: []].append(step)
        enqueue(.addStep(stepID: step.id, title: title), for: task)
    }

    private func enqueue(_ kind: PendingEdit.Kind, for task: TodoTask) {
        guard isSignedIn else { return }   // sample data is local only
        pending.append(PendingEdit(taskID: task.id, listID: task.listID, kind: kind))
        persist()
        kick(fetch: false)
    }

    // MARK: Local copy

    private func persist() {
        guard isSignedIn else { return }
        let span = Trace.Span("Save locally")
        defer { span.end() }
        do {
            try Disk.save(pending, to: "outbox.json")
            try Disk.save(TaskSnapshot(tasks: tasks, taskLists: taskLists, categoryColors: categoryColors,
                                       checklists: checklists, lastSync: lastSync), to: "tasks.json")
        } catch {
            errorMessage = "Couldn't save your data for offline use: \(error.localizedDescription)"
        }
    }

    /// The name, address and photo, fetched again once a day.
    private func refreshProfile() async {
        guard isSignedIn, (profile?.fetched).map({ Date.now.timeIntervalSince($0) > 86_400 }) ?? true,
              let fresh = try? await GraphClient(auth: auth).profile() else { return }
        profile = fresh
        try? Disk.save(fresh, to: "profile.json")
    }

    private func loadCache() {
        pending = Disk.loadList(PendingEdit.self, from: "outbox.json") ?? []
        profile = Disk.load(Profile.self, from: "profile.json")
        notes = Disk.loadList(Note.self, from: "notes.json") ?? []
        if let saved = Disk.load(TaskSnapshot.self, from: "tasks.json") {
            (tasks, taskLists, categoryColors, checklists, lastSync) =
                (saved.tasks, ordered(saved.taskLists, by: listOrder), saved.categoryColors, saved.checklists, saved.lastSync)
        }
        if let saved = Disk.load(EventSnapshot.self, from: "events.json"), saved.weekStart == weekStart {
            events = saved.events
        }
    }

    private func loadSample() {
        events = SampleData.events(weekStart: weekStart)
        tasks = SampleData.tasks(weekStart: weekStart).map { var t = $0; t.listID = t.listName; return t }
        completedTasks = SampleData.completedTasks(now: .now).map { var t = $0; t.listID = t.listName; return t }
        taskLists = Set(tasks.map(\.listName)).sorted().map { TaskList(id: $0, name: $0) }
        categoryColors = SampleData.categoryColors
        if notes.isEmpty, let meeting = events.first(where: { !$0.isAllDay }) {
            var note = Note(name: "Sample.md", text: "# \(meeting.title)\n\n## Agenda\n- [x] Review last week\n- [ ] **Decide** the next steps\n\n## Follow-up\nNotes are plain Markdown files, with `code` too.\n\n```\nlaes --help\n```")
            note.link(to: meeting)
            notes = [note, Note(name: "Projects/Launch plan.md", text: "# Launch plan\n\nNotes can sit in folders, which are folders in OneDrive too.")]
        }
        #if DEBUG
        scaleSample()
        #endif
    }

    #if DEBUG
    /// `-demoScale N`: N times the sample meetings (each copy a little later), 10·N times the tasks and 20·N notes,
    /// for a heavy account in benchmarks.
    private func scaleSample() {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-demoScale"), index + 1 < args.count, let n = Int(args[index + 1]), n > 1 else { return }
        let baseEvents = events, baseTasks = tasks, baseNotes = notes
        events = (0..<n).flatMap { k in baseEvents.map { var e = $0; e.id += "-\(k)"; e.start += Double(k * 37 * 60); e.end += Double(k * 37 * 60); return e } }
        tasks = (0..<(10 * n)).flatMap { k in baseTasks.map { var t = $0; t.id += "-\(k)"; t.title += " \(k)"; t.due = t.due.map { $0 + Double(k % 9 - 4) * 86400 }; return t } }
        guard !notes.contains(where: { $0.name == "Projects/Note 0.md" }) else { return }   // paging the weeks reloads the sample: notes once
        let body = (1...12).map { "## Section \($0)\n- [ ] Follow up with the team on item \($0)\n- Discuss **budget** and `timeline`\n\nSome longer paragraph text about the project, decisions and next steps." }.joined(separator: "\n\n")
        // `-demoNotes N`: that many notes instead.
        let count = args.firstIndex(of: "-demoNotes").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil } ?? 20 * n
        notes = baseNotes + (0..<count).map { k in Note(name: (k % 3 == 0 ? "Projects/" : "") + "Note \(k).md", text: "# Note \(k)\n\n" + body) }
    }
    #endif
}
