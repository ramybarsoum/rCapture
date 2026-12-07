import AppKit
import SwiftUI

/// Apple System Markup–inspired floating editor studio hosting rCapture's custom vector
/// markup engine (Boxes, Curved Box→Comment Connectors, Arrows, Lines, Redaction, Styled Text)
/// with seamless one-click round-trip handoff to macOS System Markup (`com.apple.MarkupUI.Markup`)
/// when you also want Apple's pen/loupe/signature/crop tools.
@MainActor
final class MarkupStudioController: NSObject, NSWindowDelegate {
    static let shared = MarkupStudioController()

    private var window: NSWindow?
    private var activeURL: URL?

    func open(url: URL,
              onSaveInPlace: @escaping (URL, CGImage) throws -> Void,
              onSaveCopy: @escaping (CGImage) throws -> Void,
              onSystemMarkupSaved: @escaping (URL) -> Void) {
        window?.close()
        activeURL = url

        let view = MarkupStudioView(
            url: url,
            onSaveInPlace: { [weak self] rendered in
                try onSaveInPlace(url, rendered)
                self?.window?.close()
            },
            onSaveCopy: { [weak self] rendered in
                try onSaveCopy(rendered)
                self?.window?.close()
            },
            onOpenSystemMarkup: { reloadToken in
                SystemMarkupBridge.shared.edit(url) { savedURL in
                    onSystemMarkupSaved(savedURL)
                    reloadToken()
                }
            },
            onClose: { [weak self] in
                self?.window?.close()
            }
        )

        let screen = ShelfPanel.screenUnderPointer() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let width = min(1040, max(720, visible.width * 0.72))
        let height = min(760, max(540, visible.height * 0.78))

        let window = NSWindow(
            contentRect: NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: view)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        window = nil
        activeURL = nil
    }
}

private struct MarkupStudioView: View {
    let url: URL
    let onSaveInPlace: (CGImage) throws -> Void
    let onSaveCopy: (CGImage) throws -> Void
    let onOpenSystemMarkup: (@escaping () -> Void) -> Void
    let onClose: () -> Void

    @State private var session = MarkupSession()
    @State private var image: CGImage?
    @State private var zoom: CGFloat?
    @State private var reloadVersion = 0
    @State private var errorMessage: String?
    @Environment(\.displayScale) private var backingScale

    var body: some View {
        VStack(spacing: 0) {
            studioToolbar
            Divider().opacity(0.45)

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.red)
                    .padding(.vertical, 6)
            }

            ZStack(alignment: .bottom) {
                if let image {
                    canvasArea(image)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if let image {
                    floatingZoomBar(image)
                        .padding(.bottom, 14)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.regularMaterial)
        .task(id: reloadVersion) {
            image = await Task.detached(priority: .userInitiated) {
                OriginalImageViewer.loadOriginal(at: url)
            }.value
        }
    }

    private var studioToolbar: some View {
        HStack(spacing: 10) {
            Spacer().frame(width: 66) // Clear traffic lights

            // Apple Markup–style icon tool strip for all rCapture vector tools
            HStack(spacing: 4) {
                ForEach(MarkKind.allCases) { kind in
                    toolButton(for: kind)
                }
            }
            .padding(4)
            .glassFrame(capsule: true)

            if session.draft != nil {
                HStack(spacing: 6) {
                    TextField("Size", value: $session.textSize, format: .number)
                        .labelsHidden()
                        .monospacedDigit()
                        .frame(width: 38)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $session.textSize, in: 8...256)
                        .labelsHidden()
                    MarkupFontControl(selection: $session.textFont)
                    MarkupColorControl(selection: $session.textColor)
                    Toggle("Fill", isOn: $session.textBackground)
                        .toggleStyle(.button)
                        .controlSize(.small)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .glassFrame(capsule: true)
            }

            HStack(spacing: 4) {
                Button {
                    session.deleteSelected()
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(session.selectedMark == nil || session.draft != nil)
                .help("Delete selected annotation")

                Button {
                    session.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(!session.canUndo)
                .keyboardShortcut("z", modifiers: .command)
                .help("Undo (⌘Z)")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .glassFrame(capsule: true)

            Spacer(minLength: 8)

            // Seamless round-trip to Apple's System Markup extension (pen/loupe/signature/crop)
            Button {
                handoffToSystemMarkup()
            } label: {
                Label("System Markup", systemImage: "scribble.variable")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .help("Open Apple's System Markup (pen, loupe, signature, crop) and bring changes back")

            Button("Cancel", action: onClose)
                .keyboardShortcut(.escape, modifiers: [])

            Button("Save Copy") {
                commit(inPlace: false)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(session.finishedMarks.isEmpty)

            Button("Done") {
                if session.finishedMarks.isEmpty {
                    onClose()
                } else {
                    commit(inPlace: true)
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func toolButton(for kind: MarkKind) -> some View {
        let selected = session.kind == kind
        return Button {
            session.finishText()
            session.kind = kind
        } label: {
            Label(kind.rawValue, systemImage: symbol(for: kind))
                .labelStyle(.titleAndIcon)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(selected ? Color.accentColor.opacity(0.18) : Color.clear, in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .help(helpText(for: kind))
    }

    private func symbol(for kind: MarkKind) -> String {
        switch kind {
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .redact: "rectangle.fill"
        case .text: "textformat"
        }
    }

    private func helpText(for kind: MarkKind) -> String {
        switch kind {
        case .rectangle: "Box — drag side dot on any box to attach a curved Box or Comment connector"
        case .arrow: "Arrow"
        case .line: "Line"
        case .redact: "Opaque Redaction"
        case .text: "Styled Text Label"
        }
    }

    private func canvasArea(_ image: CGImage) -> some View {
        let geometry = ImageZoom(pixels: CGSize(width: image.width, height: image.height), backingScale: backingScale)
        return GeometryReader { layout in
            let viewport = CGSize(width: max(1, layout.size.width - 40), height: max(1, layout.size.height - 76))
            let scale = zoom ?? geometry.fittedScale(in: viewport)
            let size = geometry.size(at: scale)

            ScrollView([.horizontal, .vertical]) {
                Image(decorative: image, scale: backingScale)
                    .resizable()
                    .interpolation(scale < 1 ? .high : .none)
                    .frame(width: size.width, height: size.height)
                    .overlay {
                        MarkupCanvas(session: session, pixels: geometry.pixels)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.24), radius: 18, y: 8)
                    .frame(minWidth: layout.size.width, minHeight: layout.size.height)
            }
        }
    }

    private func floatingZoomBar(_ image: CGImage) -> some View {
        let scale = zoom ?? 1.0
        return HStack(spacing: 8) {
            Text("\(image.width) × \(image.height)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            Divider().frame(height: 12)
            Button("Fit") { zoom = nil }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
            Button("100%") { zoom = 1.0 }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
            Button {
                zoom = max(0.15, scale / 1.25)
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .buttonStyle(.plain)
            Button {
                zoom = min(6.0, scale * 1.25)
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .buttonStyle(.plain)
            Divider().frame(height: 12)
            Text("Tip: drag a box’s edge dot for curved callout connectors")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .glassFrame(capsule: true)
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private func commit(inPlace: Bool) {
        session.finishText()
        guard let original = image ?? OriginalImageViewer.loadOriginal(at: url) else {
            errorMessage = "Could not load original screenshot."
            return
        }
        do {
            let rendered = try MarkupRenderer.render(original, marks: session.finishedMarks)
            if inPlace {
                try onSaveInPlace(rendered)
            } else {
                try onSaveCopy(rendered)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handoffToSystemMarkup() {
        // Bake any in-progress rCapture vector marks first so they are preserved into System Markup.
        session.finishText()
        if !session.finishedMarks.isEmpty,
           let original = image ?? OriginalImageViewer.loadOriginal(at: url),
           let rendered = try? MarkupRenderer.render(original, marks: session.finishedMarks) {
            try? CaptureLibrary.writePNG(rendered, to: url)
            session = MarkupSession()
        }
        onOpenSystemMarkup {
            reloadVersion += 1
        }
    }
}
