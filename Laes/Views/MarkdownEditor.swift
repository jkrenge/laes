#if os(macOS)
import AppKit
import QuickLookUI
import SwiftUI

/// The formatting a note offers on the Mac, with its ⌘ shortcut.
enum NoteFormat: CaseIterable, Identifiable {
    case bold, italic, underline, strikethrough, code, bulletList, numberedList, taskList, codeBlock, link
    var id: Self { self }

    var title: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .strikethrough: "Strikethrough"
        case .code: "Code"
        case .codeBlock: "Code Block"
        case .bulletList: "Bulleted List"
        case .numberedList: "Numbered List"
        case .taskList: "To-Do List"
        case .link: "Link"
        }
    }

    var key: Character {
        switch self {
        case .bold: "b"
        case .italic: "i"
        case .underline: "u"
        case .strikethrough: "-"
        case .code, .codeBlock: "e"
        case .bulletList: "l"
        case .numberedList: "o"
        case .taskList: "t"
        case .link: "k"
        }
    }

    var icon: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strikethrough: "strikethrough"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .codeBlock: "curlybraces.square"
        case .bulletList: "list.bullet"
        case .numberedList: "list.number"
        case .taskList: "checklist"
        case .link: "link"
        }
    }

    /// ⌘ and the key; ⇧ too for a code block.
    var shortcut: String { (self == .codeBlock ? "⇧⌘" : "⌘") + String(key).uppercased() }

    /// The Markdown around a selection, for the styles; nil for lists and links.
    var wrap: (open: String, close: String)? {
        switch self {
        case .bold: ("**", "**")
        case .italic: ("*", "*")
        case .underline: ("<u>", "</u>")
        case .strikethrough: ("~~", "~~")
        case .code: ("`", "`")
        default: nil
        }
    }

    var listMarker: String? {
        switch self {
        case .bulletList: "- "
        case .numberedList: "1. "
        case .taskList: "- [ ] "
        default: nil
        }
    }
}

/// Each style with its shortcut, shown over the selection while text is selected or ⌘ is held.
struct FormatPill: View {
    let model: MarkdownEditorModel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(NoteFormat.allCases) { format in
                Button { model.apply(format) } label: {
                    VStack(spacing: 0) {
                        Image(systemName: format.icon).font(.system(size: 13, weight: .medium)).frame(width: 32, height: 22)
                        if model.commandHeld { Text(format.shortcut).font(.system(size: 9, weight: .medium)).foregroundStyle(Color.subtle) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.accessoryBar)   // native rollover highlight
                .focusable(false)
                .help("\(format.title) (\(format.shortcut))")
                .accessibilityLabel(format.title)
                if format == .code || format == .codeBlock { Divider().frame(height: 18).padding(.horizontal, 3) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassCapsule()
        .fixedSize()
    }
}

/// What the floating format pill needs from the text view, and the way back to it.
@Observable final class MarkdownEditorModel {
    var anchor: CGRect?   // the selection, or the cursor, in the editor's visible area (y down)
    var hasSelection = false
    var commandHeld = false
    var pinned = false   // shown by holding ⌘: stays after ⌘ is let go, so its buttons can be clicked, until the cursor moves
    var contentHeight: CGFloat = 0   // the text's height, for an editor as tall as its text
    @ObservationIgnored weak var textView: MarkdownTextView?

    var showsPill: Bool { anchor != nil && (hasSelection || commandHeld || pinned) }
    func apply(_ format: NoteFormat) { textView?.apply(format) }
    func attach(_ uploads: [Upload]) { textView?.insertAttachments(uploads, at: nil) }
}

/// A note's Markdown, styled as it is typed: bold looks bold, with its ** still there, dimmed. Read-only until
/// double-clicked (or Edit); Escape ends editing. Return continues a list; *, _, ` and ~ come in pairs.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var isEditing: Bool
    let model: MarkdownEditorModel
    var topInset: CGFloat = 56   // the text starts below the floating buttons, or beside them when less; it scrolls under them
    var compact = false   // a task's note: smaller text, no margins, and a click starts editing
    var attachFiles: ([Upload]) -> String? = { _ in nil }   // uploads the files; the Markdown to put in the note
    var loadAttachment: (String) async -> URL? = { _ in nil }   // a note's file on disk, by its path
    var clearance = NSSize.zero   // compact: room kept at the text's top right for a button floating there
    @Environment(\.isEnabled) private var isEnabled

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = compact ? NoteScrollView() : NSScrollView()
        (scroll as? NoteScrollView)?.onResize = { [weak coordinator = context.coordinator] in coordinator?.revealCursor() }   // a new line made it taller
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let textView = MarkdownTextView(usingTextLayoutManager: false)   // TextKit 1: its layout manager gives the pill its place
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: compact ? 0 : 20, height: topInset)
        if !compact { textView.buttonsClearance = NSSize(width: 180, height: max(0, 46 - topInset)) }   // the buttons end 46 pt down
        if compact {
            (textView.fontSize, textView.editOnClick) = (13, true)
            textView.textContainer?.lineFragmentPadding = 0
        }
        textView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.resized),
                                               name: NSView.frameDidChangeNotification, object: textView)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = context.coordinator
        textView.textStorage?.delegate = context.coordinator
        textView.layoutManager?.delegate = context.coordinator
        context.coordinator.textView = textView   // before the text, which is styled for reading or editing
        textView.string = text
        textView.isEditable = isEditing
        textView.setAccessibilityLabel("Note")
        let coordinator = context.coordinator
        textView.onToggleTask = { coordinator.textDidChange(Notification(name: NSText.didChangeNotification)) }
        textView.onStartEditing = { if coordinator.parent.isEnabled { coordinator.parent.isEditing = true } }
        textView.onEndEditing = { coordinator.parent.isEditing = false }
        textView.onCommandHeld = { held in
            coordinator.parent.model.commandHeld = held
            if held { coordinator.parent.model.pinned = true }
            coordinator.updatePill()
            DispatchQueue.main.async { coordinator.updatePill() }   // again once the pill has its shortcuts: it is taller
        }
        textView.attachFiles = { coordinator.parent.attachFiles($0) }
        textView.loadAttachment = { await coordinator.parent.loadAttachment($0) }
        textView.registerForDraggedTypes([.fileURL])
        model.textView = textView
        scroll.documentView = textView
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? MarkdownTextView else { return }
        if compact, textView.buttonsClearance != clearance { textView.buttonsClearance = clearance }
        if textView.string != text, !textView.hasMarkedText() { textView.string = text }   // changed elsewhere, by an AI tool say
        textView.isSelectable = isEnabled   // hidden behind another view: not reachable with Tab either
        if !isEnabled { context.coordinator.hidePill() }
        guard textView.isEditable != (isEditing && isEnabled) else { return }
        textView.isEditable = isEditing && isEnabled
        if textView.isEditable {
            // Started with Edit rather than a double-click: the cursor goes to the end.
            DispatchQueue.main.async {
                guard textView.window?.firstResponder !== textView else { return }
                textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
                textView.window?.makeFirstResponder(textView)
                textView.scrollRangeToVisible(textView.selectedRange())
            }
        } else {
            textView.setSelectedRange(NSRange(location: textView.selectedRange().location, length: 0))
            if textView.window?.firstResponder === textView { textView.window?.makeFirstResponder(nil) }
            model.commandHeld = false
            model.pinned = false
            context.coordinator.updatePill()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) { coordinator.hidePill() }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate, NSLayoutManagerDelegate {
        var parent: MarkdownEditor
        weak var textView: MarkdownTextView?
        init(parent: MarkdownEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            // The styles are redone for the whole note on each change; show all of it, not only the edited part.
            textView.layoutManager?.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: (textView.string as NSString).length))
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            if !parent.model.commandHeld { parent.model.pinned = false }
            updatePill()
            DispatchQueue.main.async { self.revealCursor() }
        }

        /// A task's note doesn't scroll itself: the details around it scroll to keep the cursor in view.
        func revealCursor() {
            guard parent.compact, let textView, textView.isEditable, textView.window?.firstResponder === textView,
                  let scroll = textView.enclosingScrollView, let rect = textView.selectionRect(of: textView.selectedRange()) else { return }
            scroll.scrollToVisible(scroll.convert(rect.insetBy(dx: 0, dy: -12), from: textView))
        }

        @objc func scrolled() { updatePill() }

        /// The text's own height, not the view's: a text view in a scroll view stays at least as tall as what shows of it,
        /// so it would only ever grow.
        @objc func resized() {
            guard let textView, let manager = textView.layoutManager, let container = textView.textContainer else { return }
            let height = ceil(manager.usedRect(for: container).height + 2 * textView.textContainerInset.height)
            guard abs(height - parent.model.contentHeight) > 0.5 else { return }
            DispatchQueue.main.async { self.parent.model.contentHeight = height }   // not during a view update
        }

        func layoutManager(_ manager: NSLayoutManager, didCompleteLayoutFor container: NSTextContainer?, atEnd: Bool) {
            if atEnd, parent.compact { resized() }
        }

        func textDidEndEditing(_ notification: Notification) { hidePill() }

        func textStorage(_ storage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
            if editedMask.contains(.editedCharacters) { MarkdownStyler.style(storage, editing: textView?.isEditable ?? false, size: textView?.fontSize ?? 14) }
        }

        /// Out of editing, the Markdown marks take no glyphs: **b** reads as a bold b.
        func layoutManager(_ manager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                           properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>,
                           font: NSFont, forGlyphRange range: NSRange) -> Int {
            guard textView?.isEditable == false, let storage = manager.textStorage else { return 0 }
            var hidden = Array(UnsafeBufferPointer(start: properties, count: range.length)), changed = false
            for i in hidden.indices where storage.attribute(.markdownSyntax, at: characterIndexes[i], effectiveRange: nil) != nil {
                hidden[i] = .null
                changed = true
            }
            guard changed else { return 0 }
            manager.setGlyphs(glyphs, properties: hidden, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
            return range.length
        }

        /// Room under an attached file's line for its image or tile, drawn there by the text view.
        func layoutManager(_ manager: NSLayoutManager, paragraphSpacingAfterGlyphAt glyphIndex: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
            guard let storage = manager.textStorage, storage.length > 0 else { return 0 }
            let index = min(manager.characterIndexForGlyph(at: glyphIndex), storage.length - 1)
            guard storage.attribute(.markdownAttachment, at: index, effectiveRange: nil) != nil else { return 0 }
            let isImage = storage.attribute(.markdownAttachmentImage, at: index, effectiveRange: nil) != nil
            return (isImage ? MarkdownStyler.imageHeight : MarkdownStyler.fileHeight) + 12
        }

        func updatePill() {
            guard let textView, textView.isEditable else {
                parent.model.anchor = nil
                parent.model.hasSelection = false
                return hidePill()
            }
            let range = textView.selectedRange()
            parent.model.hasSelection = range.length > 0
            parent.model.anchor = textView.visibleRect(of: range)
            showPill()
        }

        // The pill is a window of its own over the note: nothing in the window (a card's edge, a scroll view) clips or covers it.
        private var pill: NSPanel?

        private func showPill() {
            let model = parent.model
            guard model.showsPill, let textView, let window = textView.window, window.firstResponder === textView,
                  let rect = textView.selectionRect(of: textView.selectedRange()), rect.intersects(textView.visibleRect) else { return hidePill() }
            let panel = pill ?? {
                let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
                (panel.isOpaque, panel.backgroundColor, panel.hasShadow) = (false, .clear, false)
                panel.contentView = NSHostingView(rootView: FormatPill(model: model))
                pill = panel
                return panel
            }()
            guard let content = panel.contentView else { return }
            content.layoutSubtreeIfNeeded()
            let size = content.fittingSize
            let selection = window.convertToScreen(textView.convert(rect, to: nil))
            let frame = window.contentLayoutRect.offsetBy(dx: window.frame.minX, dy: window.frame.minY)   // below the toolbar
            var origin = NSPoint(x: selection.midX - size.width / 2, y: selection.maxY + 2)   // above the selection
            if origin.y + size.height > frame.maxY { origin.y = selection.minY - size.height - 2 }   // no room: below it
            origin.x = min(max(origin.x, frame.minX + 4), max(frame.maxX - size.width - 4, frame.minX + 4))
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
            if panel.parent !== window {
                panel.parent?.removeChildWindow(panel)
                window.addChildWindow(panel, ordered: .above)
            }
        }

        func hidePill() {
            guard let pill, pill.isVisible else { return }
            pill.parent?.removeChildWindow(pill)
            pill.orderOut(nil)
        }
    }
}

final class MarkdownTextView: NSTextView {
    override var isEditable: Bool {
        didSet {   // the marks show only while editing: style and lay the glyphs out again
            guard oldValue != isEditable, let manager = layoutManager, let storage = textStorage else { return }
            MarkdownStyler.style(storage, editing: isEditable, size: fontSize)
            let all = NSRange(location: 0, length: (string as NSString).length)
            manager.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
            manager.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
            needsDisplay = true
        }
    }

    /// A code block's panel, behind its text, as wide as the note.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage else { return }
        let visible = manager.characterRange(forGlyphRange: manager.glyphRange(forBoundingRect: visibleRect, in: container), actualGlyphRange: nil)
        storage.enumerateAttribute(.markdownCodeBlock, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil, NSIntersectionRange(range, visible).length > 0 else { return }
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var box = manager.boundingRect(forGlyphRange: glyphs, in: container)
            box.origin.x = container.lineFragmentPadding
            box.size.width = container.size.width - container.lineFragmentPadding * 2
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: box.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y), xRadius: 6, yRadius: 6).fill()
        }
    }

    /// A to-do's [ ] or [x] (its text drawn clear) gets a box drawn over it.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage else { return }
        let visible = manager.characterRange(forGlyphRange: manager.glyphRange(forBoundingRect: visibleRect, in: container), actualGlyphRange: nil)
        drawAttachments(in: visible)
        let color = NSColor(Color.brandText)
        storage.enumerateAttribute(.markdownTask, in: visible) { value, range, _ in
            guard let done = value as? Bool else { return }
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let line = manager.boundingRect(forGlyphRange: glyphs, in: container)
            let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? MarkdownStyler.font
            let config = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular).applying(.init(paletteColors: [color]))
            guard let box = NSImage(systemSymbolName: done ? "checkmark.square" : "square", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { return }
            let origin = textContainerOrigin
            let baseline = manager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil).minY + manager.location(forGlyphAt: glyphs.location).y
            let rect = NSRect(x: origin.x + line.midX - box.size.width / 2, y: origin.y + baseline - font.capHeight / 2 - box.size.height / 2,
                              width: box.size.width, height: box.size.height)
            box.draw(in: rect)
        }
    }

    // MARK: Attached files

    var attachFiles: (([Upload]) -> String?)?
    var loadAttachment: ((String) async -> URL?)?
    private var attachmentImages: [String: NSImage] = [:]
    private var attachmentLoading: Set<String> = []
    private var attachmentFailed: Set<String> = []   // couldn't load (offline, say): a click tries again
    private var attachmentRects: [(rect: NSRect, path: String)] = []   // where each was drawn, for clicks

    /// An attached image at up to the note's width under its line, a file as a tile; its line is hidden out of editing.
    private func drawAttachments(in visible: NSRange) {
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage else { return }
        attachmentRects = []
        let origin = textContainerOrigin
        storage.enumerateAttribute(.markdownAttachment, in: visible) { value, range, _ in
            guard let path = value as? String else { return }
            let isImage = storage.attribute(.markdownAttachmentImage, at: range.location, effectiveRange: nil) != nil
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let line = manager.lineFragmentUsedRect(forGlyphAt: max(NSMaxRange(glyphs) - 1, glyphs.location), effectiveRange: nil)
            let top = origin.y + line.maxY + 4, left = origin.x + container.lineFragmentPadding
            let width = container.size.width - container.lineFragmentPadding * 2
            if isImage, let image = attachmentImages[path] {
                let scale = min(1, width / max(image.size.width, 1), MarkdownStyler.imageHeight / max(image.size.height, 1))
                let rect = NSRect(x: left, y: top, width: image.size.width * scale, height: image.size.height * scale)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).addClip()
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
                attachmentRects.append((rect, path))
            } else if isImage {
                let rect = NSRect(x: left, y: top, width: min(width, 320), height: MarkdownStyler.imageHeight)
                NSColor.quaternaryLabelColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
                if attachmentFailed.contains(path) {
                    let message = "Couldn't load the image. Click to try again." as NSString
                    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
                    let size = message.size(withAttributes: attributes)
                    message.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
                    attachmentRects.append((rect, path))
                } else if !attachmentLoading.contains(path) {
                    attachmentLoading.insert(path)
                    Task { @MainActor in
                        if let url = await loadAttachment?(path), let image = await thumbnail(of: url, pixels: 1600) {
                            attachmentImages[path] = NSImage(cgImage: image, size: .zero)
                        } else {
                            attachmentFailed.insert(path)
                        }
                        attachmentLoading.remove(path)
                        needsDisplay = true
                    }
                }
            } else {
                let name = (storage.string as NSString).substring(with: range)
                let label = NoteAttachment(line: name)?.label ?? name
                attachmentRects.append((drawFileTile(label, at: NSPoint(x: left, y: top), maxWidth: width), path))
            }
        }
    }

    /// A page with the file's extension and its name, framed, as in a task's files.
    private func drawFileTile(_ name: String, at point: NSPoint, maxWidth: CGFloat) -> NSRect {
        let nameAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        let nameWidth = min((name as NSString).size(withAttributes: nameAttributes).width, max(maxWidth - 60, 40), 260)
        let tile = NSRect(x: point.x, y: point.y, width: nameWidth + 58, height: MarkdownStyler.fileHeight)
        NSColor.separatorColor.setStroke()
        let frame = NSBezierPath(roundedRect: tile.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        frame.lineWidth = 1
        frame.stroke()
        let page = NSRect(x: tile.minX + 8, y: tile.minY + 6, width: 30, height: 36)
        NSColor.tertiaryLabelColor.setStroke()
        NSBezierPath(roundedRect: page, xRadius: 4, yRadius: 4).stroke()
        let ext = ((name as NSString).pathExtension.isEmpty ? "file" : (name as NSString).pathExtension).uppercased() as NSString
        let extAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor]
        let extSize = ext.size(withAttributes: extAttributes)
        ext.draw(at: NSPoint(x: page.midX - min(extSize.width, page.width - 4) / 2, y: page.maxY - extSize.height - 3), withAttributes: extAttributes)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        (name as NSString).draw(in: NSRect(x: page.maxX + 10, y: tile.midY - 9, width: nameWidth, height: 18),
                                withAttributes: nameAttributes.merging([.paragraphStyle: paragraph]) { $1 })
        return tile
    }

    private func attachment(at point: NSPoint) -> String? {
        attachmentRects.first { $0.rect.contains(point) }?.path
    }

    /// In Quick Look, not the file's own app: a note's folder could hold a script or an app.
    private func openAttachment(_ path: String) {
        if attachmentFailed.remove(path) != nil { return needsDisplay = true }   // the click tries loading again
        Task { @MainActor in
            guard let url = await loadAttachment?(path), let panel = QLPreviewPanel.shared() else { return }
            previewURL = url
            window?.makeFirstResponder(self)   // Quick Look asks the responder chain for its items
            if panel.isVisible { panel.reloadData() } else { panel.makeKeyAndOrderFront(nil) }
        }
    }

    private var previewURL: URL?

    // Quick Look calls these on the main thread; AppKit declares them nonisolated.
    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { MainActor.assumeIsolated { previewURL != nil } }
    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { MainActor.assumeIsolated { panel.dataSource = self } }
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { MainActor.assumeIsolated { panel.dataSource = nil } }

    /// Uploads the files and puts their links on lines of their own at `index` (the cursor when nil).
    func insertAttachments(_ uploads: [Upload], at index: Int?) {
        guard isSelectable, let markdown = attachFiles?(uploads) else { return }   // not selectable: disabled, read-only
        let text = string as NSString
        let at = min(index ?? (isEditable ? selectedRange().location : text.length), text.length)
        let before = at > 0 && text.character(at: at - 1) != 10 ? "\n" : ""
        let after = at < text.length && text.character(at: at) == 10 ? "" : "\n"
        let insert = before + markdown + after
        let cursor = at + (insert as NSString).length
        if isEditable {
            replace(NSRange(location: at, length: 0), with: insert, cursor: cursor)
        } else {   // reading: no undo, but saved like a ticked to-do
            textStorage?.replaceCharacters(in: NSRange(location: at, length: 0), with: insert)
            onToggleTask?()
        }
    }

    private static func droppedFiles(_ board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        !isSelectable || Self.droppedFiles(sender.draggingPasteboard).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        !isSelectable || Self.droppedFiles(sender.draggingPasteboard).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = isSelectable ? Self.droppedFiles(sender.draggingPasteboard) : []
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        // At the line dropped on: after it, so a drop never splits a line.
        let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        let line = (string as NSString).lineRange(for: NSRange(location: min(index, (string as NSString).length), length: 0))
        insertAttachments(urls.compactMap(Upload.init(url:)), at: NSMaxRange(line))
        return true
    }

    /// An image or a copied file attaches; text pastes as usual.
    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        if board.availableType(from: [.string]) == nil || !Self.droppedFiles(board).isEmpty, case let files = Upload.fromClipboard(), !files.isEmpty {
            return insertAttachments(files, at: nil)
        }
        super.paste(sender)
    }

    /// A plain-text view turns Paste off when the clipboard has no text: on for an image or a copied file too.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), isEditable, !Upload.fromClipboardIsEmpty { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard isSelectable else { return super.menu(for: event) }   // disabled: the settings note, read-only
        let menu = super.menu(for: event) ?? NSMenu()
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        let lineEnd = NSMaxRange((string as NSString).lineRange(for: NSRange(location: min(index, (string as NSString).length), length: 0)))
        var items: [NSMenuItem] = []
        if let path = attachment(at: point) {
            items.append(MenuAction("Open Attachment") { [weak self] in self?.openAttachment(path) }.item)
        }
        items.append(MenuAction("Attach File…", key: "a", modifiers: [.command, .shift]) { [weak self] in self?.chooseFiles(at: lineEnd) }.item)
        if !Upload.fromClipboardIsEmpty {
            items.append(MenuAction("Attach from Clipboard") { [weak self] in self?.insertAttachments(Upload.fromClipboard(), at: lineEnd) }.item)
        }
        menu.insertItem(.separator(), at: 0)
        for item in items.reversed() { menu.insertItem(item, at: 0) }
        return menu
    }

    func chooseFiles(at index: Int?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            self?.insertAttachments(panel.urls.compactMap(Upload.init(url:)), at: index)
        }
    }

    var onToggleTask: (() -> Void)?
    var fontSize: CGFloat = 14
    var editOnClick = false   // a single click starts editing, as in a task's note; links still open
    /// Room kept free at the text's top right for the buttons floating there, so a long first line wraps before them.
    var buttonsClearance = NSSize.zero { didSet { clearButtons() } }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        clearButtons()
    }

    private func clearButtons() {
        guard let container = textContainer else { return }
        let rect = NSRect(x: container.size.width - buttonsClearance.width, y: 0, width: buttonsClearance.width, height: buttonsClearance.height)
        let paths = buttonsClearance.height > 0 ? [NSBezierPath(rect: rect)] : []
        if container.exclusionPaths.map(\.bounds) != paths.map(\.bounds) { container.exclusionPaths = paths }
    }

    var onStartEditing: (() -> Void)?
    var onEndEditing: (() -> Void)?
    var onCommandHeld: ((Bool) -> Void)?
    var copiedURL: () -> String? = {   // a web address on the clipboard, for a new link; tests replace it
        let copied = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return copied.flatMap { $0.hasPrefix("http://") || $0.hasPrefix("https://") ? $0 : nil }
    }
    private var holdTimer: Timer?
    private var freshPair: Int?   // just inside a pair typed a moment ago, like *|*

    // MARK: Reading and editing

    /// A double-click anywhere starts editing right there; single clicks still select, for copying, or tick a to-do.
    override func mouseDown(with event: NSEvent) {
        if let path = attachment(at: convert(event.locationInWindow, from: nil)), !isEditable || event.clickCount == 2 || attachmentFailed.contains(path) {
            return openAttachment(path)   // reading: a click opens it; editing: a double-click
        }
        if !isEditable, isSelectable, event.clickCount == 1, let box = taskBox(at: convert(event.locationInWindow, from: nil)) {
            return toggleTask(box)
        }
        let point = convert(event.locationInWindow, from: nil)
        let onLink = textStorage.map { storage in
            let index = characterIndexForInsertion(at: point)
            return index < storage.length && storage.attribute(.link, at: index, effectiveRange: nil) != nil
        } ?? false
        guard !isEditable, isSelectable, event.clickCount == 2 || (editOnClick && !onLink) else { return super.mouseDown(with: event) }
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        isEditable = true
        setSelectedRange(NSRange(location: index, length: 0))
        window?.makeFirstResponder(self)
        onStartEditing?()
    }

    /// The [ ] or [x] of the to-do box under a point.
    func taskBox(at point: NSPoint) -> NSRange? {
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = manager.characterIndex(for: local, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        var box = NSRange()
        guard index < storage.length, storage.attribute(.markdownTask, at: index, longestEffectiveRange: &box,
                                                      in: NSRange(location: 0, length: storage.length)) != nil else { return nil }
        let rect = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: box, actualCharacterRange: nil), in: container)
        return rect.insetBy(dx: -4, dy: -2).contains(local) ? box : nil
    }

    /// Ticks a to-do, or unticks it, without editing: [ ] becomes [x].
    func toggleTask(_ box: NSRange) {
        let mark = NSRange(location: box.location + 1, length: 1)
        textStorage?.replaceCharacters(in: mark, with: (string as NSString).substring(with: mark) == " " ? "x" : " ")
        needsDisplay = true
        onToggleTask?()
    }

    /// Escape.
    override func cancelOperation(_ sender: Any?) {
        if isEditable { onEndEditing?() } else { super.cancelOperation(sender) }
    }

    // MARK: Typing

    /// Return on a list line starts the next item; on an empty item it ends the list.
    override func insertNewline(_ sender: Any?) {
        freshPair = nil
        let text = string as NSString, selection = selectedRange()
        guard isEditable, !hasMarkedText(), selection.length == 0 else { return super.insertNewline(sender) }
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let end = line.location + line.length - (text.substring(with: line).hasSuffix("\n") ? 1 : 0)
        let content = text.substring(with: NSRange(location: line.location, length: end - line.location))
        let leading = content.prefix { $0 == " " }
        guard let marker = MarkdownAction.marker(of: content.dropFirst(leading.count)),
              selection.location >= line.location + leading.count + marker.utf16.count,
              let next = MarkdownAction.continuation(after: content) else { return super.insertNewline(sender) }
        switch next {
        case .next(let prefix): replace(selection, with: "\n" + prefix, cursor: selection.location + 1 + prefix.utf16.count)
        case .end(let length): replace(NSRange(location: line.location, length: length), with: "", cursor: line.location)
        }
    }

    /// *, _, ` and ~ come in pairs: around a selection, or empty with the cursor inside. Typed again inside an empty
    /// pair they double (**|**); in front of the closing one they step over it.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable, !hasMarkedText(), let typed = string as? String, typed.count == 1, let mark = typed.first,
              "*_`~".contains(mark) else {
            freshPair = nil
            return super.insertText(string, replacementRange: replacementRange)
        }
        let text = self.string as NSString
        let selection = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        if selection.length > 0 {
            replace(selection, with: typed + text.substring(with: selection) + typed,
                    select: NSRange(location: selection.location + 1, length: selection.length))
            return
        }
        let at = selection.location
        let before = at > 0 ? text.substring(with: NSRange(location: at - 1, length: 1)).first : nil
        let after = at < text.length ? text.substring(with: NSRange(location: at, length: 1)).first : nil
        if freshPair == at, before == mark, after == mark {
            replace(selection, with: typed + typed, cursor: at + 1)
            freshPair = at + 1
            return
        }
        if after == mark, let before, !before.isWhitespace {
            freshPair = nil
            setSelectedRange(NSRange(location: at + 1, length: 0))
            return
        }
        let lineStart = text.lineRange(for: NSRange(location: at, length: 0)).location
        let startsLine = text.substring(with: NSRange(location: lineStart, length: at - lineStart)).allSatisfy { $0 == " " }
        let opens = !(before?.isLetter ?? false) && !(before?.isNumber ?? false)
            && (after.map { $0.isWhitespace || ".,;:!?)".contains($0) } ?? true)
        if opens, !(startsLine && mark == "*") {   // a * starting a line is a bullet
            replace(selection, with: typed + typed, cursor: at + 1)
            freshPair = at + 1
            return
        }
        freshPair = nil
        super.insertText(string, replacementRange: replacementRange)
    }

    /// Backspace in an empty pair takes both halves.
    override func deleteBackward(_ sender: Any?) {
        let text = string as NSString, selection = selectedRange()
        if freshPair == selection.location, selection.length == 0, selection.location > 0, selection.location < text.length,
           text.character(at: selection.location - 1) == text.character(at: selection.location) {
            freshPair = nil
            return replace(NSRange(location: selection.location - 1, length: 2), with: "", cursor: selection.location - 1)
        }
        freshPair = nil
        super.deleteBackward(sender)
    }

    // MARK: Shortcuts and the pill

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard isEditable, window?.firstResponder === self, flags == .command || flags == [.command, .shift],
              let key = event.charactersIgnoringModifiers?.lowercased().first else { return super.performKeyEquivalent(with: event) }
        holdTimer?.invalidate()
        if key == "s", flags == .command { onEndEditing?(); return true }   // ⌘S: done editing, which saves
        guard let format = NoteFormat.allCases.first(where: { $0.key == key && ($0 == .codeBlock) == flags.contains(.shift) })
        else { return super.performKeyEquivalent(with: event) }
        apply(format)
        return true
    }

    /// Holding ⌘ for a moment shows the pill with each shortcut.
    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        holdTimer?.invalidate()
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if isEditable, flags == .command || flags == [.command, .shift] {
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.onCommandHeld?(true) }
            }
        } else {
            onCommandHeld?(false)
        }
    }

    /// Applies a style or list to the selection, or takes it off again if it is already there.
    func apply(_ format: NoteFormat) {
        guard isEditable else { return }
        let text = string as NSString, selection = selectedRange()
        if let (open, close) = format.wrap {
            if let unwrapped = unwrap(selection, open: open, close: close, in: text) {
                return replace(unwrapped.range, with: unwrapped.inner, select: NSRange(location: unwrapped.range.location, length: (unwrapped.inner as NSString).length))
            }
            // The text stays selected, so another style can follow (or this one come off again).
            let inner = text.substring(with: selection)
            return replace(selection, with: open + inner + close, select: NSRange(location: selection.location + (open as NSString).length, length: selection.length))
        }
        let action: MarkdownAction
        if format == .codeBlock {
            action = .codeBlock
        } else if let marker = format.listMarker {
            action = .list(linesHave(marker, selection, in: text) ? "" : marker)
        } else {
            return insertLink(at: selection, in: text)
        }
        let source = string
        guard let range = Range(selection, in: source) else { return }
        let result = action.apply(to: source, selection: source.distance(from: source.startIndex, to: range.lowerBound)..<source.distance(from: source.startIndex, to: range.upperBound))
        let new = result.text
        let lower = new.index(new.startIndex, offsetBy: result.selection.lowerBound)
        let upper = new.index(new.startIndex, offsetBy: result.selection.upperBound)
        replaceAll(with: new, select: NSRange(lower..<upper, in: new))
    }

    /// [label](url), with whatever is still missing selected as a placeholder: the label first; Tab goes on to the address.
    /// A selected address becomes the link's target, selected text its label, a copied address its target.
    private func insertLink(at selection: NSRange, in text: NSString) {
        let selected = text.substring(with: selection)
        let isAddress = selected.hasPrefix("http://") || selected.hasPrefix("https://")
        let label = isAddress || selected.isEmpty ? "label" : selected
        let url = isAddress ? selected : copiedURL() ?? "url"
        let link = "[\(label)](\(url))" as NSString
        let start = selection.location
        let select = label == "label" ? NSRange(location: start + 1, length: 5)
            : url == "url" ? NSRange(location: start + link.length - 4, length: 3)
            : NSRange(location: start + link.length, length: 0)
        replace(selection, with: link as String, select: select)
    }

    /// Tab inside a link moves from its label to its address, then past it; Shift-Tab goes back. Elsewhere, a tab.
    override func insertTab(_ sender: Any?) {
        guard isEditable, let (label, url, end) = link(around: selectedRange()) else { return super.insertTab(sender) }
        let at = selectedRange().location
        setSelectedRange(NSLocationInRange(at, NSRange(location: label.location, length: label.length + 1)) ? url : NSRange(location: end, length: 0))
    }

    override func insertBacktab(_ sender: Any?) {
        guard isEditable, let (label, url, _) = link(around: selectedRange()),
              NSLocationInRange(selectedRange().location, NSRange(location: url.location, length: url.length + 1)) else { return super.insertBacktab(sender) }
        setSelectedRange(label)
    }

    private static let linkPattern = try! NSRegularExpression(pattern: #"\[([^\]\n]*)\]\(([^)\n]*)\)"#)

    /// The link the cursor is in: its label, its address, and where it ends.
    private func link(around selection: NSRange) -> (label: NSRange, url: NSRange, end: Int)? {
        let text = string as NSString
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        guard let match = Self.linkPattern.matches(in: string, range: line).first(where: {
            NSLocationInRange(selection.location, NSRange(location: $0.range.location, length: $0.range.length))
        }) else { return nil }
        return (match.range(at: 1), match.range(at: 2), match.range.location + match.range.length)
    }

    /// The selection with its markers, if it is already wrapped in them (just outside it, or as its own ends).
    private func unwrap(_ selection: NSRange, open: String, close: String, in text: NSString) -> (range: NSRange, inner: String)? {
        let o = (open as NSString).length, c = (close as NSString).length
        if selection.location >= o, selection.location + selection.length + c <= text.length,
           text.substring(with: NSRange(location: selection.location - o, length: o)) == open,
           text.substring(with: NSRange(location: selection.location + selection.length, length: c)) == close {
            return (NSRange(location: selection.location - o, length: o + selection.length + c), text.substring(with: selection))
        }
        let selected = text.substring(with: selection)
        if selection.length >= o + c, selected.hasPrefix(open), selected.hasSuffix(close) {
            return (selection, String(selected.dropFirst(open.count).dropLast(close.count)))
        }
        return nil
    }

    /// Every selected line already is this kind of list item (any number, for numbered lists).
    private func linesHave(_ marker: String, _ selection: NSRange, in text: NSString) -> Bool {
        text.substring(with: text.lineRange(for: selection)).split(separator: "\n").allSatisfy { line in
            guard let found = MarkdownAction.marker(of: line.drop { $0 == " " }) else { return false }
            return marker == "1. " ? found.first?.isNumber == true : found.lowercased() == marker
        }
    }

    /// The selection's (or cursor's) rectangle in this view.
    func selectionRect(of range: NSRange) -> CGRect? {
        guard let layoutManager, let textContainer else { return nil }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        if range.length == 0, layoutManager.numberOfGlyphs > 0 {   // the cursor: the line it sits in
            let line = layoutManager.lineFragmentRect(forGlyphAt: min(range.location, layoutManager.numberOfGlyphs - 1), effectiveRange: nil)
            rect = CGRect(x: rect.minX, y: line.minY, width: 1, height: line.height)
        }
        return rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// The selection's (or cursor's) rectangle in the visible part of the scroll view, y down.
    func visibleRect(of range: NSRange) -> CGRect? {
        guard let clip = enclosingScrollView?.contentView, let rect = selectionRect(of: range) else { return nil }
        return clip.convert(rect, from: self).offsetBy(dx: -clip.bounds.minX, dy: -clip.bounds.minY)
    }

    // MARK: Edits that undo as one step

    private func replace(_ range: NSRange, with string: String, cursor: Int) {
        replace(range, with: string, select: NSRange(location: cursor, length: 0))
    }

    private func replace(_ range: NSRange, with string: String, select: NSRange) {
        guard shouldChangeText(in: range, replacementString: string) else { return }
        textStorage?.replaceCharacters(in: range, with: string)
        didChangeText()
        setSelectedRange(select)
    }

    /// Only the part that changed, so undo and the scroll position stay calm.
    private func replaceAll(with new: String, select: NSRange) {
        let old = string as NSString, next = new as NSString
        var prefix = 0, suffix = 0
        while prefix < old.length, prefix < next.length, old.character(at: prefix) == next.character(at: prefix) { prefix += 1 }
        while suffix < old.length - prefix, suffix < next.length - prefix,
              old.character(at: old.length - 1 - suffix) == next.character(at: next.length - 1 - suffix) { suffix += 1 }
        replace(NSRange(location: prefix, length: old.length - prefix - suffix),
                with: next.substring(with: NSRange(location: prefix, length: next.length - prefix - suffix)), select: select)
    }
}

/// Markdown made visible as it is typed: headings, bold, italic, strikethrough, underline, code and links take
/// their look, and the characters that make them stay, dimmed. List markers and to-do boxes are coloured.
enum MarkdownStyler {
    static let font = NSFont.systemFont(ofSize: 14)
    private static func pattern(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.anchorsMatchLines]) }
    private static let heading = pattern(#"^(#{1,6} )(.*)$"#)
    private static let bold = pattern(#"(\*\*|__)(?=\S)(.+?)(?<=\S)(\1)"#)
    private static let italic = pattern(#"(?<![*_\w])([*_])(?=[^\s*_])(.+?)(?<=[^\s*_])(\1)(?![*_\w])"#)
    private static let strike = pattern(#"(~~)(?=\S)(.+?)(?<=\S)(~~)"#)
    private static let underline = pattern(#"(<u>)(.+?)(</u>)"#)
    private static let code = pattern(#"(`)([^`\n]+)(`)"#)
    private static let link = pattern(#"(\[)([^\]\n]*)(\]\([^)\n]*\))"#)
    private static let list = pattern(#"^ *([-*+] \[[ xX]\]|[-*+]|\d+\.)(?= )"#)
    private static let task = pattern(#"^ *([-*+] )(\[([ xX])\])(?= )"#)
    private static let item = pattern(#"^( *)([-*+] \[[ xX]\] |[-*+] |\d+\. )"#)
    private static let fence = pattern(#"^```[^\n]*\n(?:[^\n]*\n)*?```[ \t]*$"#)
    private static let attachment = pattern(#"^ *(!?\[)([^\]\n]*)(\]\((attachments/[^)\s]+)\)) *$"#)
    static let imageHeight: CGFloat = 220, fileHeight: CGFloat = 48

    /// `editing`: the marks show, so a list item's wrapped lines line up after more of them.
    static func style(_ storage: NSTextStorage, editing: Bool = true, size: CGFloat = 14) {
        let font = NSFont.systemFont(ofSize: size), scale = size / 14
        let text = storage.string, all = NSRange(location: 0, length: storage.length)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6   // about 1.6 lines, as Tailwind's prose
        paragraph.paragraphSpacing = 4
        storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph], range: all)
        func each(_ regex: NSRegularExpression, _ body: (NSTextCheckingResult) -> Void) {
            regex.enumerateMatches(in: text, range: all) { match, _, _ in if let match { body(match) } }
        }
        func dim(_ range: NSRange) {   // a mark: dimmed while editing, gone otherwise
            storage.addAttributes([.foregroundColor: NSColor.tertiaryLabelColor, .markdownSyntax: true], range: range)
        }
        func trait(_ trait: NSFontTraitMask, _ range: NSRange) {
            storage.enumerateAttribute(.font, in: range) { value, part, _ in
                storage.addAttribute(.font, value: NSFontManager.shared.convert(value as? NSFont ?? font, toHaveTrait: trait), range: part)
            }
        }
        each(heading) { match in
            let level = match.range(at: 1).length - 1
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: [22, 18, 16, 15, 14, 14][level - 1] * scale, weight: level <= 2 ? .bold : .semibold), range: match.range)
            // Room above a heading, except at the top of the note, and a little under it.
            let spaced = paragraph.mutableCopy() as! NSMutableParagraphStyle
            spaced.paragraphSpacingBefore = match.range.location == 0 ? 0 : [18, 14, 10, 8, 8, 8][level - 1]
            spaced.paragraphSpacing = 8
            storage.addAttribute(.paragraphStyle, value: spaced, range: (text as NSString).paragraphRange(for: match.range))
            dim(match.range(at: 1))
        }
        each(bold) { trait(.boldFontMask, $0.range(at: 2)); dim($0.range(at: 1)); dim($0.range(at: 3)) }
        each(italic) { trait(.italicFontMask, $0.range(at: 2)); dim($0.range(at: 1)); dim($0.range(at: 3)) }
        each(strike) {
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: $0.range(at: 2))
            dim($0.range(at: 1)); dim($0.range(at: 3))
        }
        each(underline) {
            storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: $0.range(at: 2))
            dim($0.range(at: 1)); dim($0.range(at: 3))
        }
        each(code) {
            storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular),
                                   .backgroundColor: NSColor.quaternaryLabelColor], range: $0.range(at: 2))
            dim($0.range(at: 1)); dim($0.range(at: 3))
        }
        // Links open on a click when reading; while editing a click puts the cursor in them.
        var linked: [NSRange] = []
        each(link) { match in
            linked.append(match.range)
            storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: match.range(at: 2))
            let target = (text as NSString).substring(with: match.range(at: 3)).dropFirst(2).dropLast()
            if !editing, let url = URL(string: String(target)), url.scheme != nil { storage.addAttribute(.link, value: url, range: match.range(at: 2)) }
            dim(match.range(at: 1)); dim(match.range(at: 3))
        }
        bareLink.enumerateMatches(in: text, range: all) { match, _, _ in
            guard let match, !linked.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return }
            storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: match.range)
            if !editing, let url = URL(string: (text as NSString).substring(with: match.range)) { storage.addAttribute(.link, value: url, range: match.range) }
        }
        each(list) { storage.addAttribute(.foregroundColor, value: NSColor(Color.brandText), range: $0.range(at: 1)) }
        // A list item's wrapped lines start where its text does, past the marker (a to-do's "- " is hidden out of editing).
        each(item) { match in
            let marker = (text as NSString).substring(with: match.range(at: 2))
            let shown = marker.hasSuffix("] ") ? (editing ? "- [ ] " : "[ ] ") : marker
            let hanging = paragraph.mutableCopy() as! NSMutableParagraphStyle
            hanging.headIndent = (String(repeating: " ", count: match.range(at: 1).length) + shown as NSString).size(withAttributes: [.font: font]).width
            storage.addAttribute(.paragraphStyle, value: hanging, range: (text as NSString).paragraphRange(for: match.range))
        }
        // A line that is only an attached file: drawn under the line (see MarkdownTextView), which is hidden out of editing.
        each(attachment) { match in
            let isImage = (text as NSString).substring(with: match.range(at: 1)).hasPrefix("!")
            // The room for the file under the line comes from the layout manager's delegate (paragraphSpacingAfter).
            storage.addAttribute(.markdownAttachment, value: (text as NSString).substring(with: match.range(at: 4)), range: (text as NSString).paragraphRange(for: match.range))
            if isImage { storage.addAttribute(.markdownAttachmentImage, value: true, range: (text as NSString).paragraphRange(for: match.range)) }
            if editing {
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: match.range(at: 2))
            } else {
                // Tiny and clear rather than without glyphs: a line of hidden glyphs loses the room reserved under it.
                storage.removeAttribute(.markdownSyntax, range: match.range)
                storage.addAttributes([.font: NSFont.systemFont(ofSize: 1), .foregroundColor: NSColor.clear], range: (text as NSString).paragraphRange(for: match.range))
            }
        }
        each(task) {
            if editing {
                storage.addAttribute(.markdownSyntax, value: true, range: $0.range(at: 1))
            } else {
                // The "- " takes no room rather than no glyphs: a line starting with hidden glyphs gets its wrapped lines' indent.
                for i in 0..<$0.range(at: 1).length {
                    let char = NSRange(location: $0.range(at: 1).location + i, length: 1)
                    let width = ((text as NSString).substring(with: char) as NSString).size(withAttributes: [.font: font]).width
                    storage.addAttributes([.foregroundColor: NSColor.clear, .kern: -width], range: char)
                }
            }
            storage.addAttributes([.foregroundColor: NSColor.clear, .markdownTask: (text as NSString).substring(with: $0.range(at: 3)) != " "],
                                  range: $0.range(at: 2))
            // An x is wider than a space: kerned to its width, done and open to-dos start their text at the same place.
            let x = (text as NSString).substring(with: $0.range(at: 3)) as NSString
            storage.addAttribute(.kern, value: (" " as NSString).size(withAttributes: [.font: font]).width - x.size(withAttributes: [.font: font]).width,
                                 range: $0.range(at: 3))
            guard x != " " else { return }
            // Done: the rest of the line greyed out and struck through.
            let line = (text as NSString).lineRange(for: $0.range)
            let start = $0.range(at: 2).location + $0.range(at: 2).length
            let rest = NSRange(location: start, length: line.location + line.length - start - ((text as NSString).substring(with: line).hasSuffix("\n") ? 1 : 0))
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: rest)
            storage.enumerateAttribute(.foregroundColor, in: rest) { color, part, _ in
                if color as? NSColor == NSColor.labelColor { storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: part) }
            }
        }
        // A code block, between ``` lines: as typed, in a fixed-width font on a panel (drawn by MarkdownTextView).
        each(fence) { match in
            let block = paragraph.mutableCopy() as! NSMutableParagraphStyle
            (block.firstLineHeadIndent, block.headIndent, block.tailIndent, block.lineSpacing, block.paragraphSpacing) = (12, 12, -12, 3, 0)
            let mono = NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular)
            storage.setAttributes([.font: mono, .foregroundColor: NSColor.labelColor, .paragraphStyle: block, .markdownCodeBlock: true], range: match.range)
            let source = text as NSString
            for fenceLine in [source.lineRange(for: NSRange(location: match.range.location, length: 0)),
                              source.lineRange(for: NSRange(location: NSMaxRange(match.range) - 1, length: 0))] {
                let line = NSRange(location: fenceLine.location, length: source.substring(with: fenceLine).hasSuffix("\n") ? fenceLine.length - 1 : fenceLine.length)
                // Reading: the ``` lines stay as a little padding, small and clear, rather than without glyphs (a hidden line loses its height).
                storage.addAttributes(editing ? [.foregroundColor: NSColor.tertiaryLabelColor]
                                              : [.font: NSFont.systemFont(ofSize: 4), .foregroundColor: NSColor.clear], range: line)
            }
        }
    }
}

extension NSAttributedString.Key {
    static let markdownSyntax = NSAttributedString.Key("laes.markdownSyntax")   // a mark, hidden out of editing
    static let markdownTask = NSAttributedString.Key("laes.markdownTask")   // a to-do box: true when done
    static let markdownAttachment = NSAttributedString.Key("laes.markdownAttachment")   // an attached file's line: its path
    static let markdownAttachmentImage = NSAttributedString.Key("laes.markdownAttachmentImage")
    static let markdownCodeBlock = NSAttributedString.Key("laes.markdownCodeBlock")   // a code block, fences included
}
/// A menu item that runs a closure.
private final class MenuAction: NSObject {
    let item: NSMenuItem
    private let action: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], _ action: @escaping () -> Void) {
        self.action = action
        item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: key)
        super.init()
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        item.representedObject = self   // the item keeps its target alive
    }

    @objc private func run() { action() }
}
extension MarkdownTextView: QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { previewURL as NSURL? }
}

/// A task's note: its scroll bar floats over the text, so showing it doesn't narrow the text, rewrap it and change the
/// height the note is sized to. While all of it shows, the wheel scrolls the details around it instead.
final class NoteScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style { get { .overlay } set {} }
    var onResize: (() -> Void)?

    override func setFrameSize(_ size: NSSize) {
        let grew = size.height > frame.height
        super.setFrameSize(size)
        if grew { onResize?() }
    }

    override func scrollWheel(with event: NSEvent) {
        if (documentView?.frame.height ?? 0) <= contentView.bounds.height + 1 { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}
#endif
