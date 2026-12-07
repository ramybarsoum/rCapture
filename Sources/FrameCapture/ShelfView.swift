import SwiftUI

/// Layout calculations for rCapture's Apple-glass floating top dock.
enum ShelfLayout {
    static func photoMaxHeight(for size: ShelfCardSize) -> CGFloat {
        (104 * size.scale).rounded()
    }

    static func cardMaxWidth(for size: ShelfCardSize) -> CGFloat {
        (152 * size.scale).rounded()
    }

    static func panelHeight(for size: ShelfCardSize) -> CGFloat {
        photoMaxHeight(for: size) + 86
    }

    static func photoSize(for imageSize: CGSize, cardSize: ShelfCardSize) -> CGSize {
        let maxW = cardMaxWidth(for: cardSize) - GlassFrameMetrics.inset * 2
        let maxH = photoMaxHeight(for: cardSize)
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGSize(width: maxW, height: maxH)
        }
        let scale = min(maxW / imageSize.width, maxH / imageSize.height)
        return CGSize(width: max(52, (imageSize.width * scale).rounded()),
                      height: max(46, (imageSize.height * scale).rounded()))
    }

    static func cardSize(for imageSize: CGSize, cardSize: ShelfCardSize) -> CGSize {
        let p = photoSize(for: imageSize, cardSize: cardSize)
        return CGSize(width: p.width + GlassFrameMetrics.inset * 2,
                      height: p.height + GlassFrameMetrics.inset * 2)
    }
}

struct ShelfHitRectsKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct ShelfDockFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// rCapture's Apple-glass floating top shelf/dock — zero rope, zero clothespins,
/// pure concentric macOS glass craft.
struct ShelfView: View {
    @Bindable var store: ShelfStore

    var body: some View {
        GeometryReader { geo in
            let maxDockWidth = max(320, geo.size.width - 36)
            VStack(spacing: 0) {
                dockBody(maxWidth: maxDockWidth)
                    .padding(.top, 8)
                Spacer(minLength: 0)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .offset(y: store.revealed ? 0 : -(ShelfLayout.panelHeight(for: store.cardSize) + 18))
            .opacity(store.revealed ? 1 : 0)
            .animation(
                NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    ? .easeInOut(duration: 0.14)
                    : (store.revealed
                       ? .spring(response: 0.36, dampingFraction: 0.84)
                       : .easeIn(duration: 0.20)),
                value: store.revealed
            )
        }
        .onPreferenceChange(ShelfHitRectsKey.self) { rects in
            store.hitRects = rects
        }
        .onPreferenceChange(ShelfDockFrameKey.self) { frame in
            store.dockFrame = frame
        }
    }

    @ViewBuilder
    private func dockBody(maxWidth: CGFloat) -> some View {
        let shown = store.shownItems
        let pinned = store.isSearching ? [] : store.pinnedItems
        let loose = store.isSearching ? shown : store.looseItems

        Group {
            if store.liveItems.isEmpty {
                emptyDock
            } else if shown.isEmpty && store.isSearching {
                noMatchesDock
            } else {
                HStack(spacing: 12) {
                    if !pinned.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(pinned) { item in
                                ShelfCardView(item: item, store: store)
                            }
                        }
                        if !loose.isEmpty {
                            pinnedDivider
                        }
                    }

                    if !loose.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(loose) { item in
                                    ShelfCardView(item: item, store: store)
                                }
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 2)
                        }
                        .defaultScrollAnchor(.trailing)
                    }

                    Button {
                        store.onHideShelf?()
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .glassFrame(circle: true)
                    }
                    .buttonStyle(.plain)
                    .help("Hide Top Shelf (\(CustomShortcut.toggleShelf?.label ?? "Esc"))")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: maxWidth)
                .fixedSize(horizontal: shown.count <= 6, vertical: true)
                .glassDockContainer()
            }
        }
        .background(
            GeometryReader { g in
                Color.clear.preference(key: ShelfDockFrameKey.self, value: g.frame(in: .global))
            }
        )
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: shown.map(\.id))
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: store.items.map(\.pinned))
    }

    private var pinnedDivider: some View {
        VStack(spacing: 5) {
            Capsule()
                .fill(Color.primary.opacity(0.16))
                .frame(width: 1.5, height: 22)
            Image(systemName: "pin.fill")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Capsule()
                .fill(Color.primary.opacity(0.16))
                .frame(width: 1.5, height: 22)
        }
        .padding(.horizontal, 2)
        .accessibilityHidden(true)
    }

    private var emptyDock: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Capture or copy anything — it lands here")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Divider().frame(height: 16)

            HStack(spacing: 6) {
                dockQuickButton("Area", systemImage: "viewfinder") {
                    store.onCaptureAction?(.area)
                }
                dockQuickButton("Text", systemImage: "text.viewfinder") {
                    store.onCaptureAction?(.text)
                }
                dockQuickButton("Record", systemImage: "record.circle") {
                    store.onCaptureAction?(.recording)
                }
            }

            Button {
                store.onHideShelf?()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .glassFrame(circle: true)
            }
            .buttonStyle(.plain)
            .help("Hide Top Shelf (\(CustomShortcut.toggleShelf?.label ?? "Esc"))")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassDockContainer(cornerRadius: 999)
    }

    private var noMatchesDock: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("No captures match “\(store.query)”")
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassDockContainer(cornerRadius: 999)
    }

    private func dockQuickButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassFrame(capsule: true)
        }
        .buttonStyle(.plain)
    }
}

/// Individual concentric Apple-glass card inside the floating top shelf.
struct ShelfCardView: View {
    let item: ShelfItem
    @Bindable var store: ShelfStore

    @State private var hovering = false

    private var copied: Bool { store.copiedIDs.contains(item.id) }
    private var selected: Bool { store.selectedIDs.contains(item.id) }
    private var pressed: Bool { store.pressedID == item.id }
    private var dragging: Bool { store.draggingID == item.id }

    private var photoSize: CGSize {
        ShelfLayout.photoSize(for: item.thumb.size, cardSize: store.cardSize)
    }

    private var cornerSymbol: String {
        switch store.cornerAction(for: item.id) {
        case .trash: "xmark"
        case .hide: "eye.slash"
        case .unpin: "pin.slash"
        }
    }

    var body: some View {
        cardContent
            .frame(width: photoSize.width, height: photoSize.height)
            .clipShape(RoundedRectangle(cornerRadius: GlassFrameMetrics.innerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: GlassFrameMetrics.innerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
            )
            .overlay {
                if item.isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                        .glassFrame(circle: true)
                        .allowsHitTesting(false)
                }
            }
            .padding(GlassFrameMetrics.inset)
            .glassFrame(cornerRadius: GlassFrameMetrics.radius)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: GlassFrameMetrics.radius, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2.5)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .font(.system(size: 16, weight: .semibold))
                        .padding(5)
                        .allowsHitTesting(false)
                } else if item.pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .glassFrame(circle: true)
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                Image(systemName: cornerSymbol)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 20, height: 20)
                    .glassFrame(circle: true)
                    .padding(5)
                    .opacity(hovering && !dragging && !item.held ? 1 : 0)
                    .scaleEffect(hovering ? 1 : 0.65)
                    .allowsHitTesting(false)
            }
            .overlay(CardGrabArea(item: item, store: store))
            .overlay(alignment: .bottom) {
                if copied {
                    Label("Copied", systemImage: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .glassFrame(capsule: true)
                        .offset(y: 14)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                }
            }
            .saturation(item.held ? 0 : 1)
            .opacity(item.flying || item.falling ? 0 : (item.held ? 0.32 : (dragging ? 0.45 : 1)))
            .shadow(
                color: .black.opacity(hovering ? 0.25 : 0.14),
                radius: hovering ? 12 : 7,
                y: hovering ? 6 : 3
            )
            .scaleEffect(pressed ? 0.94 : (hovering ? 1.035 : 1.0))
            .animation(pressed ? .easeInOut(duration: 0.42) : .spring(response: 0.28, dampingFraction: 0.68), value: pressed)
            .animation(.easeOut(duration: 0.16), value: hovering)
            .animation(.easeOut(duration: 0.18), value: copied)
            .animation(.easeOut(duration: 0.22), value: item.held)
            .onHover { hovering = $0 }
            .background(
                GeometryReader { g in
                    Color.clear.preference(
                        key: ShelfHitRectsKey.self,
                        value: item.falling ? [:] : [item.id: g.frame(in: .global)]
                    )
                }
            )
    }

    @ViewBuilder
    private var cardContent: some View {
        if item.isNote, let note = ShelfNote.cached(item.url) {
            NoteCardView(note: note, width: photoSize.width, height: photoSize.height)
        } else {
            Image(nsImage: item.thumb)
                .resizable()
                .interpolation(.high)
        }
    }
}
