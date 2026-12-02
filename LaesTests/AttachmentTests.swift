import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Laes

struct AttachmentTests {
    @Test func noteLinksRoundTrip() throws {
        let path = NoteAttachment.path(for: "Venue contract (final).pdf", at: Date(timeIntervalSince1970: 0))
        #expect(path == "attachments/1970-01-01-000000-Venue-contract--final-.pdf")
        let line = NoteAttachment.markdown(label: "Venue contract (final).pdf", path: path, isImage: false)
        let parsed = try #require(NoteAttachment(line: line))
        #expect(parsed.label == "Venue contract (final).pdf" && parsed.path == path && !parsed.isImage)
        #expect(NoteAttachment(line: "![Board.png](attachments/x.png)\n")?.isImage == true)
    }

    @Test func samePathsAreNumbered() {
        let date = Date(timeIntervalSince1970: 0)
        let taken: Set = ["attachments/1970-01-01-000000-Image.jpeg", "attachments/1970-01-01-000000-Image-2.jpeg"]
        #expect(NoteAttachment.path(for: "Image.jpeg", at: date, taken: taken.contains) == "attachments/1970-01-01-000000-Image-3.jpeg")
        #expect(NoteAttachment.path(for: "README", at: date) { $0.hasSuffix("README") } == "attachments/1970-01-01-000000-README-2")
    }

    @Test func ordinaryLinksAreNotAttachments() {
        #expect(NoteAttachment(line: "[Site](https://laesapp.com)") == nil)
        #expect(NoteAttachment(line: "See [it](attachments/x.png) here") == nil)
        #expect(NoteAttachment(line: "[a](attachments/has space.png)") == nil)
    }

    @Test func heicBecomesJPEG() throws {
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in NSColor.red.setFill(); rect.fill(); return true }
        let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let heic = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(heic, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try #require(rep.cgImage), nil)
        guard CGImageDestinationFinalize(dest) else { return }   // no HEIC encoder on this machine
        let upload = Upload(name: "IMG_1.HEIC", data: heic as Data, type: .heic)
        #expect(upload.name == "IMG_1.jpg")
        #expect(upload.type == "image/jpeg")
    }
}

@Test func plainAddressesOfAnySchemeAreLinks() {
    let text = inlineMarkdown("See downlight:///Users/x/open-prs.md, https://a.b/c. and Note: later")
    let links = text.runs.compactMap(\.link).map(\.absoluteString)
    #expect(links == ["downlight:///Users/x/open-prs.md", "https://a.b/c"])
    #expect(inlineMarkdown("[here](mailto:a@b.c)").runs.compactMap(\.link).map(\.absoluteString) == ["mailto:a@b.c"])
}

@MainActor @Test func readingNoteLinksOpen() {
    let storage = NSTextStorage(string: "go to app://x and [label](https://y.z) or [f](attachments/a.pdf)")
    MarkdownStyler.style(storage, editing: false)
    var links: [String] = []
    storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length)) { value, _, _ in if let url = value as? URL { links.append(url.absoluteString) } }
    #expect(links == ["app://x", "https://y.z"])
}

@Test func taskImagesInANoteKeepTheirLink() {
    let path = TaskFile.notePath("My photo (1).jpg")
    #expect(path == "attachments/My%20photo%20%281%29.jpg")
    let line = NoteAttachment.markdown(label: "My photo (1).jpg", path: path, isImage: true)
    let parsed = NoteAttachment(line: line)
    #expect(parsed?.path == path && parsed?.isImage == true)
}
