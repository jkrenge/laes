import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// ⌘ held a moment in the Mac window: controls show their shortcuts.
    @Entry var commandHeld = false
}

/// A paperclip offering a file, a photo (iPhone and iPad) or what's on the clipboard; `attach` gets what was chosen.
struct AttachMenu<Icon: View>: View {
    @Environment(AppStore.self) private var store
    @Environment(\.commandHeld) private var commandHeld
    var shortcut = true   // ⇧⌘A opens the file picker (Mac)
    let attach: ([Upload]) -> Void
    @ViewBuilder var icon: Icon
    @State private var choosingFile = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var choosingPhotos = false

    var body: some View {
        Menu {
            #if os(iOS)
            Button { choosingPhotos = true } label: { Label("Photo Library", systemImage: "photo.on.rectangle") }
            #endif
            Button(action: chooseFile) { Label("Choose File…", systemImage: "folder") }
            Button(action: paste) { Label("Paste from Clipboard", systemImage: "doc.on.clipboard") }
        } label: {
            icon
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Attach a file (⇧⌘A)")
        .accessibilityLabel("Attach")
        #if os(macOS)
        .overlay(alignment: .bottom) { if shortcut, commandHeld { Keycap("⇧⌘A").fixedSize().offset(y: 18).allowsHitTesting(false) } }
        .background {   // ⇧⌘A without opening the menu first
            if shortcut {
                Button("Attach File", action: chooseFile).keyboardShortcut("a", modifiers: [.command, .shift]).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        #else
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            attach((try? result.get())?.compactMap(Upload.init(url:)) ?? [])
        }
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, matching: .any(of: [.images, .screenshots]))
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task {
                var uploads: [Upload] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        uploads.append(Upload(name: nil, data: data, type: item.supportedContentTypes.first))
                    }
                }
                attach(uploads)
            }
        }
        #endif
    }

    /// On the Mac an open panel of its own: SwiftUI's file importer doesn't come up from a menu in a popover or overlay.
    private func chooseFile() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.begin { response in
            if response == .OK { attach(panel.urls.compactMap(Upload.init(url:))) }
        }
        #else
        choosingFile = true
        #endif
    }

    private func paste() {
        let uploads = Upload.fromClipboard()
        if uploads.isEmpty { store.errorMessage = "There's no file or image on the clipboard." } else { attach(uploads) }
    }
}

/// Files dragged in from Finder, or an image dragged from another app, read as uploads.
func uploads(from providers: [NSItemProvider]) async -> [Upload] {
    var uploads: [Upload] = []
    for provider in providers {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let url: URL? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
            }
            if let upload = url.flatMap(Upload.init(url:)) { uploads.append(upload) }
        } else if let type = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) }) {
            let data: Data? = await withCheckedContinuation { done in
                _ = provider.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) }
            }
            if let data { uploads.append(Upload(name: provider.suggestedName.map { $0 + (type.preferredFilenameExtension.map { "." + $0 } ?? "") }, data: data, type: type)) }
        }
    }
    return uploads
}

/// A task's files under its note: images as thumbnails, other files as a page with the extension and the name.
struct TaskFilesRow: View {
    @Environment(AppStore.self) private var store
    let task: TodoTask
    var inNote = ""   // the note: images shown in it (on the Mac) aren't shown again here
    @State private var preview: URL?

    private var files: [TaskFile] {
        let all = store.taskFiles[task.id] ?? []
        #if os(macOS)
        return all.filter { !($0.isImage && inNote.contains("](\(TaskFile.notePath($0.name)))")) }
        #else
        return all
        #endif
    }
    private var uploading: [String] { store.uploading[task.id] ?? [] }

    var body: some View {
        if !files.isEmpty || !uploading.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(files) { file in
                        Button { open(file) } label: { FileTile(file: file, task: task) }
                            .buttonStyle(.plain)
                            .help(file.name)
                            .accessibilityLabel(file.name)
                            .accessibilityHint("Opens a preview")
                            .contextMenu {
                                Button("Open") { open(file) }
                                Button("Remove", role: .destructive) { store.removeFile(file, from: task) }
                            }
                    }
                    ForEach(uploading, id: \.self) { name in
                        FileFrame { ProgressView().controlSize(.small) }
                            .help("Uploading \(name)")
                            .accessibilityLabel("Uploading \(name)")
                    }
                }
            }
            .scrollIndicators(.never)
            .quickLookPreview($preview)
        }
    }

    private func open(_ file: TaskFile) {
        Task { preview = await store.localCopy(of: file, in: task) }
    }
}

/// An image's thumbnail, or a page with the file's extension beside its name and size.
private struct FileTile: View {
    @Environment(AppStore.self) private var store
    let file: TaskFile
    let task: TodoTask
    @State private var image: CGImage?

    var body: some View {
        if file.isImage {
            FileFrame {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } else { ProgressView().controlSize(.small) }
            }
            .task(id: file.id) {
                guard let url = await store.localCopy(of: file, in: task) else { return }
                image = await thumbnail(of: url, pixels: 200)
            }
        } else {
            FilePage(name: file.name, detail: file.size.formatted(.byteCount(style: .file)))
        }
    }
}

/// A file that isn't an image: a page with its extension, beside its name.
struct FilePage: View {
    let name: String
    var detail: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(((name as NSString).pathExtension.isEmpty ? "file" : (name as NSString).pathExtension).uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.subtle)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 30, height: 38, alignment: .bottom)
                .padding(.bottom, 4)
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.subtle.opacity(0.5)) }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1).truncationMode(.middle)
                if let detail { Text(detail).font(.caption).foregroundStyle(Color.subtle) }
            }
            .frame(maxWidth: 160, alignment: .leading)
        }
        .padding(6)
        .padding(.trailing, 4)
        .frame(height: 56)
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.subtle.opacity(0.35)) }
    }
}

struct FileFrame<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.subtle.opacity(0.35)) }
    }
}
