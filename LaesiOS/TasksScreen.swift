import SwiftUI

/// Where the Tasks tab opens, set in Settings › General.
enum TasksStart: String { case lists, dueNow }

/// Views and lists. On iPhone tapping one pushes its tasks, and a task opens as a drawer. On iPad the lists sit
/// on the screen's background, with the chosen list's tasks and the open task's details on cards beside them.
struct TasksScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var listEdit: ListEdit?
    @State private var showOrderNote = false
    @State private var path: [TaskSource] = []
    @State private var source: TaskSource?   // iPad: the open list
    @State private var task: TodoTask?   // iPad: the open task
    @AppStorage("tasksStart") private var start = TasksStart.lists
    @AppStorage("plannedFilter") private var planned = PlannedFilter.dueNow
    @State private var query = ""   // a search across every list, shown in place of the lists (iPhone) or the open one (iPad)
    @State private var linked: TodoTask?   // iPhone: a task a widget opened, in a drawer

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        Group { if sizeClass == .regular { columns } else { stack } }
            .onChange(of: store.openTask, initial: true) {   // from a widget
                guard let id = store.openTask else { return }
                store.openTask = nil
                guard let found = store.visibleTasks.first(where: { $0.id == id }) else { return }
                if sizeClass == .regular { task = found } else { linked = found }
            }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            lists(Group { if isSearching { TaskSearchList(query: query) } else { List { rows } } })
                .searchable(text: $query, prompt: "Search tasks")
                .navigationDestination(for: TaskSource.self) { screen(for: $0) }
                .appToolbar()
        }
        .onChange(of: start, initial: true) {
            if start == .dueNow { (planned, path) = (.dueNow, [.planned]) } else { path = [] }
        }
        .sheet(item: $linked) { opened in
            let task = store.tasks.first { $0.id == opened.id || $0.id == store.adopted[opened.id] } ?? opened
            TaskDetails(task: task, close: { linked = nil }).id(opened.id)
        }
    }

    private var columns: some View {
        GeometryReader { geo in
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    SidebarSearch(prompt: "Search tasks", text: $query)
                    lists(List { rows }.sidebarList())
                }
                .frame(width: min(300, geo.size.width * 0.3))
                VStack(spacing: 0) {
                    HStack {
                        Text(isSearching ? "Results" : source.map(store.title(of:)) ?? "Tasks")
                            .font(.largeTitle.bold()).lineLimit(1).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if !isSearching, source != .completed { SortMenu().labelStyle(.iconOnly).font(.title3).frame(width: 44, height: 44) }
                    }
                    .padding(.leading, 20)
                    .padding(.trailing, 10)
                    .padding(.top, 14)
                    Group {
                        if isSearching {
                            TaskSearchList(query: query, opened: $task)
                        } else if source == .completed {
                            CompletedTasksScreen()
                        } else if let source {
                            TaskListScreen(source: source, opened: $task).id(source)
                        }
                    }
                    .scrollContentBackground(.hidden)   // the card shows through
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .card()
                // The stored task, so edits made in the details show in it.
                if let opened = task, let current = store.tasks.first(where: { $0.id == opened.id || $0.id == store.adopted[opened.id] }) {
                    ScrollView { TaskDetails(task: current, close: { task = nil }).padding([.horizontal, .bottom], 8) }
                        .id(opened.id)   // fresh state per task, as in the drawer
                        .frame(width: min(380, geo.size.width * 0.34))
                        .card()
                }
            }
        }
        .padScreen()
        .onChange(of: start, initial: true) {
            if start == .dueNow { (planned, source) = (.dueNow, .planned) } else if source == nil { source = .planned }
        }
        .onChange(of: source) { task = nil; query = "" }
    }

    @ViewBuilder private func screen(for source: TaskSource) -> some View {
        if source == .completed { CompletedTasksScreen(showsEye: true) } else { TaskListScreen(source: source) }
    }

    private func lists(_ list: some View) -> some View {
        list
            .modifier(ListEditor(edit: $listEdit))
            .navigationTitle(store.isSignedIn ? "Tasks" : "Tasks (sample)")
            .refreshable { await store.refresh() }
    }

    @ViewBuilder private var rows: some View {
        Section {
            row("Planned", "calendar", .planned)
            row("Important", "star", .important)
            row("All", "tray.full", .all)
            row("Completed", "checkmark.circle", .completed)
            ForEach(store.visibleLists.filter(\.isBuiltIn)) { row($0.name, $0.icon, .list($0.id)) }
        }
        Section("Lists") {
            ForEach(store.visibleLists.filter { !$0.isBuiltIn }) { list in
                link(.list(list.id)) { Text(list.name) }
                .swipeActions { ListActions(list: list, edit: $listEdit) }
            }
            .onMove { from, to in
                var shown = store.visibleLists.filter { !$0.isBuiltIn }
                shown.move(fromOffsets: from, toOffset: to)
                store.setListOrder(shown)
                showOrderNote = true
            }
            if showOrderNote { OrderNote(isShown: $showOrderNote) }
            Button("New List", systemImage: "plus") { listEdit = .new }.listRowSeparator(sizeClass == .regular ? .hidden : .automatic)
        }
    }

    private func row(_ name: String, _ icon: String, _ source: TaskSource) -> some View {
        link(source) { Label { Text(name) } icon: { Image(systemName: icon).foregroundStyle(Color.brandText) } }
    }

    /// iPhone pushes the list; on iPad the row selects it, and it shows on the card beside the lists.
    @ViewBuilder private func link(_ source: TaskSource, @ViewBuilder label: () -> some View) -> some View {
        let count = store.tasks(in: source).count
        if sizeClass == .regular {
            SidebarRow(isSelected: self.source == source, badge: count, action: { self.source = source }, label: label)
        } else {
            NavigationLink(value: source) { label().badge(count) }
        }
    }
}

/// One view's or list's tasks. Tapping a task raises its details as a drawer from the bottom; on iPad it opens
/// them on a card beside the list, and a second tap closes that.
struct TaskListScreen: View {
    @Environment(AppStore.self) private var store
    let source: TaskSource
    var opened: Binding<TodoTask?>?   // iPad: the task opens beside the list instead of in a drawer
    @AppStorage("plannedFilter") private var planned = PlannedFilter.dueNow   // the last one used
    @State private var draft = ""
    @State private var ignored: Set<String> = []   // words in the draft the user said aren't a date or a star
    @State private var typing = false   // the add bar has the keyboard
    @State private var selected: TodoTask?
    @State private var added: [String] = []   // tasks added on this screen, shown last
    @AppStorage("taskSort") private var sort = TaskSort.list

    private var isSingleList: Bool {
        if case .list = source { true } else { false }
    }

    var body: some View {
        let today = Calendar.laes.startOfDay(for: .now)
        let tasks = store.sortedTasks(in: source, planned: planned, now: .now, by: sort, addedLast: added)
        ScrollViewReader { proxy in
            List { Group {
                if source == .planned {
                    filters.listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                }
                // One flat list with the list's name in each row: sections per list cost too much space on a phone.
                ForEach(tasks) { task in
                    TaskListRow(task: task, today: today, showsList: !isSingleList, isSelected: opened?.wrappedValue?.id == task.id) {
                        if let opened { opened.wrappedValue = opened.wrappedValue?.id == task.id ? nil : task } else { selected = task }
                    }
                        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                }
                if tasks.isEmpty {
                    Text("Nothing here").foregroundStyle(Color.subtle).frame(maxWidth: .infinity).listRowSeparator(.hidden)
                }
            }.onCard(opened != nil) }
            .onChange(of: added) { _, ids in if let id = ids.last { withAnimation { proxy.scrollTo(id, anchor: .bottom) } } }
        }
        .listStyle(.plain)
        .navigationTitle(store.title(of: source))
        .toolbar {
            if opened == nil {   // iPad: sorting is beside the list's title on its card, the eye in the top row
                ToolbarItemGroup(placement: .topBarTrailing) {
                    SortMenu()
                    Button { store.showPrivate.toggle() } label: {
                        Label(store.showPrivate ? "Hide Private" : "Show Private", systemImage: store.showPrivate ? "eye" : "eye.slash")
                    }
                }
            }
        }
        .refreshable { await store.refresh() }
        .safeAreaInset(edge: .bottom) { if source != .important { addBar(today: today) } }
        .sheet(item: $selected) { opened in
            // The stored task, so edits made in the drawer show in it.
            let task = store.tasks.first { $0.id == opened.id || $0.id == store.adopted[opened.id] } ?? opened
            TaskDetails(task: task, close: { selected = nil })
                .id(opened.id)   // fresh state per task: a quick switch kept the old one's held edits and saved them to the new task
        }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(PlannedFilter.allCases, id: \.self) { filter in
                    Button(filter.rawValue) { planned = filter }
                        .buttonStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(planned == filter ? Color.white : Color.primary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(planned == filter ? Color.brand : Color.primary.opacity(0.07), in: Capsule())
                        .accessibilityAddTraits(planned == filter ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    /// New tasks go to the open list (else To Do's default list); in Planned they are due on the filter's day.
    /// A day or "star" typed into the title is underlined, shown as a badge above, and applied instead.
    private func addBar(today: Date) -> some View {
        let quick = QuickAdd(draft, now: .now, ignoring: ignored)
        return HStack(spacing: 10) {
            Image(systemName: "plus").fontWeight(.semibold).foregroundStyle(Color.brandText)
            EntryField(prompt: source == .planned ? planned.addPrompt : "Add a task", text: $draft, isEditing: $typing) { add(today: today) }
                .overlay(alignment: .leading) { QuickAddUnderline(quick: quick, text: draft) }
        }
        .padding(.horizontal, 18)
        .frame(height: 48)
        .glassCapsule()
        .overlay(alignment: .top) {
            // Badges for the words read, and a way out of the keyboard: Return keeps it up for the next task.
            HStack(alignment: .bottom, spacing: 8) {
                QuickAddBadges(quick: quick, draft: draft, ignored: $ignored)
                Spacer(minLength: 0)
                if typing {
                    Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
                    .glassCapsule()
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .alignmentGuide(.top) { $0[.bottom] + 8 }   // above the bar without moving the list
            .animation(.snappy, value: typing)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func add(today: Date) {
        var listID: String?
        if case .list(let id) = source { listID = id }
        let quick = QuickAdd(draft, now: .now, ignoring: ignored)
        guard let task = store.addTask(quick, otherwise: source == .planned ? planned.newTaskDay(today: today) : nil, listID: listID) else { return }
        added.append(task.id)
        (draft, ignored) = ("", [])
    }
}

private extension View {
    /// iPad: a list's rows are see-through, so the card they sit on shows. Goes on the rows, inside the list.
    func onCard(_ isOnCard: Bool) -> some View { listRowBackground(isOnCard ? Color.clear : nil) }
}

/// How the open list's tasks are ordered.
struct SortMenu: View {
    @AppStorage("taskSort") private var sort = TaskSort.list

    var body: some View {
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker("Sort by", selection: $sort) {
                ForEach(TaskSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
    }
}

/// Open matches in every list, then completed ones. On iPad the tapped task opens beside it, else as a drawer.
struct TaskSearchList: View {
    @Environment(AppStore.self) private var store
    let query: String
    var opened: Binding<TodoTask?>?
    @State private var selected: TodoTask?

    var body: some View {
        let today = Calendar.laes.startOfDay(for: .now)
        let open = searchTasks(store.visibleTasks, query)
        let done = searchTasks(store.visibleCompleted, query)
        List { Group {
            ForEach(open) { task in
                TaskListRow(task: task, today: today, showsList: true, isSelected: opened?.wrappedValue?.id == task.id, query: query) {
                    if let opened { opened.wrappedValue = opened.wrappedValue?.id == task.id ? nil : task } else { selected = task }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            }
            if !done.isEmpty {
                Section("Completed") {
                    ForEach(done) { CompletedTaskRow(task: $0, query: query).listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)) }
                }
            }
            if open.isEmpty, done.isEmpty {
                Text(store.isLoadingCompleted ? "Searching…" : "No tasks match").foregroundStyle(Color.subtle)
                    .frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
        }.onCard(opened != nil) }
        .listStyle(.plain)
        .task { await store.loadCompleted() }   // so done tasks are found too
        .sheet(item: $selected) { opened in
            let task = store.tasks.first { $0.id == opened.id || $0.id == store.adopted[opened.id] } ?? opened
            TaskDetails(task: task, close: { selected = nil }).id(opened.id)
        }
    }
}

/// Done tasks by day, newest first; the last 30 days at first. Tapping a tick reopens the task.
struct CompletedTasksScreen: View {
    @Environment(AppStore.self) private var store
    var showsEye = false   // iPhone: as on the other task screens; on iPad it sits over the details

    var body: some View {
        let groups = completedGroups(store.visibleCompleted, now: .now)
        List { Group {
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.tasks) { CompletedTaskRow(task: $0).listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)) }
                }
            }
            if store.isLoadingCompleted {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else {
                if groups.isEmpty {
                    Text("Nothing completed lately").foregroundStyle(Color.subtle).frame(maxWidth: .infinity).listRowSeparator(.hidden)
                }
                if store.isSignedIn {
                    Button("Show Older") { Task { await store.loadOlderCompleted() } }.listRowSeparator(.hidden)
                }
            }
        }.onCard(!showsEye) }
        .listStyle(.plain)
        .navigationTitle("Completed")
        .toolbar {
            if showsEye {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { store.showPrivate.toggle() } label: {
                        Label(store.showPrivate ? "Hide Private" : "Show Private", systemImage: store.showPrivate ? "eye" : "eye.slash")
                    }
                }
            }
        }
        .refreshable { await store.refresh() }
        .task { await store.loadCompleted() }
    }
}
