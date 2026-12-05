import SwiftUI

/// Three days across on iPhone, one week; seven on iPad, with the same days of the following week underneath.
/// Scrolls sideways one day at a time. On iPhone the hours keep a readable height and scroll vertically, under the
/// tab bar and a little past the last hour; on iPad both weeks fit the screen. The to-do strip is as tall as the busiest day needs, as on the Mac.
struct CalendarScreen: View {
    @Environment(AppStore.self) private var store
    @State private var leading: Date?   // leftmost visible day
    @State private var days: [Date] = []
    @State private var settled: Date?   // the leftmost day the user scrolled to: a rotation keeps it in view
    var toToday = 0   // counts taps on the Calendar tab while it shows; each goes back to today

    static let gutter: CGFloat = 34
    static let hourHeight: CGFloat = 40   // on iPhone; iPad fits the hours to the screen, at least `minHourHeight`
    static let minHourHeight: CGFloat = 16
    static let landscapeHourHeight: CGFloat = 20   // iPad on its side: a little taller than fits, so the page scrolls
    static let headerHeight: CGFloat = 34
    static let allDayHeight: CGFloat = 44
    static var hours: Int { DayHours.lastHour - DayHours.firstHour }

    private var today: Date { Calendar.laes.startOfDay(for: .now) }

    var body: some View {
        TimelineView(.everyMinute) { context in
            GeometryReader { geo in
                let wide = geo.size.width > 700
                let column = floor((geo.size.width - Self.gutter) / (wide ? 7 : 3))
                let first = leading ?? today
                let todo = (todoHeight(from: first, now: context.date),
                            todoHeight(from: Calendar.laes.date(byAdding: .day, value: 7, to: first)!, now: context.date))
                let fixed = 2 * (Self.headerHeight + Self.allDayHeight + 3) + todo.0 + todo.1 + 2
                // iPhone: one week, its hours reaching down under the tab bar, so the evening sits beneath the glass
                let phone = max(Self.hourHeight, floor((geo.size.height + geo.safeAreaInsets.bottom - Self.headerHeight - Self.allDayHeight - 3 - todo.0) / CGFloat(Self.hours)))
                let hour = wide ? max(geo.size.width > geo.size.height ? Self.landscapeHourHeight : Self.minHourHeight, floor((geo.size.height - fixed) / CGFloat(2 * Self.hours))) : phone
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            hourLabels(todo: todo.0, hour: hour)
                            if wide {
                                Color.clear.frame(height: 2)
                                hourLabels(todo: todo.1, hour: hour)
                            }
                        }
                        .frame(width: Self.gutter)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 0) {
                                ForEach(days, id: \.self) { day in
                                    VStack(spacing: 0) {
                                        DayCell(day: day, width: column, now: context.date, todoHeight: todo.0, hourHeight: hour)
                                        if wide {
                                            Color.primary.opacity(0.28).frame(height: 2)   // between this week and the next
                                            DayCell(day: Calendar.laes.date(byAdding: .day, value: 7, to: day)!, width: column, now: context.date,
                                                    todoHeight: todo.1, hourHeight: hour)
                                        }
                                    }
                                    .frame(width: column)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.viewAligned)
                        .scrollPosition(id: $leading, anchor: .leading)
                        // Only a scroll the user made moves `settled`; the one a rotation causes doesn't.
                        .onScrollPhaseChange { old, new in
                            if new == .idle, old == .interacting || old == .decelerating { settled = leading }
                        }
                        .id(column)   // a new width (rotation) lays the strip out afresh, at `settled`
                        .scrollIndicators(.hidden)
                    }
                }
                .contentMargins(.bottom, wide ? 0 : hour, for: .scrollContent)   // room to pull the evening above the tab bar
                .refreshable { await store.refresh() }
                .onChange(of: column) { if let settled { leading = settled } }
            }
        }
        .navigationTitle((leading ?? today).formatted(.dateTime.month(.abbreviated).year()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Today") { withAnimation { (leading, settled) = (today, today) } }
            }
        }
        .onAppear {
            guard days.isEmpty else { return }
            // shortcut: a fixed window of days around today, not endless; widen it if anyone plans further out.
            days = (-120...400).map { Calendar.laes.date(byAdding: .day, value: $0, to: today)! }
            (leading, settled) = (today, today)
        }
        .onChange(of: toToday) { withAnimation { (leading, settled) = (today, today) } }
        .onChange(of: leading) { _, day in
            if let day { store.show(day: day) }
        }
        .onChange(of: store.openEvent, initial: true) {   // from a widget: scroll to its day, and its block opens it
            if let event = store.events.first(where: { $0.id == store.openEvent }) { leading = Calendar.laes.startOfDay(for: event.start) }
        }
        .id([store.firstHour, store.lastHour])
    }

    /// The busiest of the seven days from `first`, plus one free row, capped as on the Mac.
    private func todoHeight(from first: Date, now: Date) -> CGFloat {
        let busiest = (0..<7).map { offset in
            tasksDue(on: Calendar.laes.date(byAdding: .day, value: offset, to: first)!, from: store.visibleTasks, today: now).count
        }.max() ?? 0
        return CGFloat(min(TodoSlot.maxRows, busiest + 1)) * (Metrics.taskRow + 1) + 8
    }

    /// Hour numbers beside one row's time grid, under blank space the height of its header, tasks and all-day strip.
    private func hourLabels(todo: CGFloat, hour hourHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: Self.headerHeight + todo + Self.allDayHeight + 3)
            ZStack(alignment: .topTrailing) {
                ForEach(DayHours.firstHour + 1 ..< DayHours.lastHour, id: \.self) { hour in
                    Text(String(format: "%02d", hour))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.subtle)
                        .offset(y: CGFloat(hour - DayHours.firstHour) * hourHeight - 6)
                }
            }
            .frame(width: Self.gutter - 6, height: CGFloat(Self.hours) * hourHeight, alignment: .topTrailing)
            .accessibilityHidden(true)
        }
    }
}

/// One day in one row: date, tasks due, all-day events, then the time grid.
private struct DayCell: View {
    @Environment(AppStore.self) private var store
    let day: Date
    let width: CGFloat
    let now: Date
    let todoHeight: CGFloat
    let hourHeight: CGFloat
    private var gridHeight: CGFloat { CGFloat(CalendarScreen.hours) * hourHeight }

    var body: some View {
        let cal = Calendar.laes
        let isToday = cal.isDate(day, inSameDayAs: now)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: day)!
        let allDay = store.calendarEvents.filter { isAllDayBar($0) && $0.start < dayEnd && $0.end > day }
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Text(day.formatted(.dateTime.weekday(.abbreviated))).foregroundStyle(isToday ? Color.primary : Color.subtle)
                Text(day.formatted(.dateTime.day()))
                    .monospacedDigit()
                    .foregroundStyle(isToday ? Color.white : Color.primary)
                    .frame(minWidth: 24, minHeight: 24)
                    .background { if isToday { Capsule().fill(Color.brand) } }
            }
            .font(.system(size: 13, weight: isToday ? .semibold : .regular))
            .padding(.leading, 8)
            .frame(width: width, height: CalendarScreen.headerHeight, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((isToday ? "Today, " : "") + day.formatted(date: .complete, time: .omitted))
            .accessibilityAddTraits(.isHeader)
            Divider()
            TodoSlot(day: day, now: now, tasks: tasksDue(on: day, from: store.visibleTasks, today: now)).frame(height: todoHeight)
            Divider()
            VStack(spacing: 2) {
                ForEach(allDay.prefix(allDay.count > 2 ? 1 : 2)) { event in
                    EventBlock(event: event, color: store.color(for: event), size: CGSize(width: width - 4, height: 18))
                }
                if allDay.count > 2 {
                    Text("+\(allDay.count - 1) more").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.subtle)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
                }
            }
            .padding(.top, 3)
            .frame(height: CalendarScreen.allDayHeight, alignment: .top)
            Divider()
            DayGrid(day: day, width: width, height: gridHeight)
                .background(alignment: .top) { hourLines }
                .overlay(alignment: .top) { if isToday { nowLine } }
        }
        .background(isToday ? Color.brand.opacity(0.06) : cal.isDateInWeekend(day) ? Color.primary.opacity(0.03) : Color.clear)
        .overlay(alignment: .leading) { Color.separator.frame(width: 0.5) }
    }

    private var hourLines: some View {
        VStack(spacing: 0) {
            ForEach(DayHours.firstHour ..< DayHours.lastHour, id: \.self) { _ in
                Color.clear.frame(height: hourHeight).overlay(alignment: .bottom) { Color.separator.opacity(0.6).frame(height: 0.5) }
            }
        }
    }

    @ViewBuilder private var nowLine: some View {
        let y = DayHours.y(for: now, dayStart: day, height: gridHeight)
        if y >= 0, y <= gridHeight {
            Rectangle().fill(.red).frame(height: 1.5).offset(y: y).accessibilityHidden(true)
        }
    }
}
