import SpriteKit
import UIKit

/// The ultimate as a MOMENT (player 2026-12-22 #3 (d): "muito pouco presente"). Every one of the
/// eight ultimates goes off through the same beat, and then its own blast (`GameScene.ultimateBlast`):
/// 1. The world holds its breath: a short freeze (`GameScene.hitStop`) and a slow-motion tail.
/// 2. The arena's floor and backdrop drop into shadow (one black sprite over the background and
///    under every character, shot and ball, so nothing that matters is ever darker), and come
///    back up as the blast clears.
/// 3. A column of light in the ultimate's color bursts up from the hero into the sky, behind
///    everything, and a shockwave runs out along the floor both ways from the hero's feet.
/// No frame, bars or glow on the edges of the screen (player 2026-12-21 #2 (b)).
/// Cheap: four sprites built once, actions cached by size; nothing new per ultimate but the
/// blast's own sparks.
@MainActor
final class UltimateMoment {
    enum Feel {
        /// Freeze, then 0.35× slow motion for this long after it (scene `slowMotion`).
        static let freeze = 0.12
        static let slowTail = 0.3
        /// The shadow over the arena: in fast, held through the blast, back up slowly.
        static let dimAlpha: CGFloat = 0.55
        static let dimIn = 0.05
        static let dimHold = 0.22
        static let dimOut = 0.6
        /// The column of light: width, how far it opens past it, and its life.
        static let pillarWidth: CGFloat = 96
        static let pillarFlare: CGFloat = 1.5
        static let pillarOpen = 0.09
        static let pillarHold = 0.14
        static let pillarClose = 0.42
        /// The floor shockwave: flattened ring (height / width) running out past the walls.
        static let waveFlatten: CGFloat = 0.16
        static let waveTime = 0.55
        /// Light pool on the floor under the hero.
        static let poolWidth: CGFloat = 260
        static let poolTime = 0.7
    }

    /// Drop it right over the background and the floor art (z 0.42: above the floor and the boss
    /// flood, under the floor effects, enemies, balls, shots and the hero).
    static let dimZ: CGFloat = 0.42
    static let lightZ: CGFloat = 0.45

    let root = SKNode()
    private let dim = SKSpriteNode(color: .black, size: CGSize(width: 10, height: 10))
    private let pillar = SKSpriteNode(texture: UltimateMoment.beamTexture)
    private let core = SKSpriteNode(texture: UltimateMoment.beamTexture)
    private let pool = SKSpriteNode(texture: SceneTextures.glow)
    private let waves: [SKSpriteNode] = (0..<2).map { _ in SKSpriteNode(texture: SceneTextures.ring) }

    init() {
        dim.anchorPoint = .zero
        dim.alpha = 0
        dim.isHidden = true
        dim.zPosition = Self.dimZ
        root.addChild(dim)
        for (node, z) in [(pillar, Self.lightZ), (core, Self.lightZ + 0.01), (pool, Self.lightZ + 0.02)] {
            node.blendMode = .add
            node.colorBlendFactor = 1
            node.alpha = 0
            node.isHidden = true
            node.zPosition = z
            root.addChild(node)
        }
        pillar.anchorPoint = CGPoint(x: 0.5, y: 0)
        core.anchorPoint = CGPoint(x: 0.5, y: 0)
        core.color = .white
        for wave in waves {
            wave.blendMode = .add
            wave.colorBlendFactor = 1
            wave.alpha = 0
            wave.isHidden = true
            wave.zPosition = Self.lightZ + 0.03
            root.addChild(wave)
        }
    }

    /// `foot` is the hero's feet on the floor (scene space), `arena` the scene size.
    func fire(tint: UIColor, foot: CGPoint, arena: CGSize, reduceMotion: Bool) {
        let o: CGFloat = 60
        dim.size = CGSize(width: arena.width + 2 * o, height: arena.height + 2 * o)
        dim.position = CGPoint(x: -o, y: -o)
        play(dim, Self.dimAction)

        // The light reads in the ultimate's color, pulled a little toward white so dark tints
        // (Singularidade, Estase) still glow.
        let light = tint.mixed(with: .white, by: 0.25)
        let height = arena.height - foot.y + o
        pillar.color = light
        pillar.position = foot
        pillar.size = CGSize(width: Feel.pillarWidth, height: height)
        core.position = foot
        core.size = CGSize(width: Feel.pillarWidth * 0.3, height: height)
        pool.color = light
        pool.position = foot
        pool.size = CGSize(width: Feel.poolWidth, height: Feel.poolWidth * 0.22)
        if reduceMotion {
            // No burst of light: only the shadow and a soft glow at the feet.
            play(pool, Self.poolAction)
            return
        }
        play(pillar, Self.pillarAction(peak: 0.9))
        play(core, Self.pillarAction(peak: 1))
        play(pool, Self.poolAction)

        // Shockwave along the floor, the tint first and a white one inside it.
        let reach = max(arena.width - foot.x, foot.x) * 2.3
        let side = 20 / SceneTextures.ringRadiusRatio
        for (i, wave) in waves.enumerated() {
            wave.size = CGSize(width: side, height: side)
            wave.color = i == 0 ? light : .white
            wave.position = CGPoint(x: foot.x, y: foot.y + 2)
            play(wave, Self.waveAction(endWidth: reach * (i == 0 ? 1 : 0.7) / side, delay: i == 0 ? 0 : 0.05))
        }
    }

    /// Hides everything (new run, menu).
    func reset() {
        for node in [dim, pillar, core, pool] + waves {
            node.removeAllActions()
            node.alpha = 0
            node.isHidden = true
        }
    }

    private func play(_ node: SKSpriteNode, _ action: SKAction) {
        node.removeAllActions()
        node.isHidden = false
        node.run(action)
    }

    // MARK: Actions (shared; built once, or once per rounded size)

    private static let hide = SKAction.hide()

    private static let dimAction: SKAction = {
        let fall = SKAction.fadeAlpha(to: Feel.dimAlpha, duration: Feel.dimIn)
        fall.timingMode = .easeOut
        let rise = SKAction.fadeAlpha(to: 0, duration: Feel.dimOut)
        rise.timingMode = .easeIn
        return .sequence([fall, .wait(forDuration: Feel.dimHold), rise, hide])
    }()

    private static let poolAction: SKAction = {
        let pop = SKAction.group([.fadeAlpha(to: 0.85, duration: 0.06), .scale(to: 1.25, duration: 0.06)])
        let spread = SKAction.group([.fadeAlpha(to: 0, duration: Feel.poolTime), .scale(to: 1.8, duration: Feel.poolTime)])
        spread.timingMode = .easeOut
        return .sequence([.scale(to: 0.6, duration: 0), pop, spread, hide])
    }()

    private static var pillarCache: [Int: SKAction] = [:]

    /// The column bursts open wide and bright, holds, and pinches shut as it fades.
    private static func pillarAction(peak: CGFloat) -> SKAction {
        let key = Int(peak * 100)
        if let action = pillarCache[key] { return action }
        let open = SKAction.group([
            .fadeAlpha(to: peak, duration: Feel.pillarOpen * 0.5),
            .scaleX(to: Feel.pillarFlare, duration: Feel.pillarOpen),
            .scaleY(to: 1, duration: Feel.pillarOpen),
        ])
        open.timingMode = .easeOut
        let settle = SKAction.scaleX(to: 1, duration: Feel.pillarHold)
        settle.timingMode = .easeInEaseOut
        let close = SKAction.group([.scaleX(to: 0.05, duration: Feel.pillarClose), .fadeAlpha(to: 0, duration: Feel.pillarClose)])
        close.timingMode = .easeIn
        let action = SKAction.sequence([
            .group([.scaleX(to: 0.2, duration: 0), .scaleY(to: 0.35, duration: 0), .fadeAlpha(to: 0, duration: 0)]),
            open, settle, close, hide,
        ])
        pillarCache[key] = action
        return action
    }

    private static var waveCache: [Int: SKAction] = [:]

    private static func waveAction(endWidth: CGFloat, delay: Double) -> SKAction {
        let key = Int(endWidth.rounded()) * 10 + Int(delay * 100)
        if let action = waveCache[key] { return action }
        let grow = SKAction.group([
            .scaleX(to: endWidth, duration: Feel.waveTime),
            .scaleY(to: endWidth * Feel.waveFlatten, duration: Feel.waveTime),
        ])
        grow.timingMode = .easeOut
        let fade = SKAction.sequence([.fadeAlpha(to: 0.9, duration: 0.04), .fadeAlpha(to: 0, duration: Feel.waveTime - 0.04)])
        let action = SKAction.sequence([
            .group([.scaleX(to: 1.5, duration: 0), .scaleY(to: 1.5 * Feel.waveFlatten, duration: 0), .fadeAlpha(to: 0, duration: 0)]),
            .wait(forDuration: delay),
            .group([grow, fade]),
            hide,
        ])
        if waveCache.count < 64 { waveCache[key] = action }
        return action
    }

    // MARK: Texture

    /// A soft vertical beam: white across a bell-shaped width, brightest at the foot and fading
    /// out toward the top. Drawn once.
    static let beamTexture: SKTexture = {
        let size = CGSize(width: 64, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            // Across: bell-shaped.
            let across = CGGradient(colorsSpace: space, colors: [
                UIColor(white: 1, alpha: 0).cgColor,
                UIColor(white: 1, alpha: 0.35).cgColor,
                UIColor(white: 1, alpha: 1).cgColor,
                UIColor(white: 1, alpha: 0.35).cgColor,
                UIColor(white: 1, alpha: 0).cgColor,
            ] as CFArray, locations: [0, 0.28, 0.5, 0.72, 1])!
            cg.drawLinearGradient(across, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
            // Up: fade it out toward the top (UIKit y is down: the foot is the bottom row).
            cg.setBlendMode(.destinationIn)
            let up = CGGradient(colorsSpace: space, colors: [
                UIColor(white: 1, alpha: 0).cgColor,
                UIColor(white: 1, alpha: 0.45).cgColor,
                UIColor(white: 1, alpha: 1).cgColor,
            ] as CFArray, locations: [0, 0.55, 1])!
            cg.drawLinearGradient(up, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        return SKTexture(image: image)
    }()
}
