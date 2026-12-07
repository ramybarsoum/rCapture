import AppKit
import AVFoundation
import ImageIO
import SwiftUI

/// Concentric geometry and Apple-glass material tokens for rCapture's floating shelf and panels.
enum GlassFrameMetrics {
    static let radius: CGFloat = 16
    static let inset: CGFloat = 4
    static var innerRadius: CGFloat { radius - inset }
    static let dockRadius: CGFloat = 22
}

/// Marker pasteboard type attached when rCapture itself copies to the clipboard so
/// ClipboardWatcher never re-captures rCapture's own copies.
let rCaptureSelfCopyType = NSPasteboard.PasteboardType("com.framecapture.desktop.self-copy")

extension View {
    /// Crisp Apple-glass material with a top-lit specular border and subtle outer hairline.
    func glassFrame(cornerRadius: CGFloat = GlassFrameMetrics.radius,
                    circle: Bool = false,
                    capsule: Bool = false) -> some View {
        let shape: AnyShape = circle ? AnyShape(Circle())
            : capsule ? AnyShape(Capsule())
            : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        return background(.ultraThinMaterial, in: shape)
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.55), Color.white.opacity(0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            )
            .overlay(
                shape.stroke(Color.black.opacity(0.10), lineWidth: 0.5)
                    .padding(-0.5)
            )
    }

    /// Elevated Apple-glass dock container for the floating top-edge shelf.
    func glassDockContainer(cornerRadius: CGFloat = GlassFrameMetrics.dockRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(.regularMaterial, in: shape)
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.62), Color.white.opacity(0.14)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
            )
            .overlay(
                shape.stroke(Color.black.opacity(0.14), lineWidth: 0.5)
                    .padding(-0.5)
            )
            .shadow(color: .black.opacity(0.22), radius: 22, y: 12)
    }
}

/// Fast, sharp thumbnail generation for images and screen recordings.
enum ShelfThumbnails {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tif", "tiff", "gif", "webp"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]
    static let noteExtensions: Set<String> = ["txt", "rtf", "md", "markdown"]

    nonisolated static func isVideo(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func isImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func isNote(_ url: URL) -> Bool {
        noteExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func makeThumbnail(for url: URL, maxPixels: Int = 520, full: Bool = false) -> NSImage? {
        if isVideo(url) {
            return makeVideoThumbnail(for: url, maxPixels: maxPixels)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any]
        if full {
            options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ]
        } else {
            options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
        }
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    nonisolated private static func makeVideoThumbnail(for url: URL, maxPixels: Int) -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
        guard let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
