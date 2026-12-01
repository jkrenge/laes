import SwiftUI

extension AppStore {
    /// Notes work on sample data, and on an account once the user has allowed the OneDrive folder.
    var notesReady: Bool { !isSignedIn || notesEnabled }

    /// Newest first with the settings note last, or the best matches for a search.
    func noteRows(matching query: String) -> [NoteHit] {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { return searchNotes(visibleNotes, query, limit: 50) }
        let notes = visibleNotes.filter { !$0.isBlank && !$0.isSettings }.sorted { $0.modified > $1.modified }
        return (notes + visibleNotes.filter(\.isSettings)).map { note in
            let line = note.body.components(separatedBy: "\n").lazy.filter { !$0.hasPrefix("#") }.map(plainMarkdown).first { !$0.isEmpty } ?? ""
            return NoteHit(note: note, score: 0, snippet: String(line.prefix(200)))
        }
    }
}

/// Explains where notes are kept and asks Microsoft for the folder.
struct NotesIntro: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "note.text").font(.largeTitle).foregroundStyle(Color.subtle).accessibilityHidden(true)
            Text("Notes").font(.title2.weight(.semibold))
            Text("Notes are switched off. They are Markdown files in your OneDrive, in a folder only lães uses. You can link them to meetings, and lães reminds you of them five minutes before. Microsoft asks you to allow the folder once.")
                .foregroundStyle(Color.subtle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Turn On Notes") { Task { await store.enableNotes() } }
                .buttonStyle(.borderedProminent)
                .tint(Color.brand)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NoteRow: View {
    let hit: NoteHit

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if hit.note.isSettings {
                HStack(spacing: 5) {
                    Image(systemName: "gearshape.fill").font(.caption).accessibilityHidden(true)
                    Text(hit.note.title)
                }
                .foregroundStyle(Color.subtle)
                .lineLimit(1)
            } else {
                Text(hit.note.title).lineLimit(1)
            }
            if let event = hit.note.meta("event_title") {
                HStack(spacing: 3) { Image(systemName: "calendar"); Text(event) }
                    .font(.caption).foregroundStyle(Color.brandText).lineLimit(1)
            }
            let todos = hit.note.isSettings ? nil : hit.note.todoSummary
            if todos != nil || !hit.snippet.isEmpty {
                (Text(todos ?? "").foregroundStyle(Color.brandText) + Text(todos != nil && !hit.snippet.isEmpty ? " · " : "") + Text(hit.snippet))
                    .font(.caption).foregroundStyle(Color.subtle).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// One note: formatted Markdown, or its source while editing. The title is the note's first "# " line.
/// Saves when editing ends or the note is left.
struct NoteEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss   // back to the list after a delete on iPhone; nothing on Mac
    let note: Note
    @State private var draft = ""
    @State private var isEditing = false
    @State private var confirmDelete = false
    @State private var copied = false
    #if os(macOS)
    @State private var editor = MarkdownEditorModel()
    #endif

    var body: some View {
        #if os(macOS)
        mac
        #else
        phone
        #endif
    }

    #if os(macOS)
    /// One styled editor for reading and writing; the buttons float over its top, and the text scrolls under them.
    private var mac: some View {
        MarkdownEditor(text: $draft, isEditing: $isEditing, model: editor, topInset: note.meta("event_title") == nil ? 24 : 56,
                       attachFiles: { store.attachToNote($0) }, loadAttachment: { await store.noteAttachment($0) })
            .disabled(note.isSettings)   // read-only; the buttons over it stay usable
            .overlay(alignment: .topLeading) {
                if let event = note.meta("event_title") {
                    Label([event, note.eventStart?.formatted(date: .abbreviated, time: .shortened)].compactMap(\.self).joined(separator: " · "),
                          systemImage: "calendar")
                        .font(.callout)
                        .foregroundStyle(Color.brandText)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .glassCapsule()
                        .padding(12)
                        .padding(.trailing, 200)   // clear of the buttons
                }
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 14) { controls }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.system(size: 14))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .glassCapsule()
                    .padding(12)
            }
            .overlay { GeometryReader { geo in pill(in: geo.size) } }
            .onAppear {
                draft = note.body
                if note.isBlank { isEditing = true }   // a new note: type the title right away
            }
            .onDisappear { save() }
            .onChange(of: isEditing) { _, editing in if !editing { finish() } }
            .onChange(of: draft) { if !isEditing, draft != note.body { save() } }   // a to-do ticked while reading
            .onChange(of: note.text) {
                if !isEditing { draft = note.body }   // changed elsewhere, for example by an AI tool
            }
            .alert("Delete “\(note.title)”?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { Task { await store.deleteNote(note) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The file is removed from your OneDrive folder.")
            }
    }

    /// Over the selection while text is selected or ⌘ is held: each style, with its shortcut.
    @ViewBuilder private func pill(in size: CGSize) -> some View {
        if isEditing, editor.showsPill, let anchor = editor.anchor {
            let width: CGFloat = 330, half = width / 2
            let x = min(max(anchor.midX, half + 8), max(size.width - half - 8, half + 8))
            let y = anchor.minY > 60 ? anchor.minY - 26 : anchor.maxY + 26
            HStack(spacing: 0) {
                ForEach(NoteFormat.allCases) { format in
                    Button { editor.apply(format) } label: {
                        VStack(spacing: 0) {
                            Image(systemName: format.icon).font(.system(size: 13, weight: .medium)).frame(width: 32, height: 22)
                            if editor.commandHeld {
                                Text("⌘" + String(format.key).uppercased()).font(.system(size: 9, weight: .medium)).foregroundStyle(Color.subtle)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.accessoryBar)   // native rollover highlight
                    .focusable(false)
                    .help("\(format.title) (⌘\(String(format.key).uppercased()))")
                    .accessibilityLabel(format.title)
                    if format == .strikethrough || format == .taskList { Divider().frame(height: 18).padding(.horizontal, 3) }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .glassCapsule()
            .fixedSize()
            .position(x: x, y: y)
            .transition(.opacity)
        }
    }
    #endif

    #if os(iOS)
    private var phone: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let event = note.meta("event_title") {
                Label([event, note.eventStart?.formatted(date: .abbreviated, time: .shortened)].compactMap(\.self).joined(separator: " · "),
                      systemImage: "calendar")
                    .font(.callout)
                    .foregroundStyle(Color.brandText)
                    .lineLimit(1)
            }
            if isEditing {
                MarkdownSourceEditor(text: $draft, selection: $selection, isFocused: $isFocused, onPasteFiles: insertAttachments)
            } else {
                ScrollView {
                    MarkdownReader(text: draft, onToggle: note.isSettings ? nil : { draft = toggleTask(in: draft, line: $0) })
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentMargins(.bottom, 80, for: .scrollContent)   // room to scroll the end above the edit button
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if copied {
                    Text("Copied").font(.subheadline.weight(.medium))
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .glassCapsule()
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if !isEditing, !note.isSettings {
                    Button(action: edit) {
                        Label("Edit this note", systemImage: "pencil")
                            .font(.body.weight(.semibold))
                            .padding(.horizontal, 22)
                            .frame(height: 48)
                    }
                    .glassCapsule()
                }
            }
            .padding(.bottom, 12)
            .animation(.snappy, value: copied)
        }
        .onChange(of: isFocused) { _, focused in
            if !focused, isEditing, menu == nil { finish() }   // keyboard hidden: back to the formatted note
        }
        .overlay(alignment: .topTrailing) {
            if sizeClass == .regular {   // iPad: the note's buttons on its card, beside the title
                HStack(spacing: 22) { controls }
                    .labelStyle(.iconOnly)
                    .font(.system(size: 18))
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .glassCapsule()
                    .padding(12)
            }
        }
        .toolbar {
            if sizeClass != .regular { ToolbarItemGroup(placement: .topBarTrailing) { controls } }
        }
        // iPhone: room for the note, and nothing under the formatting bar. iPad: the bar is on top, out of the way.
        .toolbar(sizeClass == .regular ? .automatic : .hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom) {
            if isEditing, isFocused || menu != nil { formatBar }   // only while the keyboard is up
        }
        .onAppear {
            draft = note.body
            if note.isBlank { edit() }   // a new note: type the title right away
        }
        .onDisappear { save() }
        .onChange(of: draft) { if !isEditing, draft != note.body { save() } }   // a to-do ticked while reading
        .onChange(of: note.text) {
            if !isEditing { draft = note.body }   // changed elsewhere, for example by an AI tool
        }
        .alert("Delete “\(note.title)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                dismiss()
                Task { await store.deleteNote(note) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The file is removed from your OneDrive folder.")
        }
    }
    #endif

    /// Edit or finish, copy the note, delete it.
    @ViewBuilder private var controls: some View {
        if note.isDirty, !note.isBlank {
            Image(systemName: "arrow.up.circle").foregroundStyle(Color.subtle)
                .help("Not yet saved to OneDrive").accessibilityLabel("Not yet saved to OneDrive")
        }
        #if os(macOS)   // on iPhone: the floating edit button, and hiding the keyboard finishes
        if !note.isSettings {
            AttachMenu(attach: editor.attach) { Label("Attach", systemImage: "paperclip") }
        }
        if !note.isSettings {
            Button(isEditing ? "Done" : "Edit", systemImage: isEditing ? "checkmark" : "pencil.and.outline") { isEditing.toggle() }
                .help(isEditing ? "Done editing (⌘S or Esc)" : "Edit the note, or double-click it")
        }
        #endif
        Button(copied ? "Copied" : "Copy Note", systemImage: copied ? "checkmark" : "doc.on.doc") {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(draft, forType: .string)
            #else
            UIPasteboard.general.string = draft
            #endif
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
        .help("Copy the whole note as Markdown")
        if !note.isSettings {
            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                .tint(Color.overdue)
        }
    }

    private func finish() {
        isEditing = false
        let name = save()
        if name != note.name { store.openNote = name }   // it took its file name from the title: follow it
    }

    @discardableResult
    private func save() -> String {
        var edited = note
        edited.update(body: draft)
        return store.saveNote(edited)
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selection = NSRange(location: 0, length: 0)   // UTF-16, as the editor counts
    @State private var isFocused = false
    private enum BarMenu { case style, list }

    private func edit() {
        isEditing = true
        DispatchQueue.main.async {   // the editor exists one runloop turn later
            isFocused = true
            selection = NSRange(location: (draft as NSString).length, length: 0)
        }
    }
    @State private var menu: BarMenu?

    /// Floats just above the keyboard. Style and list open a small pop-up over the bar; bar and keyboard stay.
    private var formatBar: some View {
        HStack(spacing: 0) {
            barButton("Hide Keyboard", "keyboard.chevron.compact.down") { isFocused = false }
            Divider().frame(height: 22).padding(.horizontal, 4)
            barButton("Heading", "number") { apply(.insert("#")) }
            barMenu("Text Style", "textformat", .style, [
                ("Bold", "bold", .wrap("**", "**")), ("Italic", "italic", .wrap("*", "*")),
                ("Underline", "underline", .wrap("<u>", "</u>")), ("Strikethrough", "strikethrough", .wrap("~~", "~~")),
                ("Code", "chevron.left.forwardslash.chevron.right", .wrap("`", "`")),
            ])
            barMenu("List", "list.bullet", .list, [
                ("Bulleted List", "list.bullet", .list("- ")), ("Numbered List", "list.number", .list("1. ")),
                ("To-Do List", "checklist", .list("- [ ] ")),
            ])
            barButton("Outdent", "decrease.indent") { apply(.dedent) }
            barButton("Indent", "increase.indent") { apply(.indent) }
            barButton("Link", "link") {
                Task { apply(.link(url: await Self.copiedURL())) }
            }
            AttachMenu(shortcut: false, attach: insertAttachments) {
                Image(systemName: "paperclip").font(.system(size: 17, weight: .medium)).foregroundStyle(.tint).frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 8)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func barButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    private func barMenu(_ title: String, _ icon: String, _ id: BarMenu, _ items: [(title: String, icon: String, action: MarkdownAction)]) -> some View {
        barButton(title, icon) { menu = id }
            .popover(isPresented: Binding(get: { menu == id }, set: { if !$0 { menu = nil } }), arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items, id: \.title) { item in
                        Button {
                            menu = nil
                            apply(item.action)
                        } label: {
                            Label(item.title, systemImage: item.icon).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                .presentationCompactAdaptation(.popover)
            }
    }

    /// A web address on the clipboard, for the link button. The pattern check itself doesn't make iOS ask about pasting.
    private static func copiedURL() async -> String? {
        guard (try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL]))?.isEmpty == false else { return nil }
        return UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Uploads the files and puts their links at the cursor, on lines of their own.
    private func insertAttachments(_ uploads: [Upload]) {
        guard let markdown = store.attachToNote(uploads) else { return }
        let text = draft as NSString
        let at = min(selection.location, text.length)
        let before = at > 0 && text.character(at: at - 1) != 10 ? "\n" : ""
        let after = at < text.length && text.character(at: at) == 10 ? "" : "\n"
        draft = text.replacingCharacters(in: NSRange(location: at, length: min(selection.length, text.length - at)), with: before + markdown + after)
        selection = NSRange(location: at + (before + markdown + after as NSString).length, length: 0)
        isFocused = true
    }

    private func apply(_ action: MarkdownAction) {
        var range = draft.count..<draft.count
        if let chosen = Range(selection, in: draft) {
            range = draft.distance(from: draft.startIndex, to: chosen.lowerBound)..<draft.distance(from: draft.startIndex, to: chosen.upperBound)
        }
        let result = action.apply(to: draft, selection: range)
        draft = result.text
        let cursor = draft.index(draft.startIndex, offsetBy: result.selection.lowerBound)
        selection = NSRange(cursor..<cursor, in: draft)
        isFocused = true
    }
    #endif
}

#if os(macOS)
/// Notes on the left with search, on the window's background; the chosen one on a card on the right.
struct NotesView: View {
    @Environment(AppStore.self) private var store
    var isShown = true   // hidden behind another view, its fields take no focus
    @State private var selected: String?
    #if DEBUG
    /// `-shot` draws a selected row as a black bar, so the website's screenshots are taken with none selected.
    private var listSelection: Binding<String?> { ProcessInfo.processInfo.arguments.contains("-shot") ? .constant(nil) : $selected }
    #else
    private var listSelection: Binding<String?> { $selected }
    #endif

    var body: some View {
        if !store.notesReady {
            NotesIntro()
        } else {
            HStack(spacing: 10) {
                // New Note sits in the list's inset, as New List does in Tasks. Searching is the toolbar's.
                List(store.noteRows(matching: ""), selection: listSelection) { NoteRow(hit: $0).tag($0.note.name) }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let error = store.notesError {
                            Text(error).font(.caption).foregroundStyle(Color.overdue).padding(.horizontal, 12).padding(.vertical, 6)
                        }
                    }
                    .safeAreaInset(edge: .bottom, alignment: .leading, spacing: 0) {
                        Button("New Note", systemImage: "plus") { selected = store.addNote().name }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.subtle)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                    }
                    .frame(width: 250)   // as wide as the task lists
                Group {
                    if let note = store.visibleNotes.first(where: { $0.name == selected }) {
                        NoteEditor(note: note).id(note.name).disabled(!isShown)
                    } else {
                        Text(store.visibleNotes.isEmpty ? "No notes yet" : "Select a note")
                            .foregroundStyle(Color.subtle)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .card()
            }
            .onChange(of: selected) { if selected != nil { Trace.ui("Open note") } }
            .padding([.trailing, .bottom], 10)   // the toolbar keeps 8 pt above the cards, as above the weeks
            .onChange(of: store.openNote, initial: true) {
                guard let name = store.openNote else { return }
                (selected, store.openNote) = (name, nil)
            }
        }
    }
}
#endif
