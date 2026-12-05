import BackgroundTasks
import BoringKit
import SwiftUI

@main
struct LaesiOSApp: App {
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("accent") private var accent = Accent.indigo
    @AppStorage("accentShown") private var accentShown = Accent.indigo
    private static let refreshTask = "app.laes.Laes.refresh"   // also in Info.plist

    init() { Reporting.start() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .updatePrompt()   // a newer version on the App Store
                .tint(accent.text)   // live, Settings sheet included
                // Colours read while drawing follow on a redraw, which would also close Settings: done when it closes.
                .id(accentShown)
                // iOS stops the app in the background: sync when it comes back, and ask to be woken now and then meanwhile.
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { Task { await store.refreshIfStale() } }
                    if phase == .background { Self.scheduleRefresh() }
                }
        }
        // iOS decides when (by how the app is used, typically a few times a day) and allows about 30 seconds:
        // queued changes go out and the saved copy is brought up to date.
        .backgroundTask(.appRefresh(Self.refreshTask)) {
            await Self.scheduleRefresh()   // each request runs once, so ask for the next one first
            await store.refresh()
            await store.writeToday()   // now, not after the usual pause: iOS may suspend the app any moment
        }
    }

    private static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = .now.addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

struct RootView: View {
    @Environment(AppStore.self) private var store
    @State private var tab = 0
    @State private var calendarToToday = 0   // a tap on Calendar while it is showing: back to today

    var body: some View {
        TabView(selection: Binding(get: { tab }, set: { new in
            Trace.ui("Switch tab", ["calendar", "tasks", "notes", "ask"][new])   // from the tap, so it includes the update
            if new == 0, tab == 0 { calendarToToday += 1 }
            tab = new
        })) {
            Tab("Calendar", systemImage: "calendar", value: 0) {
                NavigationStack { CalendarScreen(toToday: calendarToToday).appToolbar() }
            }
            Tab("Tasks", systemImage: "checklist", value: 1) {
                TasksScreen()
            }
            Tab("Notes", systemImage: "note.text", value: 2) {
                NotesScreen()
            }
            if AskModel.isOn {
                Tab("Ask", systemImage: "sparkles", value: 3) {
                    AskScreen(open: open)
                }
            }
        }
        .onChange(of: store.openNote, initial: true) {
            if store.openNote != nil { tab = 2 }   // NotesScreen then opens it
        }
        .onChange(of: store.openTab, initial: true) { _, open in   // from the Open lães shortcut
            if let open { (tab, store.openTab) = (open, nil) }
        }
        // From the widgets. The screens open the item; one not loaded here just shows its tab.
        .onOpenURL { url in
            switch DeepLink(url) {
            case .calendar: tab = 0
            case .tasks: tab = 1
            case .task(let id): (tab, store.openTask) = (1, id)
            case .event(let id):
                tab = 0
                if let event = store.visibleEvents.first(where: { $0.id == id }) { store.show(event: event) }
            case .join(let link): UIApplication.shared.open(link)
            case nil: break
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let message = store.errorMessage { errorBar(message) }
        }
    }

    /// An item an answer cites, on its own tab.
    private func open(_ hit: SearchResults.Hit) {
        switch hit.target {
        case .task(let id): (tab, store.openTask) = (1, id)
        case .note(let name): store.openNote = name   // switches to Notes
        case .event(let event):
            tab = 0
            store.show(event: event)
        }
    }

    private func errorBar(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.important).accessibilityHidden(true)
            Text(message).font(.footnote).lineLimit(3)
            Spacer(minLength: 0)
            Button { store.errorMessage = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel("Dismiss error")
        }
        .padding(.leading, 14)
        .background(.bar)
    }
}

/// iPad: the search field at the top of a screen's list. The navigation bar's own would sit a row lower.
struct SidebarSearch: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.subtle).accessibilityHidden(true)
            TextField(prompt, text: $text).autocorrectionDisabled().submitLabel(.search)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }.labelStyle(.iconOnly).foregroundStyle(Color.subtle)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}

/// iPad: a row of the list at a screen's left: tapped to open, rounded and tinted while open.
struct SidebarRow<Label: View>: View {
    let isSelected: Bool
    var badge = 0
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        // Not a Button: a plain one would lose the tint of a label's icon.
        label.frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
            .badge(badge)
            .listRowBackground(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isSelected ? Color.primary.opacity(0.08) : .clear))
            .listRowSeparator(.hidden)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    /// iPad: the list at a screen's left, on the screen's own background and close under the search field.
    func sidebarList() -> some View {
        listStyle(.sidebar).scrollContentBackground(.hidden).contentMargins(.top, 4, for: .scrollContent)
    }

    /// iPad: Tasks and Notes are one screen, list at the left and cards beside it, so the settings and the eye
    /// share the row of the Calendar, Tasks, Notes switch, as in Calendar. Columns of their own sit a row lower.
    func padScreen() -> some View {
        NavigationStack {
            padding([.trailing, .bottom], 12)
                .padding(.top, 6)
                .navigationBarTitleDisplayMode(.inline)
                .appToolbar()
        }
    }

    /// The controls every main screen has, at the top right: sync state, settings, and the private toggle last.
    func appToolbar() -> some View { modifier(AppToolbar()) }
}

private struct AppToolbar: ViewModifier {
    func body(content: Content) -> some View {
        content.toolbar { AppToolbarItems() }
    }
}

/// Settings (a spinner in its place while refreshing, a mark on it while offline), then the private toggle, which stays the rightmost item. A screen with buttons of its own
/// at the top right puts these after them.
struct AppToolbarItems: ToolbarContent {
    @Environment(AppStore.self) private var store
    @State private var showsSettings = false

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if store.isSyncing || !store.working.isEmpty {   // takes the gear's place while it runs
                ProgressView().accessibilityLabel(store.working.last.map { "\($0)…" } ?? "Refreshing")
            } else {
                Button { showsSettings = true } label: {
                    Image(systemName: "gearshape").accessibilityLabel("Settings")   // a Label in the toolbar drops overlays
                        .overlay(alignment: .topTrailing) {   // a reply to feedback is unread
                            if FeedbackInbox.shared.unread { Circle().fill(Color.red).frame(width: 7, height: 7).offset(x: 3, y: -2) }
                        }
                        .overlay(alignment: .bottomTrailing) {   // offline: edits wait in the local queue, Settings says so
                            if store.isOffline {
                                Image(systemName: "wifi.slash").font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 13, height: 13).background(Color.subtle, in: Circle()).offset(x: 5, y: 4)
                            }
                        }
                }
                .accessibilityValue([FeedbackInbox.shared.unread ? "New reply to your feedback" : nil, store.isOffline ? "Offline" : nil]
                    .compactMap { $0 }.joined(separator: ", "))
            }
            Button { store.showPrivate.toggle() } label: {
                Label(store.showPrivate ? "Hide Private" : "Show Private", systemImage: store.showPrivate ? "eye" : "eye.slash")
            }
            // on the eye, not the gear: a refresh swaps the gear out and would close the sheet
            .sheet(isPresented: $showsSettings, onDismiss: {
                UserDefaults.standard.set(UserDefaults.standard.string(forKey: "accent"), forKey: "accentShown")
            }) { SettingsView() }
        }
    }
}
