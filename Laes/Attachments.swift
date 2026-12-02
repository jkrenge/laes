import Foundation
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A file attached to a task in To Do.
struct TaskFile: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var type: String   // MIME type
    var size: Int

    var isImage: Bool { type.hasPrefix("image/") }

    /// How a task's note shows an attached image in place: `![photo.jpg](attachments/photo.jpg)`, the name escaped so
    /// the link holds. To Do and Outlook show the line as text.
    static func notePath(_ name: String) -> String {
        "attachments/" + (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))) ?? name)
    }
}

/// A file on its way to To Do (or a note's folder).
struct Upload: Sendable {
    var name: String
    var type: String
    var data: Data

    /// To Do's limit for one attachment.
    static let maxSize = 25_000_000

    init(name: String, type: String, data: Data) {
        (self.name, self.type, self.data) = (name, type, data)
    }

    /// A file the user picked or dropped. HEIC photos become JPEG, so they open everywhere.
    init?(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()   // from a file picker
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Mapped, not read: a huge file is turned away by its size without filling memory first.
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        self.init(name: url.lastPathComponent, data: data, type: UTType(filenameExtension: url.pathExtension))
    }

    /// Bytes with a type; an image without a name gets "Image <time>".
    init(name: String?, data: Data, type: UTType?) {
        var (name, data, type) = (name, data, type ?? .data)
        if type.conforms(to: .heic) || type.conforms(to: .heif), let jpeg = Self.jpeg(data) {
            (data, type) = (jpeg, .jpeg)
            name = name.flatMap { (($0 as NSString).deletingPathExtension as NSString).appendingPathExtension("jpg") }
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm"
        let fallback = (type.conforms(to: .image) ? "Image " : "File ") + stamp.string(from: .now)
        let ext = type.preferredFilenameExtension.map { "." + $0 } ?? ""
        self.init(name: name ?? fallback + ext, type: type.preferredMIMEType ?? "application/octet-stream", data: data)
    }

    private static func jpeg(_ data: Data) -> Data? {
        #if os(macOS)
        guard let image = NSBitmapImageRep(data: data) else { return nil }
        return image.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        #else
        return UIImage(data: data)?.jpegData(compressionQuality: 0.9)
        #endif
    }

    @MainActor static var fromClipboardIsEmpty: Bool {
        #if os(macOS)
        !NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            && NSPasteboard.general.availableType(from: [.png, .tiff]) == nil
        #else
        !UIPasteboard.general.hasImages
        #endif
    }

    /// What's on the clipboard that can be attached: copied files, else an image.
    @MainActor static func fromClipboard() -> [Upload] {
        #if os(macOS)
        let board = NSPasteboard.general
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { return urls.compactMap(Upload.init(url:)) }
        if let png = board.data(forType: .png) { return [Upload(name: nil, data: png, type: .png)] }
        if let tiff = board.data(forType: .tiff), let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            return [Upload(name: nil, data: png, type: .png)]
        }
        return []
        #else
        let board = UIPasteboard.general
        let files = (board.urls ?? []).filter(\.isFileURL).compactMap(Upload.init(url:))
        if !files.isEmpty { return files }
        if board.hasImages, let image = board.image, let jpeg = image.jpegData(compressionQuality: 0.9) {
            return [Upload(name: nil, data: jpeg, type: .jpeg)]
        }
        // A file copied in Files (a PDF, say) arrives as typed bytes.
        for item in board.items {
            for (key, value) in item {
                if let type = UTType(key), !type.conforms(to: .text), let data = value as? Data { return [Upload(name: nil, data: data, type: type)] }
            }
        }
        return []
        #endif
    }
}

extension AppStore {
    func loadFiles(for task: TodoTask) async {
        guard isSignedIn, !task.id.hasPrefix(temporaryIDPrefix),
              let files = try? await GraphClient(auth: auth).attachments(of: task) else { return }
        taskFiles[task.id] = files
    }

    func attach(_ uploads: [Upload], to task: TodoTask) {
        guard !uploads.isEmpty else { return }
        guard isSignedIn else { errorMessage = "Sign in to attach files."; return }
        // shortcut: attachments aren't queued offline like other edits; queue them if people attach on planes
        guard !isOffline else { errorMessage = "You're offline. Attach files once you're back online."; return }
        guard !task.id.hasPrefix(temporaryIDPrefix) else { errorMessage = "This task is still being saved. Try again in a moment."; return }
        if let big = uploads.first(where: { $0.data.count > Upload.maxSize }) {
            errorMessage = "“\(big.name)” is larger than 25 MB, To Do's limit."
            return
        }
        Task {
            let graph = GraphClient(auth: auth)
            for upload in uploads {
                uploading[task.id, default: []].append(upload.name)
                defer { if let index = uploading[task.id]?.firstIndex(of: upload.name) { uploading[task.id]?.remove(at: index) } }   // names can repeat
                do {
                    try await Trace.measure("Attach file") { try await graph.attach(upload, to: task) }
                } catch {
                    errorMessage = "“\(upload.name)” couldn't be attached: \(error.localizedDescription)"
                }
            }
            await loadFiles(for: task)
        }
    }

    /// An image shown in a task's note, by its path there: the task's file of that name, once uploaded.
    func taskImage(_ path: String, in task: TodoTask) async -> URL? {
        guard let name = path.split(separator: "/").last.flatMap({ String($0).removingPercentEncoding }) else { return nil }
        for _ in 0..<120 {   // up to a minute while it uploads, or while the task's files load
            if let file = taskFiles[task.id]?.first(where: { $0.name == name }) { return await localCopy(of: file, in: task) }
            guard uploading[task.id]?.contains(name) == true || taskFiles[task.id] == nil else { return nil }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }

    func removeFile(_ file: TaskFile, from task: TodoTask) {
        // Offline the reload after a failed delete fails too, and the file would look gone.
        guard !isOffline else { errorMessage = "You're offline. Remove files once you're back online."; return }
        taskFiles[task.id]?.removeAll { $0.id == file.id }
        Task {
            do { try await GraphClient(auth: auth).deleteAttachment(file, of: task) } catch {
                errorMessage = "“\(file.name)” couldn't be removed: \(error.localizedDescription)"
                await loadFiles(for: task)
            }
        }
    }

    /// The file on disk, downloaded once into the caches folder, to open or preview.
    func localCopy(of file: TaskFile, in task: TodoTask) async -> URL? {
        let folder = URL.cachesDirectory.appending(path: "Attachments/\(file.id.replacing("/", with: "_"))")
        let url = folder.appending(path: file.name.replacing("/", with: "_"))   // the name comes from Microsoft: kept in its folder
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let data = try? await GraphClient(auth: auth).attachmentData(file, of: task) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) == nil ? nil : url   // atomic: a cut-off download is never taken as the file
    }
}

// Files in notes: kept in the notes folder's "attachments" folder on OneDrive, linked from the note's Markdown.
extension AppStore {
    /// Saves the files on this device at once and gives the Markdown to put in the note, a line each; they upload
    /// right away, or with the next sync if that fails (offline, say). Nil when they can't be attached.
    func attachToNote(_ uploads: [Upload]) -> String? {
        guard !uploads.isEmpty else { return nil }
        if let big = uploads.first(where: { $0.data.count > Upload.maxSize }) {
            errorMessage = "“\(big.name)” is larger than 25 MB."
            return nil
        }
        var lines: [String] = []
        for upload in uploads {
            let path = NoteAttachment.path(for: upload.name) {
                FileManager.default.fileExists(atPath: Self.noteAttachmentCache($0).path) || FileManager.default.fileExists(atPath: Self.unsent($0).path)
            }
            // Signed in: kept as unsent, out of the caches folder the system may empty, until OneDrive has it.
            let local = isSignedIn ? Self.unsent(path) : Self.noteAttachmentCache(path)
            try? FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? upload.data.write(to: local, options: .atomic)) != nil else {
                errorMessage = "“\(upload.name)” couldn't be saved on this device."
                continue
            }
            lines.append(NoteAttachment.markdown(label: upload.name, path: path, isImage: upload.type.hasPrefix("image/")))
        }
        if isSignedIn { Task { await sendNoteFiles() } }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Uploads the note files not yet on OneDrive; each moves to the caches folder once it's there.
    func sendNoteFiles() async {
        guard isSignedIn, notesEnabled, !sendingNoteFiles else { return }
        sendingNoteFiles = true
        defer { sendingNoteFiles = false }
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.unsentFolder, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            let path = "attachments/" + file.lastPathComponent
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            let upload = Upload(name: file.lastPathComponent, type: UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream", data: data)
            do {
                try await Trace.measure("Attach file", "note") { try await GraphClient(auth: auth).saveNoteAttachment(path: path, upload) }
            } catch {
                if !(error is URLError) { errorMessage = "A file in a note couldn't be uploaded to OneDrive yet: \(error.localizedDescription). It's kept on this device and tried again with the next sync." }
                return
            }
            let cached = Self.noteAttachmentCache(path)
            try? FileManager.default.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: cached)
            try? FileManager.default.moveItem(at: file, to: cached)
        }
    }

    /// A note's file on disk: not yet uploaded, or downloaded once.
    func noteAttachment(_ path: String) async -> URL? {
        guard !path.split(separator: "/").contains("..") else { return nil }   // links are typed text
        if FileManager.default.fileExists(atPath: Self.unsent(path).path) { return Self.unsent(path) }
        let local = Self.noteAttachmentCache(path)
        if FileManager.default.fileExists(atPath: local.path) { return local }
        guard isSignedIn, let data = try? await GraphClient(auth: auth).noteAttachment(path: path) else { return nil }
        try? FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: local, options: .atomic)) == nil ? nil : local
    }

    private static var unsentFolder: URL { Disk.folder.appending(path: "UnsentNoteAttachments") }
    private static func unsent(_ path: String) -> URL { unsentFolder.appending(path: (path as NSString).lastPathComponent) }

    /// Downloaded and attached files: they go with the account.
    static func removeAttachmentCaches() {
        for folder in ["Attachments", "NoteAttachments"] { try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: folder)) }
        try? FileManager.default.removeItem(at: unsentFolder)
    }

    private static func noteAttachmentCache(_ path: String) -> URL {
        URL.cachesDirectory.appending(path: "NoteAttachments").appending(path: (path as NSString).lastPathComponent)
    }
}

/// An image file decoded at most `pixels` on its longer side, off the main thread: a photo shown small
/// doesn't keep all its pixels in memory.
@concurrent nonisolated func thumbnail(of url: URL, pixels: Int) async -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: pixels,
    ] as CFDictionary)
}
