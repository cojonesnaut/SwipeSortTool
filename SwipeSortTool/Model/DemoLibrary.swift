import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

/// Builds a small folder of sample files, generated locally, so the app can be tried
/// without touching any real files.
enum DemoLibrary {
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    static func create() throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("SwipeSortTool Demo", isDirectory: true)
        if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
        let screenshots = root.appendingPathComponent("Screenshots", isDirectory: true)
        let notes = root.appendingPathComponent("Notes", isDirectory: true)
        for folder in [root, screenshots, notes] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        var files: [URL] = []

        let scenes: [(String, [CGColor], CGColor)] = [
            ("IMG_4812.png", [rgb(0.98, 0.55, 0.35), rgb(0.93, 0.30, 0.45), rgb(0.35, 0.18, 0.45)], rgb(1, 0.9, 0.6)),
            ("IMG_4813.png", [rgb(0.45, 0.75, 0.98), rgb(0.70, 0.88, 1.0), rgb(0.95, 0.97, 1.0)], rgb(1, 1, 0.85)),
            ("IMG_4813 (copy).png", [rgb(0.45, 0.75, 0.98), rgb(0.70, 0.88, 1.0), rgb(0.95, 0.97, 1.0)], rgb(1, 1, 0.85)),
            ("IMG_4820.png", [rgb(0.05, 0.08, 0.25), rgb(0.20, 0.15, 0.45), rgb(0.55, 0.30, 0.60)], rgb(0.95, 0.95, 1.0)),
            ("IMG_4821.png", [rgb(0.25, 0.65, 0.55), rgb(0.55, 0.85, 0.60), rgb(0.95, 0.95, 0.75)], rgb(1, 0.95, 0.7)),
            ("Holiday 2025.png", [rgb(0.10, 0.45, 0.75), rgb(0.15, 0.70, 0.85), rgb(0.98, 0.85, 0.60)], rgb(1, 0.85, 0.4)),
            ("blurry_photo.png", [rgb(0.55, 0.55, 0.60), rgb(0.70, 0.68, 0.70), rgb(0.85, 0.82, 0.80)], rgb(0.95, 0.95, 0.95)),
        ]
        for (index, scene) in scenes.enumerated() {
            let url = root.appendingPathComponent(scene.0)
            try writePNG(landscape(gradient: scene.1, sun: scene.2, seed: index, blurry: scene.0.contains("blurry")), to: url)
            files.append(url)
        }

        let gif = root.appendingPathComponent("loading-spinner.gif")
        try writeGIF(to: gif)
        files.append(gif)

        for (index, title) in ["Screenshot 2026-03-14 at 09.12.44.png", "Screenshot 2026-05-02 at 17.40.03.png", "Screenshot 2026-11-28 at 12.01.19.png"].enumerated() {
            let url = screenshots.appendingPathComponent(title)
            try writePNG(screenshot(variant: index), to: url)
            files.append(url)
        }

        let texts: [(String, String)] = [
            ("shopping-list.txt", """
            Shopping list
            =============

            - Oat milk
            - Coffee beans (the good ones)
            - Lemons x3
            - Sourdough
            - Basil
            - Batteries (AA)
            """),
            ("meeting-notes.md", """
            # Weekly sync

            **Attendees:** Sam, Priya, Jordan

            ## Decisions
            1. Ship the redesign behind a flag.
            2. Move the retro to Thursdays.

            ## Action items
            - [ ] Sam: draft release notes
            - [x] Priya: fix the flaky upload test
            - [ ] Jordan: book the room for the offsite
            """),
            ("settings-backup.json", """
            {
              "theme": "system",
              "fontSize": 14,
              "autosave": true,
              "recentProjects": ["garden-planner", "budget-2026", "photo-book"],
              "shortcuts": { "save": "cmd+s", "find": "cmd+f" }
            }
            """),
            ("Untitled.swift", """
            import Foundation

            struct Plant {
                var name: String
                var wateringInterval: TimeInterval

                func needsWater(lastWatered: Date) -> Bool {
                    Date().timeIntervalSince(lastWatered) > wateringInterval
                }
            }

            let basil = Plant(name: "Basil", wateringInterval: 2 * 86_400)
            print(basil.needsWater(lastWatered: .distantPast))
            """),
        ]
        for (name, body) in texts {
            let url = notes.appendingPathComponent(name)
            try body.write(to: url, atomically: true, encoding: .utf8)
            files.append(url)
        }

        let pdf = notes.appendingPathComponent("Receipt-0042.pdf")
        try writePDF(to: pdf)
        files.append(pdf)

        // Copies with other names, for Find Duplicates.
        let pdfCopy = root.appendingPathComponent("Receipt-0042 (1).pdf")
        try fm.copyItem(at: pdf, to: pdfCopy)
        files.append(pdfCopy)
        let listCopy = notes.appendingPathComponent("shopping-list copy.txt")
        try fm.copyItem(at: notes.appendingPathComponent("shopping-list.txt"), to: listCopy)
        files.append(listCopy)

        let audio = root.appendingPathComponent("Voice Memo 12.wav")
        try writeTone(to: audio)
        files.append(audio)

        // Spread the dates out so the cards look like a real folder.
        let now = Date()
        for (index, url) in files.enumerated() {
            let date = now.addingTimeInterval(-Double(index * 9 + 2) * 86_400 - Double(index) * 3_731)
            try? fm.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
        }
        return root
    }

    // MARK: Drawing

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
    }

    private static func context(width: Int, height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private static func landscape(gradient: [CGColor], sun: CGColor, seed: Int, blurry: Bool) -> CGImage {
        let width = 1800, height = 1200
        let ctx = context(width: width, height: height)
        var rng = SeededGenerator(seed: UInt64(seed + 7))

        let sky = CGGradient(colorsSpace: colorSpace, colors: gradient.reversed() as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: height), options: [])

        let sunCenter = CGPoint(x: CGFloat.random(in: 400...1400, using: &rng), y: CGFloat.random(in: 650...900, using: &rng))
        let glow = CGGradient(colorsSpace: colorSpace, colors: [sun, sun.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: sunCenter, startRadius: 0, endCenter: sunCenter, endRadius: 420, options: [])
        ctx.setFillColor(sun)
        ctx.fillEllipse(in: CGRect(x: sunCenter.x - 110, y: sunCenter.y - 110, width: 220, height: 220))

        for layer in 0..<3 {
            let base = CGFloat(520 - layer * 170)
            let shade = CGFloat(0.12 + Double(layer) * 0.08)
            ctx.setFillColor(rgb(shade * 0.6, shade * 0.8, shade, 0.75 + CGFloat(layer) * 0.08))
            ctx.move(to: CGPoint(x: 0, y: 0))
            ctx.addLine(to: CGPoint(x: 0, y: base))
            var x: CGFloat = 0
            while x < CGFloat(width) {
                x += CGFloat.random(in: 120...260, using: &rng)
                ctx.addLine(to: CGPoint(x: x, y: base + CGFloat.random(in: -90...160, using: &rng)))
            }
            ctx.addLine(to: CGPoint(x: CGFloat(width), y: 0))
            ctx.closePath()
            ctx.fillPath()
        }

        for _ in 0..<(blurry ? 60 : 18) {
            let r = CGFloat.random(in: 6...(blurry ? 90 : 26), using: &rng)
            ctx.setFillColor(rgb(1, 1, 1, CGFloat.random(in: 0.05...0.25, using: &rng)))
            ctx.fillEllipse(in: CGRect(x: CGFloat.random(in: 0...CGFloat(width), using: &rng),
                                       y: CGFloat.random(in: 500...CGFloat(height), using: &rng),
                                       width: r, height: r))
        }
        return ctx.makeImage()!
    }

    private static func screenshot(variant: Int) -> CGImage {
        let width = 1600, height = 1000
        let ctx = context(width: width, height: height)
        let tints: [CGColor] = [rgb(0.36, 0.42, 0.95), rgb(0.95, 0.50, 0.30), rgb(0.20, 0.70, 0.55)]
        let tint = tints[variant % tints.count]
        let bg = CGGradient(colorsSpace: colorSpace, colors: [tint, rgb(0.12, 0.12, 0.2)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: .zero, end: CGPoint(x: width, y: height), options: [])

        let window = CGRect(x: 160, y: 110, width: 1280, height: 780)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 50, color: rgb(0, 0, 0, 0.4))
        ctx.addPath(CGPath(roundedRect: window, cornerWidth: 26, cornerHeight: 26, transform: nil))
        ctx.setFillColor(rgb(0.97, 0.97, 0.98))
        ctx.fillPath()
        ctx.restoreGState()

        let dots = [rgb(1, 0.37, 0.34), rgb(1, 0.74, 0.18), rgb(0.16, 0.79, 0.25)]
        for (i, color) in dots.enumerated() {
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: 192 + CGFloat(i) * 34, y: 838, width: 20, height: 20))
        }
        ctx.setFillColor(rgb(0.90, 0.90, 0.93))
        ctx.fill(CGRect(x: 160, y: 110, width: 300, height: 700))
        for row in 0..<9 {
            ctx.setFillColor(row == variant + 1 ? tint.copy(alpha: 0.5)! : rgb(0.78, 0.78, 0.82))
            ctx.addPath(CGPath(roundedRect: CGRect(x: 190, y: 740 - CGFloat(row) * 66, width: 230, height: 30), cornerWidth: 8, cornerHeight: 8, transform: nil))
            ctx.fillPath()
        }
        for row in 0..<7 {
            ctx.setFillColor(rgb(0.84, 0.84, 0.88))
            let w = CGFloat([820, 700, 760, 540, 800, 620, 680][row])
            ctx.addPath(CGPath(roundedRect: CGRect(x: 520, y: 720 - CGFloat(row) * 80, width: w, height: 34), cornerWidth: 10, cornerHeight: 10, transform: nil))
            ctx.fillPath()
        }
        return ctx.makeImage()!
    }

    // MARK: Writing

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func writeGIF(to url: URL) throws {
        let frames = 12
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.08]] as CFDictionary
        for frame in 0..<frames {
            let size = 480
            let ctx = context(width: size, height: size)
            ctx.setFillColor(rgb(0.10, 0.11, 0.18))
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            for dot in 0..<12 {
                let angle = CGFloat(dot) / 12 * 2 * .pi
                let age = CGFloat((dot - frame + 12) % 12) / 12
                let center = CGPoint(x: 240 + cos(angle) * 140, y: 240 + sin(angle) * 140)
                let radius = 16 + (1 - age) * 14
                ctx.setFillColor(rgb(0.45 + 0.4 * (1 - age), 0.55, 1, 1 - age * 0.8))
                ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
            CGImageDestinationAddImage(dest, ctx.makeImage()!, frameProps)
        }
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func writePDF(to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(rgb(0.36, 0.42, 0.95))
        ctx.fill(CGRect(x: 0, y: 742, width: 595, height: 100))

        func draw(_ text: String, size: CGFloat, bold: Bool = false, color: CGColor = rgb(0.1, 0.1, 0.15), at point: CGPoint) {
            let font = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            let attributed = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ])
            let line = CTLineCreateWithAttributedString(attributed)
            ctx.textPosition = point
            CTLineDraw(line, ctx)
        }

        draw("Receipt #0042", size: 30, bold: true, color: rgb(1, 1, 1), at: CGPoint(x: 40, y: 780))
        draw("Corner Hardware Co. · 14 March 2026", size: 13, color: rgb(0.4, 0.4, 0.45), at: CGPoint(x: 40, y: 700))
        let lines: [(String, String)] = [
            ("Wood screws (box of 100)", "4.20"), ("Wall plugs", "2.10"), ("Sandpaper pack", "6.50"),
            ("Masking tape", "3.25"), ("Paint brush 2\"", "5.80"),
        ]
        for (index, entry) in lines.enumerated() {
            let y = 630 - CGFloat(index) * 36
            draw(entry.0, size: 15, at: CGPoint(x: 40, y: y))
            draw(entry.1, size: 15, at: CGPoint(x: 500, y: y))
        }
        ctx.setFillColor(rgb(0.85, 0.85, 0.9))
        ctx.fill(CGRect(x: 40, y: 430, width: 515, height: 1.5))
        draw("Total", size: 17, bold: true, at: CGPoint(x: 40, y: 395))
        draw("21.85", size: 17, bold: true, at: CGPoint(x: 492, y: 395))
        draw("Thank you for shopping local.", size: 12, color: rgb(0.5, 0.5, 0.55), at: CGPoint(x: 40, y: 80))
        ctx.endPDFPage()
        ctx.closePDF()
    }

    /// A short, gentle three-note chime as 16-bit mono PCM.
    private static func writeTone(to url: URL) throws {
        let sampleRate = 44_100
        let seconds = 3.0
        let count = Int(Double(sampleRate) * seconds)
        let notes: [(Double, Double)] = [(523.25, 0.0), (659.25, 0.45), (783.99, 0.9)]
        var samples = [Int16](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / Double(sampleRate)
            var value = 0.0
            for (frequency, start) in notes where t >= start {
                let local = t - start
                value += sin(2 * .pi * frequency * local) * exp(-local * 1.8) * 0.28
            }
            samples[i] = Int16(max(-1, min(1, value)) * Double(Int16.max))
        }

        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(byteCount))
        for sample in samples { append(sample) }
        try data.write(to: url)
    }
}

/// Small deterministic random generator so the demo looks the same every time.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
