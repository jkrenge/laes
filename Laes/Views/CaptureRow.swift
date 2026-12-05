#if os(macOS)
import SwiftUI

/// The search panel's last row while something is typed: what it would add, and ⌘Return or a click to add it.
/// Its kind, list and day can be changed first.
struct CaptureRow: View {
    @Environment(AppStore.self) private var store
    let model: CaptureModel
    let capture: Capture
    let now: Date
    let added: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "plus").foregroundStyle(Color.brandText).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Button(action: add) {
                    HStack(spacing: 6) {
                        Text(capture.title).lineLimit(1)
                        if model.byModel {
                            Image(systemName: "sparkles").font(.caption).foregroundStyle(Color.subtle).help("Suggested on this Mac")
                                .accessibilityHidden(true)
                        }
                        Spacer(minLength: 8)
                        Keycap("⌘↩")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(spoken)
                .accessibilityHint("Shortcut: Command-Return.")
                controls.font(.caption).foregroundStyle(Color.subtle)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.top, 4)
    }

    /// "Add task ▾ · Thursdays, weekly · Finance ▾ · 3 Dec".
    private var controls: some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Kind", selection: Binding(get: { capture.kind }, set: { kind in model.edit { $0.kind = kind } })) {
                    ForEach(Capture.Kind.allCases, id: \.self) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                .pickerStyle(.inline)
            } label: { Text("Add \(capture.kind.rawValue)") }
            .accessibilityLabel("Kind: \(capture.kind.title)")
            ForEach(details, id: \.self) { Text("·"); Text($0) }
            if capture.kind == .task, let list = lists.first(where: { $0.id == capture.listID }) {
                Text("·")
                Menu {
                    Picker("List", selection: Binding(get: { list.id }, set: { id in model.edit { $0.listID = id } })) {
                        ForEach(lists) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.inline)
                } label: { Text(list.name) }
                .accessibilityLabel("List: \(list.name)")
            }
            if capture.kind != .note { Text("·"); day }
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .fixedSize()
    }

    /// A task's due day or a meeting's start, or a way to give a task one.
    @ViewBuilder private var day: some View {
        let cal = Calendar.laes
        if capture.kind == .meeting {
            DatePicker("Starts", selection: Binding(get: { capture.start(now: now) }, set: { date in
                model.edit { ($0.day, $0.time) = (cal.startOfDay(for: date), cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)) }
            }), displayedComponents: [.date, .hourAndMinute])
            .labelsHidden()
            .datePickerStyle(.compact)
        } else if let due = capture.day {
            DatePicker("Due", selection: Binding(get: { due }, set: { date in model.edit { $0.day = cal.startOfDay(for: date) } }), displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
            if capture.repeats == nil {   // a repeat needs its day
                Button { model.edit { $0.day = nil } } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Remove due date")
            }
        } else {
            Button("No date") { model.edit { $0.day = cal.startOfDay(for: now) } }
                .accessibilityLabel("Add a due date")
        }
    }

    private var lists: [TaskList] { store.captureLists }

    /// What the row says besides its controls: a repeat, a reminder, a meeting's length, a note's first words.
    private var details: [String] {
        switch capture.kind {
        case .task:
            var parts: [String] = []
            if let rule = capture.repeats {
                parts.append(rule.unit == .weekly && rule.interval == 1 ? capture.day.map { $0.formatted(.dateTime.weekday(.wide)) + "s, weekly" } ?? "weekly"
                             : rule.every.lowercased())
            }
            if let time = capture.time { parts.append("remind at " + clock(time)) }
            return parts
        case .meeting: return ["\(capture.minutes ?? 60) min"]
        case .note: return [capture.body.isEmpty ? "New note" : askOneLine(capture.body)].map { String($0.prefix(40)) }
        }
    }

    /// "Add task Review invoices, every Thursday, list Finance".
    private var spoken: String {
        var parts = ["Add \(capture.kind.rawValue) \(capture.title)"]
        switch capture.kind {
        case .task:
            if let rule = capture.repeats {
                parts.append(rule.unit == .weekly && rule.interval == 1 ? capture.day.map { "every " + $0.formatted(.dateTime.weekday(.wide)) } ?? "weekly"
                             : rule.every.lowercased())
            } else if let due = capture.day {
                parts.append("due " + due.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            }
            if let time = capture.time { parts.append("reminder at " + clock(time)) }
            if let list = lists.first(where: { $0.id == capture.listID }) { parts.append("list " + list.name) }
        case .meeting:
            parts.append(capture.start(now: now).formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
            parts.append("\(capture.minutes ?? 60) minutes")
        case .note:
            if !capture.body.isEmpty { parts.append(String(askOneLine(capture.body).prefix(80))) }
        }
        return parts.joined(separator: ", ")
    }

    private func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    private func add() {
        // The model's live reading: a ⌘↩ shortcut can keep an action from a few keystrokes back ("Dec 2" of "Dec 24").
        store.add(model.capture ?? capture, byModel: model.byModel, now: .now)
        added()
    }
}
#endif
