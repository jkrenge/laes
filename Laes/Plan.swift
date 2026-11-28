import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Plan My Day: today's open to-dos placed in the free time of today's calendar. Ours, below; the model only guesses how long each takes.

/// Free time from `from` (rounded up to the quarter hour) to `to`. Meetings marked free, cancelled, declined or all-day
/// don't take time; overlapping ones merge. Gaps under 15 minutes are dropped.
func freeGaps(events: [CalendarEvent], from: Date, to: Date) -> [DateInterval] {
    let from = Date(timeIntervalSinceReferenceDate: (from.timeIntervalSinceReferenceDate / 900).rounded(.up) * 900)
    let busy = events.filter { $0.showAs != .free && !$0.isCancelled && $0.response != .declined && !isAllDayBar($0) && $0.end > from && $0.start < to }
        .sorted { $0.start < $1.start }
    var gaps: [DateInterval] = [], cursor = from
    for event in busy {
        if event.start > cursor { gaps.append(DateInterval(start: cursor, end: min(event.start, to))) }
        cursor = max(cursor, event.end)
    }
    if cursor < to { gaps.append(DateInterval(start: cursor, end: to)) }
    return gaps.filter { $0.duration >= 900 }
}

/// A task's time: 30 minutes unless told otherwise, on the quarter hour, from 15 minutes to two hours.
func planMinutes(_ minutes: Int?) -> Int { min(max(Int((Double(minutes ?? 30) / 15).rounded()) * 15, 15), 120) }

struct PlanBlock: Identifiable, Equatable {
    var task: TodoTask
    var start: Date
    var minutes: Int
    var end: Date { start.addingTimeInterval(Double(minutes) * 60) }
    var id: String { task.id }
}

/// Overdue first, then important, then the rest; each in the first gap it fits, from the gap's start. What fits nowhere is left over.
func planDay(tasks: [TodoTask], durations: [String: Int], gaps: [DateInterval], now: Date, calendar: Calendar = .laes) -> (blocks: [PlanBlock], leftOver: [TodoTask]) {
    let today = calendar.startOfDay(for: now)
    func rank(_ task: TodoTask) -> Int { (task.due ?? today) < today ? 0 : task.isImportant ? 1 : 2 }
    let ordered = tasks.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    var gaps = gaps, blocks: [PlanBlock] = [], leftOver: [TodoTask] = []
    for task in ordered {
        let minutes = planMinutes(durations[task.id])
        if let index = gaps.firstIndex(where: { $0.duration >= Double(minutes) * 60 }) {
            let block = PlanBlock(task: task, start: gaps[index].start, minutes: minutes)
            blocks.append(block)
            gaps[index] = DateInterval(start: block.end, end: gaps[index].end)
        } else {
            leftOver.append(task)
        }
    }
    return (blocks.sorted { $0.start < $1.start }, leftOver)
}

/// What there is to plan today: open tasks due today or before, without those already blocked today (a meeting of the
/// lães category with the task's title, as dragging a task into the hours makes), and the free time between now and the last hour shown.
func planInputs(tasks: [TodoTask], events: [CalendarEvent], now: Date, firstHour: Int, lastHour: Int,
                calendar: Calendar = .laes) -> (tasks: [TodoTask], gaps: [DateInterval]) {
    let day = calendar.startOfDay(for: now), tomorrow = calendar.date(byAdding: .day, value: 1, to: day)!
    let blocked = Set(events.filter { $0.isOwn && $0.start >= day && $0.start < tomorrow }.map(\.title))
    let due = tasks.filter { $0.completed == nil && ($0.due ?? tomorrow) < tomorrow && !blocked.contains($0.title) }
    let first = calendar.date(byAdding: .hour, value: firstHour, to: day)!, last = calendar.date(byAdding: .hour, value: lastHour, to: day)!
    return (due, freeGaps(events: events, from: max(now, first), to: last))
}

/// Minutes per task, guessed on this device; nil when Ask is off or the model can't be used or fails.
func estimateMinutes(_ tasks: [TodoTask]) async -> [String: Int]? {
    #if canImport(FoundationModels)
    if #available(macOS 26.0, iOS 26.0, *), AskModel.isOn, !tasks.isEmpty {
        let list = tasks.enumerated().map { index, task in
            let notes = task.notes.replacingOccurrences(of: "\n", with: " ").prefix(150)
            return "[\(index + 1)] \(task.title)" + (notes.isEmpty ? "" : " · \(notes)")
        }.joined(separator: "\n")
        let session = LanguageModelSession(instructions: """
            Estimate how many minutes each numbered to-do takes to do, from its title and note. \
            Give one estimate per to-do, in the same order.
            """)
        guard let minutes = try? await session.respond(to: list, generating: GeneratedMinutes.self).content.minutes else { return nil }
        return Dictionary(zip(tasks.map(\.id), minutes.compactMap(Int.init)), uniquingKeysWith: { first, _ in first })
    }
    #endif
    return nil
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Generable struct GeneratedMinutes {
    @Guide(description: "Minutes for each to-do, in order", .element(.anyOf((1...8).map { String($0 * 15) })))
    var minutes: [String]
}
#endif
