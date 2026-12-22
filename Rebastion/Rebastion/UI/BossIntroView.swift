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
            let frames = await decoded(names)
            guard preparing == variant else { return }
            preparing = nil
            loaded = (variant, frames)
        }
    }

    /// Drops the intro frames once the intro is over and starts decoding the same boss's
    /// FÚRIA TOTAL frames (`<base>_SpellIntro_…`, only some bosses have them), so the final
    /// phase's card never decodes full-screen images on the spot. Peak memory stays the same:
    /// one boss's set of full-screen frames at a time.
    static func release() {
        let variant = loaded?.variant
        loaded = nil
        if let variant { prepareSpell(variant) }
    }

    // MARK: FÚRIA TOTAL frames

    private static var spell: (variant: BossVariant, frames: [UIImage])?
    private static var preparingSpell: BossVariant?

    static func spellFrames(for variant: BossVariant) -> [UIImage] {
        if let spell, spell.variant == variant { return spell.frames }
        // Not prepared in time: lazy images, decoded on first draw.
        let frames = spellNames(variant).compactMap { UIImage(named: $0) }
        spell = (variant, frames)
        return frames
    }

    static func prepareSpell(_ variant: BossVariant) {
        guard spell?.variant != variant, preparingSpell != variant else { return }
        preparingSpell = variant
        let names = spellNames(variant)
        Task {
            let frames = await decoded(names)
            guard preparingSpell == variant else { return }
            preparingSpell = nil
            spell = (variant, frames)
        }
    }

    static func releaseSpell() {
        spell = nil
    }

    /// Decoded off the main thread (`byPreparingForDisplay`); missing names are skipped.
    private static func decoded(_ names: [String]) async -> [UIImage] {
        var frames: [UIImage] = []
        for name in names {
            guard let image = UIImage(named: name) else { continue }
            frames.append(await image.byPreparingForDisplay() ?? image)
        }
        return frames
    }

    private static func spellNames(_ variant: BossVariant) -> [String] {
        (1...SpriteAnimations.frameCount).map { "\(variant.animationBase)_SpellIntro_0\($0)" }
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

/// The boss wave's opening as one continuous piece, on the engine's real clocks (player feedback
/// 2026-12-21 #2 (d)). `T` is the time since `.waveStarted(isBoss: true)`: the intro clock
/// (`bossIntroElapsed`, 0…`bossIntroDuration`), a short hold, then `bossSpawnLead` +
/// `bossEntranceElapsed` once the boss has spawned.
/// 1. The arena floods with the intro's color from the top (`GameScene`, `bossFlood`).
/// 2. The intro art opens over that color from the boss outward (an iris with an ember edge),
///    and pushes in slowly.
/// 3. The boss breaks out: the art burns away around it in a growing ring, uncovering the boss's
///    own sprite drawn exactly where (and as big as) the boss was in the art; the sprite then
///    glides back to its post in the arena, shrinking into the distance.
/// 4. The color drains back up out of the arena, slowly, while the boss settles.
/// Cheap: one image, shape clips and two strokes in SwiftUI; one gradient sprite in the scene.
enum BossCinematic {
    // 1. Flood (intro clock).
    static let floodEnd = 0.7
    /// Opacity of the flood over the arena at its fullest.
    static let floodAlpha: CGFloat = 0.84
    // 2. The art opens from the boss (intro clock) and pushes in until the intro ends.
    static let artInStart = 0.45
    static let artInEnd = 0.95
    static let zoomFrom: CGFloat = 1.0
    /// Zoom the art holds from the end of the intro on: the scene places the boss with it.
    static let holdZoom: CGFloat = 1.05
    // 3. Break-out (entrance clock): the hole in the art, then the glide to the post.
    static let breakStart = 0.05
    static let breakEnd = 0.75
    static let moveStart = 0.3
    static let moveEnd = 2.7
    /// The boss swells toward the camera as it breaks out, before it recedes.
    static let breakSwell: CGFloat = 0.06
    // 4. Drain (entrance clock).
    static let drainStart = 0.6
    static let drainEnd = 2.9

    /// The intro frames' size ratio (1170 × 2532).
    static let artAspect: CGFloat = 1170 / 2532

    /// The intro's background color, which becomes the arena's while the boss comes in.
    static func tint(_ variant: BossVariant) -> UIColor {
        switch variant {
        case .void: UIColor(red: 0.62, green: 0.03, blue: 0.3, alpha: 1)
        case .hydra: UIColor(red: 0.16, green: 0.46, blue: 0.05, alpha: 1)
        case .mecha: UIColor(red: 0.72, green: 0.06, blue: 0.04, alpha: 1)
        case .seraph: UIColor(red: 0.03, green: 0.24, blue: 0.52, alpha: 1)
        }
    }

    /// The boss in its intro art: center and height, in units of the art (y down), measured on
    /// the frames.
    private static func artBoss(_ variant: BossVariant) -> (center: CGPoint, height: CGFloat) {
        switch variant {
        case .void: (CGPoint(x: 0.5, y: 0.345), 0.35)
        case .hydra: (CGPoint(x: 0.5, y: 0.37), 0.36)
        case .mecha: (CGPoint(x: 0.49, y: 0.335), 0.37)
        case .seraph: (CGPoint(x: 0.5, y: 0.355), 0.33)
        }
    }

    /// The boss's body in its arena frames (`<base>_Idle_0N`, 512 px): vertical center from the
    /// top and height, in units of the frame.
    static func spriteBody(_ variant: BossVariant) -> (centerFromTop: CGFloat, height: CGFloat) {
        switch variant {
        case .void: (0.45, 0.9)
        case .hydra: (0.505, 0.814)
        case .mecha: (0.455, 0.91)
        case .seraph: (0.45, 0.9)
        }
    }

    /// Where the boss is drawn on a full-screen container of `size` (points, y down), with the
    /// art filling it (`scaledToFill`) and scaled by `zoom` around the center.
    static func bossOnScreen(_ variant: BossVariant, in size: CGSize, zoom: CGFloat) -> (center: CGPoint, height: CGFloat) {
        let artHeight = max(size.height, size.width / artAspect) * zoom
        let artWidth = artHeight * artAspect
        let boss = artBoss(variant)
        return (CGPoint(x: size.width / 2 + (boss.center.x - 0.5) * artWidth,
                        y: size.height / 2 + (boss.center.y - 0.5) * artHeight),
                boss.height * artHeight)
    }

    static func ramp(_ t: Double, _ from: Double, _ to: Double) -> Double {
        max(0, min(1, (t - from) / (to - from)))
    }

    static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }
    static func smoother(_ t: Double) -> Double { t * t * t * (t * (6 * t - 15) + 10) }
}

/// Reads the engine's boss clocks on its own, so only this layer redraws during the opening.
/// The 0.1 s between the end of the intro clock and the boss's spawn has no clock: the art holds
/// its last state there (`latch`).
struct BossIntroLayer: View {
    let engine: GameEngine
    @State private var latch = Latch()

    final class Latch {
        var time: Double?
    }

    private var time: Double? {
        let lead = GameEngine.bossSpawnLead
        if let entrance = engine.bossEntranceElapsed {
            return entrance < BossCinematic.breakEnd ? lead + entrance : nil
        }
        if let intro = engine.bossIntroElapsed { return intro }
        if let last = latch.time, last < lead, last > GameEngine.bossIntroDuration - 0.2,
           engine.phase != .menu, engine.phase != .gameOver {
            return last
        }
        return nil
    }

    var body: some View {
        let time = time
        let _ = (latch.time = time)
        // Nothing to draw while the arena floods (the scene does it).
        if let time, time >= BossCinematic.artInStart {
            BossIntroCard(
                frames: BossIntroArt.frames(for: engine.bossVariant),
                loops: BossIntroArt.loops(engine.bossVariant),
                variant: engine.bossVariant,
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
                .onDisappear { BossIntroArt.releaseSpell() }
        }
    }
}

/// FÚRIA TOTAL, framed by the same war-film cut as the boss intro, shorter and in ember: bars
/// slam shut, an ember slash reveals the card, it holds with a push-in, and a second slash splits
/// it in two halves that slide apart and darken as the bars open. Reduce Motion: plain fades.
private struct SpellCutInCard: View {
    let variant: BossVariant
    let time: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let frameStep = 0.11

    /// Decoded in the background after the boss intro (`BossIntroArt.prepareSpell`).
    private var frames: [UIImage] { BossIntroArt.spellFrames(for: variant) }

    var body: some View {
        let frames = frames
        let cut = WarCut.fury
        // Frames start counting once the reveal is mostly done.
        let frameTime = max(0, time - cut.enter * 0.7)
        WarCutFrame(cut: cut, time: time, duration: GameEngine.spellCutInDuration, reduceMotion: reduceMotion) { size, phase in
            if !frames.isEmpty {
                Image(uiImage: frames[min(frames.count - 1, Int(frameTime / Self.frameStep) % frames.count)])
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(phase.zoom)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .overlay(Color.black.opacity(0.55 * phase.out))
            } else {
                band(drift: phase.hold)
                    .scaleEffect(phase.zoom)
                    .frame(width: size.width, height: size.height)
                    .opacity(1 - 0.6 * phase.out)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Fúria total")
    }

    /// Black slash band with the attack's name; it drifts a little along its own slant while held.
    private func band(drift: Double) -> some View {
        VStack(spacing: 6) {
            ZStack {
                // A hard, offset ember copy instead of a blurred glow: reads as a war poster and
                // costs no shadow rasterization while the card animates.
                title.foregroundStyle(GamePalette.coral.opacity(0.55)).offset(x: 3, y: 3)
                title.foregroundStyle(LinearGradient(colors: [GamePalette.coral, GamePalette.gold], startPoint: .leading, endPoint: .trailing))
            }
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
        .offset(x: CGFloat(14 - 28 * drift))
        .rotationEffect(.degrees(-8))
        .scaleEffect(1.15)
    }

    private var title: Text {
        Text("FÚRIA TOTAL").font(.system(size: 44, weight: .black, design: .rounded))
    }
}

/// Timing and look of the war-film cut around the FÚRIA TOTAL card.
struct WarCut {
    /// Darkening and bars, then the reveal slash (s).
    let enter: Double
    let bars: Double
    let exit: Double
    /// How dark the arena gets behind the card.
    let dim: Double
    /// Letterbox bar height, as a fraction of the screen height.
    let barHeight: CGFloat
    /// Horizontal run of the slash across the screen height (points per screen height).
    let slant: CGFloat
    /// Push-in: scale at the start of the reveal, after it, and at the end of the hold.
    let zoomFrom: CGFloat
    let zoomHold: CGFloat
    let zoomEnd: CGFloat
    /// How far the two halves slide apart on the way out (fraction of the screen height).
    let split: CGFloat
    let blade: Color
    let flash: Color
    let flashIn: Double
    let flashOut: Double

    /// The card lasts `GameEngine.spellCutInDuration` = 1.1 s: tall bars, ember blade and an
    /// ember flash for the boss's last phase.
    static let fury = WarCut(
        enter: 0.26, bars: 0.09, exit: 0.28, dim: 0.62, barHeight: 0.1, slant: 0.55,
        zoomFrom: 1.14, zoomHold: 1.03, zoomEnd: 1.08, split: 0.28,
        blade: Color(red: 1, green: 0.55, blue: 0.4), flash: Color(red: 1, green: 0.3, blue: 0.22),
        flashIn: 0.3, flashOut: 0.2
    )
}

/// Where the cut is, handed to the content: its scale and the 0…1 hold and exit progress.
struct WarCutPhase {
    let zoom: CGFloat
    let hold: Double
    /// Eased exit progress (0 until the exit cut starts).
    let out: Double
}

/// The war-film transition around full-screen content, so it never just pops on and off:
/// - In (`enter`): the arena darkens while letterbox bars slam shut from the top and the bottom,
///   then a blade of light slashes across on a diagonal and the content is revealed behind it,
///   pushed in from close and settling, with a flash on the cut.
/// - Hold: a slow push-in.
/// - Out (`exit`): a second slash on the other diagonal cuts the frame in two, the halves slide
///   apart along the cut, and the bars open back onto the arena.
/// Only shapes, offsets and opacity: no blur, shadow or offscreen pass. Reduce Motion: fades.
struct WarCutFrame<Content: View>: View {
    let cut: WarCut
    let time: Double
    let duration: Double
    let reduceMotion: Bool
    @ViewBuilder let content: (CGSize, WarCutPhase) -> Content

    var body: some View {
        let exitStart = duration - cut.exit
        // 0…1 phases (ease-out on the way in, ease-in on the way out).
        let bars = easeOut(min(1, time / cut.bars))
        let reveal = easeOut(max(0, min(1, (time - cut.bars) / (cut.enter - cut.bars))))
        let out = max(0, min(1, (time - exitStart) / cut.exit))
        let outEase = out * out
        let barsOpen = easeOut(max(0, min(1, (out - 0.45) / 0.55)))
        let hold = max(0, min(1, (time - cut.enter) / max(0.01, exitStart - cut.enter)))
        let zoom = cut.zoomFrom + (cut.zoomHold - cut.zoomFrom) * reveal + (cut.zoomEnd - cut.zoomHold) * hold

        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if reduceMotion {
                    Color.black.opacity(cut.dim * min(1, time / 0.15) * (1 - out))
                    content(size, WarCutPhase(zoom: 1, hold: 0, out: 0))
                        .opacity(min(1, time / 0.15) * (1 - out))
                } else {
                    // The arena dims behind the bars as the cut comes in, and comes back on the way out.
                    Color.black.opacity(cut.dim * bars * (1 - outEase))

                    if out == 0 {
                        // Reveal: the content behind a diagonal slash that sweeps left to right.
                        content(size, WarCutPhase(zoom: zoom, hold: hold, out: 0))
                            .clipShape(DiagonalWipe(progress: reveal, slant: cut.slant))
                        BladeLine(progress: reveal, slant: cut.slant)
                            .stroke(cut.blade.opacity(reveal > 0 && reveal < 1 ? 0.95 : 0), lineWidth: 3)
                        // Flash as the cut finishes.
                        cut.flash.opacity(cut.flashIn * flash(time - cut.enter, length: 0.16))
                    } else {
                        // Exit: cut in two along the other diagonal; the halves slide apart.
                        // Along the cut (top to bottom, unit length) and away from it (to the left).
                        let travel = cut.split * size.height * outEase
                        let n = sqrt(cut.slant * cut.slant + 1)
                        let along = CGSize(width: cut.slant / n, height: 1 / n)
                        let apart = CGSize(width: -1 / n, height: cut.slant / n)
                        let gap = 24 * outEase
                        ForEach(0..<2, id: \.self) { half in
                            // The left half slides down the cut, the right half up it.
                            let sign: CGFloat = half == 0 ? 1 : -1
                            content(size, WarCutPhase(zoom: zoom, hold: hold, out: outEase))
                                .clipShape(SplitHalf(first: half == 0, slant: cut.slant))
                                .offset(x: sign * (along.width * travel + apart.width * gap),
                                        y: sign * (along.height * travel + apart.height * gap))
                                .opacity(1 - max(0, (out - 0.7) / 0.3))
                        }
                        SplitLine(slant: cut.slant)
                            .stroke(cut.blade.opacity(0.95 * flash(time - exitStart, length: 0.18)), lineWidth: 3)
                        cut.flash.opacity(cut.flashOut * flash(time - exitStart, length: 0.12))
                    }

                    // Letterbox bars, with a thin ember line on their inner edge.
                    VStack(spacing: 0) {
                        bar(edge: .top)
                            .frame(height: size.height * cut.barHeight * bars * (1 - barsOpen))
                        Spacer(minLength: 0)
                        bar(edge: .bottom)
                            .frame(height: size.height * cut.barHeight * bars * (1 - barsOpen))
                    }
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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

/// The boss's intro art over the whole screen (see `BossCinematic`): it opens from the boss over
/// the flooded arena and burns away around the boss when it breaks out. Reduce Motion: fades.
private struct BossIntroCard: View {
    let frames: [UIImage]
    let loops: Bool
    let variant: BossVariant
    /// Seconds since the boss wave started (`BossCinematic`'s T).
    let time: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let frameStep = 0.13
    /// Looping cards: how long frame 1 (subtitle still typing) stays up before the loop starts.
    private static let loopLead = 0.3
    private static let loopStep = 0.14
    /// Ember edge of the iris and of the burn: a soft wide band and a hot thin line.
    private static let edgeWide: CGFloat = 16
    private static let edgeThin: CGFloat = 4

    /// Frame clock: starts as the art opens.
    private var frameTime: Double { max(0, time - BossCinematic.artInStart - 0.1) }

    /// One-shot: 1, 2, 3, 4, 4, 4…  Looping: 1, then 2, 3, 4, 3, 2, 3, 4… so the hover bobs smoothly.
    private var frameIndex: Int {
        let count = frames.count
        let t = frameTime
        guard loops, count > 2 else { return min(count - 1, Int(t / Self.frameStep)) }
        guard t >= Self.loopLead else { return 0 }
        let cycle = Array(1..<count) + Array((2..<count - 1).reversed())
        return cycle[Int((t - Self.loopLead) / Self.loopStep) % cycle.count]
    }

    private typealias C = BossCinematic

    var body: some View {
        let opening = C.ramp(time, C.artInStart, C.artInEnd)
        let breaking = C.ramp(time - GameEngine.bossSpawnLead, C.breakStart, C.breakEnd)
        let push = C.smooth(C.ramp(time, C.artInStart, GameEngine.bossIntroDuration))
        let zoom = C.zoomFrom + (C.holdZoom - C.zoomFrom) * CGFloat(push)
        let edge = Color(C.tint(variant).mixed(with: UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1), by: 0.65))

        GeometryReader { geo in
            let size = geo.size
            let boss = C.bossOnScreen(variant, in: size, zoom: zoom)
            // Far enough from the boss to clear every corner.
            let reach = hypot(max(boss.center.x, size.width - boss.center.x),
                              max(boss.center.y, size.height - boss.center.y)) + Self.edgeWide
            // The iris opens fast and settles; the burn starts slow on the boss and races out.
            let iris = reach * CGFloat(1 - pow(1 - opening, 3))
            let hole = reach * CGFloat(breaking * breaking)
            ZStack {
                if !frames.isEmpty {
                    Image(uiImage: frames[frameIndex])
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(zoom)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                } else {
                    Color(C.tint(variant))
                }
            }
            .modifier(Aperture(center: boss.center, iris: iris, hole: hole, reduceMotion: reduceMotion,
                               opacity: reduceMotion ? opening * (1 - breaking) : 1))
            .overlay {
                if !reduceMotion {
                    // The ember edge rides the iris on the way in and the burn on the way out.
                    let radius = breaking > 0 ? hole : iris
                    let live = breaking > 0 ? breaking < 1 : opening > 0 && opening < 1
                    if live, radius > 1 {
                        ZStack {
                            Circle().stroke(edge.opacity(0.4), lineWidth: Self.edgeWide)
                            Circle().stroke(Color(red: 1, green: 0.93, blue: 0.8).opacity(0.95), lineWidth: Self.edgeThin)
                        }
                        .frame(width: radius * 2, height: radius * 2)
                        .position(boss.center)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Shows the art inside a circle of radius `iris` and outside one of radius `hole`, both around
/// the boss (an even-odd clip, no offscreen pass). Reduce Motion: no clip, a plain opacity.
private struct Aperture: ViewModifier {
    let center: CGPoint
    let iris: CGFloat
    let hole: CGFloat
    let reduceMotion: Bool
    let opacity: Double

    func body(content: Content) -> some View {
        if reduceMotion {
            content.opacity(opacity)
        } else {
            content.clipShape(Ring(center: center, outer: iris, inner: hole), style: FillStyle(eoFill: true))
        }
    }

    private struct Ring: Shape {
        let center: CGPoint
        let outer: CGFloat
        let inner: CGFloat

        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.addEllipse(in: CGRect(x: center.x - outer, y: center.y - outer, width: outer * 2, height: outer * 2))
            if inner > 0 {
                path.addEllipse(in: CGRect(x: center.x - inner, y: center.y - inner, width: inner * 2, height: inner * 2))
            }
            return path
        }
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
