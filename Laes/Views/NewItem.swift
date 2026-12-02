#if os(macOS)
import SwiftUI

extension FocusedValues {
    /// What ⌘N makes in the window in front: a note, a task or a meeting, by its view.
    @Entry var newItem: NewItem?
}

struct NewItem {
    var title: String
    var make: () -> Void
}

/// File › New: the front window's new item, or a window when there is none.
struct NewItemCommand: View {
    @FocusedValue(\.newItem) private var item
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(item?.title ?? "New Window") { if let item { item.make() } else { openWindow(id: "main") } }
            .keyboardShortcut("n")
    }
}

/// A meeting of yours, starting now unless changed.
struct NewMeetingSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var start = Date.now
    @State private var minutes = 60

    var body: some View {
        Form {
            TextField("Title", text: $title, prompt: Text("New meeting"))
            DatePicker("Starts", selection: $start)
            Picker("Length", selection: $minutes) {
                ForEach([15, 30, 45, 60, 90, 120], id: \.self) { Text(Duration.seconds($0 * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) }
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Meeting") {
                    let (title, start, minutes) = (title.trimmingCharacters(in: .whitespaces), start, minutes)
                    Task { await store.addEvent(title: title.isEmpty ? "New meeting" : title, start: start, minutes: minutes) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 400)
        .navigationTitle("New Meeting")
    }
}
#endif
