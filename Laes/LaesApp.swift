import BoringKit
import SwiftUI

@main
struct LaesApp: App {
    @State private var store: AppStore
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("accent") private var accent = Accent.indigo

    init() {
        Reporting.start()
        let store = AppStore()
        _store = State(initialValue: store)
        Task { await Self.sync(store) }
        #if DEBUG
        // Launched in the background, macOS sometimes restores the app with no window; open one for the shot or demo.
        guard ProcessInfo.processInfo.arguments.contains("-shot") || ProcessInfo.processInfo.arguments.contains("-demo") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard !NSApp.windows.contains(where: \.isVisible) else { return }
            let items = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
            if let new = items.first(where: { $0.keyEquivalent == "n" && $0.keyEquivalentModifierMask == .command }) {
                new.menu?.performActionForItem(at: new.menu!.index(of: new))
            }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .id(accent)   // the accent is read while drawing: redraw everything when Settings changes it
                .environment(store)
                .updatePrompt()   // a newer version on the Mac App Store
                .task { IconDesign.saved?.showInDock() }   // macOS forgets a changed Dock icon when the app quits
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await store.refreshIfStale() }
                }
                #if DEBUG
                .task { await Self.shootIfAsked(store) }
                .task {
                    guard ProcessInfo.processInfo.arguments.contains("-mcpCheck") else { return }
                    try? await Task.sleep(for: .seconds(6))   // signed in, cache loaded, server listening
                    await MCPServer.check(store)
                }
                .task {
                    guard ProcessInfo.processInfo.arguments.contains("-askCheck") else { return }   // with -demo: the sample data
                    try? await Task.sleep(for: .seconds(3))
                    await AskModel.check(store)
                }
                #endif
        }
        .defaultSize(width: 1440, height: 960)

        .commands {
            HelpCommands()
            CommandGroup(replacing: .newItem) { NewItemCommand() }
            CommandMenu("Task") { TaskMenu().environment(store) }
        }

        Window("lães Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 520, height: 640)

        Settings {
            SettingsView().environment(store)
        }

        MenuBarExtra("lães today", image: "MenuBarIcon", isInserted: $showMenuBar) {
            TodayPanel().environment(store).id(accent)
        }
        .menuBarExtraStyle(.window)
    }

    /// Background sync every 5 minutes for as long as the app runs, windows or not. Started once, from init.
    private static func sync(_ store: AppStore) async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-benchViews") { return }   // measure switching, not syncing
        #endif
        while !Task.isCancelled {
            await store.refresh()
            try? await Task.sleep(for: .seconds(300))
        }
    }

    #if DEBUG
    /// `-demo -shot <file.png> [-openFirstNote]`: saves the window as an image and quits. For the website's screenshots.
    private static func shootIfAsked(_ store: AppStore) async {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-shot"), index + 1 < args.count else { return }
        if args.contains("-openFirstNote") { store.openNote = store.notes.first?.name }
        // Outside any SwiftUI update: drawing the window from inside one never returns.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            defer { NSApp.terminate(nil) }
            guard let window = NSApp.windows.filter(\.isVisible).max(by: { $0.frame.width < $1.frame.width }),
                  let frame = window.contentView?.superview,
                  let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[index + 1]))
        }
    }
    #endif
}

/// The Task menu acts on the task selected in the task list.
private struct TaskMenu: View {
    @FocusedValue(\.selectedTask) private var task
    @FocusedValue(\.planDay) private var planDay
    var body: some View {
        TaskActions(task: task)
        Divider()
        Button("Plan My Day…") { planDay?.wrappedValue = true }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(planDay == nil)
    }
}
