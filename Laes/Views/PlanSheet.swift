#if os(macOS)
import SwiftUI

extension FocusedValues {
    /// Opens Plan My Day in the window in front.
    @Entry var planDay: Binding<Bool>?
}

/// Today's open to-dos placed in today's free time; the ticked ones are blocked in the calendar.
struct PlanSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var inputs: (tasks: [TodoTask], gaps: [DateInterval])?   // taken once, so the plan holds still while open
    @State private var durations: [String: Int] = [:]
    @State private var estimated = false
    @State private var unticked: Set<String> = []
    private let now = Date.now
    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Plan My Day").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if let inputs {
                let plan = planDay(tasks: inputs.tasks, durations: durations, gaps: inputs.gaps, now: now)
                if inputs.tasks.isEmpty {
                    empty("Nothing due today.")
                } else {
                    if plan.blocks.isEmpty { empty("No free time left today.") }
                    ForEach(plan.blocks) { row($0) }
                    if !plan.leftOver.isEmpty {
                        Text("Doesn't fit today").font(.caption.weight(.semibold)).foregroundStyle(Color.subtle).padding(.top, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(plan.leftOver) { task in
                            HStack(spacing: 10) {
                                Text(task.title).lineLimit(1).foregroundStyle(Color.subtle)
                                Spacer(minLength: 8)
                                duration(task, planMinutes(durations[task.id]))
                            }
                        }
                    }
                }
                HStack {
                    if estimated { Text("Durations estimated on this Mac").font(.caption).foregroundStyle(Color.subtle) }
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Block Time") { block(plan.blocks.filter { !unticked.contains($0.id) }) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(plan.blocks.allSatisfy { unticked.contains($0.id) })
                }
                .padding(.top, 4)
            } else {
                HStack { ProgressView().controlSize(.small); Text("Estimating durations…").foregroundStyle(Color.subtle) }
                    .frame(maxWidth: .infinity).padding(24)
            }
        }
        .padding(20)
        .frame(width: 460)
        .task {
            let found = planInputs(tasks: store.visibleTasks, events: store.events, now: now, firstHour: store.firstHour, lastHour: store.lastHour)
            if let minutes = await estimateMinutes(found.tasks) { (durations, estimated) = (minutes, true) }
            inputs = found
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).foregroundStyle(Color.subtle).frame(maxWidth: .infinity).padding(.vertical, 16)
    }

    private func row(_ block: PlanBlock) -> some View {
        let range = "\(block.start.formatted(Self.time))–\(block.end.formatted(Self.time))"
        return HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { !unticked.contains(block.id) }, set: { if $0 { unticked.remove(block.id) } else { unticked.insert(block.id) } })) {
                HStack(spacing: 10) {
                    Text(range).monospacedDigit().foregroundStyle(Color.subtle).frame(width: 110, alignment: .leading)
                    Text(block.task.title).lineLimit(1).foregroundStyle(block.task.due.map { $0 < Calendar.laes.startOfDay(for: now) } == true ? Color.overdue : .primary)
                }
            }
            .toggleStyle(.checkbox)
            .accessibilityLabel("\(block.task.title), \(range)")
            Spacer(minLength: 8)
            duration(block.task, block.minutes)
        }
    }

    /// −15 and +15 minutes; the plan is placed again.
    private func duration(_ task: TodoTask, _ minutes: Int) -> some View {
        HStack(spacing: 6) {
            Text("\(minutes) min").monospacedDigit().foregroundStyle(Color.subtle)
            Stepper("Duration", value: Binding(get: { minutes }, set: { durations[task.id] = $0 }), in: 15...120, step: 15)
                .labelsHidden()
                .accessibilityLabel("Duration of \(task.title)")
                .accessibilityValue("\(minutes) minutes")
        }
    }

    /// One meeting per ticked row, as dragging a task into the hours makes, one after the other.
    private func block(_ blocks: [PlanBlock]) {
        Task { for block in blocks { await store.addEvent(title: block.task.title, start: block.start, minutes: block.minutes) } }
        dismiss()
    }
}
#endif
