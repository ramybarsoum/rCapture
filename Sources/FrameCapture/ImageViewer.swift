import AppKit
import ImageIO
import SwiftUI

struct ImageZoom {
    let pixels: CGSize
    let backingScale: CGFloat

    func size(at zoom: CGFloat) -> CGSize {
        CGSize(width: pixels.width * zoom / backingScale, height: pixels.height * zoom / backingScale)
    }

    func fittedScale(in viewport: CGSize) -> CGFloat {
        let actual = size(at: 1)
        return max(0.001, min(1, viewport.width / actual.width, viewport.height / actual.height))
    }
}

struct OriginalImageViewer: View {
    let url: URL
    var markup: MarkupSession? = nil
    var reloadVersion: Int = 0
    @Environment(\.displayScale) private var backingScale
    @State private var image: CGImage?
    @State private var zoom: CGFloat?
    @State private var failed = false
    @State private var openFailed = false

    private var loadKey: String { "\(url.path)#\(reloadVersion)" }

    var body: some View {
        Group {
            if let image {
                viewer(image)
            } else if failed {
                ContentUnavailableView(
                    "Screenshot unavailable",
                    systemImage: "photo",
                    description: Text("rCapture could not read the original file.")
                )
            } else {
                ProgressView()
            }
        }
        .task(id: loadKey) {
            image = await Task.detached(priority: .userInitiated) {
                Self.loadOriginal(at: url)
            }.value
            failed = image == nil
        }
        .alert("Could not open the original screenshot", isPresented: $openFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    nonisolated static func loadOriginal(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func viewer(_ image: CGImage) -> some View {
        let geometry = ImageZoom(pixels: CGSize(width: image.width, height: image.height), backingScale: backingScale)
        return GeometryReader { layout in
            let viewport = CGSize(width: layout.size.width, height: max(1, layout.size.height - 52))
            let scale = zoom ?? geometry.fittedScale(in: viewport)
            let size = geometry.size(at: scale)

            ZStack(alignment: .bottom) {
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: image, scale: backingScale)
                        .resizable()
                        .interpolation(scale < 1 ? .high : .none)
                        .frame(width: size.width, height: size.height)
                        .overlay {
                            if let markup { MarkupCanvas(session: markup, pixels: geometry.pixels) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
                        .frame(minWidth: layout.size.width, minHeight: layout.size.height - 46)
                        .accessibilityLabel("Captured image")
                }

                // Floating Apple-glass zoom & inspection pill
                HStack(spacing: 10) {
                    Text("\(image.width) × \(image.height) px")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Divider().frame(height: 12)
                    Button("Fit") { zoom = nil }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: zoom == nil ? .semibold : .medium))
                    Button("100%") { zoom = 1 }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: zoom == 1 ? .semibold : .medium))
                    Button {
                        zoom = max(0.1, scale / 1.25)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .buttonStyle(.plain)
                    .disabled(scale <= 0.1)
                    .help("Zoom Out")

                    Text(scale, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Button {
                        zoom = min(8, scale * 1.25)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .buttonStyle(.plain)
                    .disabled(scale >= 8)
                    .help("Zoom In")

                    Divider().frame(height: 12)
                    Button {
                        openFailed = !NSWorkspace.shared.open(url)
                    } label: {
                        Label("Preview", systemImage: "arrow.up.forward.app")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .glassFrame(capsule: true)
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                .padding(.bottom, 6)
            }
        }
    }
}
