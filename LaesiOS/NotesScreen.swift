import SwiftUI

/// All notes with search. On iPhone tapping one pushes it; on iPad it opens on a card beside the list.
struct NotesScreen: View {
    @Environment(AppStore.self) private var store
    @State private var query = ""
    @State private var selected: String?   // the open note's file name
    @State private var newFolder = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var note: Note? { store.visibleNotes.first { $0.name == selected } }
    private var placeholder: some View {
        Text(selected == nil ? "Select a note" : "This note is hidden or was deleted").foregroundStyle(Color.subtle)
    }

    var body: some View {
        Group { if sizeClass == .regular { pad } else { phone } }
            .onChange(of: store.openNote, initial: true) {
                guard let name = store.openNote else { return }
                (selected, store.openNote) = (name, nil)
            }
    }

    private var phone: some View {
        NavigationSplitView {
            Group {
                if store.notesReady { list.searchable(text: $query, prompt: "Search notes") } else { NotesIntro() }
            }
            .navigationTitle("Notes")
            .appToolbar()
        } detail: {
            if let note { NoteEditor(note: note).id(note.name).navigationBarTitleDisplayMode(.inline) } else { placeholder }
        }
    }

    private var pad: some View {
        GeometryReader { geo in
            if store.notesReady {
                HStack(spacing: 12) {
                    VStack(spacing: 0) {
                        SidebarSearch(prompt: "Search notes", text: $query)
                        list.sidebarList()
                    }
                    .frame(width: min(300, geo.size.width * 0.3))
                    Group {
                        if let note { NoteEditor(note: note).id(note.name) } else { placeholder.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    }
                    .card()
                }
            } else {
                NotesIntro()
            }
        }
        .padScreen()
    }

    private var list: some View {
        List(selection: $selected) {
            if let error = store.notesError {
                Text(error).font(.footnote).foregroundStyle(Color.overdue)
            }
            NoteTree(hits: store.noteRows(matching: query), searching: !query.trimmingCharacters(in: .whitespaces).isEmpty, selected: $selected) { hit in
                if sizeClass == .regular {
                    SidebarRow(isSelected: selected == hit.note.name, action: { selected = hit.note.name }) { NoteRow(hit: hit) }
                } else {
                    NoteRow(hit: hit).tag(hit.note.name)
                }
            }
            Button("New Note", systemImage: "plus") { selected = store.addNote().name }
                .listRowSeparator(sizeClass == .regular ? .hidden : .automatic)
            Button("New Folder", systemImage: "folder.badge.plus") { newFolder = true }
                .listRowSeparator(sizeClass == .regular ? .hidden : .automatic)
        }
        .modifier(NewNoteFolder(isPresented: $newFolder))
        .refreshable { await store.refresh() }
    }
}
