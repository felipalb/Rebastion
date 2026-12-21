import SwiftUI
import UIKit

/// Decoded boss intro frames (`<base>_Intro_01…04`, drawn at iPhone screen size). A full-screen
/// frame is about 12 MB decoded, so only one boss's set is held: decoded in the background during
/// the wave before the boss, dropped once the intro is over.
@MainActor
enum BossIntroArt {
    private static var loaded: (variant: BossVariant, frames: [UIImage])?
    private static var preparing: BossVariant?

    static func frames(for variant: BossVariant) -> [UIImage] {
        if let loaded, loaded.variant == variant { return loaded.frames }
        // Not prepared in time: fall back to lazy images, decoded on first draw.
        let frames = names(variant).compactMap { UIImage(named: $0) }
        loaded = (variant, frames)
        return frames
    }

    static func prepare(_ variant: BossVariant) {
        guard loaded?.variant != variant, preparing != variant else { return }
        preparing = variant
        let names = names(variant)
        Task {
            var frames: [UIImage] = []
            for name in names {
                guard let image = UIImage(named: name) else { continue }
                frames.append(await image.byPreparingForDisplay() ?? image)
            }
            guard preparing == variant else { return }
            preparing = nil
            loaded = (variant, frames)
        }
    }

    static func release() {
        loaded = nil
    }

    /// Mecha and Seraph cards are animated scenes: frame 1 types the subtitle, frames 2…4 loop the
    /// boss hovering and its signature attack hitting the hero. The others play once and hold.
    static func loops(_ variant: BossVariant) -> Bool {
        variant == .mecha || variant == .seraph
    }

    private static func names(_ variant: BossVariant) -> [String] {
        (1...SpriteAnimations.frameCount).map { "\(variant.animationBase)_Intro_0\($0)" }
    }
}

/// Reads the engine's intro clock on its own, so only this layer redraws every frame of the intro.
struct BossIntroLayer: View {
    let engine: GameEngine

    var body: some View {
        if let time = engine.bossIntroElapsed {
            BossIntroCard(
                frames: BossIntroArt.frames(for: engine.bossVariant),
                loops: BossIntroArt.loops(engine.bossVariant),
                time: time
            )
            .onDisappear { BossIntroArt.release() }
        }
    }
}

/// FÚRIA TOTAL: a short spell card before a boss's final phase. Uses `<base>_SpellIntro_01…04`
/// when the boss has them; otherwise a black slash card with the attack name.
struct SpellCutInLayer: View {
    let engine: GameEngine

    var body: some View {
        if let time = engine.spellCutInElapsed {
            SpellCutInCard(variant: engine.bossVariant, time: time)
        }
    }
}

private struct SpellCutInCard: View {
    let variant: BossVariant
    let time: Double

    private var frames: [UIImage] {
        (1...SpriteAnimations.frameCount).compactMap { UIImage(named: "\(variant.animationBase)_SpellIntro_0\($0)") }
    }

    var body: some View {
        let duration = GameEngine.spellCutInDuration
        let enter = min(1, time / 0.12)
        let exit = max(0, (time - (duration - 0.2)) / 0.2)
        let frames = frames
        ZStack {
            Color.black.opacity(0.55)
            if !frames.isEmpty {
                Image(uiImage: frames[min(frames.count - 1, Int(time / 0.11) % frames.count)])
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(1.04 + 0.05 * time / duration)
                    .clipped()
            } else {
                // Diagonal band sweeping in with the attack's name.
                VStack(spacing: 6) {
                    Text("FÚRIA TOTAL")
                        .font(.system(size: 44, weight: .black, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [GamePalette.coral, GamePalette.gold], startPoint: .leading, endPoint: .trailing))
                        .shadow(color: GamePalette.coral.opacity(0.8), radius: 12)
                    Text(variant.title)
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(.white.opacity(0.85))
                        .tracking(2)
                }
                .padding(.vertical, 26)
                .frame(maxWidth: .infinity)
                .background {
                    Rectangle()
                        .fill(.black)
                        .overlay(alignment: .top) { Rectangle().fill(GamePalette.coral).frame(height: 3) }
                        .overlay(alignment: .bottom) { Rectangle().fill(GamePalette.coral).frame(height: 3) }
                }
                .rotationEffect(.degrees(-8))
                .offset(x: (1 - enter) * -500 + (exit * 500))
                .scaleEffect(1.15)
            }
        }
        .opacity(min(enter, 1 - exit))
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityLabel("Fúria total")
    }
}

/// The boss's cutscene over the whole screen, framed by a war-film transition so it never just
/// pops on and off:
/// - In (`Cut.enter`): the arena darkens while letterbox bars slam shut from the top and the
///   bottom, then a blade of light slashes across on a diagonal and the cutscene is revealed
///   behind it, pushed in from close and settling, with a flash on the cut.
/// - Hold: the frames play (from the end of the reveal) with a slow push-in.
/// - Out (`Cut.exit`): a second slash on the other diagonal cuts the frame in two, the halves
///   slide apart along the cut and darken, and the bars open back onto the arena.
/// All of it fits inside `GameEngine.bossIntroDuration`; Reduce Motion keeps plain fades.
private struct BossIntroCard: View {
    let frames: [UIImage]
    let loops: Bool
    let time: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Cut {
        /// Darkening and bars, then the reveal slash.
        static let enter = 0.4
        static let bars = 0.16
        static let exit = 0.38
        /// Letterbox bar height, as a fraction of the screen height.
        static let barHeight: CGFloat = 0.08
        /// Horizontal run of the slash across the screen height (points per screen height).
        static let slant: CGFloat = 0.55
        /// Push-in: scale at the start of the reveal, after it, and at the end of the hold.
        static let zoomFrom: CGFloat = 1.16
        static let zoomHold: CGFloat = 1.03
        static let zoomEnd: CGFloat = 1.07
        /// How far the two halves slide apart on the way out (fraction of the screen height).
        static let split: CGFloat = 0.3
        static let blade = Color(red: 1, green: 0.86, blue: 0.8)
    }

    private static let frameStep = 0.13
    /// Looping cards: how long frame 1 (subtitle still typing) stays up before the loop starts.
    private static let loopLead = 0.3
    private static let loopStep = 0.14

    /// Frame clock: starts when the reveal is done, so the first frame is not wasted under the cut.
    private var frameTime: Double { max(0, time - Cut.enter * 0.7) }

    /// One-shot: 1, 2, 3, 4, 4, 4…  Looping: 1, then 2, 3, 4, 3, 2, 3, 4… so the hover bobs smoothly.
    private var frameIndex: Int {
        let count = frames.count
        let t = frameTime
        guard loops, count > 2 else { return min(count - 1, Int(t / Self.frameStep)) }
        guard t >= Self.loopLead else { return 0 }
        let cycle = Array(1..<count) + Array((2..<count - 1).reversed())
        return cycle[Int((t - Self.loopLead) / Self.loopStep) % cycle.count]
    }

    var body: some View {
        let duration = GameEngine.bossIntroDuration
        let exitStart = duration - Cut.exit
        // 0…1 phases (ease-out on the way in, ease-in on the way out).
        let bars = easeOut(min(1, time / Cut.bars))
        let reveal = easeOut(max(0, min(1, (time - Cut.bars) / (Cut.enter - Cut.bars))))
        let out = max(0, min(1, (time - exitStart) / Cut.exit))
        let outEase = out * out
        let barsOpen = easeOut(max(0, min(1, (out - 0.45) / 0.55)))
        let hold = max(0, min(1, (time - Cut.enter) / max(0.01, exitStart - Cut.enter)))
        let zoom = Cut.zoomFrom + (Cut.zoomHold - Cut.zoomFrom) * reveal + (Cut.zoomEnd - Cut.zoomHold) * hold

        GeometryReader { geo in
            let size = geo.size
            ZStack {
                // The arena dims behind the bars as the cut comes in, and comes back on the way out.
                Color.black.opacity(0.7 * bars * (1 - outEase))

                if reduceMotion {
                    image(size: size, zoom: 1)
                        .opacity(min(1, time / 0.15) * (1 - out))
                } else if out == 0 {
                    // Reveal: the frame behind a diagonal slash that sweeps left to right.
                    image(size: size, zoom: zoom)
                        .clipShape(DiagonalWipe(progress: reveal, slant: Cut.slant))
                    BladeLine(progress: reveal, slant: Cut.slant)
                        .stroke(Cut.blade.opacity(reveal > 0 && reveal < 1 ? 0.95 : 0), lineWidth: 3)
                    // Flash as the cut finishes.
                    Color.white.opacity(0.32 * flash(time - Cut.enter, length: 0.16))
                } else {
                    // Exit: cut in two along the other diagonal; the halves slide apart and darken.
                    // Along the cut (top to bottom, unit length) and away from it (to the left).
                    let travel = Cut.split * size.height * outEase
                    let n = sqrt(Cut.slant * Cut.slant + 1)
                    let along = CGSize(width: Cut.slant / n, height: 1 / n)
                    let apart = CGSize(width: -1 / n, height: Cut.slant / n)
                    let gap = 24 * outEase
                    ForEach(0..<2, id: \.self) { half in
                        // The left half slides down the cut, the right half up it.
                        let sign: CGFloat = half == 0 ? 1 : -1
                        image(size: size, zoom: zoom)
                            .overlay(Color.black.opacity(0.55 * outEase))
                            .clipShape(SplitHalf(first: half == 0, slant: Cut.slant))
                            .offset(x: sign * (along.width * travel + apart.width * gap),
                                    y: sign * (along.height * travel + apart.height * gap))
                            .opacity(1 - max(0, (out - 0.7) / 0.3))
                    }
                    SplitLine(slant: Cut.slant)
                        .stroke(Cut.blade.opacity(0.95 * flash(time - exitStart, length: 0.18)), lineWidth: 3)
                    Color.white.opacity(0.22 * flash(time - exitStart, length: 0.12))
                }

                // Letterbox bars, with a thin ember line on their inner edge.
                VStack(spacing: 0) {
                    bar(edge: .top)
                        .frame(height: size.height * Cut.barHeight * bars * (1 - barsOpen))
                    Spacer(minLength: 0)
                    bar(edge: .bottom)
                        .frame(height: size.height * Cut.barHeight * bars * (1 - barsOpen))
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func image(size: CGSize, zoom: CGFloat) -> some View {
        if !frames.isEmpty {
            Image(uiImage: frames[frameIndex])
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .scaleEffect(zoom)
                .frame(width: size.width, height: size.height)
                .clipped()
        } else {
            Color.black
        }
    }

    private func bar(edge: VerticalEdge) -> some View {
        Rectangle()
            .fill(.black)
            .overlay(alignment: edge == .top ? .bottom : .top) {
                Rectangle().fill(GamePalette.coral.opacity(0.7)).frame(height: 1.5)
            }
    }

    private func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }

    /// 1 at `t` = 0, fading to 0 over `length` (0 before it).
    private func flash(_ t: Double, length: Double) -> Double {
        t < 0 ? 0 : max(0, 1 - t / length)
    }
}

/// Everything left of a slanted line that sweeps from off the left edge (0) past the right (1).
private struct DiagonalWipe: Shape {
    var progress: Double
    let slant: CGFloat

    func path(in rect: CGRect) -> Path {
        let s = rect.height * slant
        let top = CGFloat(progress) * (rect.width + s)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top - s, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The leading edge of `DiagonalWipe` (the blade).
private struct BladeLine: Shape {
    var progress: Double
    let slant: CGFloat

    func path(in rect: CGRect) -> Path {
        let s = rect.height * slant
        let top = CGFloat(progress) * (rect.width + s)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top - s, y: rect.maxY))
        return path
    }
}

/// One side of the exit cut: a line through the center, slanted the other way to the reveal.
private struct SplitHalf: Shape {
    let first: Bool
    let slant: CGFloat

    func path(in rect: CGRect) -> Path {
        let s = rect.height * slant
        let top = CGPoint(x: rect.midX - s / 2, y: rect.minY)
        let bottom = CGPoint(x: rect.midX + s / 2, y: rect.maxY)
        // Generous margins so the zoomed, sliding halves never show a gap at the screen edge.
        let m = rect.width
        var path = Path()
        path.move(to: top)
        path.addLine(to: bottom)
        if first {
            path.addLine(to: CGPoint(x: rect.minX - m, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX - m, y: rect.minY))
        } else {
            path.addLine(to: CGPoint(x: rect.maxX + m, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX + m, y: rect.minY))
        }
        path.closeSubpath()
        return path
    }
}

private struct SplitLine: Shape {
    let slant: CGFloat

    func path(in rect: CGRect) -> Path {
        let s = rect.height * slant
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - s / 2, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX + s / 2, y: rect.maxY))
        return path
    }
}
