import AppKit
import SwiftUI

enum TextCaptureResult {
    case copied, saved, failed, canceled

    var emoji: String {
        switch self {
        case .copied, .saved: "👍"
        case .failed: "👎"
        case .canceled: "❌"
        }
    }

    var symbolName: String {
        switch self {
        case .copied: "doc.on.doc.fill"
        case .saved: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .canceled: "xmark.circle.fill"
        }
    }

    var title: String {
        switch self {
        case .copied: "Text Copied"
        case .saved: "Text Saved"
        case .failed: "No Text Found"
        case .canceled: "Canceled"
        }
    }

    var tint: Color {
        switch self {
        case .copied, .saved: .accentColor
        case .failed: .orange
        case .canceled: .secondary
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .copied: "Text copied"
        case .saved: "Text file saved"
        case .failed: "Text capture failed"
        case .canceled: "Text capture canceled"
        }
    }
}

@MainActor
final class TextCaptureFeedback {
    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?

    func show(_ result: TextCaptureResult) {
        dismiss()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }

        let width: CGFloat = 176
        let height: CGFloat = 42
        let panel = NSPanel(
            contentRect: NSRect(x: frame.midX - width / 2, y: frame.minY + 72, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView:
            HStack(spacing: 8) {
                Image(systemName: result.symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(result.tint)
                Text(result.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 16)
            .frame(width: width, height: height)
            .glassFrame(capsule: true)
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(result.accessibilityLabel)
        )

        self.panel = panel
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.orderFrontRegardless()
        if !reduceMotion { fade(panel, to: 1, duration: 0.18) }
        dismissal = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(1.8))
                if !reduceMotion {
                    self?.fade(panel, to: 0, duration: 0.25)
                    try await Task.sleep(for: .milliseconds(250))
                }
                self?.dismiss()
            } catch {
                // Dismissed early by a newer notification.
            }
        }
    }

    func dismiss() {
        dismissal?.cancel()
        dismissal = nil
        panel?.close()
        panel = nil
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().alphaValue = alpha
        }
    }
}
