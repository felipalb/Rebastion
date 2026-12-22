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
            preload.frames = frames
        }
    }

    static func releaseSpell() {
        spell = nil
        preload.frames = []
    }

    /// Decoded FÚRIA TOTAL frames still waiting for their first trip to the GPU. The card's first
    /// frame used to stall ~60 ms on that upload (the main thread idle, waiting on the render),
    /// so `SpellPreloadLayer` draws them invisibly, one per beat, as soon as they are decoded:
    /// that lands during the boss's entrance glide, when nothing is fighting yet.
    @Observable
    final class Preload {
        var frames: [UIImage] = []
    }

    static let preload = Preload()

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

/// The boss wave's opening as one continuous piece, on the engine's real clock (player feedback
/// 2026-12-21 #2 (d)). `T` is `GameEngine.bossOpeningElapsed`, the time since
/// `.waveStarted(isBoss: true)`: the intro (0…`bossIntroDuration`), the short run to the spawn
/// at `bossSpawnLead`, then `bossSpawnLead` + the entrance, up to `.bossArrived`.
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

    // Alive (player 2026-12-22 #3 (e): "mais animada e mais conectada com o frame da intro").
    /// A handheld camera on the art while it is up: drift (points) and roll (degrees), fading
    /// out over the last `liveFade` s before the spawn so the boss is exactly where the scene
    /// picks it up when it breaks out.
    static let drift: CGFloat = 7
    static let roll: Double = 0.55
    static let liveFade = 0.45
    /// Each new frame of a one-shot card lands like a cut on a beat: a zoom kick on the boss
    /// that dies out in `kickDecay` s; the last frame (the boss's climax) hits harder.
    static let frameKick: CGFloat = 0.022
    static let lastFrameKick: CGFloat = 0.05
    static let kickDecay = 0.07
    /// Break-out: the art jolts as the boss tears out (points, dying in `joltDecay` s) and then
    /// rushes past the camera around the boss while it burns, so the eye goes THROUGH the
    /// intro into the arena instead of watching it fade.
    static let jolt: CGFloat = 7
    static let joltDecay = 0.09
    static let pushThrough: CGFloat = 0.3

    /// The burn around the boss as it breaks out, on a full-screen container of `size` (points,
    /// y down): its center and radius. Shared by the art (the hole) and the scene (the embers
    /// thrown off the burning edge into the arena).
    static func burn(_ variant: BossVariant, in size: CGSize, entrance: Double) -> (center: CGPoint, radius: CGFloat, progress: Double) {
        let boss = bossOnScreen(variant, in: size, zoom: holdZoom)
        let reach = hypot(max(boss.center.x, size.width - boss.center.x),
                          max(boss.center.y, size.height - boss.center.y)) + EmberEdge.wide
        let breaking = ramp(entrance, breakStart, breakEnd)
        return (boss.center, reach * CGFloat(breaking * breaking), breaking)
    }

    /// Which color floods the arena in the boss opening and in FÚRIA TOTAL. Still with the
    /// player: each boss's own intro color (`.perBoss`) or the same war red for all (`.warRed`).
    /// Change only this line.
    static let tintMode: TintMode = .perBoss
    enum TintMode { case perBoss, warRed }
    static let warRed = UIColor(red: 0.6, green: 0.04, blue: 0.03, alpha: 1)

    /// The color that becomes the arena's while the boss comes in (and in FÚRIA TOTAL).
    static func tint(_ variant: BossVariant) -> UIColor {
        tintMode == .warRed ? warRed : introTint(variant)
    }

    /// The intro art's own background color.
    static func introTint(_ variant: BossVariant) -> UIColor {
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
        // Checked on video (cycle 4): the sprite's chest jewel came out ~27 pt under the art's.
        case .seraph: (CGPoint(x: 0.5, y: 0.325), 0.33)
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

    /// The ember edge of the iris and of the burn: the tint pulled toward a hot white.
    static func ember(_ variant: BossVariant) -> Color {
        Color(tint(variant).mixed(with: UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1), by: 0.65))
    }
}

/// FÚRIA TOTAL in the boss opening's language (player: no cut in half). `T` is
/// `spellCutInElapsed` (0…`GameEngine.spellCutInDuration` = 1.1 s, the fight frozen), then the
/// scene's own clock while the color drains.
/// 1. The arena floods with the boss's color from the top (`GameScene.syncFuryFlood`).
/// 2. The card opens from the boss (an iris with an ember edge) and pushes in.
/// 3. It burns away from the boss in a growing ring, giving the arena back.
/// 4. The color drains up out of the arena as the fight resumes.
@MainActor
enum FuryCinematic {
    static let floodEnd = 0.24
    static let artInStart = 0.1
    static let artInEnd = 0.42
    static let zoomEnd: CGFloat = 1.06
    static let burnStart = 0.76
    static let burnEnd = GameEngine.spellCutInDuration
    static let drainStart = 0.86
    static let drainEnd = 1.75
    /// The boss on screen (window points), set by the scene when the card starts.
    static var focus: CGPoint?
}

/// Reads the engine's opening clock on its own, so only this layer redraws during the opening.
/// `bossOpeningElapsed` runs from `.waveStarted(isBoss: true)` to `.bossArrived` with no gap
/// (the intro, the 0.1 s before the spawn, then `bossSpawnLead` + the entrance), so the art never
/// has to hold a remembered state.
struct BossIntroLayer: View {
    let engine: GameEngine

    var body: some View {
        // Nothing to draw while the arena floods (the scene does it), nor once the art has
        // burned away around the boss.
        if let time = engine.bossOpeningElapsed, time >= BossCinematic.artInStart,
           time < GameEngine.bossSpawnLead + BossCinematic.breakEnd {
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
        } else {
            SpellPreloadLayer(preload: BossIntroArt.preload)
        }
    }
}

/// Draws the decoded FÚRIA TOTAL frames once each, invisibly and at full screen size (the size
/// the card draws them at), one frame image per `beat`, so each upload costs its own frame
/// instead of all of them landing on the card's first frame. Then it lets them go.
private struct SpellPreloadLayer: View {
    let preload: BossIntroArt.Preload
    @State private var index = 0

    private static let beat = Duration.milliseconds(120)

    var body: some View {
        let frames = preload.frames
        if !frames.isEmpty {
            Image(uiImage: frames[min(index, frames.count - 1)])
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
                .opacity(0.001)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task(id: frames.count) {
                    for next in frames.indices {
                        index = next
                        try? await Task.sleep(for: Self.beat)
                    }
                    guard !Task.isCancelled else { return }
                    index = 0
                    preload.frames = []
                }
        }
    }
}

/// FÚRIA TOTAL (see `FuryCinematic`): the boss's spell frames (`<base>_SpellIntro_0N`) or, for a
/// boss without them, a black band with the attack's name over the flood color. Reduce Motion:
/// plain fades.
private struct SpellCutInCard: View {
    let variant: BossVariant
    let time: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let frameStep = 0.11
    private typealias F = FuryCinematic
    private typealias C = BossCinematic

    /// Decoded in the background after the boss intro (`BossIntroArt.prepareSpell`).
    private var frames: [UIImage] { BossIntroArt.spellFrames(for: variant) }

    var body: some View {
        let frames = frames
        let opening = C.ramp(time, F.artInStart, F.artInEnd)
        let burning = C.ramp(time, F.burnStart, F.burnEnd)
        let push = C.smooth(C.ramp(time, F.artInStart, F.burnEnd))
        let zoom = 1 + (F.zoomEnd - 1) * CGFloat(push)
        let frameTime = max(0, time - F.artInStart)

        GeometryReader { geo in
            let size = geo.size
            let origin = geo.frame(in: .global).origin
            let center = F.focus.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
                ?? CGPoint(x: size.width / 2, y: size.height * 0.3)
            let reach = hypot(max(center.x, size.width - center.x), max(center.y, size.height - center.y)) + EmberEdge.wide
            let iris = reach * CGFloat(1 - pow(1 - opening, 3))
            let hole = reach * CGFloat(burning * burning)
            ZStack {
                if !frames.isEmpty {
                    Image(uiImage: frames[min(frames.count - 1, Int(frameTime / Self.frameStep) % frames.count)])
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(zoom)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                } else {
                    Color(C.tint(variant)).overlay(Color.black.opacity(0.35))
                    band(drift: push)
                        .scaleEffect(zoom)
                        .frame(width: size.width, height: size.height)
                }
            }
            .modifier(Aperture(center: center, iris: iris, hole: hole, reduceMotion: reduceMotion,
                               opacity: reduceMotion ? opening * (1 - burning) : 1))
            .overlay {
                if !reduceMotion {
                    EmberEdge(center: center, opening: opening, burning: burning, iris: iris, hole: hole,
                              color: C.ember(variant))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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

/// The hot edge that rides the iris on the way in and the burn on the way out: a soft wide band
/// in the ember color and a thin near-white line. Two strokes, no blur.
struct EmberEdge: View {
    static let wide: CGFloat = 16
    static let thin: CGFloat = 4

    let center: CGPoint
    /// 0…1 progress of the iris and of the burn.
    let opening: Double
    let burning: Double
    let iris: CGFloat
    let hole: CGFloat
    let color: Color

    var body: some View {
        let radius = burning > 0 ? hole : iris
        let live = burning > 0 ? burning < 1 : opening > 0 && opening < 1
        if live, radius > 1 {
            ZStack {
                Circle().stroke(color.opacity(0.4), lineWidth: Self.wide)
                Circle().stroke(Color(red: 1, green: 0.93, blue: 0.8).opacity(0.95), lineWidth: Self.thin)
            }
            .frame(width: radius * 2, height: radius * 2)
            .position(center)
        }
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

    /// The zoom kick of the newest frame (one-shot cards; a looping card only kicks on its
    /// first change, out of the typed subtitle): 0 when none.
    private var frameKick: CGFloat {
        let count = frames.count
        guard count > 1 else { return 0 }
        let t = frameTime
        let since: Double, strength: CGFloat
        if loops {
            guard t >= Self.loopLead else { return 0 }
            since = t - Self.loopLead
            strength = C.frameKick
        } else {
            let index = Int(t / Self.frameStep)
            guard index >= 1, index <= count - 1 else { return 0 }
            since = t - Double(index) * Self.frameStep
            strength = index == count - 1 ? C.lastFrameKick : C.frameKick
        }
        return strength * CGFloat(exp(-since / C.kickDecay))
    }

    var body: some View {
        let opening = C.ramp(time, C.artInStart, C.artInEnd)
        let entrance = time - GameEngine.bossSpawnLead
        let breaking = C.ramp(entrance, C.breakStart, C.breakEnd)
        let push = C.smooth(C.ramp(time, C.artInStart, GameEngine.bossIntroDuration))
        let zoom = C.zoomFrom + (C.holdZoom - C.zoomFrom) * CGFloat(push)
        // Alive while it is up: the handheld drift and the frame kicks, gone by the spawn.
        let live = reduceMotion ? 0 : CGFloat(C.smooth(opening)
            * (1 - C.smooth(C.ramp(time, GameEngine.bossSpawnLead - C.liveFade, GameEngine.bossSpawnLead))))
        let drift = CGSize(width: live * C.drift * CGFloat(sin(time * 1.7)),
                           height: live * C.drift * 0.6 * CGFloat(sin(time * 1.13 + 1)))
        let roll = Double(live) * C.roll * sin(time * 0.9)
        // The break-out: a jolt as it tears, then the art rushes past the camera as it burns.
        let sinceBreak = entrance - C.breakStart
        let jolt = reduceMotion || sinceBreak < 0 ? 0
            : C.jolt * CGFloat(exp(-sinceBreak / C.joltDecay) * sin(sinceBreak * 95))
        let through = reduceMotion ? 1 : 1 + C.pushThrough * CGFloat(breaking * breaking)
        let kick = reduceMotion ? 0 : frameKick * live

        GeometryReader { geo in
            let size = geo.size
            let boss = C.bossOnScreen(variant, in: size, zoom: zoom)
            let focus = UnitPoint(x: boss.center.x / max(1, size.width), y: boss.center.y / max(1, size.height))
            // Far enough from the boss to clear every corner.
            let reach = hypot(max(boss.center.x, size.width - boss.center.x),
                              max(boss.center.y, size.height - boss.center.y)) + EmberEdge.wide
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
                        // Kicks and the rush through it pivot on the boss, so the boss holds still.
                        .scaleEffect((1 + kick) * through, anchor: focus)
                        .rotationEffect(.degrees(roll), anchor: focus)
                        .offset(x: drift.width + jolt, y: drift.height - jolt * 0.6)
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
                    EmberEdge(center: boss.center, opening: opening, burning: breaking, iris: iris, hole: hole,
                              color: C.ember(variant))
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
