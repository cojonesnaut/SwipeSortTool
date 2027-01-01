import AppKit
import CoreImage
import ImageIO
import QuickLookThumbnailing

/// Loads and caches preview images. Photos are decoded with ImageIO at a bounded size;
/// everything else goes through Quick Look thumbnails, falling back to the file icon.
/// Images are kept by item rather than by path, so they follow a file that is renamed.
@MainActor
final class PreviewCache {
    static let shared = PreviewCache()

    enum Size {
        case card
        case thumbnail
    }

    private let images = NSCache<NSString, NSImage>()
    private let backdrops = NSCache<NSString, NSImage>()
    private var inflight: [String: Task<NSImage?, Never>] = [:]
    private var backdropsInflight: [String: Task<NSImage?, Never>] = [:]
    /// How many pictures are being made for the rows of a list.
    private var rowImages = 0

    private init() {
        // Card images are about 12 MB each, so the cache is bounded by memory, not by count.
        // This holds the card on screen, the three loaded ahead and a few for Undo.
        images.totalCostLimit = 96 * 1024 * 1024
        backdrops.countLimit = 60
    }

    /// The longest side, in pixels, a card preview can be drawn at on any connected screen.
    /// The card is at most 980 points wide, and a portrait photo can fill a screen's height.
    private static var cardPixels: CGFloat {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return 2000 }
        let needed = screens.map { max(980, $0.visibleFrame.height - 200) * $0.backingScaleFactor }.max() ?? 2000
        return min(max(needed, 800), 3200)
    }

    func cached(_ item: SortItem, size: Size) -> NSImage? {
        images.object(forKey: Self.key(item, size) as NSString)
    }

    /// Drops the images of a file that has become another type.
    func forget(_ item: SortItem) {
        images.removeObject(forKey: Self.key(item, .card) as NSString)
        images.removeObject(forKey: Self.key(item, .thumbnail) as NSString)
        backdrops.removeObject(forKey: item.id.uuidString as NSString)
    }

    /// The preview of `item`, read from `location` when the file isn't where it was found.
    func image(for item: SortItem, at location: URL? = nil, size: Size) async -> NSImage? {
        let url = location ?? item.url
        let kind = item.kind
        let key = Self.key(item, size)
        if let hit = images.object(forKey: key as NSString) { return hit }
        // One that found nothing may have looked just as the file went to the Trash.
        if let running = inflight[key], let image = await running.value { return image }

        let pixels: CGFloat = switch size {
        case .card: kind == .image || kind == .animatedImage ? Self.cardPixels : 1600
        case .thumbnail: 240
        }
        let decodeDirectly = kind == .image || kind == .animatedImage
        let task = Task<NSImage?, Never> {
            if decodeDirectly, let image = await Self.decode(url, maxPixel: pixels) {
                return NSImage(cgImage: image, size: .zero)
            }
            return await Self.quickLook(url, maxPixel: pixels)
        }
        inflight[key] = task
        let result = await task.value
        inflight[key] = nil
        if let result {
            images.setObject(result, forKey: key as NSString, cost: Self.cost(of: result))
            // Photo cards draw a blurred copy around the photo; make it now, so a prefetched
            // card is complete when it comes up.
            if size == .card, decodeDirectly {
                Task { _ = await backdrop(for: item, from: result) }
            }
        }
        // The plain icon isn't kept, so the real picture is looked for again next time.
        return result ?? NSWorkspace.shared.icon(forFile: url.path)
    }

    /// The preview of `item` for a row of a list, or nil if the row scrolled away before its turn.
    /// In a fast scroll hundreds of rows go by, and making a picture for each would take every
    /// processor core from the scrolling.
    func rowImage(for item: SortItem, at location: URL? = nil) async -> NSImage? {
        if let hit = cached(item, size: .thumbnail) { return hit }
        // A row that only flies past is gone before this is over.
        try? await Task.sleep(for: .milliseconds(80))
        while rowImages >= 3, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(15)) }
        guard !Task.isCancelled else { return nil }
        rowImages += 1
        defer { rowImages -= 1 }
        return await image(for: item, at: location, size: .thumbnail)
    }

    /// A small, already blurred copy of a card image to fill the space around a photo.
    /// Blurring once here is far cheaper than a live blur redrawn on every animation frame.
    func cachedBackdrop(_ item: SortItem) -> NSImage? {
        backdrops.object(forKey: item.id.uuidString as NSString)
    }

    func backdrop(for item: SortItem, from image: NSImage) async -> NSImage? {
        let key = item.id.uuidString
        if let hit = backdrops.object(forKey: key as NSString) { return hit }
        if let running = backdropsInflight[key] { return await running.value }
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let task = Task<NSImage?, Never> {
            await Self.blurred(source).map { NSImage(cgImage: $0, size: .zero) }
        }
        backdropsInflight[key] = task
        let result = await task.value
        backdropsInflight[key] = nil
        if let result { backdrops.setObject(result, forKey: key as NSString) }
        return result
    }

    private static func key(_ item: SortItem, _ size: Size) -> String {
        "\(size == .card ? "c" : "t")|\(item.id)"
    }

    private static func cost(of image: NSImage) -> Int {
        if let bitmap = image.representations.first, bitmap.pixelsWide > 0 {
            return bitmap.pixelsWide * bitmap.pixelsHigh * 4
        }
        return Int(image.size.width * image.size.height * 4)
    }

    /// The size to ask ImageIO for. A JPEG shrinks by a half, a quarter or an eighth almost
    /// for free while it decodes, but any other size means decoding at full size and
    /// resampling, about five times the work for a 12 MP photo. So this asks for the
    /// smallest of those cheap sizes that still fills `target`, allowing a 10% shortfall.
    nonisolated static func decodeSize(longSide: CGFloat, target: CGFloat) -> CGFloat {
        guard longSide > target else { return longSide }
        var size = longSide
        for divisor in [2.0, 4.0, 8.0] {
            let smaller = (longSide / divisor).rounded(.up)
            guard smaller >= target * 0.9 else { break }
            size = smaller
        }
        return size
    }

    nonisolated private static func decode(_ url: URL, maxPixel: CGFloat) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                return nil
            }
            var size = maxPixel
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
               let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue {
                size = decodeSize(longSide: max(width, height), target: maxPixel)
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
    }

    nonisolated private static let blurContext = CIContext(options: [.cacheIntermediates: false])

    /// Shrinks `image` to 96 pixels on its longest side and blurs it. Drawn stretched over a
    /// card, this looks like the 50-point blur the card used to apply live.
    nonisolated private static func blurred(_ image: CGImage) async -> CGImage? {
        await Task.detached(priority: .utility) {
            let longest = CGFloat(max(image.width, image.height))
            guard longest > 0 else { return nil }
            let scale = 96 / longest
            let small = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let extent = small.extent.integral
            let output = small.clampedToExtent()
                .applyingGaussianBlur(sigma: 5)
                .cropped(to: extent)
            return blurContext.createCGImage(output, from: extent)
        }.value
    }

    /// A blurred picture with stronger colors, for behind the window.
    nonisolated static func vivid(_ image: CGImage) async -> CGImage? {
        await Task.detached(priority: .utility) {
            let input = CIImage(cgImage: image)
            let output = input.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.4])
            return blurContext.createCGImage(output, from: input.extent)
        }.value
    }

    nonisolated private static func quickLook(_ url: URL, maxPixel: CGFloat) async -> NSImage? {
        let side = maxPixel / 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: side, height: side),
            scale: 2,
            representationTypes: .all
        )
        // For a file that has just gone, Quick Look gives the icon of its type.
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
              representation.type != .icon || FileManager.default.fileExists(atPath: url.path) else { return nil }
        return representation.nsImage
    }
}

/// Reads the start of a text file for the card preview.
enum TextLoader {
    static func load(_ url: URL, byteLimit: Int = 24_000, lineLimit: Int = 160) async -> String {
        await Task.detached(priority: .userInitiated) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
            defer { try? handle.close() }
            let data = (try? handle.read(upToCount: byteLimit)) ?? Data()
            let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\t", with: "    ")
            return text.split(separator: "\n", omittingEmptySubsequences: false)
                .prefix(lineLimit)
                .joined(separator: "\n")
        }.value
    }
}

enum Formatting {
    static func bytes(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: count)
    }

    static func date(_ date: Date?) -> String {
        guard let date else { return "Unknown date" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func abbreviatedPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
