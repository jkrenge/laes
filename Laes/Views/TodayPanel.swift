import SwiftUI

/// What the menu bar's panel lists (and the What's Next Today shortcut says): open to-dos due today or before, and the meetings still to come today.
struct TodayPanelModel {
    var overdue: [TodoTask] = [], today: [TodoTask] = []
    var running: [CalendarEvent] = [], later: [CalendarEvent] = []

    /// Meetings leave out all-day ones and those cancelled or declined, which the day view greys out.
    static func make(tasks: [TodoTask], events: [CalendarEvent], now: Date, calendar: Calendar = .laes) -> TodayPanelModel {
        let start = calendar.startOfDay(for: now), end = calendar.date(byAdding: .day, value: 1, to: start)!
        let due = tasks.filter { ($0.due ?? end) < end }.sorted { ($0.due!, $0.title) < ($1.due!, $1.title) }
        let meetings = events.filter { !isAllDayBar($0) && !$0.isCancelled && $0.response != .declined && $0.end > now && $0.start < end }
            .sorted { $0.start < $1.start }
        return TodayPanelModel(overdue: due.filter { $0.due! < start }, today: due.filter { $0.due! >= start },
                               running: meetings.filter { $0.start <= now }, later: meetings.filter { $0.start > now })
    }
}

/// The panel's picture of the rest of today: from now (on the quarter hour) to the end of the last meeting, at
/// `scale` points an hour, chosen so a normal day fits `fit` points. Blocks too short to show a line of text grow
/// to `minBlock`, and gaps of 15 minutes or more to `minGap`; the space they need is inserted where it is needed,
/// pushing everything after it down, so a later block is never drawn over.
struct TodayTimeline {
    struct Block { var event: CalendarEvent; var top, height: CGFloat; var column, columns: Int; var isRunning, isCutOff: Bool }
    struct Gap {
        var start, end: Date
        var top, height: CGFloat
        var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    }
    var start: Date, end: Date, scale: CGFloat, height: CGFloat = 0, nowY: CGFloat = 0
    var blocks: [Block] = [], gaps: [Gap] = [], hours: [(hour: Int, y: CGFloat)] = []
    var freeFrom: Date?

    static let minBlock: CGFloat = 18, minGap: CGFloat = 16

    /// `meetings` as `TodayPanelModel` gives them: timed, standing, ending after `now`, starting today.
    init(meetings: [CalendarEvent], now: Date, lastHour: Int, fit: CGFloat = 260, calendar: Calendar = .laes) {
        let day = calendar.startOfDay(for: now)
        let origin = calendar.date(bySettingHour: calendar.component(.hour, from: now),
                                   minute: calendar.component(.minute, from: now) / 15 * 15, second: 0, of: now)!
        let lastEnd = meetings.map(\.end).max() ?? now
        let lastShown = calendar.date(byAdding: .hour, value: lastHour, to: day)!
        let finish = min(max(min(max(lastEnd, origin.addingTimeInterval(3600)), lastShown), lastEnd),
                         calendar.date(byAdding: .day, value: 1, to: day)!)
        let scale = min(90, max(28, fit / CGFloat(max(finish.timeIntervalSince(origin), 900) / 3600)))
        (start, end, self.scale) = (origin, finish, scale)

        var breaks: [(at: Date, extra: CGFloat)] = []
        // An end at a break stays above it: the inserted space goes between that end and what starts there.
        func y(_ t: Date, isEnd: Bool = false) -> CGFloat {
            CGFloat(t.timeIntervalSince(origin) / 3600) * scale + breaks.filter { isEnd ? $0.at < t : $0.at <= t }.map(\.extra).reduce(0, +)
        }
        func push(_ t: Date, to floor: CGFloat) { if floor > y(t) { breaks.append((t, floor - y(t))) } }
        func bottom(_ b: Block) -> CGFloat { max(y(b.event.end, isEnd: true), b.top + Self.minBlock) }
        func sideBySide(_ a: Block, _ b: PlacedEvent) -> Bool {   // their column strips don't touch
            a.column * b.columnCount >= (b.column + 1) * a.columns || b.column * a.columns >= (a.column + 1) * b.columnCount
        }

        var placed: [Block] = [], free: [(start: Date, end: Date, top: CGFloat)] = []
        var cursor = now
        for p in layoutEvents(meetings) {
            let e = p.event
            if e.start > cursor {
                let top = max(y(cursor, isEnd: true), placed.map(bottom).max() ?? 0)
                push(e.start, to: top + (e.start.timeIntervalSince(cursor) >= 900 ? Self.minGap : 0))
                free.append((cursor, e.start, top))
            }
            cursor = max(cursor, e.end)
            let from = max(e.start, origin)
            push(from, to: placed.filter { $0.event.end <= e.start && !sideBySide($0, p) }.map(bottom).max() ?? 0)
            placed.append(Block(event: e, top: y(from), height: 0, column: p.column, columns: p.columnCount,
                                isRunning: e.start <= now, isCutOff: e.start < origin))
        }
        blocks = placed.map { var b = $0; b.height = bottom(b) - b.top; return b }
        gaps = free.map { Gap(start: $0.start, end: $0.end, top: $0.top, height: y($0.end) - $0.top) }
        height = max(y(finish, isEnd: true), blocks.map { $0.top + $0.height }.max() ?? 0)
        nowY = y(now)
        freeFrom = meetings.isEmpty ? nil : cursor
        let firstHour = calendar.component(.hour, from: origin)
        hours = (firstHour..<24).compactMap { h in
            let date = calendar.date(byAdding: .hour, value: h, to: day)!
            return date >= origin && date < finish ? (h, y(date)) : nil
        }
    }
}

/// "45 min free", "1 h 30 min free"; spoken in full.
func freeText(minutes: Int, spoken: Bool = false) -> String {
    if spoken { return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide)) + " free" }
    let (h, m) = (minutes / 60, minutes % 60)
    return [h > 0 ? "\(h) h" : nil, m > 0 || h == 0 ? "\(m) min" : nil].compactMap { $0 }.joined(separator: " ") + " free"
}

#if os(macOS)
/// The menu bar's window: add a task for today, tick off what's due, see and join today's meetings.
struct TodayPanel: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        Group {
            if store.isSignedIn {
                TimelineView(.everyMinute) { context in
                    panel(TodayPanelModel.make(tasks: store.visibleTasks, events: store.visibleEvents, now: context.date), now: context.date)
                }
            } else {
                Button("Open lães to sign in") { openMain() }
                    .padding(20)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(width: 340)
        .task { await store.refreshIfStale() }
    }

    private func panel(_ model: TodayPanelModel, now: Date) -> some View {
        VStack(spacing: 0) {
            addField.padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    header("To-dos")
                    ForEach(model.overdue) { row($0, isOverdue: true) }
                    ForEach(model.today) { row($0, isOverdue: false) }
                    if model.overdue.isEmpty && model.today.isEmpty { empty("Nothing due today") }
                    header("Meetings").padding(.top, 8)
                    if model.running.isEmpty && model.later.isEmpty {
                        empty("No more meetings today")
                    } else {
                        MeetingsTimeline(layout: TodayTimeline(meetings: model.running + model.later, now: now, lastHour: store.lastHour),
                                         color: store.color(for:)) { store.show(event: $0); openMain() }
                            .padding(.horizontal, 12).padding(.top, 4)
                    }
                }
                .padding(.vertical, 8)
            }
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            footer
        }
    }

    private var addField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus").foregroundStyle(Color.subtle).accessibilityHidden(true)
            TextField("Add a task", text: $draft)
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .overlay(alignment: .leading) { QuickAddUnderline(quick: QuickAdd(draft, now: .now), text: draft) }
                .onSubmit {
                    // "tomorrow", "on Friday" and the like set the day, as in the other add bars; otherwise today.
                    let quick = QuickAdd(draft, now: .now)
                    if store.addTask(quick, otherwise: Calendar.laes.startOfDay(for: .now), listID: nil) != nil { draft = "" }
                }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        // Focus only takes once the field is in the window, one runloop turn after it appears.
        .onAppear { DispatchQueue.main.async { fieldFocused = true } }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.subtle)
            .padding(.horizontal, 14).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func empty(_ text: String) -> some View {
        Text(text).foregroundStyle(Color.subtle).padding(.horizontal, 14).padding(.vertical, 4)
    }

    private func row(_ task: TodoTask, isOverdue: Bool) -> some View {
        HStack(spacing: 8) {
            CompleteButton(title: task.title) { store.complete(task) }
            Button { store.openTask = task.id; openMain() } label: {
                HStack(spacing: 6) {
                    Text(task.title).lineLimit(1)
                    Spacer(minLength: 0)
                    if isOverdue, let due = task.due {
                        Text(due.formatted(.dateTime.day().month(.abbreviated))).font(.caption).foregroundStyle(Color.overdue).fixedSize()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open in lães")
            .accessibilityLabel([task.title, isOverdue ? task.due.map { "overdue since \($0.formatted(date: .abbreviated, time: .omitted))" } : nil]
                .compactMap { $0 }.joined(separator: ", "))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 26)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Open lães") { openMain() }
            Spacer(minLength: 0)
            if let last = store.lastSync {
                Text("Synced \(last.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(Color.subtle)
            }
            Button { store.showPrivate.toggle() } label: { Image(systemName: store.showPrivate ? "eye" : "eye.slash") }
                .buttonStyle(.borderless)
                .help(store.showPrivate ? "Hide private items" : "Show private items")
                .accessibilityLabel(store.showPrivate ? "Hide private items" : "Show private items")
            Menu {
                Button("Quit lães") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Brings lães to the front with a main window, opening one if none is on screen.
    private func openMain() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && ($0.isVisible || $0.isMiniaturized) }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }
}
/// The rest of today's meetings drawn to scale, with the free time between them.
struct MeetingsTimeline: View {
    let layout: TodayTimeline
    var color: (CalendarEvent) -> Color = { _ in .brand }
    var open: (CalendarEvent) -> Void = { _ in }
    @State private var hovered: String?
    @Environment(\.displayScale) private var displayScale
    private static let gutter: CGFloat = 26, time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width - Self.gutter
                ZStack(alignment: .topLeading) {
                    ForEach(layout.hours, id: \.hour) { hour in
                        Color.separator.opacity(0.6).frame(height: 1 / displayScale).padding(.leading, Self.gutter).offset(y: hour.y)
                        Text(String(format: "%02d", hour.hour))
                            .font(.system(size: 9, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.subtle)
                            .frame(width: Self.gutter - 6, alignment: .trailing)
                            .offset(y: max(0, hour.y - 6))
                            .accessibilityHidden(true)
                    }
                    // Behind the blocks, so it does not cross the running meeting's title.
                    HStack(spacing: 0) {
                        Circle().frame(width: 5, height: 5)
                        Rectangle().frame(height: 1)
                    }
                    .foregroundStyle(Color.brandText)
                    .offset(x: Self.gutter - 2.5, y: layout.nowY - 2.5)
                    .accessibilityHidden(true)
                    ForEach(layout.gaps.filter { $0.minutes >= 15 }, id: \.start) { gap in
                        Text(freeText(minutes: gap.minutes))
                            .font(.system(size: 10))
                            .foregroundStyle(Color.subtle)
                            .frame(width: width, height: gap.height)
                            .offset(x: Self.gutter, y: gap.top)
                            .accessibilityLabel(freeText(minutes: gap.minutes, spoken: true))
                            .accessibilitySortPriority(-gap.top)
                    }
                    ForEach(layout.blocks, id: \.event.id) { b in
                        let w = width / CGFloat(b.columns)
                        block(b, size: CGSize(width: w - 2, height: b.height - 1))
                            .offset(x: Self.gutter + CGFloat(b.column) * w, y: b.top)
                            .accessibilitySortPriority(-b.top)
                    }
                }
                .accessibilityElement(children: .contain)
            }
            .frame(height: layout.height)
            if let free = layout.freeFrom {
                Text("Free from \(free.formatted(Self.time))")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.subtle)
                    .padding(.leading, Self.gutter)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func block(_ b: TodayTimeline.Block, size: CGSize) -> some View {
        let e = b.event, tint = color(e), radius: CGFloat = b.isCutOff ? 0 : 4
        let when = b.isRunning ? "until \(e.end.formatted(Self.time))" : "\(e.start.formatted(Self.time))–\(e.end.formatted(Self.time))"
        let place = e.location.flatMap { $0.isEmpty ? nil : $0 }
        let detail = ([when] + [place].compactMap { $0 }).joined(separator: " · ")
        let tentative = e.showAs == .tentative || e.response == .tentativelyAccepted
        let next = layout.blocks.first { !$0.isRunning }?.event.id
        let join = e.joinURL.flatMap { b.isRunning || e.id == next || hovered == e.id ? $0 : nil }
        // A meeting that started before the strip has no top corners: it is cut off, not starting there.
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: 4, bottomTrailingRadius: 4,
                                           topTrailingRadius: radius, style: .continuous)
        let spoken = b.isRunning ? "now, until \(e.end.formatted(Self.time))"
            : "\(e.start.formatted(Self.time)) to \(e.end.formatted(Self.time))"
        return Button { open(e) } label: {
            HStack(alignment: .top, spacing: 0) {
                tint.frame(width: 3)
                Group {
                    if size.height >= 30 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.title).fontWeight(.semibold)
                            Text(detail).foregroundStyle(Color.subtle)
                        }
                    } else {
                        HStack(spacing: 5) {
                            Text(e.title).fontWeight(.semibold)
                            Text(when).foregroundStyle(Color.subtle).layoutPriority(1)
                        }
                    }
                }
                .font(.system(size: 11))
                .lineLimit(1)
                .foregroundStyle(.primary)
                .padding(.leading, 5)
                .padding(.top, 2)
                Spacer(minLength: join == nil ? 4 : 44)
            }
            .frame(width: max(size.width, 0), height: max(size.height, 0), alignment: .topLeading)
            .background(tint.opacity(tentative ? 0.09 : 0.18), in: shape)
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help("Show in lães")
        .accessibilityLabel([e.title, spoken, place].compactMap { $0 }.joined(separator: ", "))
        .accessibilityActions { if let url = e.joinURL { Button("Join") { NSWorkspace.shared.open(url) } } }
        .overlay(alignment: .topTrailing) {
            if let join {
                Button("Join") { NSWorkspace.shared.open(join) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(height: 15)
                    .background(Color.brand, in: Capsule())
                    .padding(.top, 1.5)
                    .padding(.trailing, 3)
                    .help("Join the online meeting")
                    .accessibilityLabel("Join \(e.title)")
            }
        }
        .onHover { hovered = $0 ? e.id : (hovered == e.id ? nil : hovered) }
    }
}
#endif
