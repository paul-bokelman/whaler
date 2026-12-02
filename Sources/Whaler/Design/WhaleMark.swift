import AppKit
import SwiftUI

/// Whaler's own whale: a rounded body with a forked tail and a three-drop
/// spout. Drawn in code so it stays crisp at 16 px and 1024 px alike.
enum WhaleMark {
    /// The mark in a 100×100 design space, y pointing down.
    nonisolated(unsafe) static let designPath: CGPath = {  // immutable after init
        let p = CGMutablePath()
        // Body, facing left: chin → round head → back → raised tail.
        p.move(to: CGPoint(x: 12, y: 72))
        p.addCurve(to: CGPoint(x: 36, y: 35), control1: CGPoint(x: 1, y: 59), control2: CGPoint(x: 10, y: 35))
        p.addCurve(to: CGPoint(x: 67, y: 53), control1: CGPoint(x: 52, y: 35), control2: CGPoint(x: 60, y: 47))
        p.addCurve(to: CGPoint(x: 79, y: 31), control1: CGPoint(x: 73, y: 55), control2: CGPoint(x: 79, y: 42))
        // Flukes: left lobe, notch, right lobe.
        p.addCurve(to: CGPoint(x: 66, y: 17), control1: CGPoint(x: 77, y: 24), control2: CGPoint(x: 71, y: 19))
        p.addCurve(to: CGPoint(x: 85, y: 22), control1: CGPoint(x: 74, y: 13), control2: CGPoint(x: 81, y: 16))
        p.addCurve(to: CGPoint(x: 100, y: 12), control1: CGPoint(x: 88, y: 15), control2: CGPoint(x: 94, y: 12))
        p.addCurve(to: CGPoint(x: 91, y: 31), control1: CGPoint(x: 100, y: 21), control2: CGPoint(x: 95, y: 27))
        // Down the tail and round the belly back to the chin.
        p.addCurve(to: CGPoint(x: 86, y: 60), control1: CGPoint(x: 91, y: 42), control2: CGPoint(x: 90, y: 52))
        p.addCurve(to: CGPoint(x: 42, y: 82), control1: CGPoint(x: 80, y: 74), control2: CGPoint(x: 63, y: 82))
        p.addCurve(to: CGPoint(x: 12, y: 72), control1: CGPoint(x: 28, y: 82), control2: CGPoint(x: 18, y: 79))
        p.closeSubpath()
        // Eye (punched out with even-odd fill).
        p.addEllipse(in: CGRect(x: 20, y: 52, width: 8, height: 8))
        // Spout above the blowhole.
        p.addEllipse(in: CGRect(x: 19, y: 18, width: 10, height: 10))
        p.addEllipse(in: CGRect(x: 30, y: 8, width: 11, height: 11))
        p.addEllipse(in: CGRect(x: 42, y: 18, width: 10, height: 10))
        return p
    }()

    /// The mark scaled to fit `rect`, centered, aspect preserved.
    static func path(in rect: CGRect) -> CGPath {
        let bounds = designPath.boundingBoxOfPath
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        var transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -bounds.midX, y: -bounds.midY)
        return designPath.copy(using: &transform) ?? designPath
    }

    /// Template image for the menu bar: the whale plus an optional count.
    @MainActor
    static func menuBarImage(count: Int?, dimmed: Bool) -> NSImage {
        let height: CGFloat = 18
        let whaleWidth: CGFloat = 21
        let text = count.map { NSAttributedString(string: "\($0)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold),
            .foregroundColor: NSColor.black,
        ]) }
        let textWidth = text.map { ceil($0.size().width) + 3 } ?? 0
        let size = NSSize(width: whaleWidth + textWidth, height: height)

        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setAlpha(dimmed ? 0.45 : 1)
            context.addPath(path(in: CGRect(x: 0, y: 1.5, width: whaleWidth, height: height - 3)))
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath(using: .evenOdd)
            if let text {
                let textHeight = text.size().height
                text.draw(at: NSPoint(x: whaleWidth + 3, y: (height - textHeight) / 2))
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = count.map { "Whaler, \($0) running" } ?? "Whaler"
        return image
    }
}

/// The mark as a SwiftUI shape. Fill with `FillStyle(eoFill: true)` to keep the eye.
struct WhaleShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(WhaleMark.path(in: rect))
    }
}

/// The whale on a small blue tile, used as the brand mark inside the app.
struct WhaleBadge: View {
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Theme.brandGradient)
            .overlay {
                WhaleShape()
                    .fill(.white, style: FillStyle(eoFill: true))
                    .padding(size * 0.18)
            }
            .frame(width: size, height: size)
            .shadow(color: Theme.ocean.opacity(0.35), radius: size * 0.12, y: size * 0.05)
            .accessibilityHidden(true)
    }
}
