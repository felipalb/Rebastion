import SwiftUI
import UIKit

// MARK: - Menu glow, composited by Core Animation
//
// The home screen's title and start button used to breathe by animating the radius of blurred
// SwiftUI shadows inside a `TimelineView`: every frame re-rasterized the blur on the main thread,
// which made the app's first frames (and the idle menu) cost 35–70 ms a frame. Same fix as the
// upgrade sheet: the blur is drawn ONCE, off the main thread, into a bitmap; layers show it and
// only their opacity animates, by `CABasicAnimation`, so the render server does the breathing
// and the main thread does nothing per frame.

/// Everything here shares one clock with the SwiftUI versions it replaced.
enum MenuGlowTiming {
    /// The title's breath: `(sin(t · 2.2) + 1) / 2`, a full cycle every 2π / 2.2 s.
    static let titleHalfCycle = Double.pi / 2.2
    /// The button's breath: `(sin(t · 3) + 1) / 2`.
    static let buttonHalfCycle = Double.pi / 3
    /// The button's two ripples: one full grow every 1 / 0.55 s, half a cycle apart.
    static let rippleCycle = 1 / 0.55
    static let rippleGrowth: CGFloat = 18
    static let rippleAlpha: Float = 0.7
    /// The highlight sweep: crosses in 0.9 s, then rests, every 2.6 s.
    static let sweepCycle = 2.6
    static let sweepCross = 0.9
}

// MARK: Bitmaps

/// Glow bitmaps, drawn off the main thread and kept for the next visit to the menu.
private enum GlowArt {
    private static var cache: [String: CGImage] = [:]

    static func cached(_ key: String) -> CGImage? { cache[key] }
    static func store(_ image: CGImage, _ key: String) { cache[key] = image }

    /// A glyph run in its color with blurred passes under it (`blur` in points, `alpha` per pass).
    /// The solid glyphs sit right under the SwiftUI letters, which cover them.
    nonisolated static func text(_ parts: [(String, UIColor)], font: UIFont, scale: CGFloat, margin: CGFloat,
                                 passes: [(blur: CGFloat, alpha: CGFloat)], screenScale: CGFloat) -> CGImage? {
        let runs = parts.map { NSAttributedString(string: $0.0, attributes: [.font: font, .foregroundColor: $0.1]) }
        let widths = runs.map { ceil($0.size().width) }
        let height = ceil(font.lineHeight)
        let natural = CGSize(width: widths.reduce(0, +), height: height)
        let size = CGSize(width: natural.width * scale + margin * 2, height: natural.height * scale + margin * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = screenScale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: margin, y: margin)
            cg.scaleBy(x: scale, y: scale)
            for pass in passes {
                var x: CGFloat = 0
                for (i, run) in runs.enumerated() {
                    cg.saveGState()
                    cg.setShadow(offset: .zero, blur: pass.blur * screenScale,
                                 color: parts[i].1.withAlphaComponent(pass.alpha).cgColor)
                    run.draw(at: CGPoint(x: x, y: 0))
                    cg.restoreGState()
                    x += widths[i]
                }
            }
        }
        return image.cgImage
    }

    /// A capsule's soft glow, the capsule itself filled under it (the button covers it).
    nonisolated static func capsule(_ capsule: CGSize, color: UIColor, margin: CGFloat, blur: CGFloat, alpha: CGFloat,
                                    screenScale: CGFloat) -> CGImage? {
        let size = CGSize(width: capsule.width + margin * 2, height: capsule.height + margin * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = screenScale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: CGPoint(x: margin, y: margin), size: capsule)
            cg.setShadow(offset: .zero, blur: blur * screenScale, color: color.withAlphaComponent(alpha).cgColor)
            cg.setFillColor(color.cgColor)
            cg.addPath(UIBezierPath(roundedRect: rect, cornerRadius: capsule.height / 2).cgPath)
            cg.fillPath()
        }
        return image.cgImage
    }
}

/// Starts or stops every animation under `layer` in place (the render server keeps the time).
private func setRunning(_ running: Bool, _ layer: CALayer) {
    if running, layer.speed == 0 {
        let paused = layer.timeOffset
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - paused
    } else if !running, layer.speed != 0 {
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0
        layer.timeOffset = now
    }
}

/// An endless back-and-forth of `opacity` between `from` and `to`, eased like a sine.
private func breathe(_ layer: CALayer, from: Float, to: Float, half: Double) {
    let animation = CABasicAnimation(keyPath: "opacity")
    animation.fromValue = from
    animation.toValue = to
    animation.duration = half
    animation.autoreverses = true
    animation.repeatCount = .infinity
    animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    animation.isRemovedOnCompletion = false
    layer.opacity = from
    layer.add(animation, forKey: "breathe")
}

// MARK: Title glow

/// The neon title's glow: a static tight halo plus a wide bloom whose opacity breathes. Sits
/// behind the SwiftUI letters (`.background`), sized to them; `margin` is the room the blur needs.
struct NeonTitleGlow: UIViewRepresentable {
    let parts: [(String, UIColor)]
    let fontSize: CGFloat
    let animating: Bool

    /// Room for the blur: the widest pass fades out well inside it, so no bitmap edge shows.
    static let margin: CGFloat = 64

    func makeUIView(context: Context) -> GlowView {
        GlowView(parts: parts, fontSize: fontSize)
    }

    func updateUIView(_ view: GlowView, context: Context) {
        view.running = animating
    }

    final class GlowView: UIView {
        private let parts: [(String, UIColor)]
        private let font: UIFont
        private let halo = CALayer()
        private let bloom = CALayer()
        private var drawnSize = CGSize.zero
        var running = true {
            didSet { setRunning(running, layer) }
        }

        init(parts: [(String, UIColor)], fontSize: CGFloat) {
            self.parts = parts
            let base = UIFont.systemFont(ofSize: fontSize, weight: .black)
            font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: fontSize) } ?? base
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            for sub in [halo, bloom] {
                sub.contentsGravity = .resize
                sub.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
                layer.addSublayer(sub)
            }
            breathe(bloom, from: 0, to: 1, half: MenuGlowTiming.titleHalfCycle)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            halo.frame = bounds
            bloom.frame = bounds
            guard bounds.width > Self.marginTotal, bounds.size != drawnSize else { return }
            drawnSize = bounds.size
            draw(for: bounds.size)
        }

        private static var marginTotal: CGFloat { NeonTitleGlow.margin * 2 }

        /// The letters' own width shrinks with `minimumScaleFactor`; the glow follows it.
        private func draw(for size: CGSize) {
            let natural = parts.reduce(CGFloat(0)) { $0 + ceil(NSAttributedString(string: $1.0, attributes: [.font: font]).size().width) }
            let scale = min(1, max(0.5, (size.width - Self.marginTotal) / max(1, natural)))
            let key = "title-\(Int(scale * 1000))"
            if let haloArt = GlowArt.cached(key + "h"), let bloomArt = GlowArt.cached(key + "b") {
                halo.contents = haloArt
                bloom.contents = bloomArt
                return
            }
            let parts = parts
            let font = font
            let margin = NeonTitleGlow.margin
            let screen = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
            Task.detached(priority: .userInitiated) {
                // The old shadows: one tight (radius 2) and one wide that swung 10 → 24 pt at
                // 45 → 90%. The halo keeps the tight edge and the low end; the bloom adds the top.
                let haloArt = GlowArt.text(parts, font: font, scale: scale, margin: margin,
                                           passes: [(3, 1), (12, 0.5)], screenScale: screen)
                let bloomArt = GlowArt.text(parts, font: font, scale: scale, margin: margin,
                                            passes: [(24, 0.8)], screenScale: screen)
                await MainActor.run { [weak self] in
                    guard let self, let haloArt, let bloomArt else { return }
                    GlowArt.store(haloArt, key + "h")
                    GlowArt.store(bloomArt, key + "b")
                    self.halo.contents = haloArt
                    self.bloom.contents = bloomArt
                }
            }
        }
    }
}

// MARK: Start button backdrop

/// The start button's capsule, ripples, highlight sweep and glow, all layers: the gradient,
/// the border and the sweep band are `CAGradientLayer`s, the ripples `CAShapeLayer`s, the glow a
/// pre-drawn bitmap whose opacity breathes. Nothing re-renders on the main thread per frame.
struct StartButtonBackdrop: UIViewRepresentable {
    let animating: Bool

    func makeUIView(context: Context) -> BackdropView { BackdropView() }

    func updateUIView(_ view: BackdropView, context: Context) {
        view.running = animating
    }

    final class BackdropView: UIView {
        /// Room for the blur: the widest pass fades out well inside it, so no bitmap edge shows.
        private static let glowMargin: CGFloat = 64

        private let ripples = [CAShapeLayer(), CAShapeLayer()]
        private let glow = CALayer()
        private let bloom = CALayer()
        private let fill = CAGradientLayer()
        private let band = CAGradientLayer()
        private let rim = CAShapeLayer()
        private var laidOut = CGSize.zero
        var running = true {
            didSet { setRunning(running, layer) }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            let primary = Tones.heroBlue.ui
            for ripple in ripples {
                ripple.fillColor = nil
                ripple.strokeColor = primary.cgColor
                ripple.lineWidth = 2
                ripple.opacity = 0
                layer.addSublayer(ripple)
            }
            for sub in [glow, bloom] {
                sub.contentsGravity = .resize
                layer.addSublayer(sub)
            }
            fill.colors = [primary.cgColor, UIColor(red: 0.12, green: 0.5, blue: 1, alpha: 1).cgColor]
            fill.startPoint = CGPoint(x: 0, y: 0)
            fill.endPoint = CGPoint(x: 1, y: 1)
            fill.masksToBounds = true
            layer.addSublayer(fill)
            // Taller than the capsule and tilted 20°, so the band never shows its ends.
            band.colors = [UIColor.clear.cgColor, UIColor.white.withAlphaComponent(0.65).cgColor, UIColor.clear.cgColor]
            band.startPoint = CGPoint(x: 0, y: 0.5)
            band.endPoint = CGPoint(x: 1, y: 0.5)
            fill.addSublayer(band)
            rim.fillColor = nil
            rim.strokeColor = UIColor.white.withAlphaComponent(0.7).cgColor
            rim.lineWidth = 1.5
            layer.addSublayer(rim)
            for sub in [glow, bloom, fill, band, rim] + ripples {
                sub.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "path": NSNull()]
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            let size = bounds.size
            guard size.width > 0, size.height > 0, size != laidOut else { return }
            laidOut = size
            let capsule = UIBezierPath(roundedRect: bounds, cornerRadius: size.height / 2).cgPath
            fill.frame = bounds
            fill.cornerRadius = size.height / 2
            fill.cornerCurve = .circular
            rim.frame = bounds
            rim.path = capsule
            let glowFrame = bounds.insetBy(dx: -Self.glowMargin, dy: -Self.glowMargin)
            glow.frame = glowFrame
            bloom.frame = glowFrame
            layoutRipples(capsule: capsule)
            layoutSweep(size)
            drawGlow(size)
        }

        /// Each ripple grows 18 pt out of the capsule and fades from 70% to 0, half a cycle apart.
        private func layoutRipples(capsule: CGPath) {
            let g = MenuGlowTiming.rippleGrowth
            let outer = UIBezierPath(roundedRect: bounds.insetBy(dx: -g, dy: -g), cornerRadius: bounds.height / 2 + g).cgPath
            for (i, ripple) in ripples.enumerated() {
                ripple.frame = bounds
                ripple.path = capsule
                let grow = CABasicAnimation(keyPath: "path")
                grow.fromValue = capsule
                grow.toValue = outer
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = MenuGlowTiming.rippleAlpha
                fade.toValue = 0
                let group = CAAnimationGroup()
                group.animations = [grow, fade]
                group.duration = MenuGlowTiming.rippleCycle
                group.repeatCount = .infinity
                group.timeOffset = Double(i) * MenuGlowTiming.rippleCycle / 2
                group.isRemovedOnCompletion = false
                ripple.add(group, forKey: "ripple")
            }
        }

        /// The highlight band crosses the capsule in 0.9 s, then rests out of sight.
        private func layoutSweep(_ size: CGSize) {
            band.bounds = CGRect(x: 0, y: 0, width: 60, height: size.height * 3)
            band.position = CGPoint(x: -60, y: size.height / 2)
            band.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 9))
            let move = CAKeyframeAnimation(keyPath: "position.x")
            move.values = [-60, size.width + 120, size.width + 120]
            move.keyTimes = [0, NSNumber(value: MenuGlowTiming.sweepCross / MenuGlowTiming.sweepCycle), 1]
            move.duration = MenuGlowTiming.sweepCycle
            move.repeatCount = .infinity
            move.isRemovedOnCompletion = false
            band.add(move, forKey: "sweep")
        }

        /// The old shadow swung radius 14 → 24 pt at 50 → 85%: a steady glow at the low end and
        /// a wider bloom that breathes in on top.
        private func drawGlow(_ size: CGSize) {
            let key = "button-\(Int(size.width))x\(Int(size.height))"
            if let low = GlowArt.cached(key + "g"), let high = GlowArt.cached(key + "b") {
                glow.contents = low
                bloom.contents = high
                startBreath()
                return
            }
            let primary = Tones.heroBlue.ui
            let margin = Self.glowMargin
            let screen = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
            Task.detached(priority: .userInitiated) {
                let low = GlowArt.capsule(size, color: primary, margin: margin, blur: 16, alpha: 0.55, screenScale: screen)
                let high = GlowArt.capsule(size, color: primary, margin: margin, blur: 28, alpha: 0.6, screenScale: screen)
                await MainActor.run { [weak self] in
                    guard let self, let low, let high else { return }
                    GlowArt.store(low, key + "g")
                    GlowArt.store(high, key + "b")
                    self.glow.contents = low
                    self.bloom.contents = high
                    self.startBreath()
                }
            }
        }

        private func startBreath() {
            guard bloom.animation(forKey: "breathe") == nil else { return }
            breathe(bloom, from: 0, to: 1, half: MenuGlowTiming.buttonHalfCycle)
        }
    }
}
