import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Dedicated private storage for copied text notes and web links.
enum NoteFolder {
    static let url: URL = {
        URL.applicationSupportDirectory
            .appendingPathComponent("FrameCapture/Notes", isDirectory: true)
    }()

    static func contains(_ fileURL: URL) -> Bool {
        fileURL.deletingLastPathComponent().standardizedFileURL.path == url.standardizedFileURL.path
    }

    static func isTextFile(_ fileURL: URL) -> Bool {
        guard let type = UTType(filenameExtension: fileURL.pathExtension) else { return false }
        return type.conforms(to: .plainText) || type.conforms(to: .rtf)
    }

    /// Adopts an external text file (e.g. from Finder service) into rCapture's Notes folder
    /// so the original stays untouched.
    static func adopt(_ source: URL) -> URL? {
        if contains(source) { return source }
        let size = (try? FileManager.default.attributesOfItem(atPath: source.path))?[.size] as? Int ?? 0
        guard isTextFile(source), size <= 1_000_000 else { return nil }
        let extRaw = source.pathExtension.lowercased()
        let ext = extRaw == "rtf" ? "rtf" : ["md", "markdown"].contains(extRaw) ? "md" : "txt"
        let base = source.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        var target = url.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while fm.fileExists(atPath: target.path) {
            target = url.appendingPathComponent("\(base) \(n).\(ext)")
            n += 1
        }
        do {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            return target
        } catch {
            return nil
        }
    }
}

/// Parsed representation of a copied text note or web link for live rendering on the shelf.
struct ShelfNote: Sendable {
    var title: String
    var body: String
    var rawText: String
    var isCode: Bool
    var isMarkdown: Bool
    var date: Date
    var modified: Date?
    var link: URL?

    @MainActor private static var cache: [URL: ShelfNote] = [:]

    @MainActor static func cached(_ url: URL) -> ShelfNote? {
        let std = url.standardizedFileURL
        if let existing = cache[std] {
            if let mod = modificationDate(std), existing.modified == mod {
                return existing
            }
        }
        return reload(std)
    }

    @MainActor @discardableResult
    static func reload(_ url: URL) -> ShelfNote? {
        let std = url.standardizedFileURL
        guard var note = parse(std) else { return nil }
        note.modified = modificationDate(std)
        cache[std] = note
        return note
    }

    @MainActor static func invalidate(_ url: URL) {
        cache.removeValue(forKey: url.standardizedFileURL)
    }

    nonisolated static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Detects a standalone http/https web address.
    nonisolated static func webAddress(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: \.isWhitespace),
              trimmed.count <= 2048,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              host.contains("."),
              !host.hasPrefix("."), !host.hasSuffix(".") else {
            return nil
        }
        return components.url
    }

    nonisolated static func looksLikeCode(_ text: String) -> Bool {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count >= 2 else {
            return text.contains("{") && text.contains("}") && text.contains(";")
        }
        let codeSignals = [
            "func ", "import ", "struct ", "class ", "enum ", "let ", "var ", "const ",
            "function ", "return ", "def ", "SELECT ", "CREATE ", "=>", "->", "&&", "||",
            "#!/", "```"
        ]
        var hits = 0
        for line in lines.prefix(16) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if codeSignals.contains(where: { trimmed.contains($0) }) || trimmed.hasSuffix(";") || trimmed.hasSuffix("{") {
                hits += 1
            }
        }
        return hits >= 2
    }

    nonisolated static func looksLikeMarkdown(_ text: String) -> Bool {
        let patterns = ["# ", "## ", "### ", "- ", "* ", "**", "`", "[", "]("]
        var hits = 0
        for line in text.split(separator: "\n").prefix(20) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("# ") || t.hasPrefix("## ") || t.hasPrefix("### ")
                || t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("> ") {
                hits += 1
            }
        }
        if hits >= 1 { return true }
        return patterns.filter { text.contains($0) }.count >= 2
    }

    nonisolated private static func parse(_ url: URL) -> ShelfNote? {
        var text = ""
        var monospaced = false
        if url.pathExtension.lowercased() == "rtf" {
            guard let data = try? Data(contentsOf: url),
                  let attr = NSAttributedString(rtf: data, documentAttributes: nil) else { return nil }
            text = attr.string
            if attr.length > 0, let font = attr.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
                monospaced = font.isFixedPitch
            }
        } else {
            guard let data = try? Data(contentsOf: url),
                  let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                return nil
            }
            text = str
        }

        let created = (try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date) ?? Date()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if let link = webAddress(trimmed) {
            let host = (link.host ?? trimmed).replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
            let path = link.path.isEmpty || link.path == "/" ? (link.query.map { "?\($0)" } ?? "") : link.path
            return ShelfNote(
                title: host,
                body: path,
                rawText: trimmed,
                isCode: false,
                isMarkdown: false,
                date: created,
                modified: nil,
                link: link
            )
        }

        let isCode = monospaced || looksLikeCode(trimmed)
        let isMarkdown = !isCode && (["md", "markdown"].contains(url.pathExtension.lowercased()) || looksLikeMarkdown(trimmed))
        let lines = text.components(separatedBy: .newlines)
        let firstNonEmptyIndex = lines.firstIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? 0
        let firstLine = lines.indices.contains(firstNonEmptyIndex)
            ? lines[firstNonEmptyIndex].trimmingCharacters(in: .whitespaces)
            : "Note"
        let rest = lines.dropFirst(firstNonEmptyIndex + 1).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ShelfNote(
            title: isCode ? firstLine : cleanMarkdownTitle(firstLine),
            body: rest,
            rawText: text,
            isCode: isCode,
            isMarkdown: isMarkdown,
            date: created,
            modified: nil,
            link: nil
        )
    }

    nonisolated private static func cleanMarkdownTitle(_ line: String) -> String {
        line.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
    }
}

/// Apple Notes–inspired live card for copied text and sleek Link card for web URLs.
struct NoteCardView: View {
    let note: ShelfNote
    let width: CGFloat
    let height: CGFloat

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let link = note.link {
            linkCard(link)
        } else {
            noteSheet
        }
    }

    private var noteSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Subtle warm-amber Apple Notes accent header strip
            LinearGradient(
                colors: [
                    Color(red: 0.99, green: 0.80, blue: 0.25),
                    Color(red: 0.96, green: 0.72, blue: 0.16),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 5)

            VStack(alignment: .leading, spacing: 3) {
                Text(note.title)
                    .font(note.isCode
                          ? .system(size: 9.5, weight: .semibold, design: .monospaced)
                          : .system(size: 10.5, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !note.body.isEmpty {
                    bodyPreview
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    Spacer(minLength: 0)
                }

                HStack(spacing: 4) {
                    if note.isCode {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 7.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(note.date, format: .dateTime.hour().minute())
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(scheme == .dark ? Color(white: 0.15) : Color(red: 0.995, green: 0.99, blue: 0.965))
    }

    @ViewBuilder
    private var bodyPreview: some View {
        if note.isCode {
            Text(note.body)
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(5)
                .multilineTextAlignment(.leading)
        } else if note.isMarkdown, let attributed = try? AttributedString(
            markdown: String(note.body.prefix(400)),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(5)
                .multilineTextAlignment(.leading)
        } else {
            Text(note.body)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(5)
                .multilineTextAlignment(.leading)
        }
    }

    private func linkCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "link")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(url.scheme?.uppercased() ?? "WEB")
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            Text(note.title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(2)

            if !note.body.isEmpty {
                Text(note.body)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(9)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(scheme == .dark ? Color(white: 0.14) : Color(white: 0.98))
    }
}

/// Lightweight floating editor for press-and-holding a Note card on the shelf.
@MainActor
final class NoteEditorController: NSObject, NSWindowDelegate {
    static let shared = NoteEditorController()

    var onSaved: (URL) -> Void = { _ in }
    private var window: NSWindow?
    private var editingURL: URL?

    func edit(_ url: URL) {
        window?.close()
        guard let note = ShelfNote.cached(url) else { return }
        editingURL = url

        let view = NoteEditorView(
            initialText: note.rawText,
            title: url.deletingPathExtension().lastPathComponent,
            onCancel: { [weak self] in self?.window?.close() },
            onSave: { [weak self] newText in
                self?.save(newText, to: url)
                self?.window?.close()
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 340),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.title = "Edit Note"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: view)
        window.center()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func save(_ text: String, to url: URL) {
        do {
            if url.pathExtension.lowercased() == "rtf" {
                let attr = NSAttributedString(
                    string: text,
                    attributes: [.font: NSFont.systemFont(ofSize: 13)]
                )
                let data = try attr.data(
                    from: NSRange(location: 0, length: attr.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
                try data.write(to: url, options: .atomic)
            } else {
                try Data(text.utf8).write(to: url, options: .atomic)
            }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            ShelfNote.reload(url)
            onSaved(url)
        } catch {
            NSSound.beep()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        window = nil
        editingURL = nil
    }
}

private struct NoteEditorView: View {
    @State private var text: String
    let title: String
    let onCancel: () -> Void
    let onSave: (String) -> Void

    init(initialText: String, title: String, onCancel: @escaping () -> Void, onSave: @escaping (String) -> Void) {
        _text = State(initialValue: initialText)
        self.title = title
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.escape, modifiers: [])
                Button("Save") { onSave(text) }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.top, 32)
            .padding(.bottom, 10)

            Divider()

            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(12)
        }
        .background(.regularMaterial)
    }
}
