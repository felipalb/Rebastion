import SpriteKit
import UIKit

/// Shared depth language of the arena. The camera looks down at the floor from the hero's side,
/// tilted, with the key light at the top left: so the floor recedes toward the top, shadows fall
/// down and to the right, and anything high above the floor is drawn bigger with its shadow
/// further away. Nothing here changes a hitbox or a sprite's size: only shadows, floor rings,
/// debris and the camera.
enum Depth {
    /// Floor plane squash: a circle lying on the floor is drawn this tall for its width.
    static let floorSquash: CGFloat = 0.42
    /// Drop shadow of a body of radius r: offset and size in r, and its darkness.
    static let shadowOffset = CGVector(dx: 0.28, dy: -0.55)
    static let shadowSize = CGSize(width: 2.3, height: 1.15)
    static let enemyShadowAlpha: CGFloat = 0.5
    static let ballShadowOffset = CGVector(dx: 0.7, dy: -1.3)
    static let ballShadowSize = CGSize(width: 2.4, height: 1.2)
    static let ballShadowAlpha: CGFloat = 0.32
    /// Background parallax: the floor art moves this fraction of the camera shake (it is "far"),
    /// and shifts against the hero by this fraction of the hero's offset from the center.
    static let shakeParallax: CGFloat = 0.45
    static let heroParallax: CGFloat = 0.03
    /// Overscan of the background so the parallax never shows an edge.
    static let overscan: CGFloat = 14

    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// A black soft ellipse (the glow texture tinted), the cheapest shadow that batches.
    static func makeShadow(radius r: CGFloat, size: CGSize = shadowSize, offset: CGVector = shadowOffset, alpha: CGFloat) -> SKSpriteNode {
        let node = SKSpriteNode(texture: SceneTextures.glow)
        node.color = .black
        node.colorBlendFactor = 1
        node.size = CGSize(width: r * size.width, height: r * size.height)
        node.position = CGPoint(x: r * offset.dx, y: r * offset.dy)
        node.alpha = alpha
        return node
    }
}

/// Volume behind the frames (hero and enemies). The art is flat, so these cheap layers give it
/// a body: a rim of key light on the top-left edge (a tinted copy of the frame drawn just behind
/// it, nudged toward the light, so only the lit edge peeks out), in-betweens that dissolve one
/// frame into the next, a contact shadow that shrinks and fades as the body lifts, a perspective
/// scale by depth (farther up the arena reads smaller), a turn foreshortening while banking and a
/// crouch before each shot. All of it is one extra sprite per character and plain transforms:
/// no effect nodes, filters or 3D renderers.
enum Volume {
    /// Rim light: offset toward the key light, in body radii (with a floor in points).
    static let rimOffset: CGFloat = 0.07
    static let rimMinOffset: CGFloat = 1.3
    static let rimAlpha: CGFloat = 0.55
    static let rimColor = UIColor(red: 0.78, green: 0.9, blue: 1, alpha: 1)
    /// The hero is drawn bigger than its body radius and wears armor that hides the body's
    /// silhouette, so its rim is measured on a larger radius and a little brighter; every armor
    /// piece carries its own rim (dimmer: metal edges read hot fast).
    static let heroRimRadius: CGFloat = 40
    static let heroRimAlpha: CGFloat = 0.62
    static let gearRimAlpha: CGFloat = 0.5
    /// On a shot the rim flares in the muzzle's color, decaying at this rate (1/s).
    static let rimFlare: CGFloat = 0.6
    static let rimFlareDecay = 7.0
    /// In-between: the old frame dissolves into the new one over this fraction of a frame (capped).
    static let blend = 0.4
    static let blendMax = 0.06
    /// Perspective by depth: scale at the top of the arena and at the defense line.
    static let farScale: CGFloat = 0.95
    static let nearScale: CGFloat = 1.02
    /// Banking also turns the body away a little: width lost per radian of bank.
    static let turnSquash: CGFloat = 0.5
    /// Wind-up crouch before a shot (squash at the end of the wind-up).
    static let crouch: CGFloat = 0.07
    /// Contact shadow: lift (points, in radii) at which it is half its size.
    static let shadowLift: CGFloat = 2.5

    /// The world-fixed top-left offset in a sprite's own space (its xScale may be mirrored).
    static func rimPosition(radius: CGFloat, xScale: CGFloat) -> CGPoint {
        let d = max(rimMinOffset, radius * rimOffset)
        return CGPoint(x: xScale >= 0 ? -d : d, y: d)
    }

    static func makeRim(for sprite: SKSpriteNode) -> SKSpriteNode {
        let rim = SKSpriteNode(color: .clear, size: sprite.size)
        rim.anchorPoint = sprite.anchorPoint
        rim.color = rimColor
        rim.colorBlendFactor = 1
        rim.blendMode = .add
        rim.alpha = rimAlpha
        rim.zPosition = -0.02
        return rim
    }
}

/// Shockwave rings lying on the floor (squashed into ellipses by the camera tilt), pooled.
final class FloorRings {
    private let layer: SKNode
    private var pool: [SKSpriteNode] = []
    private var active = 0
    private static let cap = 10

    init(layer: SKNode) {
        self.layer = layer
    }

    /// `from`/`to` are radii in points; the ring is drawn `Depth.floorSquash` as tall as wide.
    func spawn(at p: CGPoint, color: UIColor, from: CGFloat, to: CGFloat, duration: Double, alpha: CGFloat = 0.9) {
        guard active < Self.cap else { return }
        let node = pool.popLast() ?? {
            let n = SKSpriteNode(texture: SceneTextures.ring)
            n.blendMode = .add
            n.colorBlendFactor = 1
            return n
        }()
        active += 1
        node.removeAllActions()
        node.color = color
        node.position = p
        node.alpha = alpha
        // The ring texture's line sits at `ringRadiusRatio` of its half side.
        let side = 2 / SceneTextures.ringRadiusRatio
        node.size = CGSize(width: side, height: side)
        node.xScale = from
        node.yScale = from * Depth.floorSquash
        layer.addChild(node)
        let grow = SKAction.customAction(withDuration: duration) { node, t in
            let k = 1 - pow(1 - t / CGFloat(duration), 3)
            let r = from + (to - from) * k
            node.xScale = r
            node.yScale = r * Depth.floorSquash
        }
        let fade = SKAction.fadeOut(withDuration: duration)
        fade.timingMode = .easeIn
        node.run(.sequence([.group([grow, fade]), .run { [weak self, weak node] in
            guard let self, let node else { return }
            node.removeFromParent()
            self.active -= 1
            if self.pool.count < Self.cap { self.pool.append(node) }
        }]))
    }
}

/// Debris with volume: flat chips that tumble (they narrow to their edge and flip between a lit
/// and a shaded face), fly out over the floor in an arc and land with a shadow under them.
/// Pooled, with a cap that drops when the field is busy; drawn under balls and shots.
final class DepthShards {
    private struct Shard {
        let node: SKSpriteNode
        let shadow: SKSpriteNode
        var floor: CGPoint
        var velocity: CGVector
        var height: CGFloat
        var lift: CGFloat
        var spin: CGFloat
        var phase: CGFloat
        var turn: CGFloat
        var size: CGFloat
        var age: Double
        let life: Double
        let color: UIColor
    }

    private let layer: SKNode
    private var shards: [Shard] = []
    private var pool: [(SKSpriteNode, SKSpriteNode)] = []
    static let cap = 44
    /// Gravity pulling chips back to the floor (pt/s²) and their bounce damping.
    private static let gravity: CGFloat = 900
    private static let bounce: CGFloat = 0.32
    private static let drag: CGFloat = 2.2

    var count: Int { shards.count }

    init(layer: SKNode) {
        self.layer = layer
    }

    /// Throws `count` chips out of `p`. `power` scales speed and height (1 = an enemy pop).
    func spawn(at p: CGPoint, color: UIColor, count: Int, size: CGFloat, power: CGFloat = 1, cap: Int = DepthShards.cap) {
        let room = min(count, max(0, cap - shards.count))
        guard room > 0 else { return }
        for i in 0..<room {
            let (node, shadow) = pool.popLast() ?? Self.makeNodes()
            let angle = CGFloat(i) / CGFloat(room) * 2 * .pi + .random(in: -0.4...0.4)
            let speed = CGFloat.random(in: 90...210) * power
            let s = size * .random(in: 0.65...1.25)
            node.size = CGSize(width: s, height: s * 0.8)
            node.alpha = 1
            shadow.size = CGSize(width: s * 1.1, height: s * 0.5)
            shadow.alpha = 0.35
            layer.addChild(shadow)
            layer.addChild(node)
            shards.append(Shard(
                node: node, shadow: shadow, floor: p,
                velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed * Depth.floorSquash),
                height: 4, lift: CGFloat.random(in: 220...380) * power,
                spin: .random(in: -14...14), phase: .random(in: 0...(2 * .pi)),
                turn: .random(in: 8...16) * (Bool.random() ? 1 : -1), size: s,
                age: 0, life: .random(in: 0.55...0.85) * Double(0.8 + 0.2 * power), color: color
            ))
        }
    }

    func update(_ dt: Double) {
        guard !shards.isEmpty else { return }
        let t = CGFloat(dt)
        var i = 0
        while i < shards.count {
            var s = shards[i]
            s.age += dt
            if s.age >= s.life {
                s.node.removeFromParent()
                s.shadow.removeFromParent()
                if pool.count < Self.cap { pool.append((s.node, s.shadow)) }
                shards.swapAt(i, shards.count - 1)
                shards.removeLast()
                continue
            }
            s.floor.x += s.velocity.dx * t
            s.floor.y += s.velocity.dy * t
            let damp = max(0, 1 - Self.drag * t)
            s.velocity.dx *= damp
            s.velocity.dy *= damp
            s.lift -= Self.gravity * t
            s.height += s.lift * t
            if s.height < 0 {
                s.height = 0
                s.lift = -s.lift * Self.bounce
                s.turn *= 0.5
                s.spin *= 0.5
            }
            s.phase += s.turn * t
            // Up off the floor reads as up the screen and a touch bigger (nearer the camera).
            s.node.position = CGPoint(x: s.floor.x, y: s.floor.y + s.height)
            s.node.zRotation += s.spin * t
            let face = cos(s.phase)
            let grow = 1 + s.height / 260
            s.node.xScale = max(0.12, abs(face)) * grow
            s.node.yScale = grow
            // Lit face toward the key light, shaded back face as it turns.
            s.node.color = face > 0 ? s.color.mixed(with: .white, by: 0.35 * face) : s.color.mixed(with: .black, by: 0.55 * -face)
            let fade = CGFloat(max(0, min(1, (s.life - s.age) / 0.2)))
            s.node.alpha = fade
            s.shadow.position = CGPoint(x: s.floor.x + 3 + s.height * 0.12, y: s.floor.y - 3)
            s.shadow.alpha = 0.35 * fade / (1 + s.height / 80)
            shards[i] = s
            i += 1
        }
    }

    func clear() {
        for s in shards {
            s.node.removeFromParent()
            s.shadow.removeFromParent()
        }
        shards.removeAll()
    }

    private static func makeNodes() -> (SKSpriteNode, SKSpriteNode) {
        let node = SKSpriteNode(texture: chipTexture)
        node.colorBlendFactor = 1
        let shadow = SKSpriteNode(texture: SceneTextures.glow)
        shadow.color = .black
        shadow.colorBlendFactor = 1
        shadow.zPosition = -0.05
        return (node, shadow)
    }

    /// A beveled chip: bright upper-left edge, dark lower-right edge, so it reads as a solid piece.
    private static let chipTexture: SKTexture = {
        let size = CGSize(width: 24, height: 24)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 3, y: 9))
            path.addLine(to: CGPoint(x: 12, y: 2))
            path.addLine(to: CGPoint(x: 22, y: 8))
            path.addLine(to: CGPoint(x: 18, y: 21))
            path.addLine(to: CGPoint(x: 6, y: 20))
            path.close()
            cg.saveGState()
            path.addClip()
            let colors = [UIColor(white: 1, alpha: 1).cgColor, UIColor(white: 0.62, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawLinearGradient(gradient, start: CGPoint(x: 4, y: 3), end: CGPoint(x: 20, y: 21), options: [])
            cg.restoreGState()
            UIColor(white: 0.35, alpha: 1).setStroke()
            path.lineWidth = 1.5
            path.stroke()
            let rim = UIBezierPath()
            rim.move(to: CGPoint(x: 4, y: 9))
            rim.addLine(to: CGPoint(x: 12, y: 3))
            rim.addLine(to: CGPoint(x: 21, y: 8))
            UIColor.white.setStroke()
            rim.lineWidth = 1.5
            rim.stroke()
        }
        return SKTexture(image: image)
    }()
}
