import SpriteKit

/// The fixed `SKAction`s of the per-hit effects (flares, rings, sparks, damage numbers, muzzle
/// glows, enemy hit flashes), built once and shared. `run` copies an action into the node, so a
/// shared one is safe on any number of nodes at once; what this saves is building the same
/// `sequence`/`group` tree (6–10 objects) on every hit, which was about half of `handle(_:)` with
/// the horde on screen. Same durations, curves and order as before: nothing on screen changes.
///
/// Parameters that vary per call (a ring's end size, a flare's length) are keys of a small cache;
/// the game only ever asks for a handful of each, and past `limit` entries a key is built fresh
/// instead of stored, so the cache cannot grow without bound.
enum FXActions {
    private struct Key: Hashable {
        let kind: UInt8
        let a: Double
        let b: Double
    }

    private static var cache: [Key: SKAction] = [:]
    private static let limit = 512

    private static func cached(_ kind: UInt8, _ a: Double, _ b: Double = 0, _ make: () -> SKAction) -> SKAction {
        let key = Key(kind: kind, a: a, b: b)
        if let action = cache[key] { return action }
        let action = make()
        if cache.count < limit { cache[key] = action }
        return action
    }

    /// Spinning star flash: pops to 1.1 (ease out) while turning 0.6 rad, then shrinks and fades.
    static func flare(duration: Double) -> SKAction {
        cached(0, duration) {
            let pop = SKAction.scale(to: 1.1, duration: duration * 0.35)
            pop.timingMode = .easeOut
            return .sequence([
                .group([pop, .rotate(byAngle: 0.6, duration: duration)]),
                .group([.scale(to: 0.5, duration: duration * 0.65), .fadeOut(withDuration: duration * 0.65)]),
                .removeFromParent(),
            ])
        }
    }

    /// Shockwave ring: grows to `endScale` while fading, then leaves.
    static func ring(endScale: CGFloat, duration: Double) -> SKAction {
        cached(1, Double(endScale), duration) {
            .sequence([
                .group([.scale(to: endScale, duration: duration), .fadeOut(withDuration: duration)]),
                .removeFromParent(),
            ])
        }
    }

    /// A one-shot emitter's life: waits for its last spark, then leaves.
    static func emitterLife(_ seconds: Double) -> SKAction {
        cached(2, seconds) {
            .sequence([.wait(forDuration: seconds), .removeFromParent()])
        }
    }

    static func fadeOut(_ duration: Double) -> SKAction {
        cached(3, duration) { .fadeOut(withDuration: duration) }
    }

    /// Fades out, then leaves (lightning segments).
    static func fadeAndRemove(_ duration: Double) -> SKAction {
        cached(4, duration) { .sequence([.fadeOut(withDuration: duration), .removeFromParent()]) }
    }

    /// Grows to `scale` while fading, then leaves (muzzle glow, ghosts).
    static func swellAndRemove(to scale: CGFloat, duration: Double) -> SKAction {
        cached(5, Double(scale), duration) {
            .sequence([
                .group([.scale(to: scale, duration: duration), .fadeOut(withDuration: duration)]),
                .removeFromParent(),
            ])
        }
    }

    /// The enemy's muzzle flash on its attack frame.
    static let enemyMuzzle: SKAction = .sequence([
        .group([.scale(to: 1.1, duration: 0.05), .rotate(byAngle: 0.5, duration: 0.12)]),
        .group([.scale(to: 0.6, duration: 0.08), .fadeOut(withDuration: 0.08)]),
        .removeFromParent(),
    ])

    /// Damage number styles: they differ in rise, pop and how long they hold.
    enum LabelStyle: UInt8 {
        case plain, small, critical
    }

    /// A damage number's whole life: rises `dx` sideways (whole points, −14…14) with an ease out,
    /// pops, holds and fades, then leaves.
    static func damageLabel(_ style: LabelStyle, dx: Int) -> SKAction {
        cached(6, Double(style.rawValue), Double(dx)) {
            let critical = style == .critical
            let rise = SKAction.moveBy(x: CGFloat(dx), y: critical ? 46 : 30, duration: critical ? 0.7 : 0.5)
            rise.timingMode = .easeOut
            let pop = SKAction.sequence([
                .scale(to: critical ? 1.35 : 1.1, duration: 0.07),
                .scale(to: 1, duration: 0.1),
            ])
            // Small ticks (damage over time) clear fastest, plain hits a bit sooner, crits linger.
            let hold = critical ? 0.4 : (style == .small ? 0.12 : 0.2)
            let fade = critical ? 0.3 : (style == .small ? 0.2 : 0.25)
            return .sequence([
                .group([rise, pop, .sequence([.wait(forDuration: hold), .fadeOut(withDuration: fade)])]),
                .removeFromParent(),
            ])
        }
    }
    // MARK: Enemy death (player 2026-12-22 #3 (f): weight, a body that falls)

    enum DeathFeel {
        /// The whole fall, from the killing hit to gone.
        static let duration = 0.34
        /// Throw along the hit (points) for a body of mass 1; lighter fly farther.
        static let throwDistance: CGFloat = 22
        /// Hop off the hit, then the drop under gravity (points).
        static let hop: CGFloat = 9
        static let drop: CGFloat = 34
        /// Tumble (radians) for mass 1, to the side the hit came from.
        static let tumble: CGFloat = 1.25
        /// The silhouette it darkens to.
        static let corpse = UIColor(red: 0.1, green: 0.08, blue: 0.12, alpha: 1)
    }

    private struct DeathKey: Hashable {
        let dx: Int8, dy: Int8, spin: Int8, mass: Int16
    }
    private static var deathCache: [DeathKey: SKAction] = [:]

    /// The body's fall: thrown along the hit (`dx`, `dy` unit, scene space), a hop and a drop
    /// eased like gravity, a tumble, then it shrinks out limp and fades. Relative actions only,
    /// so one cached action fits any size; keyed on the hit in 0.5 steps and on the mass
    /// (a few hundred at most).
    static func enemyDeath(dx: CGFloat, dy: CGFloat, mass: CGFloat, spin: CGFloat) -> SKAction {
        let qx = Int8(max(-2, min(2, (dx * 2).rounded())))
        let qy = Int8(max(-2, min(2, (dy * 2).rounded())))
        // Struck from the left it tumbles clockwise; straight from below it keeps the alternate side.
        let side: Int8 = qx != 0 ? (qx > 0 ? -1 : 1) : (spin >= 0 ? 1 : -1)
        let key = DeathKey(dx: qx, dy: qy, spin: side, mass: Int16((mass * 10).rounded()))
        if let action = deathCache[key] { return action }
        let f = DeathFeel.self
        let d = f.duration
        let m = max(0.5, mass)
        let push = min(36, max(6, f.throwDistance / m))
        let hx = CGFloat(qx) / 2, hy = CGFloat(qy) / 2
        let across = SKAction.moveBy(x: hx * push, y: 0, duration: d)
        across.timingMode = .easeOut
        // Up off the hit (heavier bodies barely leave), then down faster and faster.
        let lift = max(0, hy) * push * 0.5 + f.hop / m.squareRoot()
        let up = SKAction.moveBy(x: 0, y: lift, duration: d * 0.32)
        up.timingMode = .easeOut
        let down = SKAction.moveBy(x: 0, y: -(lift + f.drop + min(0, hy) * push * 0.5), duration: d * 0.68)
        down.timingMode = .easeIn
        let tumble = SKAction.rotate(byAngle: CGFloat(side) * f.tumble / m.squareRoot(), duration: d)
        tumble.timingMode = .easeOut
        // From the flattened impact frame (x 1.14, y 0.82) to limp and small.
        let limpX = SKAction.scaleX(by: 0.64 / 1.14, y: 0.72 / 0.82, duration: d - 0.05)
        limpX.timingMode = .easeIn
        let action = SKAction.group([
            across, .sequence([up, down]), tumble,
            .sequence([.wait(forDuration: 0.05), limpX]),
            .sequence([.wait(forDuration: 0.1), .fadeOut(withDuration: d - 0.1)]),
        ])
        if deathCache.count < limit { deathCache[key] = action }
        return action
    }

    /// The sprite goes from the white hit frame to a dark silhouette.
    static let corpseDarken: SKAction = .sequence([
        .wait(forDuration: 0.04),
        .colorize(with: DeathFeel.corpse, colorBlendFactor: 0.82, duration: 0.1),
    ])

    /// Leaves after `seconds`.
    static func removeAfter(_ seconds: Double) -> SKAction {
        cached(7, seconds) { .sequence([.wait(forDuration: seconds), .removeFromParent()]) }
    }
}
