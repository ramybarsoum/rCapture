import AppKit
import SwiftUI

/// Centered concentric glass preview that appears when resting the pointer on a shelf card
/// (when "Zoom on hover" is enabled). Never steals focus or clicks.
@MainActor
final class HoverZoomController {
    private static let dwellDelay: TimeInterval = 0.35
    private static let exitGrace: TimeInterval = 0.15
    private static let shadowMargin: CGFloat = 36
    private static let belowShelfGap: CGFloat = 28
    private static let maxPreviewSize = CGSize(width: 560, height: 420)

    private let panel: NSPanel
    private let host: NSHostingView<HoverZoomContent>

    private var shownID: UUID?
    private var candidateID: UUID?
    private var candidateSince = Date.distantPast
    private var lostSince: Date?
    private var generation = 0

    init() {
        panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        host = NSHostingView(rootView: HoverZoomContent(image: nil, note: nil, size: .zero, generation: 0))
        host.sizingOptions = []
        panel.contentView = host
    }

    func update(hovered item: ShelfItem?, on screen: NSScreen?, panelHeight: CGFloat) {
        let now = Date()
        guard let item, let screen else {
            candidateID = nil
            guard shownID != nil else { return }
            let since = lostSince ?? now
            lostSince = since
            if now.timeIntervalSince(since) >= Self.exitGrace { hide() }
            return
        }

        lostSince = nil
        if let shown = shownID {
            if shown == item.id { return }
            hide()
        }

        if candidateID != item.id {
            candidateID = item.id
            candidateSince = now
        } else if now.timeIntervalSince(candidateSince) >= Self.dwellDelay {
            show(item, on: screen, panelHeight: panelHeight)
        }
    }

    func hide() {
        candidateID = nil
        lostSince = nil
        guard shownID != nil else { return }
        shownID = nil
        panel.orderOut(nil)
    }

    private func show(_ item: ShelfItem, on screen: NSScreen, panelHeight: CGFloat) {
        let visible = screen.visibleFrame
        let topLimit = screen.frame.maxY - panelHeight - Self.belowShelfGap
        let room = CGSize(
            width: min(Self.maxPreviewSize.width, visible.width - 40),
            height: min(Self.maxPreviewSize.height, topLimit - visible.minY - 40)
        )
        guard room.width > 140, room.height > 140 else { hide(); return }

        let note = item.isNote ? ShelfNote.cached(item.url) : nil
        let targetAspect = note != nil ? CGSize(width: 420, height: 300) : item.thumb.size
        guard targetAspect.width > 0, targetAspect.height > 0 else { hide(); return }

        let innerRoom = CGSize(width: room.width - GlassFrameMetrics.inset * 2,
                               height: room.height - GlassFrameMetrics.inset * 2)
        let scale = min(innerRoom.width / targetAspect.width, innerRoom.height / targetAspect.height)
        let cardSize = CGSize(
            width: targetAspect.width * scale + GlassFrameMetrics.inset * 2,
            height: targetAspect.height * scale + GlassFrameMetrics.inset * 2
        )

        let contentRect = CGRect(
            x: visible.midX - cardSize.width / 2,
            y: min(visible.midY - cardSize.height / 2, topLimit - cardSize.height),
            width: cardSize.width,
            height: cardSize.height
        )
        let frame = contentRect.insetBy(dx: -Self.shadowMargin, dy: -Self.shadowMargin).integral

        generation += 1
        let hiResImage: NSImage?
        if note == nil {
            let maxPx = Int(max(cardSize.width, cardSize.height) * screen.backingScaleFactor)
            hiResImage = ShelfThumbnails.makeThumbnail(for: item.url, maxPixels: maxPx) ?? item.thumb
        } else {
            hiResImage = nil
        }

        host.rootView = HoverZoomContent(image: hiResImage, note: note, size: cardSize, generation: generation)
        shownID = item.id
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

private struct HoverZoomContent: View {
    let image: NSImage?
    let note: ShelfNote?
    let size: CGSize
    let generation: Int

    var body: some View {
        if image != nil || note != nil {
            ZoomRevealWrapper(generation: generation) {
                Group {
                    if let note {
                        NoteCardView(
                            note: note,
                            width: size.width - GlassFrameMetrics.inset * 2,
                            height: size.height - GlassFrameMetrics.inset * 2
                        )
                    } else if let image {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: size.width - GlassFrameMetrics.inset * 2,
                                   height: size.height - GlassFrameMetrics.inset * 2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: GlassFrameMetrics.innerRadius, style: .continuous))
                .padding(GlassFrameMetrics.inset)
                .glassFrame(cornerRadius: GlassFrameMetrics.radius)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ZoomRevealWrapper<Content: View>: View {
    let generation: Int
    @ViewBuilder let content: () -> Content
    @State private var visible = false

    var body: some View {
        content()
            .scaleEffect(visible ? 1 : 0.92, anchor: .top)
            .opacity(visible ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) { visible = true }
            }
            .id(generation)
    }
}
