import SwiftUI
import WidgetKit

@main
struct LaesWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        MeetingLiveActivity()
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: Provider()) { TodayView(entry: $0) }
            .configurationDisplayName("Today")
            .description("Your next meetings and the to-dos due today, overdue ones first.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { TodayEntry(.sample(), at: .now, calendar: .current) }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let snapshot = context.isPreview ? TodaySnapshot.read() ?? .sample() : TodaySnapshot.read()
        completion(TodayEntry(snapshot, at: .now, calendar: .current))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        completion(Timeline(entries: entries(from: TodaySnapshot.read(), now: .now, calendar: .current), policy: .atEnd))
    }
}

// The app's colours (Layout.swift), which the extension doesn't compile.
extension Color {
    static func dynamic(light: UIColor, dark: UIColor) -> Color { Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light }) }
    /// parcelLab indigo, lighter on a dark background so small text stays readable.
    static let brandText = dynamic(light: UIColor(red: 0x3D / 255, green: 0x3A / 255, blue: 0xD3 / 255, alpha: 1),
                                   dark: UIColor(red: 0.62, green: 0.61, blue: 1.0, alpha: 1))
    static let overdue = dynamic(light: UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1),
                                 dark: UIColor(red: 1.0, green: 0.45, blue: 0.42, alpha: 1))
}

private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
private func todoCount(_ n: Int) -> String { n == 1 ? "1 to-do" : "\(n) to-dos" }

struct TodayView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if !entry.isSignedIn {
                signedOut
            } else {
                switch family {
                case .systemSmall: small
                case .systemMedium: medium
                case .systemLarge: large
                case .accessoryRectangular: rectangular
                case .accessoryCircular: circular
                case .accessoryInline: inline
                default: small
                }
            }
        }
        .containerBackground(.background, for: .widget)
    }

    // MARK: States

    @ViewBuilder private var signedOut: some View {
        if family == .accessoryCircular {
            ZStack { AccessoryWidgetBackground(); Image(systemName: "person.crop.circle") }
                .accessibilityLabel("Open lães to sign in")
        } else {
            Text("Open lães to sign in").font(family == .accessoryInline ? .body : .headline)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: family.isAccessory ? .leading : .center)
                .multilineTextAlignment(family.isAccessory ? .leading : .center)
        }
    }

    private var noMeetings: some View { Text("No more meetings today").font(.subheadline).foregroundStyle(.secondary) }
    private var noTodos: some View { Text("Nothing due today").font(.subheadline).foregroundStyle(.secondary) }

    @ViewBuilder private var asOf: some View {
        if entry.isStale, let generated = entry.generated {
            Text("as of \(time(generated))").font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// "3 to-dos · 1 overdue", the overdue part in red.
    private var counts: some View {
        HStack(spacing: 4) {
            Text(entry.todos.isEmpty ? "Nothing due today" : todoCount(entry.todos.count))
            if entry.overdue > 0 { Text("· \(entry.overdue) overdue").foregroundStyle(Color.overdue) }
        }
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    // MARK: Home Screen

    private var small: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let next = entry.next {
                Text(entry.isNow(next) ? "Now" : time(next.start))
                    .font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(Color.brandText).widgetAccentable()
                Text(next.title).font(.headline).lineLimit(3)
            } else {
                noMeetings
            }
            Spacer(minLength: 4)
            counts
            asOf
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(DeepLink.calendar.url)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 12) {
                meetingList(limit: 3).frame(maxWidth: .infinity, alignment: .leading)
                todoList(limit: 4, dates: false).frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            asOf
        }
        .widgetURL(DeepLink.calendar.url)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 12) {
            meetingList(limit: 5)
            Divider()
            todoList(limit: 7, dates: true)
            Spacer(minLength: 0)
            asOf
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(DeepLink.calendar.url)
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.brandText).widgetAccentable().accessibilityAddTraits(.isHeader)
    }

    private func meetingList(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header("Meetings")
            if entry.meetings.isEmpty { noMeetings }
            ForEach(entry.meetings.prefix(limit)) { meeting in
                Link(destination: DeepLink.event(meeting.id).url) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(meeting.isAllDay ? "All day" : entry.isNow(meeting) ? "Now" : time(meeting.start))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(meeting.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func todoList(limit: Int, dates: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(entry.overdue > 0 ? "To-dos · \(entry.overdue) overdue" : "To-dos")
            if entry.todos.isEmpty { noTodos }
            ForEach(entry.todos.prefix(limit)) { todo in
                Link(destination: DeepLink.task(todo.id).url) { todoRow(todo, dates: dates) }
            }
        }
    }

    private func todoRow(_ todo: TodaySnapshot.Todo, dates: Bool) -> some View {
        let overdue = entry.isOverdue(todo)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: todo.isImportant ? "star.fill" : "circle")
                .font(.caption2).foregroundStyle(overdue ? Color.overdue : .secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(todo.title).font(.subheadline).lineLimit(1)
                if dates {
                    HStack(spacing: 4) {
                        Text(todo.listName).foregroundStyle(.secondary)
                        if overdue { Text(todo.due.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(Color.overdue) }
                    }
                    .font(.caption).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(todo.title)\(todo.isImportant ? ", important" : ""), \(todo.listName)\(overdue ? ", overdue since \(todo.due.formatted(date: .abbreviated, time: .omitted))" : "")")
    }

    // MARK: Lock Screen

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let next = entry.next {
                Text(entry.isNow(next) ? "Now" : time(next.start)).font(.headline).widgetAccentable()
                Text(next.title).lineLimit(1)
            } else {
                Text("No more meetings today").lineLimit(2)
            }
            Text(entry.todos.isEmpty ? "Nothing due today" : todoCount(entry.todos.count) + (entry.overdue > 0 ? ", \(entry.overdue) overdue" : ""))
                .foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .widgetURL(DeepLink.calendar.url)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -2) {
                Text("\(entry.todos.count)").font(.title2.weight(.semibold)).widgetAccentable()
                Text(entry.todos.count == 1 ? "to-do" : "to-dos").font(.caption2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(todoCount(entry.todos.count) + " due today or overdue")
        .widgetURL(DeepLink.tasks.url)
    }

    private var inline: some View {
        let todos = todoCount(entry.todos.count)
        let meeting = entry.next.map { "\(entry.isNow($0) ? "Now" : time($0.start)) \($0.title)" }
        return Text(meeting.map { "\($0) · \(todos)" } ?? todos)
            .widgetURL(DeepLink.calendar.url)
    }
}

private extension WidgetFamily {
    var isAccessory: Bool { [.accessoryRectangular, .accessoryCircular, .accessoryInline].contains(self) }
}

#Preview("Small", as: .systemSmall) { TodayWidget() } timeline: {
    TodayEntry(.sample(), at: .now, calendar: .current)
    TodayEntry(nil, at: .now, calendar: .current)
}

#Preview("Medium", as: .systemMedium) { TodayWidget() } timeline: { TodayEntry(.sample(), at: .now, calendar: .current) }
#Preview("Large", as: .systemLarge) { TodayWidget() } timeline: { TodayEntry(.sample(), at: .now, calendar: .current) }
#Preview("Lock Screen", as: .accessoryRectangular) { TodayWidget() } timeline: { TodayEntry(.sample(), at: .now, calendar: .current) }

extension TodayEntry: TimelineEntry {}
