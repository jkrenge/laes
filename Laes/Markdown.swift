import SwiftUI

/// One line of a note: how far it is indented, what starts it, and the text after that.
struct MarkdownLine: Equatable {
    enum Kind: Equatable { case text, heading(Int), bullet, number(String), task(done: Bool) }
    var indent: Int
    var kind: Kind
    var body: String

    init(_ line: String) {
        let trimmed = line.drop { $0 == " " }
        indent = line.count - trimmed.count
        let hashes = trimmed.prefix { $0 == "#" }.count
        let digits = trimmed.prefix { $0.isNumber }
        if (1...6).contains(hashes), trimmed.dropFirst(hashes).hasPrefix(" ") {
            (kind, body) = (.heading(hashes), String(trimmed.dropFirst(hashes + 1)))
        } else if let box = ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "* [X] ", "+ [ ] ", "+ [x] ", "+ [X] "].first(where: { trimmed.hasPrefix($0) }) {
            (kind, body) = (.task(done: box.contains("[ ]") == false), String(trimmed.dropFirst(6)))
        } else if ["- ", "* ", "+ "].contains(where: { trimmed.hasPrefix($0) }) {
            (kind, body) = (.bullet, String(trimmed.dropFirst(2)))
        } else if !digits.isEmpty, trimmed.dropFirst(digits.count).hasPrefix(". ") {
            (kind, body) = (.number(String(digits)), String(trimmed.dropFirst(digits.count + 2)))
        } else {
            (kind, body) = (.text, String(trimmed))
        }
    }
}

/// Whether each line is inside a ``` code block, or a fence of one; an unclosed fence is plain text.
func codeLines(_ lines: [String]) -> [Bool] {
    var inside = Array(repeating: false, count: lines.count), open: Int?
    for (index, line) in lines.enumerated() where line.hasPrefix("```") {
        if let start = open { for i in start...index { inside[i] = true }; open = nil } else { open = index }
    }
    return inside
}

/// Formats a note written in Markdown: inline styles and links, plus headings, bullets and checkboxes
/// line by line, and code blocks. shortcut: no tables or quotes (shown as typed); use a full parser if notes need them.
func renderMarkdown(_ text: String) -> AttributedString {
    var out = AttributedString()
    let lines = text.components(separatedBy: "\n"), code = codeLines(lines)
    var first = true
    for (index, raw) in lines.enumerated() {
        if code[index], raw.hasPrefix("```") { continue }   // a fence
        if !first { out += AttributedString("\n") }
        first = false
        if code[index] {
            var line = AttributedString(raw)
            line.inlinePresentationIntent = .code
            out += line
            continue
        }
        let line = MarkdownLine(raw)
        var prefix = String(repeating: " ", count: line.indent)
        switch line.kind {
        case .task(let done): prefix += done ? "☑ " : "☐ "
        case .bullet: prefix += "• "
        case .number(let n): prefix += n + ". "
        case .text, .heading: break
        }
        var part = inlineMarkdown(line.body)
        if case .heading(let level) = line.kind { part.font = level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline }
        out += AttributedString(prefix) + part
    }
    return out
}

/// A line that is only a link to a note's attached file: `![photo.jpg](attachments/…)` for an image, shown inline,
/// `[Contract.pdf](attachments/…)` for any other file, shown as a tile.
struct NoteAttachment: Equatable {
    var label: String
    var path: String
    var isImage: Bool

    init?(line: String) {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let isImage = line.hasPrefix("![")
        guard line.hasPrefix("[") || isImage, line.hasSuffix(")"), let split = line.range(of: "](attachments/") else { return nil }
        label = String(line[line.index(line.startIndex, offsetBy: isImage ? 2 : 1)..<split.lowerBound])
        path = String(line[line.index(split.lowerBound, offsetBy: 2)..<line.index(before: line.endIndex)])
        self.isImage = isImage
        guard !label.contains("]"), !path.contains(where: \.isWhitespace), !path.contains(")") else { return nil }
    }

    /// The Markdown for an attached file, on a line of its own.
    static func markdown(label: String, path: String, isImage: Bool) -> String {
        (isImage ? "!" : "") + "[\(label.replacing("]", with: ")"))](\(path))"
    }

    /// "attachments/2026-11-30-153012-Venue-contract.pdf": dated, without spaces, so the link holds; numbered ("…-2.pdf")
    /// while `taken`, as photos picked together share a name and a second.
    static func path(for name: String, at date: Date = .now, taken: (String) -> Bool = { _ in false }) -> String {
        let stamp = date.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false).timeSeparator(.omitted))
            .replacing("T", with: "-")
        let safe = String(name.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" ? $0 : "-" }) as NSString
        var path = "attachments/\(stamp)-\(safe)", n = 1
        while taken(path) {
            n += 1
            path = "attachments/\(stamp)-\(safe.deletingPathExtension)-\(n)" + (safe.pathExtension.isEmpty ? "" : ".\(safe.pathExtension)")
        }
        return path
    }
}

/// A line as it reads, without its Markdown: "- [ ] **Call** [Ana](…)" is "Call Ana".
func plainMarkdown(_ line: String) -> String {
    String(inlineMarkdown(MarkdownLine(line).body).characters).trimmingCharacters(in: .whitespaces)
}

/// The note text with the to-do on this line ticked, or unticked.
func toggleTask(in text: String, line index: Int) -> String {
    var lines = text.components(separatedBy: "\n")
    guard lines.indices.contains(index), case .task(let done) = MarkdownLine(lines[index]).kind,
          let box = lines[index].range(of: done ? "[x]" : "[ ]", options: done ? .caseInsensitive : []) else { return text }
    lines[index].replaceSubrange(box, with: done ? "[ ]" : "[x]")
    return lines.joined(separator: "\n")
}

/// Inline styles. Markdown has no underline, so notes use <u>…</u> for it.
func inlineMarkdown(_ text: String) -> AttributedString {
    func parse(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
    var out = AttributedString()
    for (index, piece) in text.components(separatedBy: "<u>").enumerated() {
        guard index > 0, let end = piece.range(of: "</u>") else {
            out += parse((index > 0 ? "<u>" : "") + piece)
            continue
        }
        var underlined = parse(String(piece[..<end.lowerBound]))
        underlined.underlineStyle = .single
        out += underlined + parse(String(piece[end.upperBound...]))
    }
    // Addresses typed as plain text open too, in any app's scheme (downlight:///…), not only the web.
    let plain = String(out.characters)
    for match in bareLink.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
        guard let range = Range(match.range, in: plain), let url = URL(string: String(plain[range])) else { continue }
        let lower = out.characters.index(out.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: range.lowerBound))
        let upper = out.characters.index(lower, offsetBy: plain[range].count)
        if out[lower..<upper].runs.allSatisfy({ $0.link == nil }) { out[lower..<upper].link = url }
    }
    return out
}

/// An address in plain text: any scheme followed by "//" (https://, downlight:///…), or mailto: and tel:.
nonisolated(unsafe) let bareLink = try! NSRegularExpression(pattern: #"\b(?:[a-zA-Z][a-zA-Z0-9+.-]*://|mailto:|tel:)[^\s<>"'()\[\]]+(?<![.,;:!?])"#)

#if os(iOS)
/// A note for reading on iPhone and iPad, a row per line: a list item's wrapped lines start under its text,
/// and a to-do's box can be tapped.
struct MarkdownReader: View {
    let text: String
    var onToggle: ((Int) -> Void)?   // the line of the to-do tapped

    /// A line of the note, or a code block (its lines, without the fences).
    private enum Block { case line(Int, String), code(Int, String) }

    private var blocks: [Block] {
        let lines = text.components(separatedBy: "\n"), code = codeLines(lines)
        var blocks: [Block] = [], start: Int?
        for (index, line) in lines.enumerated() {
            guard code[index] else { blocks.append(.line(index, line)); continue }
            guard line.hasPrefix("```") else { continue }
            if let open = start {
                blocks.append(.code(open, lines[(open + 1)..<index].joined(separator: "\n")))
                start = nil
            } else {
                start = index
            }
        }
        return blocks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(blocks.indices, id: \.self) { i in
                switch blocks[i] {
                case .line(let index, let raw):
                    if let file = NoteAttachment(line: raw) { NoteAttachmentView(file: file) } else { row(index, MarkdownLine(raw)) }
                case .code(_, let code):
                    ScrollView(.horizontal) {
                        Text(code).font(.system(.callout, design: .monospaced)).lineSpacing(3).fixedSize().textSelection(.enabled)
                            .padding(12)
                    }
                    .scrollIndicators(.never)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.vertical, 4)
                }
            }
        }
        .lineSpacing(5)   // about 1.6 lines, as Tailwind's prose
    }

    @ViewBuilder private func row(_ index: Int, _ line: MarkdownLine) -> some View {
        switch line.kind {
        case .heading(let level):
            // Room above a heading, except at the top of the note, and a little under it.
            Text(inlineMarkdown(line.body)).font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, index == 0 ? 0 : [18, 14, 10][min(level, 3) - 1])
                .padding(.bottom, 4)
        case .text:
            Text(line.body.isEmpty ? AttributedString(" ") : inlineMarkdown(line.body))
        case .bullet, .number, .task:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                marker(index, line.kind)
                if case .task(true) = line.kind {
                    Text(inlineMarkdown(line.body)).strikethrough().foregroundStyle(.secondary)
                } else {
                    Text(inlineMarkdown(line.body))
                }
            }
            .padding(.leading, CGFloat(line.indent) * 8)
        }
    }

    @ViewBuilder private func marker(_ index: Int, _ kind: MarkdownLine.Kind) -> some View {
        switch kind {
        case .task(let done):
            Button { onToggle?(index) } label: {
                Text(Image(systemName: done ? "checkmark.square" : "square")).foregroundStyle(Color.brandText)
                    .contentShape(Rectangle().inset(by: -10))   // an easier target than the box alone
            }
            .buttonStyle(.plain)
            .accessibilityLabel(done ? "Done" : "Not done")
            .accessibilityHint(done ? "Marks the to-do as not done" : "Marks the to-do as done")
        case .number(let n): Text(n + ".").monospacedDigit().foregroundStyle(Color.brandText)
        default: Text("•").foregroundStyle(Color.brandText)
        }
    }
}
/// A note's attached file while reading: an image at the note's width, any other file as a tile. Tapping previews it.
struct NoteAttachmentView: View {
    @Environment(AppStore.self) private var store
    let file: NoteAttachment
    @State private var image: CGImage?
    @State private var missing = false
    @State private var preview: URL?

    var body: some View {
        Button { Task { preview = await store.noteAttachment(file.path) } } label: {
            if !file.isImage || missing {
                FilePage(name: file.label, detail: missing ? "Not available offline" : nil)
            } else if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .frame(maxHeight: 320, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8).fill(Color.subtle.opacity(0.12)).frame(height: 160)
                    .overlay { ProgressView() }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
        .accessibilityLabel(file.label)
        .accessibilityHint("Opens a preview")
        .task(id: file.path) {
            guard file.isImage else { return }
            if let url = await store.noteAttachment(file.path) { image = await thumbnail(of: url, pixels: 1600) }
            missing = image == nil
        }
        .quickLookPreview($preview)
    }
}
#endif
