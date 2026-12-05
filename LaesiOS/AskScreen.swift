import SwiftUI

/// The Ask tab: questions about your tasks, notes and meetings, each answered on this iPhone by Apple Intelligence.
struct AskScreen: View {
    @Environment(AppStore.self) private var store
    let open: (SearchResults.Hit) -> Void
    @State private var turns: [AskModel] = []   // one per question, oldest first; each answers on its own
    @State private var next = AskModel()   // prewarmed for the next question
    @State private var question = ""

    private static let suggestions = ["What's on today?", "What's due this week?", "What meetings do I have tomorrow?", "What did I finish last week?"]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Label("Answered on this iPhone. Your questions don't leave it.", systemImage: "lock")
                            .font(.footnote).foregroundStyle(Color.subtle)
                        if turns.isEmpty { suggestions }
                        ForEach(turns.indices, id: \.self) { index in turn(turns[index]).id(index) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .frame(maxWidth: 700, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: turns.count) { withAnimation { proxy.scrollTo(turns.count - 1, anchor: .top) } }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
            .navigationTitle("Ask")
            .toolbar {
                if !turns.isEmpty {
                    Button("New", systemImage: "square.and.pencil") { turns = [] }
                }
            }
            .appToolbar()
        }
        .task { next.prewarm() }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Self.suggestions, id: \.self) { text in
                Button(text) { ask(text) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.brandText)
            }
        }
    }

    private func turn(_ ask: AskModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ask.question ?? "")
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.brandText, in: RoundedRectangle(cornerRadius: 18))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
            VStack(alignment: .leading, spacing: 8) {
                Label("lães", systemImage: "sparkles").font(.footnote.weight(.semibold)).foregroundStyle(Color.brandText)
                if ask.failed {
                    Text("Couldn't answer that. Try rephrasing.").foregroundStyle(Color.subtle)
                } else if !ask.answer.isEmpty {
                    AskAnswer(ask: ask, open: open)
                } else if ask.isWorking {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Looking through your tasks, notes and meetings…").foregroundStyle(Color.subtle)
                    }
                }
                if !ask.isWorking, !ask.sources.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(ask.sources) { hit in
                            Button { open(hit) } label: {
                                HStack {
                                    Label(hit.title, systemImage: hit.icon).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.subtle).accessibilityHidden(true)
                                }
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if hit.id != ask.sources.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Ask about your week…", text: $question)
                .submitLabel(.send)
                .onSubmit { ask(question) }
            Button { ask(question) } label: {
                Image(systemName: "arrow.up").font(.body.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.brandText, in: Circle())
            }
            .accessibilityLabel("Ask")
            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.leading, 16).padding(.trailing, 5).padding(.vertical, 5)
        .background(.bar, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.primary.opacity(0.12)))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func ask(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        next.start(text, from: store.askSources)
        turns.append(next)
        (next, question) = (AskModel(), "")
        next.prewarm()
    }
}
