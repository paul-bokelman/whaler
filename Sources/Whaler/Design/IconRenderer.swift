import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Renders the app icon (`Whaler --render-icon <dir>`) so the icon is built
/// from the same whale path as the rest of the app.
enum IconRenderer {
    static func renderIconset(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sizes: [(String, Int)] = [
            ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
            ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
            ("icon_512x512", 512), ("icon_512x512@2x", 1024),
        ]
        for (name, pixels) in sizes {
            let image = render(pixels: pixels)
            let url = directory.appending(path: "\(name).png")
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
    }

    static func render(pixels: Int) -> CGImage {
        let s = CGFloat(pixels)
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Work y-down in a 1024 design space.
        context.translateBy(x: 0, y: s)
        context.scaleBy(x: s / 1024, y: -s / 1024)

        // macOS icon grid: 824 pt tile inset 100 pt, continuous corners.
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

        // Drop shadow under the tile.
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: CGColor(gray: 0, alpha: 0.28))
        context.addPath(tilePath)
        context.setFillColor(CGColor(srgbRed: 0.08, green: 0.36, blue: 0.86, alpha: 1))
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(tilePath)
        context.clip()

        // Sky-to-deep-water gradient.
        let colors = [
            CGColor(srgbRed: 0.24, green: 0.66, blue: 0.98, alpha: 1),
            CGColor(srgbRed: 0.11, green: 0.42, blue: 0.93, alpha: 1),
            CGColor(srgbRed: 0.05, green: 0.22, blue: 0.62, alpha: 1),
        ] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.55, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])

        // Soft highlight in the top-left.
        let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [CGColor(gray: 1, alpha: 0.28), CGColor(gray: 1, alpha: 0)] as CFArray,
                              locations: [0, 1])!
        context.drawRadialGradient(glow, startCenter: CGPoint(x: 300, y: 220), startRadius: 0,
                                   endCenter: CGPoint(x: 300, y: 220), endRadius: 520, options: [])

        // Two waves along the bottom.
        for (offset, alpha) in [(0.0, 0.16), (52.0, 0.12)] {
            let wave = CGMutablePath()
            let top = 700 + offset
            wave.move(to: CGPoint(x: 100, y: top))
            var x: CGFloat = 100
            while x < 924 {
                wave.addQuadCurve(to: CGPoint(x: x + 103, y: top), control: CGPoint(x: x + 51.5, y: top - 34))
                wave.addQuadCurve(to: CGPoint(x: x + 206, y: top), control: CGPoint(x: x + 154.5, y: top + 34))
                x += 206
            }
            wave.addLine(to: CGPoint(x: 924, y: 924))
            wave.addLine(to: CGPoint(x: 100, y: 924))
            wave.closeSubpath()
            context.addPath(wave)
            context.setFillColor(CGColor(gray: 1, alpha: alpha))
            context.fillPath()
        }

        // The whale, white, riding above the waves.
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 14), blur: 30, color: CGColor(srgbRed: 0.02, green: 0.12, blue: 0.4, alpha: 0.45))
        context.addPath(WhaleMark.path(in: CGRect(x: 205, y: 245, width: 614, height: 470)))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillPath(using: .evenOdd)
        context.restoreGState()

        context.restoreGState()

        // Hairline edge to separate the tile from light backgrounds.
        context.addPath(tilePath)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.18))
        context.setLineWidth(4)
        context.strokePath()

        return context.makeImage()!
    }
}
