import BoringKit
#if os(macOS)
import ServiceManagement
#endif
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(AppStore.self) private var store

    /// Outlook's categories, any seen on loaded events, and whatever is already marked private.
    private var categories: [String] {
        Set(store.categoryColors.keys).union(store.events.flatMap(\.categories)).union(store.privateCategories)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    enum Pane: String, CaseIterable, Identifiable {
        #if os(macOS)
        case general = "General", agent = "Agent", notifications = "Notifications", privateGroup = "Private Group", icon = "App Icon", feedback = "Feedback", about = "About & Legal"
        #else
        case general = "General", notifications = "Notifications", privateGroup = "Private Group", icon = "App Icon", feedback = "Feedback", about = "About & Legal"
        #endif
        var id: Self { self }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .notifications: "bell.badge"
            case .privateGroup: "eye.slash"
            case .icon: "paintpalette"
            #if os(macOS)
            case .agent: "sparkles"
            #endif
            case .feedback: "bubble.left.and.bubble.right"
            case .about: "info.circle"
            }
        }
    }
    @AppStorage("settingsPane") private var pane = Pane.general   // others open Settings on a pane by setting it
    @State private var notificationStatus: UNAuthorizationStatus?
    @Environment(\.scenePhase) private var scenePhase
    @State private var copiedPrompt = false
    @State private var inbox = FeedbackInbox.shared
    @State private var draft = ""
    @State private var sending = false
    @State private var sendFailed = false
    @AppStorage("accent") private var accent = Accent.indigo
    #if os(macOS)
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("showMenuBar") private var showMenuBar = true
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @AppStorage("askEnabled") private var askEnabled = true
    #endif

    #if os(iOS)
    @AppStorage("tasksStart") private var tasksStart = TasksStart.lists
    @Environment(\.dismiss) private var dismiss   // shown as a sheet from the gear

    var body: some View {
        NavigationStack {
            Form {
                if store.isOffline {
                    Section {
                        Label("You're offline", systemImage: "wifi.slash")
                    } footer: {
                        note(store.pending.isEmpty
                             ? "Changes you make are kept on this device and sync when you're back online."
                             : "\(store.pending.count) \(store.pending.count == 1 ? "change is" : "changes are") kept on this device and will sync when you're back online.")
                    }
                }
                account
                Section {
                    ForEach(Pane.allCases) { pane in
                        NavigationLink {
                            page(pane).navigationTitle(pane.rawValue)
                        } label: {
                            paneLabel(pane)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private var tasksOpens: some View {
        Section {
            Picker("Tasks opens", selection: $tasksStart) {
                Text("Your lists").tag(TasksStart.lists)
                Text("Planned: Overdue & Today").tag(TasksStart.dueNow)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("The Tasks tab opens")
        } footer: {
            note("Planned then shows what's overdue or due today. Back leads to your lists.")
        }
    }
    #else
    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: Binding<Pane?>(get: { pane }, set: { pane = $0 ?? .general })) { paneLabel($0).tag($0) }
                .navigationSplitViewColumnWidth(190)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            page(pane).navigationTitle(pane.rawValue)
        }
        .frame(width: 720, height: 520)
    }
    #endif

    @ViewBuilder private func page(_ pane: Pane) -> some View {
        switch pane {
        case .icon: IconEditor()
        #if os(macOS)
        case .general: form { account; general }
        case .agent: form { agent }
        #else
        case .general: form { general; tasksOpens }
        #endif
        case .notifications: form { notifications }
        case .privateGroup: form { privateGroup }
        case .feedback: form { feedback }.task { await inbox.load() }   // shown, so read: the dot goes
        case .about: form { about }
        }
    }

    private func form(@ViewBuilder _ content: () -> some View) -> some View {
        Form(content: content).formStyle(.grouped)
    }

    /// On the Mac at the top of General, on iPhone above the panes.
    @ViewBuilder private var account: some View {
        Section("Account") {
            if store.isSignedIn {
                LabeledContent {
                    Button("Sign Out") { store.signOut() }
                } label: {
                    AccountSummary(photoSize: 36)
                }
            } else {
                LabeledContent("Not signed in") {
                    Button("Sign In") { Task { await store.signIn() } }
                }
            }
        }
    }

    @ViewBuilder private var general: some View {
        #if os(macOS)
        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        Section {
            Toggle("Show in menu bar", isOn: $showMenuBar)
            Toggle("Open at login", isOn: Binding(get: { loginStatus == .enabled }, set: { on in
                do {
                    loginError = nil
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    loginError = error.localizedDescription
                }
                loginStatus = SMAppService.mainApp.status
            }))
            if let loginError { Text(loginError).font(.footnote).foregroundStyle(Color.overdue) }
        } footer: {
            note("Opens lães when you log in, so the menu bar and reminders are ready.")
        }
        #endif
        Section {
            LabeledContent("Accent colour") {
                HStack(spacing: 8) {   // swatches, not a menu: a menu draws every icon in the current tint
                    ForEach(Accent.allCases, id: \.self) { option in
                        Button { accent = option } label: {
                            Circle().fill(option.color).frame(width: 18, height: 18)
                                .overlay { if option == accent { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) } }
                                .padding(3)
                                .overlay(Circle().strokeBorder(option == accent ? option.color : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .help(option.title)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(option == accent ? .isSelected : [])
                    }
                }
            }
        }
        Section {
            Toggle("Keep notes in OneDrive", isOn: Binding(get: { store.notesEnabled }, set: { on in
                if on, store.isSignedIn { Task { await store.enableNotes() } } else { store.notesEnabled = on }
            }))
        } footer: {
            note("Notes are Markdown files in a OneDrive folder only lães uses. Switch this off if your account has no OneDrive or your organisation doesn't allow it; signing in then no longer asks for it.")
        }
        Section("Week") {
            @Bindable var store = store
            Picker("Week starts on", selection: $store.firstWeekday) {
                ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
            }
            Picker("Day starts at", selection: $store.firstHour) {
                ForEach(0...12, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
            }
            Picker("Day ends at", selection: $store.lastHour) {
                ForEach(13...24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
            }
        }
    }

    @ViewBuilder private var notifications: some View {
        @Bindable var store = store
        if let status = notificationStatus, status == .notDetermined || status == .denied {
            Section {
                LabeledContent(status == .denied ? "Notifications are off for lães" : "Notifications aren't allowed yet") {
                    if status == .denied {
                        Button("Turn On in Settings") { openNotificationSettings() }
                    } else {
                        Button("Allow") {
                            Task {
                                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                                await refreshNotificationStatus()
                            }
                        }
                    }
                }
            } footer: {
                note("Until the system allows them, none of the below reaches you.")
            }
        }
        Section {
            Toggle("Meeting reminders", isOn: $store.meetingReminders)
        } footer: {
            note("Five minutes before a meeting that has notes, lães shows them, including notes an AI tool wrote.")
        }
        .task { await refreshNotificationStatus() }
        .onChange(of: scenePhase) { Task { await refreshNotificationStatus() } }   // back from System Settings
        Section {
            Toggle("Badge on the app icon", isOn: $store.todoBadge)
            Toggle("Morning summary", isOn: $store.morningSummary)
            if store.morningSummary {
                DatePicker("At", selection: morningTime, displayedComponents: .hourAndMinute)
            }
        } header: {
            Text("To-dos")
        } footer: {
            note("The badge counts to-dos due today or overdue. On mornings with any, a notification says how many: numbers only, never what the to-dos say. All notifications are on until you switch them off, on each device.")
        }
    }

    /// Notifications do nothing unless the system allows them; the pane says so only when it doesn't.
    private func refreshNotificationStatus() async {
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func openNotificationSettings() {
        #if os(macOS)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=app.laes.Laes")!)
        #else
        UIApplication.shared.open(URL(string: UIApplication.openNotificationSettingsURLString)!)
        #endif
    }

    /// The summary's time of day, as the date picker wants it.
    private var morningTime: Binding<Date> {
        Binding(get: { Calendar.current.date(byAdding: .minute, value: store.morningMinute, to: Calendar.current.startOfDay(for: .now))! },
                set: { let at = Calendar.current.dateComponents([.hour, .minute], from: $0); store.morningMinute = at.hour! * 60 + at.minute! })
    }

    @ViewBuilder private var privateGroup: some View {
        Section {
            note("The private group is what you'd rather not have on screen, say when you share your screen or show someone your calendar: meetings in the calendar categories, tasks on the lists and notes in the folders you pick below. The eye button hides or shows the whole group at once. Hidden meetings stay on the calendar as plain blocks, so you still see the time is taken; hidden tasks and notes disappear. Nothing changes in Microsoft 365.")
        }
        Section("Calendar categories") {
            ForEach(categories, id: \.self) { name in
                Toggle(name, isOn: binding(\.privateCategories, name))
            }
        }
        Section("Task lists") {
            ForEach(store.taskLists) { list in
                Toggle(list.name, isOn: binding(\.privateListIDs, list.id))
            }
        }
        if !store.allNoteFolders.isEmpty {
            Section("Note folders") {
                ForEach(store.allNoteFolders, id: \.self) { folder in
                    Toggle(folder, isOn: binding(\.privateNoteFolders, folder))
                }
            }
        }
    }

    #if os(macOS)
    private var agentStatus: String {
        guard store.mcpEnabled else { return "Off" }
        guard let used = store.mcpLastUsed else { return "On, no tool has connected yet" }
        return "Connected: \(store.mcpLastClient ?? "an AI tool"), \(used.formatted(.relative(presentation: .named)))"
    }

    @ViewBuilder private var agent: some View {
        Section {
            @Bindable var store = store
            LabeledContent("Status", value: agentStatus)
            Button(store.mcpEnabled ? "Copy Setup Prompt for Claude or Codex" : "Turn On and Copy Setup Prompt for Claude or Codex") {
                store.mcpEnabled = true
                copy(MCPServer.setupPrompt)
                copiedPrompt = true
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.brand)
            if copiedPrompt {
                Label("Copied. Paste it into your AI tool and it will connect itself.", systemImage: "checkmark.circle")
                    .foregroundStyle(Color.subtle)
            }
        }
        Section {
            @Bindable var store = store
            Toggle("Let AI tools on this Mac connect", isOn: $store.mcpEnabled)
            if let error = store.mcpError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.overdue)
            }
            if store.mcpEnabled {
                DisclosureGroup("Details") {
                    LabeledContent("Address", value: MCPServer.url).textSelection(.enabled)
                    LabeledContent("Port") {
                        // Not the system ports below 1024.
                        TextField("Port", value: Binding(get: { store.mcpPort }, set: { store.mcpPort = min(max($0, 1024), 65535) }),
                                  format: .number.grouping(.never))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Button("Random") { store.mcpPort = Int.random(in: 10000...49151) }
                            .help("Pick another port if this one is taken")
                        Button("Default") { store.mcpPort = MCPServer.defaultPort }
                            .disabled(store.mcpPort == MCPServer.defaultPort)
                    }
                    LabeledContent("Claude Code") { Button("Copy Command") { copy(MCPServer.connectCommand) } }
                    LabeledContent("Other tools") { Button("Copy Access Token") { copy(MCPServer.token) } }
                    note("For Claude Code, paste the command into a terminal. Other tools need the address and the token as an \"Authorization: Bearer\" header. Treat the token like a password. After changing the port, connect your tools again: the address they saved no longer works.")
                }
            }
        } footer: {
            note("Runs an MCP server that only this Mac can reach, while lães is open. A connected tool can read your calendar, tasks and notes, add and change tasks and notes, and block time. Items hidden with the eye button are hidden from it too, including the notes of private meetings.")
        }
        let askUnavailable = AskModel.unavailableReason
        Section {
            Toggle("Ask lães", isOn: askUnavailable == nil ? $askEnabled : .constant(false))
                .disabled(askUnavailable != nil)
        } header: {
            Text("On this Mac")
        } footer: {
            note((askUnavailable.map { $0 + "\n\n" } ?? "")
                 + "Press Tab in search to get an answer from your tasks, notes and meetings. It is written on this Mac by Apple Intelligence; nothing is sent anywhere.")
        }
        Section {
            if store.agentActivity.isEmpty {
                Text("Nothing yet").foregroundStyle(Color.subtle)
            }
            ForEach(store.agentActivity) { entry in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        // While the eye hides the private group, no titles: an earlier call may have named a private item.
                        Text(entry.title.flatMap { store.showPrivate ? "\(entry.summary) “\($0)”" : nil } ?? entry.summary)
                        Text("\(entry.date.formatted(date: .abbreviated, time: .shortened)) · \(entry.client) · \(entry.tool)")
                            .font(.caption)
                            .foregroundStyle(Color.subtle)
                    }
                    Spacer(minLength: 0)
                    if entry.changed {
                        Image(systemName: "pencil")
                            .foregroundStyle(Color.subtle)
                            .help("Changed something")
                            .accessibilityLabel("Changed something")
                    }
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            HStack {
                Text("Activity")
                Spacer()
                Button("Clear") { store.clearAgentActivity() }
                    .disabled(store.agentActivity.isEmpty)
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    #endif

    @ViewBuilder private var about: some View {
        Section {
            LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            LabeledContent("Copyright", value: "© 2026 Julian Krenge")
        }
        Section("Your data") {
            note("Your calendar, tasks and notes go only to Microsoft, using your own sign-in. Notes, if you turn them on, are files in your own OneDrive. Everything is kept on this device for offline use, and the sign-in is stored in your Keychain. Signing out removes the local copy.")
            note("lães sends crash reports and anonymous usage counts, such as how often a task is added, to its developer's own server. They hold nothing from your calendar, tasks or notes, and they aren't linked to you or your Microsoft account.")
        }
        Section("Third-party software") {
            note("lães is built with Apple's system frameworks and three open-source libraries for crash reports and usage counts: BoringKit, KSCrash and the Aptabase Swift client, all under the MIT licence. Icons are Apple's SF Symbols.")
        }
        Section("Trademarks") {
            note("lães is an independent app and is not affiliated with or endorsed by Microsoft. Microsoft 365, Outlook and Microsoft To Do are trademarks of the Microsoft group of companies.")
        }
    }

    /// A pane in the list, with a dot on Feedback while a reply is unread.
    private func paneLabel(_ pane: Pane) -> some View {
        HStack {
            Label(pane.rawValue, systemImage: pane.icon)
            if pane == .feedback && inbox.unread {
                Spacer()
                Circle().fill(Color.red).frame(width: 8, height: 8).accessibilityLabel("New reply")
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        Section {
            TextEditor(text: $draft)
                .frame(minHeight: 90)
                .accessibilityLabel("Feedback")
            HStack {
                if sendFailed { Text("Couldn't send. Check your connection.").font(.callout).foregroundStyle(.red) }
                Spacer()
                Button(sending ? "Sending…" : "Send") {
                    Task {
                        sending = true
                        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        sendFailed = !(await inbox.send(message))
                        if !sendFailed { draft = "" }
                        sending = false
                    }
                }
                .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text("What's on your mind?")
        } footer: {
            note("Goes to the developer of lães, with the app version and your device model. Replies show up here.")
        }
        if !inbox.entries.isEmpty {
            Section("Your feedback") {
                ForEach(inbox.entries) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.message).lineLimit(4)
                        if let date = entry.date {
                            Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Color.subtle)
                        }
                        if let reply = entry.reply {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if entry.isNew { Circle().fill(Color.red).frame(width: 7, height: 7).accessibilityLabel("New") }
                                Text(reply).fontWeight(entry.isNew ? .semibold : .regular)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("Reply: \(reply)")
                        } else {
                            Text("No reply yet").font(.caption).foregroundStyle(Color.subtle)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Color.subtle).fixedSize(horizontal: false, vertical: true)
    }

    private func binding(_ set: ReferenceWritableKeyPath<AppStore, Set<String>>, _ value: String) -> Binding<Bool> {
        Binding(
            get: { store[keyPath: set].contains(value) },
            set: { if $0 { store[keyPath: set].insert(value) } else { store[keyPath: set].remove(value) } }
        )
    }
}
