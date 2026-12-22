import CoreGraphics

/// A damped spring on one value: kicks give it speed, and it settles back on its target with a
/// little overshoot, which is what makes a body read as having mass. Semi-implicit Euler with
/// sub-steps, so it stays stable at 30 fps.
struct MotionSpring {
    var value: CGFloat = 0
    var speed: CGFloat = 0
    /// Oscillations per second and damping ratio (1 = no overshoot).
    let frequency: CGFloat
    let damping: CGFloat

    init(frequency: CGFloat, damping: CGFloat) {
        self.frequency = frequency
        self.damping = damping
    }

    private var omega: CGFloat { 2 * .pi * frequency }

    /// Kicks the spring so its first swing peaks about `peak` away from where it is.
    mutating func punch(_ peak: CGFloat) {
        speed += peak * omega
    }

    mutating func step(toward target: CGFloat, dt: Double) {
        guard dt > 0 else { return }
        let w = omega
        var left = CGFloat(dt)
        while left > 0 {
            let h = min(left, 1.0 / 120)
            let accel = -w * w * (value - target) - 2 * damping * w * speed
            speed += accel * h
            value += speed * h
            left -= h
        }
    }

    mutating func reset() {
        value = 0
        speed = 0
    }
}

/// The hero's body on top of its frames (player feedback 2026-12-21 #2 (c): "realism in the
/// strikes and the movement", not a doubled sprite). Everything here is a transform of the one
/// sprite: no copies, no outlines.
/// - Shot: the body is shoved back along the line of fire, compresses and tips away from the
///   shot, then springs forward past rest into the next one (the follow-through is the next
///   shot's anticipation).
/// - Steps: footfalls with a dip, a little compression and a weight shift from foot to foot,
///   faster as the hero runs faster.
/// - Lean: into the acceleration (a hard start tips the body forward, a stop throws it back)
///   on a spring, so turns and stops overshoot and settle.
/// - Hit: one frame of white, then the coral fade, a short tremor that dies out, a knock down and
///   a tilt.
struct HeroMotion {
    enum Feel {
        /// Recoil spring (points): fast, a touch of overshoot.
        static let recoilFrequency: CGFloat = 6.5
        static let recoilDamping: CGFloat = 0.5
        /// Squash spring (+ = wider and shorter).
        static let squashFrequency: CGFloat = 5
        static let squashDamping: CGFloat = 0.45
        /// Lean spring (radians).
        static let tiltFrequency: CGFloat = 3.2
        static let tiltDamping: CGFloat = 0.42
        /// Lean from speed (rad per pt/s) and from acceleration (rad per pt/s²), and its cap.
        static let leanBySpeed: CGFloat = 0.12 / 220
        static let leanByAccel: CGFloat = 0.1 / 2400
        static let maxLean: CGFloat = 0.22
        /// Shot: shove back (points), compression and tip away from the shot (radians).
        static let shotShove: CGFloat = 5.5
        static let shotSquash: CGFloat = 0.07
        static let shotTip: CGFloat = 0.09
        /// Steps per second at a walk and at full run, the speed of full run, the dip (points)
        /// and the compression of each footfall, and the sideways weight shift (radians).
        static let stepRate: ClosedRange<Double> = 3.2...7
        static let runSpeed: CGFloat = 420
        static let stepDip: CGFloat = 1.6
        static let stepSquash: CGFloat = 0.03
        static let stepShift: CGFloat = 0.025
        /// Hit: white frame, coral fade, tremor amplitude (points) and length (s).
        static let hurtWhite = 0.05
        static let hurtFade = 0.35
        static let tremor: CGFloat = 3.5
        static let tremorTime = 0.28
        static let hurtTip: CGFloat = 0.2
    }

    private var recoilX = MotionSpring(frequency: Feel.recoilFrequency, damping: Feel.recoilDamping)
    private var recoilY = MotionSpring(frequency: Feel.recoilFrequency, damping: Feel.recoilDamping)
    private var squashSpring = MotionSpring(frequency: Feel.squashFrequency, damping: Feel.squashDamping)
    private var tiltSpring = MotionSpring(frequency: Feel.tiltFrequency, damping: Feel.tiltDamping)
    private var lastVelocity: CGFloat?
    private var accel: CGFloat = 0
    private var stepPhase = 0.0
    private var stepSide: CGFloat = 1
    /// Seconds since the last hit (large when none).
    private(set) var sinceHurt = 10.0

    /// Offset of the body (points, scene space, y up).
    var offset: CGVector { CGVector(dx: recoilX.value + tremor, dy: recoilY.value) }
    var squash: CGFloat { squashSpring.value }
    var tilt: CGFloat { tiltSpring.value }

    /// 0…1 coral tint left from the last hit, and whether the white impact frame is up.
    var hurtTint: CGFloat {
        sinceHurt < Feel.hurtFade ? CGFloat(1 - sinceHurt / Feel.hurtFade) : 0
    }
    var hurtWhite: Bool { sinceHurt < Feel.hurtWhite }

    private var tremor: CGFloat {
        guard sinceHurt < Feel.tremorTime else { return 0 }
        let left = CGFloat(1 - sinceHurt / Feel.tremorTime)
        return Feel.tremor * left * left * CGFloat(sin(sinceHurt * 95))
    }

    /// `velocity` is the hero's smoothed horizontal speed (pt/s, + = right). `grounded` is false
    /// while a pose plants the feet (the surprised beat, the hit), so no steps are taken.
    mutating func update(dt: Double, velocity: CGFloat, grounded: Bool) {
        guard dt > 0 else { return }
        sinceHurt += dt
        if let last = lastVelocity {
            let instant = (velocity - last) / CGFloat(dt)
            accel += (instant - accel) * CGFloat(min(1, dt * 10))
        }
        lastVelocity = velocity

        // Footfalls: each one dips and compresses the body and shifts the weight to that foot.
        let speed = abs(velocity)
        if grounded, speed > 60 {
            let run = Double(min(1, speed / Feel.runSpeed))
            stepPhase += dt * (Feel.stepRate.lowerBound + (Feel.stepRate.upperBound - Feel.stepRate.lowerBound) * run)
            if stepPhase >= 1 {
                stepPhase -= 1
                stepSide = -stepSide
                let weight = CGFloat(0.6 + 0.4 * run)
                recoilY.punch(-Feel.stepDip * weight)
                squashSpring.punch(Feel.stepSquash * weight)
                tiltSpring.punch(Feel.stepShift * stepSide * weight)
            }
        } else {
            stepPhase = 0.5
        }

        let lean = -(velocity * Feel.leanBySpeed + accel * Feel.leanByAccel)
        tiltSpring.step(toward: max(-Feel.maxLean, min(Feel.maxLean, lean)), dt: dt)
        recoilX.step(toward: 0, dt: dt)
        recoilY.step(toward: 0, dt: dt)
        squashSpring.step(toward: 0, dt: dt)
    }

    /// A launch along `direction` (unit vector, scene space).
    mutating func shot(direction: CGVector) {
        recoilX.punch(-direction.dx * Feel.shotShove)
        recoilY.punch(-direction.dy * Feel.shotShove)
        squashSpring.punch(Feel.shotSquash)
        // Tip away from the shot's sideways component.
        tiltSpring.punch(direction.dx * Feel.shotTip)
    }

    /// Compression (+) or stretch (−) with a spring rebound.
    mutating func squash(_ amount: CGFloat) {
        squashSpring.punch(amount)
    }

    /// Shoves the body by about `offset` points.
    mutating func shove(_ offset: CGVector) {
        recoilX.punch(offset.dx)
        recoilY.punch(offset.dy)
    }

    /// Tips the body (radians, + = counterclockwise).
    mutating func tip(_ amount: CGFloat) {
        tiltSpring.punch(amount)
    }

    /// Anticipation held through a freeze (the ultimate's hit-stop): the body is set down in a
    /// crouch of `crouch` right away (the springs don't run while the world is frozen, so a
    /// punch alone would show nothing), already carrying the push of the release, so when time
    /// comes back it springs up past rest into a stretch of about `release` and settles.
    mutating func brace(crouch: CGFloat, release: CGFloat) {
        squashSpring.value = crouch
        squashSpring.speed = 0
        squashSpring.punch(-(crouch + release))
        recoilY.value = -crouch * 14
        recoilY.speed = 0
    }

    mutating func hurt(lethal: Bool) {
        sinceHurt = 0
        recoilY.punch(lethal ? -12 : -7)
        squashSpring.punch(0.14)
        tiltSpring.punch((Bool.random() ? 1 : -1) * Feel.hurtTip)
    }

    mutating func reset() {
        recoilX.reset()
        recoilY.reset()
        squashSpring.reset()
        tiltSpring.reset()
        lastVelocity = nil
        accel = 0
        sinceHurt = 10
    }
}

/// How heavy an enemy's body is (player direction: realism comes from the MOVEMENT, so a tank
/// must read heavy and a runner light). The same few springs drive every enemy; only these
/// numbers change.
struct EnemyHeft {
    /// How far a hit or a shot moves the body (1 = grunt): heavier bodies move less.
    let mass: CGFloat
    /// The body's springs (knock, recoil, squash): oscillations per second and damping.
    let frequency: CGFloat
    let damping: CGFloat
    /// Each wingbeat (one loop of the flying frames) heaves the body up this much (points) and
    /// compresses it this much; between beats it sags back under its own weight.
    let beatLift: CGFloat
    let beatSquash: CGFloat
    /// The hover's own sine (points) under the wingbeats.
    let hover: CGFloat
    /// Wind-up brace (squash) before a shot and the recoil (points, away from the shot) on it.
    let brace: CGFloat
    let recoil: CGFloat

    static func of(_ kind: EnemyKind) -> EnemyHeft {
        switch kind {
        case .runner:
            EnemyHeft(mass: 0.6, frequency: 7.5, damping: 0.42, beatLift: 1.3, beatSquash: 0.02, hover: 0.9, brace: 0.06, recoil: 4)
        case .bomber:
            EnemyHeft(mass: 0.8, frequency: 6.5, damping: 0.45, beatLift: 1.7, beatSquash: 0.025, hover: 1, brace: 0.06, recoil: 4.5)
        case .grunt:
            EnemyHeft(mass: 1, frequency: 5.5, damping: 0.45, beatLift: 2.2, beatSquash: 0.03, hover: 1.5, brace: 0.08, recoil: 5)
        case .splitter:
            // Jelly: soft and wobbly.
            EnemyHeft(mass: 0.9, frequency: 4.6, damping: 0.3, beatLift: 2, beatSquash: 0.05, hover: 1.8, brace: 0.08, recoil: 5)
        case .shooter:
            EnemyHeft(mass: 1, frequency: 5.5, damping: 0.5, beatLift: 2, beatSquash: 0.03, hover: 1.5, brace: 0.1, recoil: 6.5)
        case .tank, .shielded:
            // Heavy: slow, deep beats that sag, small knock, slow to settle.
            EnemyHeft(mass: 2.2, frequency: 3.3, damping: 0.55, beatLift: 3.4, beatSquash: 0.05, hover: 0.8, brace: 0.1, recoil: 4)
        case .boss:
            EnemyHeft(mass: 4, frequency: 2.6, damping: 0.55, beatLift: 3.6, beatSquash: 0.035, hover: 1.6, brace: 0.09, recoil: 6)
        }
    }
}

/// An enemy's body on top of its frames: the same idea as `HeroMotion` (springs on the one
/// sprite, no copies). Knock and recoil are offsets (points, scene space, y up), `squash` is
/// + wider and shorter, `tilt` radians.
struct EnemyMotion {
    let heft: EnemyHeft
    private var knockX: MotionSpring
    private var knockY: MotionSpring
    private var squashSpring: MotionSpring
    private var tiltSpring: MotionSpring
    /// The hit that would push it, kept for the death throw.
    private(set) var lastHit = CGVector(dx: 0, dy: 1)
    /// Shiver amplitude (0…1), dying out on its own.
    private var tremorLeft = 0.0
    private var tremorAge = 0.0

    init(heft: EnemyHeft) {
        self.heft = heft
        knockX = MotionSpring(frequency: heft.frequency, damping: heft.damping)
        knockY = MotionSpring(frequency: heft.frequency, damping: heft.damping)
        squashSpring = MotionSpring(frequency: heft.frequency * 1.1, damping: heft.damping * 0.8)
        tiltSpring = MotionSpring(frequency: heft.frequency * 0.6, damping: heft.damping)
        // Heavier bodies bank slower and swing longer.
        bankSpring = MotionSpring(frequency: max(1.2, heft.frequency * 0.42), damping: 0.5)
    }

    /// Leans into the sideways speed `vx` (pt/s, + = right) and harder into a change of it:
    /// a flyer cutting across tips into the turn, overshoots when it straightens and rocks
    /// back level. `scale` softens it (the boss leans half as much).
    mutating func bankInto(_ vx: CGFloat, dt: Double, scale: CGFloat) {
        guard dt > 0 else { return }
        if let last = lastDrift {
            let accel = (vx - last) / CGFloat(dt)
            drift += (accel - drift) * CGFloat(min(1, dt * 8))
        }
        lastDrift = vx
        let lean = -(vx / 260 + drift / 2600) * scale
        bankSpring.step(toward: max(-0.24, min(0.24, lean)), dt: dt)
        Self.clamp(&bankSpring, 0.3)
    }

    var offset: CGVector {
        CGVector(dx: knockX.value + tremor, dy: knockY.value)
    }
    var squash: CGFloat { squashSpring.value }
    var tilt: CGFloat { tiltSpring.value }
    /// Banking into the sideways drift (radians), on its own slow spring: it leans into a turn
    /// late, swings a little past it when the turn ends, and settles (see `bankInto`).
    var bank: CGFloat { bankSpring.value }
    private var bankSpring: MotionSpring
    private var lastDrift: CGFloat?
    private var drift: CGFloat = 0

    private var tremor: CGFloat {
        guard tremorLeft > 0 else { return 0 }
        return CGFloat(tremorLeft) * 2.4 * CGFloat(sin(tremorAge * 90)) / max(1, heft.mass * 0.6)
    }

    /// `brace` 0…1: how far into a wind-up it is; the body compresses toward it and shivers
    /// at the end, so the shot reads before it comes.
    mutating func update(dt: Double, brace: CGFloat = 0) {
        guard dt > 0 else { return }
        tremorAge += dt
        tremorLeft = max(0, tremorLeft - dt * 4)
        if brace > 0.6 { tremorLeft = max(tremorLeft, Double(brace - 0.6) * 1.5) }
        knockX.step(toward: 0, dt: dt)
        knockY.step(toward: 0, dt: dt)
        squashSpring.step(toward: heft.brace * brace, dt: dt)
        tiltSpring.step(toward: 0, dt: dt)
        // Keep a stream of hits from stacking the body off its post.
        let cap = 12 / heft.mass + 2
        Self.clamp(&knockX, cap)
        Self.clamp(&knockY, cap)
        Self.clamp(&tiltSpring, 0.5)
    }

    /// Holds a spring inside ±`limit`, dropping the speed that pushes it out, so the body
    /// leans on the stop and springs back instead of sticking to it.
    private static func clamp(_ spring: inout MotionSpring, _ limit: CGFloat) {
        if spring.value > limit {
            spring.value = limit
            spring.speed = min(0, spring.speed)
        } else if spring.value < -limit {
            spring.value = -limit
            spring.speed = max(0, spring.speed)
        }
    }

    /// `direction` points from the impact into the body (unit, scene space).
    mutating func hit(direction: CGVector, critical: Bool) {
        lastHit = direction
        let push = (critical ? 9 : 5) / heft.mass
        knockX.punch(direction.dx * push)
        knockY.punch(direction.dy * push)
        squashSpring.punch((critical ? 0.24 : 0.15) / max(1, heft.mass * 0.7))
        tiltSpring.punch((direction.dx >= 0 ? -1 : 1) * (critical ? 0.3 : 0.16) / heft.mass)
    }

    /// One wingbeat: a heave up and a squeeze, scaled by how hard it is flying (0…1).
    mutating func beat(_ effort: CGFloat) {
        knockY.punch(heft.beatLift * effort)
        squashSpring.punch(heft.beatSquash * effort)
    }

    /// The shot left: kicked back away from it (enemies shoot down at the hero, so up) and
    /// stretched as the brace lets go.
    mutating func shot() {
        knockY.punch(heft.recoil)
        squashSpring.punch(-heft.brace * 1.6)
    }

    /// A melee lunge: rears back, then (`strike`) throws itself at the line.
    mutating func rear() {
        knockY.punch(heft.recoil * 0.8)
        squashSpring.punch(heft.brace)
    }

    mutating func strike() {
        knockY.punch(-heft.recoil * 1.6)
        squashSpring.punch(-heft.brace * 1.4)
    }

    mutating func squash(_ amount: CGFloat) {
        squashSpring.punch(amount)
    }

    mutating func shove(_ offset: CGVector) {
        knockX.punch(offset.dx)
        knockY.punch(offset.dy)
    }

    /// A shiver of `amount` (0…1) that dies out in about 1/4 s per unit.
    mutating func shake(_ amount: Double) {
        tremorLeft = max(tremorLeft, amount)
    }
}
