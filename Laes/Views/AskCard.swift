import SwiftUI

/// An answer or briefing as it is written: Markdown, each item it mentions a link in the brand colour that opens it.
struct AskAnswer: View {
    let ask: AskModel
    let open: (SearchResults.Hit) -> Void

    var body: some View {
        var text = renderMarkdown(ask.markdown)
        for run in text.runs where run.link != nil { text[run.range].foregroundColor = Color.brandText }
        return Text(text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "laes-ask", let number = Int(url.absoluteString.dropFirst("laes-ask:".count)),
                      ask.items.indices.contains(number - 1) else { return .systemAction }
                open(ask.items[number - 1].hit)
                return .handled
            })
    }
}

#if os(macOS)

/// The search panel's first row while something is typed: Tab, or a click, asks it.
struct AskRow: View {
    let query: String
    let ask: () -> Void

    var body: some View {
        Button(action: ask) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(Color.brandText).frame(width: 18).accessibilityHidden(true)
                Text("Ask lães: ").foregroundStyle(Color.subtle) + Text(query)
                Spacer(minLength: 8)
                Keycap("Tab")
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ask lães: \(query)")
        .accessibilityHint("Answers from your tasks, notes and meetings. Shortcut: Tab.")
    }
}

/// The answer, written on this Mac, above the rows it came from.
struct AskCard: View {
    let ask: AskModel
    let open: (SearchResults.Hit) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(Color.brandText).accessibilityHidden(true)
                Text(ask.question ?? "").font(.callout.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 0)
                if ask.isWorking { ProgressView().controlSize(.small).accessibilityLabel("Answering") }
            }
            if ask.failed {
                Text("Couldn't answer that. Try rephrasing.").foregroundStyle(Color.subtle)
            } else if !ask.answer.isEmpty {
                AskAnswer(ask: ask, open: open)
            } else if ask.isWorking {
                Text("Looking through your tasks, notes and meetings…").foregroundStyle(Color.subtle)
            }
            Text("Answered on this Mac").font(.caption).foregroundStyle(Color.subtle)
        }
        .padding(10)
        .accessibilityElement(children: .combine)
    }
}

/// In a meeting's details: a briefing written on this Mac, the notes and to-dos it cites, and a way to keep it.
struct PrepSection: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let event: CalendarEvent
    @State private var prep = AskModel()
    @State private var saved = false

    var body: some View {
        if prep.question == nil {
            Button { prep.prepare(event, from: store.askSources) } label: {
                Label("Prepare", systemImage: "sparkles").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .help("A short briefing from your notes and to-dos, written on this Mac")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(Color.brandText).accessibilityHidden(true)
                    Text("Briefing").font(.callout.weight(.semibold))
                    Spacer(minLength: 0)
                    if prep.isWorking { ProgressView().controlSize(.small).accessibilityLabel("Preparing") }
                }
                if prep.failed {
                    Text("Couldn't prepare this meeting. Try again later.").foregroundStyle(Color.subtle)
                } else if !prep.answer.isEmpty {
                    ScrollView { AskAnswer(ask: prep, open: open).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 260)
                        .fixedSize(horizontal: false, vertical: true)
                } else if prep.isWorking {
                    Text("Reading the notes and to-dos for this meeting…").foregroundStyle(Color.subtle)
                }
                if !prep.isWorking, !prep.failed, !prep.items.isEmpty {
                    ForEach(prep.sources) { hit in
                        Button { open(hit) } label: {
                            HStack {
                                Label(hit.title, systemImage: hit.icon).lineLimit(1)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.subtle).accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button(saved ? "Saved" : "Save as Note", systemImage: saved ? "checkmark" : "square.and.arrow.down") {
                        // The [n] markers mean nothing outside this popover: the titles, as text.
                        store.addNote(title: "Prep: \(event.title)", body: askMarkdown(prep.answer, titles: prep.items.map(\.hit.title), links: false), event: event)
                        saved = true
                    }
                    .disabled(saved)
                    .help("A note linked to this meeting, with the briefing as its text")
                }
                Text("Written on this Mac").font(.caption).foregroundStyle(Color.subtle)
            }
            .font(.callout)
        }
    }

    private func open(_ hit: SearchResults.Hit) {
        switch hit.target {
        case .task(let id): store.openTask = id   // the app shell switches to Tasks
        case .note(let name): store.openNote = name
        case .event(let event): store.show(event: event)
        }
        dismiss()
    }
}
#endif
