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
