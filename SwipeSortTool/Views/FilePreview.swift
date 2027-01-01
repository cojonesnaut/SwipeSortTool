import AVKit
import PDFKit
import Quartz
import SwiftUI

/// Chooses the right preview for a file.
///
/// Card previews are plain SwiftUI so a drag anywhere on the card works. The live
/// preview (Space) swaps in fully interactive AppKit views for scrolling and playback.
struct FilePreview: View {
    let item: SortItem
    let isFront: Bool
    let isLive: Bool

    var body: some View {
        if isLive && isFront {
            LivePreview(item: item)
        } else {
            switch item.kind {
            case .image:
                ImagePreview(item: item)
            case .animatedImage:
                if isFront { AnimatedImagePreview(item: item) } else { ImagePreview(item: item) }
            case .audio:
                AudioPreview(item: item, isInteractive: isFront)
            case .text:
                TextPreview(item: item)
            case .video, .pdf, .other:
                ThumbnailPreview(item: item, isFront: isFront)
            }
        }
    }
}

// MARK: - Photos

private struct ImagePreview: View {
    let item: SortItem
    @State private var image: NSImage?
    @State private var backdrop: NSImage?

    init(item: SortItem) {
        self.item = item
        _image = State(initialValue: PreviewCache.shared.cached(item, size: .card))
        _backdrop = State(initialValue: PreviewCache.shared.cachedBackdrop(item))
    }

    var body: some View {
        ZStack {
            Color.black
            if let backdrop {
                BlurredFill(image: backdrop)
            }
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .task(id: item.id) {
            if image == nil {
                image = await PreviewCache.shared.image(for: item, size: .card)
            }
            if backdrop == nil, let image {
                backdrop = await PreviewCache.shared.backdrop(for: item, from: image)
            }
        }
    }
}

/// A photo's pre-blurred backdrop, stretched to fill the card around the photo.
private struct BlurredFill: View {
    let image: NSImage

    var body: some View {
        Color.clear
            .overlay {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
                    .opacity(0.55)
            }
            .clipped()
    }
}

private struct AnimatedImagePreview: View {
    let item: SortItem

    var body: some View {
        ZStack {
            Color.black
            AnimatedImageView(url: item.url)
        }
    }
}

/// Plays an animated GIF. The frames are decoded once and handed to Core Animation, which
/// plays them in the window server, so the app itself does no work per frame. Playback
/// pauses while the app is in the background. Mouse events fall through to the card.
private struct AnimatedImageView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AnimatedLayerView {
        let view = AnimatedLayerView()
        view.load(url)
        return view
    }

    func updateNSView(_ view: AnimatedLayerView, context: Context) {}

    static func dismantleNSView(_ view: AnimatedLayerView, coordinator: ()) {
        view.stop()
    }
}

final class AnimatedLayerView: NSView {
    private let imageLayer = CALayer()
    private var loadTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// Frames decoded at most at this size, and at most this many bytes of them in all.
    nonisolated private static let maxPixel: CGFloat = 1200
    nonisolated private static let byteBudget = 160 * 1024 * 1024

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.magnificationFilter = .linear
        layer?.addSublayer(imageLayer)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setPaused(true) }
            },
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setPaused(false) }
            },
        ]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    func load(_ url: URL) {
        loadTask = Task { [weak self] in
            // The first frame shows straight away; a long GIF takes a moment to decode in full.
            let first = await Task.detached(priority: .userInitiated) { Self.decodeFrames(url, limit: 1) }.value
            guard !Task.isCancelled, let first else { return }
            self?.show(first)
            let frames = await Task.detached(priority: .userInitiated) { Self.decodeFrames(url) }.value
            guard let self, !Task.isCancelled, let frames else { return }
            self.show(frames)
        }
    }

    func stop() {
        loadTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        imageLayer.removeAllAnimations()
    }

    private func show(_ frames: (images: [CGImage], delays: [Double])) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = frames.images.first
        CATransaction.commit()
        guard frames.images.count > 1 else { return }

        let total = frames.delays.reduce(0, +)
        var keyTimes: [NSNumber] = []
        var elapsed = 0.0
        for delay in frames.delays {
            keyTimes.append(NSNumber(value: elapsed / total))
            elapsed += delay
        }
        keyTimes.append(1)

        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames.images + [frames.images[frames.images.count - 1]]
        animation.keyTimes = keyTimes
        animation.calculationMode = .discrete
        animation.duration = total
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        imageLayer.add(animation, forKey: "frames")
        if !NSApp.isActive { setPaused(true) }
    }

    private func setPaused(_ paused: Bool) {
        if paused {
            guard imageLayer.speed != 0 else { return }
            let now = imageLayer.convertTime(CACurrentMediaTime(), from: nil)
            imageLayer.speed = 0
            imageLayer.timeOffset = now
        } else {
            guard imageLayer.speed == 0 else { return }
            let pausedAt = imageLayer.timeOffset
            imageLayer.speed = 1
            imageLayer.timeOffset = 0
            imageLayer.beginTime = 0
            imageLayer.beginTime = imageLayer.convertTime(CACurrentMediaTime(), from: nil) - pausedAt
        }
    }

    /// Every frame of the GIF with how long it shows, scaled down so the frames fit the byte budget.
    nonisolated private static func decodeFrames(_ url: URL, limit: Int = .max) -> (images: [CGImage], delays: [Double])? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        var longSide = maxPixel
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, width > 0, height > 0 {
            let aspect = min(width, height) / max(width, height)
            // Bytes per frame are about longSide² × aspect × 4.
            let fitting = (Double(byteBudget) / Double(count) / 4 / aspect).squareRoot()
            longSide = min(max(width, height), maxPixel, fitting)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(longSide, 16),
        ]

        var images: [CGImage] = []
        var delays: [Double] = []
        for index in 0..<min(count, limit) {
            if Task.isCancelled { return nil }
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { continue }
            images.append(image)
            delays.append(delay(of: source, at: index))
        }
        return images.isEmpty ? nil : (images, delays)
    }

    /// How long a frame shows. Like web browsers, very short delays count as a tenth of a second.
    nonisolated private static func delay(of source: CGImageSource, at index: Int) -> Double {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let value = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
            ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
            ?? 0.1
        return value < 0.02 ? 0.1 : value
    }
}

// MARK: - Text

private struct TextPreview: View {
    let item: SortItem
    @State private var text: String?

    var body: some View {
        // The text sits in an overlay so its full height never affects the card's size.
        Color(nsColor: .textBackgroundColor)
            .overlay(alignment: .topLeading) {
                if let text {
                    Text(text.isEmpty ? "This file is empty." : text)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(text.isEmpty ? .secondary : .primary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.horizontal, 32)
                        .padding(.top, 30)
                }
            }
            .clipped()
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .black.opacity(0.15), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: item.id) {
            text = await TextLoader.load(item.url)
        }
    }
}

// MARK: - Video, PDF and other documents

private struct ThumbnailPreview: View {
    @Environment(SortSession.self) private var session
    let item: SortItem
    let isFront: Bool
    @State private var image: NSImage?
    @State private var pageCount: Int?

    init(item: SortItem, isFront: Bool) {
        self.item = item
        self.isFront = isFront
        _image = State(initialValue: PreviewCache.shared.cached(item, size: .card))
    }

    var body: some View {
        ZStack {
            background

            if let image {
                if item.kind == .video {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                        .padding(.horizontal, 60)
                        .padding(.top, 50)
                        .padding(.bottom, 110)
                }
            } else {
                ProgressView().controlSize(.large)
            }

            if isFront {
                overlayControls
            }
        }
        .task(id: item.id) {
            if image == nil {
                image = await PreviewCache.shared.image(for: item, size: .card)
            }
            if item.kind == .pdf {
                let url = item.url
                pageCount = await Task.detached { PDFDocument(url: url)?.pageCount }.value
            }
        }
    }

    @ViewBuilder
    private var background: some View {
        if item.kind == .video {
            Color.black
        } else {
            LinearGradient(colors: [Color(nsColor: .underPageBackgroundColor), Color(nsColor: .windowBackgroundColor)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    @ViewBuilder
    private var overlayControls: some View {
        if item.kind == .video {
            Button {
                session.toggleLivePreview()
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 80, height: 80)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .help("Play (Space)")
        } else {
            VStack {
                HStack(spacing: 8) {
                    if let pageCount {
                        Text(pageCount == 1 ? "1 page" : "\(pageCount) pages")
                    }
                    Text("Press Space to preview")
                        .foregroundStyle(.secondary)
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .padding(.top, 14)
                Spacer()
            }
        }
    }
}

// MARK: - Audio

private struct AudioPreview: View {
    let item: SortItem
    let isInteractive: Bool
    @State private var audio: AudioController?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.45, green: 0.25, blue: 0.85), Color(red: 0.15, green: 0.35, blue: 0.75), Color(red: 0.05, green: 0.55, blue: 0.70)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )

            VStack(spacing: 30) {
                Image(systemName: "waveform")
                    .font(.system(size: 110, weight: .light))
                    .foregroundStyle(.white.opacity(0.92))
                    .symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: audio?.isPlaying ?? false)

                if isInteractive, let audio {
                    HStack(spacing: 16) {
                        Button {
                            audio.toggle()
                        } label: {
                            Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title2)
                                .foregroundStyle(.white)
                                .frame(width: 54, height: 54)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)

                        VStack(spacing: 4) {
                            Slider(value: Binding(get: { audio.fraction }, set: { audio.seek(toFraction: $0) }))
                                .tint(.white)
                            HStack {
                                Text(Formatting.duration(audio.currentTime))
                                Spacer()
                                Text(Formatting.duration(audio.duration))
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 440)
                    .glassEffect(.regular, in: .rect(cornerRadius: 26))
                }
            }
            .padding(.bottom, 70)
        }
        .task(id: item.id) {
            guard isInteractive else { return }
            audio?.stop()
            audio = AudioController(url: item.url)
        }
        .onDisappear {
            audio?.stop()
        }
    }
}

// MARK: - Live previews

private struct LivePreview: View {
    let item: SortItem

    var body: some View {
        Group {
            switch item.kind {
            case .pdf:
                PDFKitView(url: item.url)
            case .video:
                VideoLivePreview(url: item.url)
            default:
                QuickLookView(url: item.url)
            }
        }
        .padding(.bottom, item.kind == .video ? 78 : 0)
        .background(item.kind == .video ? Color.black : Color(nsColor: .windowBackgroundColor))
    }
}

/// The project's linker flags name AVKit, which SwiftUI's player needs but doesn't load. Importing it
/// isn't enough: nothing here uses it directly, so it is left out, and opening a video crashes.
private struct VideoLivePreview: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black
            if let player {
                VideoPlayer(player: player)
            }
        }
        .onAppear {
            let player = AVPlayer(url: url)
            self.player = player
            player.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}

private struct PDFKitView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        view.document = PDFDocument(url: url)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        // The file was renamed: open it again at the same page.
        if let document = view.document, document.documentURL != url {
            let page = view.currentPage.map(document.index(for:)) ?? 0
            view.document = PDFDocument(url: url)
            if let same = view.document?.page(at: page) { view.go(to: same) }
        }
    }
}

private struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        view.autostarts = true
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) as URL? != url {
            view.previewItem = url as NSURL
        }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}
