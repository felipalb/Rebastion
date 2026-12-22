import SpriteKit
import UIKit

/// Enemy visual. The root follows the engine position;
/// `body` holds everything that wobbles, recoils and squashes so those offsets never leak into gameplay.
/// The sprite itself is driven by a small state machine over the frame sets
/// (Idle, Move, Dash, Dodge, Attack, Hit), reading the engine state to anticipate attacks.
final class EnemyNode: SKNode {
    /// Moments the scene may want to punctuate with screen effects.
    enum Cue {
        case landed
    }

    private enum State {
        case entrance
        case landing
        case move
        case idle
        case windup
        case attack
        case lunge
        case dodge
        case hurt
        case enrage
        /// The Hydra is out of its joined form: the split rig drives the visuals.
        case hydra
        /// The first boss's final-phase rampage: the engine's charge drives the visuals.
        case charge
        /// The Mecha's / Seraph's full-fury form: transform, cannons, sword throws.
        case finale
    }

    let enemyID: Int
    let kind: EnemyKind
    var onCue: ((Cue, EnemyNode) -> Void)?
    private let body = SKNode()
    /// Soft shadow on the floor, down-right of the body (key light at the top left), outside
    /// `body` so the knockback and squash never drag it. Under every enemy (see `Depth`).
    private let groundShadow: SKSpriteNode
    private let sprite: SKSpriteNode
    private let flashSprite: SKSpriteNode
    private let animator: FrameAnimator
    private let base: String
    private let accent: UIColor
    private let radius: CGFloat
    private var aura: SKSpriteNode?
    /// Shielded enemy's guard, built once per node and reused for every blocked hit.
    private var shieldPivot: SKNode?
    private var shield: SKShapeNode?
    private var shieldPlate: SKShapeNode?
    private var shieldFacing: CGFloat = 0
    private var shieldFlash: Double = 0
    private var hydraRig: HydraRig?
    private var hydraForm: HydraState.Form = .joined
    private var chargeStage: BossCharge.Stage?
    private var chargeTelegraph: SKShapeNode?
    private var finaleAction: BossFinale.Action?
    /// Past the transformation: every clip comes from the evolved art.
    private var evolved = false
    /// The evolved Seraph has thrown all four swords.
    private var swordless = false
    private let baseTint: UIColor?

    private var state: State = .entrance
    private var stateTime = 0.0
    private var lastEnginePosition: CGPoint?
    private var velocity = CGVector.zero
    private var lastStrafe: CGFloat = 0
    private var facing: CGFloat = 1
    private var targetFacing: CGFloat = 1
    private var hurtCooldown = 0.0
    private var lungeCooldown = 0.0
    private var isFrozen = false
    /// A splitter child still hatching: 1 while it hangs dazed, easing to 0 as it reaches full
    /// speed (read from `Enemy.hatchFactor`). Drives the orbiting stars, the sway and the slow wings.
    private var daze: CGFloat = 0
    private var hatched = false
    private var dizzy: SKNode?
    private var dizzyStars: [SKSpriteNode] = []
    private var dizzyAngle: CGFloat = 0
    private var dizzyAge = 0.0

    private var flashTime = 0.0
    private var animTime: Double
    /// The body's weight: knock, recoil, squash and lean on springs (see `EnemyMotion`).
    private var motion: EnemyMotion
    private var bank: CGFloat = 0
    /// Loop step of the flying clip last frame: a wrap is one wingbeat.
    private var lastBeatStep = 0
    /// A melee lunge rears back first; the throw comes this many seconds later.
    private var lungeStrikeIn: Double?
    /// Boss rampage: where the dive will go (unit, scene space), to rear back away from it.
    private var chargeAim = CGVector.zero
    /// Seconds since the node appeared: drives the drop-in stretch (see `EntryFeel`).
    private var entryAge = 0.0
    /// The boss coming out of its intro art (set by the scene during its entrance, see
    /// `BossCinematic`): where the body is drawn from its post, its size, and how present its
    /// floor shadow is (0…1).
    private var emergeOffset = CGVector.zero
    private var emergeScale: CGFloat = 1
    private var emergePresence: CGFloat = 1
    private var isEmerging: Bool {
        abs(emergeOffset.dx) + abs(emergeOffset.dy) > 0.5 || abs(emergeScale - 1) > 0.01
    }
    /// Perspective scale by depth in the arena (see `Volume`).
    private var depthScale: CGFloat = Volume.farScale
    private var lineYCache: CGFloat = 1
    private(set) var isDying = false

    /// Entrance and exit motion: drawn tall while it drops in (easing out over `stretchTime`),
    /// a jelly squash when the dash lands, and a small twist as it pops on death.
    private enum EntryFeel {
        static let stretchTime = 0.32
        static let stretch: CGFloat = 0.16
        static let landingSquash: CGFloat = 0.2
        static let deathSpin: CGFloat = 0.35
        /// Speed stretch: up to 6% long along the travel, reached at 1500 pt/s.
        static let speedStretch: CGFloat = 0.06
        static let speedStretchAt: CGFloat = 1500
    }

    /// Seconds before the engine fires that the wind-up starts, so the strike frame lands on the shot.
    private static let windupLead = 0.24

    init(enemy: Enemy) {
        enemyID = enemy.id
        kind = enemy.kind
        baseTint = enemy.kind.tint
        radius = enemy.radius
        animTime = Double(enemy.id % 17) * 0.37
        motion = EnemyMotion(heft: EnemyHeft.of(enemy.kind))
        base = enemy.kind == .boss ? enemy.bossVariant.animationBase : enemy.kind.animationBase
        accent = enemy.kind == .boss ? enemy.bossVariant.color : enemy.kind.particleColor
        // Frames carry transparent padding around the character, so they are drawn larger than the hit circle.
        let side = enemy.radius * 2.9 * (enemy.kind == .boss ? 1.15 : 1.35)
        sprite = SKSpriteNode(color: .clear, size: CGSize(width: side, height: side))
        sprite.anchorPoint = CGPoint(x: 0.5, y: 0.42)
        flashSprite = SKSpriteNode(color: .clear, size: sprite.size)
        flashSprite.anchorPoint = sprite.anchorPoint
        flashSprite.color = .white
        flashSprite.colorBlendFactor = 1
        flashSprite.blendMode = .add
        flashSprite.alpha = 0
        flashSprite.zPosition = 0.1
        animator = FrameAnimator(sprite: sprite)
        animator.followers = [flashSprite]
        groundShadow = Depth.makeShadow(radius: enemy.radius, alpha: Depth.enemyShadowAlpha)
        groundShadow.zPosition = -0.9
        super.init()

        addChild(groundShadow)
        addChild(body)
        if enemy.isElite {
            let aura = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: side * 1.2, height: side * 1.2))
            aura.color = Neon.gold
            aura.colorBlendFactor = 1
            aura.blendMode = .add
            aura.alpha = 0.45
            aura.zPosition = -1
            aura.run(.repeatForever(.sequence([
                .fadeAlpha(to: 0.2, duration: 0.5),
                .fadeAlpha(to: 0.5, duration: 0.5),
            ])))
            body.addChild(aura)
            self.aura = aura
        }
        body.addChild(sprite)
        sprite.addChild(flashSprite)

        if let facing = enemy.shieldFacing {
            // Drawn pointing along +x, then turned to the protected side. Engine angles grow
            // clockwise on screen (y-down), so the scene angle is the negative one.
            shieldFacing = -CGFloat(facing)
            let span = ShieldGuard.halfSpan
            let outer = enemy.radius + ShieldGuard.outerInset
            let inner = enemy.radius + ShieldGuard.innerInset
            let pivot = SKNode()
            pivot.zRotation = shieldFacing
            pivot.zPosition = 0.6
            // Solid plate: a crescent between two radii, so the closed side reads as a wall.
            let plate = CGMutablePath()
            plate.addArc(center: .zero, radius: outer, startAngle: -span, endAngle: span, clockwise: false)
            plate.addArc(center: .zero, radius: inner, startAngle: span, endAngle: -span, clockwise: true)
            plate.closeSubpath()
            let plateNode = SKShapeNode(path: plate)
            plateNode.fillColor = ShieldGuard.color
            plateNode.strokeColor = .clear
            plateNode.alpha = ShieldGuard.plateAlpha
            plateNode.blendMode = .add
            pivot.addChild(plateNode)
            let rim = CGMutablePath()
            rim.addArc(center: .zero, radius: outer, startAngle: -span, endAngle: span, clockwise: false)
            let shield = SKShapeNode(path: rim)
            shield.strokeColor = ShieldGuard.color
            shield.lineWidth = ShieldGuard.lineWidth
            shield.glowWidth = ShieldGuard.glowWidth
            shield.lineCap = .round
            pivot.addChild(shield)
            body.addChild(pivot)
            shieldPivot = pivot
            self.shield = shield
            shieldPlate = plateNode
        }

        // Everyone drops in with a dash; the boss hovers as it comes out of its intro art.
        if enemy.kind == .boss {
            animator.play("entrance", frames: frames("Idle"), fps: 6, playback: .loop)
        } else {
            animator.play("entrance", frames: frames("Dash"), fps: 14, playback: .once)
            // Pop in with a little overshoot.
            setScale(0.1)
            alpha = 0
            let grow = SKAction.scale(to: 1.15, duration: 0.14)
            grow.timingMode = .easeOut
            let settle = SKAction.scale(to: 1, duration: 0.1)
            settle.timingMode = .easeInEaseOut
            run(.group([.sequence([grow, settle]), .fadeIn(withDuration: 0.1)]), withKey: "spawn")
        }
        lastStrafe = enemy.strafeDirection
        if enemy.hydra != nil {
            let rig = HydraRig(side: side, accent: accent)
            rig.zPosition = 0.5
            addChild(rig)
            hydraRig = rig
        }
        applyTint()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError() }

    /// `lineY` is the defense line in engine space; melee enemies lunge at it as they arrive.
    /// `time` is the engine clock (only the hatching splitter children read it).
    func sync(_ enemy: Enemy, dt: Double, lineY: CGFloat, time: Double) {
        guard !isDying else { return }
        lineYCache = lineY
        isFrozen = enemy.status.isFrozen && enemy.kind != .boss
        if enemy.splitBornAt != nil, !hatched { updateDaze(enemy, time: time) }
        if let hydra = enemy.hydra { syncHydra(hydra, enemy: enemy, dt: dt) }
        syncCharge(enemy)
        syncFinale(enemy)
        updateMotion(enemy, dt: dt)
        updateState(enemy, dt: dt, lineY: lineY)
        updateBody(enemy, dt: dt)
        updateTint(enemy, dt: dt)
        updateShield(dt)
    }

    /// A hit was absorbed by the guard: the arc flashes white and pops out for a moment.
    func shieldBlocked() {
        guard shieldPivot != nil, !isDying else { return }
        shieldFlash = ShieldGuard.flashTime
    }

    /// Keeps the guard on the protected side (the body tilts and banks) and plays the flash.
    /// Driven by `dt`, no actions: a blocked hit costs no allocation.
    private func updateShield(_ dt: Double) {
        guard let pivot = shieldPivot, let shield, let plate = shieldPlate else { return }
        pivot.zRotation = shieldFacing - body.zRotation
        guard shieldFlash > 0 || pivot.xScale != 1 else { return }
        shieldFlash = max(0, shieldFlash - dt)
        let t = CGFloat(shieldFlash / ShieldGuard.flashTime)
        let k = t * t   // fast attack (it starts at full), soft ease-out tail
        shield.strokeColor = ShieldGuard.color.mixed(with: .white, by: k)
        shield.lineWidth = ShieldGuard.lineWidth + 2 * k
        shield.glowWidth = ShieldGuard.glowWidth + 5 * k
        plate.alpha = ShieldGuard.plateAlpha + (ShieldGuard.plateFlashAlpha - ShieldGuard.plateAlpha) * k
        // Pops outward along the facing (xScale is the radial axis before the turn).
        pivot.xScale = 1 + ShieldGuard.pop * k
        pivot.yScale = 1 + ShieldGuard.pop * 0.5 * k
    }

    /// Called for every hit. `direction` points from the impact towards the enemy (scene space, normalized).
    func takeHit(direction: CGVector, critical: Bool, at point: CGPoint? = nil) {
        guard !isDying else { return }
        if state == .hydra, let rig = hydraRig, !rig.isHidden {
            // Split: the snake (or core) that took the shot reacts on its own.
            let local = point.flatMap { p in scene.map { convert(p, from: $0) } }
            rig.takeHit(at: local, critical: critical)
            return
        }
        // Shoved along the hit, squeezed and tipped away from it, by its own weight.
        motion.hit(direction: direction, critical: critical)
        flashTime = critical ? 0.12 : 0.07
        flashSprite.removeAllActions()
        flashSprite.alpha = critical ? 1 : 0.85
        flashSprite.run(FXActions.fadeOut(critical ? 0.16 : 0.1))

        // Recoil with the hit frames. Never cuts into an entrance, wind-up or attack, and a stream
        // of hits replays it at most every so often; the boss flinches more rarely than minions.
        if !isFrozen, hurtCooldown <= 0, state == .move || state == .idle || state == .dodge {
            enter(.hurt)
            animator.play("hurt", frames: frames("Hit"), fps: kind == .boss ? 12 : 16, playback: .once)
            hurtCooldown = kind == .boss ? Double.random(in: 0.9...1.4) : Double.random(in: 0.35...0.6)
        }
    }

    /// The engine fired: snap to the strike frame (after the wind-up, if it had time to play).
    func attack() {
        guard !isDying, state != .hydra, state != .charge, state != .finale else { return }
        motion.shot()
        enter(.attack)
        animator.play("attack", frames: frames("Attack"), sequence: [2, 3], fps: 8, playback: .once)
        let muzzle = SKSpriteNode(texture: SceneTextures.flare, size: CGSize(width: radius * 1.6, height: radius * 1.6))
        muzzle.color = accent
        muzzle.colorBlendFactor = 0.7
        muzzle.blendMode = .add
        muzzle.position = CGPoint(x: 0, y: -radius * 0.9)
        muzzle.setScale(0.3)
        muzzle.zPosition = 2
        body.addChild(muzzle)
        muzzle.run(FXActions.enemyMuzzle)
    }

    /// The boss tearing out of its intro art: it swells toward the camera and shudders, on its
    /// own springs (no clip change, the hover keeps playing).
    func roar() {
        guard !isDying else { return }
        motion.squash(-0.12)
        motion.shake(1)
    }

    /// Boss phase change: a full dash in place with a white flash.
    func enrage() {
        guard !isDying else { return }
        if state == .hydra {
            hydraRig?.flashAll()
            return
        }
        // The transformation clip is the phase change.
        guard state != .finale else { return }
        enter(.enrage)
        animator.play("enrage", frames: frames("Dash"), fps: 9, playback: .once)
        // It swells with rage and shudders.
        motion.squash(-0.16)
        motion.shake(1)
        flashSprite.removeAllActions()
        flashSprite.alpha = 1
        flashSprite.run(.fadeOut(withDuration: 0.35))
    }

    /// Death with weight, without hiding anything (player 2026-12-22 #3 (f): realism). One white
    /// frame, then the body goes limp: it is thrown along the killing hit (light bodies far,
    /// heavy ones barely), rises a little and drops under gravity, tumbling to the side it was
    /// struck from, while it darkens to a silhouette and fades, so a corpse never reads as a
    /// live threat. Gone in `DeathFeel.duration`. The boss keeps its short pop (the scene
    /// stages its fall).
    func die() {
        guard !isDying else { return }
        isDying = true
        removeAction(forKey: "spawn")
        flashSprite.removeAllActions()
        flashSprite.alpha = 1
        flashSprite.run(.fadeOut(withDuration: 0.08))
        groundShadow.run(.fadeOut(withDuration: 0.16))
        hydraRig?.run(.group([.scale(to: 1.25, duration: 0.14), .fadeOut(withDuration: 0.14)]))
        let hit = motion.lastHit
        if kind == .boss {
            let throwBy = radius * 0.15 / max(1, motion.heft.mass * 0.6)
            let fly = SKAction.moveBy(x: hit.dx * throwBy, y: hit.dy * throwBy, duration: 0.15)
            fly.timingMode = .easeOut
            let shrink = SKAction.scale(to: 0.55 * depthScale, duration: 0.11)
            shrink.timingMode = .easeIn
            body.run(.group([fly, .sequence([.wait(forDuration: 0.04), shrink]),
                             .sequence([.wait(forDuration: 0.04), .fadeOut(withDuration: 0.11)])]))
            run(.sequence([.wait(forDuration: 0.15), .removeFromParent()]))
            return
        }
        // Flattened against the hit for a beat (the impact), then limp.
        body.xScale *= 1.14
        body.yScale *= 0.82
        sprite.run(FXActions.corpseDarken)
        let heft = motion.heft.mass
        body.run(FXActions.enemyDeath(dx: hit.dx, dy: hit.dy, mass: heft, spin: enemyID % 2 == 0 ? 1 : -1))
        run(FXActions.removeAfter(FXActions.DeathFeel.duration))
    }

    /// Size of the frame the boss is drawn in, and its anchor height (fraction from the bottom),
    /// so the scene can lay the body over the boss in its intro art.
    var frameSide: CGFloat { sprite.size.height }
    var frameAnchorY: CGFloat { sprite.anchorPoint.y }

    /// The scene drives the boss's way out of its intro art with this (`.zero`, 1, 1 = on its
    /// post). The root stays at the post, so the shadow waits on the floor for the body.
    func setEmergence(offset: CGVector, scale: CGFloat, presence: CGFloat) {
        // Applied to the body right away too: on the spawn frame the body was already placed.
        body.position.x += offset.dx - emergeOffset.dx
        body.position.y += offset.dy - emergeOffset.dy
        body.xScale *= scale / max(0.01, emergeScale)
        body.yScale *= scale / max(0.01, emergeScale)
        emergeOffset = offset
        emergeScale = scale
        emergePresence = max(0, min(1, presence))
    }

    // MARK: Hydra

    /// Follows the engine's split/merge cycle: Split frames forward, then the core and the three
    /// snakes take over; on the way back the heads gather and the Split frames play in reverse.
    private func syncHydra(_ hydra: HydraState, enemy: Enemy, dt: Double) {
        guard let rig = hydraRig else { return }
        let previous = hydraForm
        hydraForm = hydra.form
        let changed = previous != hydra.form

        switch hydra.form {
        case .joined:
            if changed {
                rig.hide()
                sprite.isHidden = false
                if state == .hydra {
                    enter(.landing)
                    animator.play("knot", frames: frames("Dash"), sequence: [3, 0], fps: 8, playback: .once)
                    motion.squash(0.3)
                }
            }
        case .splitting:
            if changed {
                enter(.hydra)
                sprite.isHidden = false
                rig.hide()
                animator.play("split", frames: frames("Split"), fps: 4 / HydraState.splitDuration, playback: .once)
                motion.squash(0.2)
            }
        case .split:
            if changed || state != .hydra {
                enter(.hydra)
                sprite.isHidden = true
                rig.show(burst: true)
            }
        case .merging:
            if state != .hydra { enter(.hydra) }
            if hydra.formTime >= HydraState.gatherDuration, !rig.isHidden {
                // The heads are home: the joined body knots back up.
                rig.hide()
                sprite.isHidden = false
                animator.play("merge", frames: frames("Split"), sequence: [3, 2, 1, 0], fps: 4 / HydraState.knotDuration, playback: .once)
                rig.burst(at: .zero, scale: 1.6)
            } else if hydra.formTime < HydraState.gatherDuration, rig.isHidden {
                sprite.isHidden = true
                rig.show(burst: false)
            }
        }

        guard !rig.isHidden else { return }
        let offsets = hydra.heads.map { CGPoint(x: $0.x - enemy.position.x, y: -($0.y - enemy.position.y)) }
        rig.update(offsets: offsets, poses: hydra.poses, headings: hydra.headings, dt: dt)
    }

    // MARK: Boss charge

    /// Mirrors the engine's rampage: rears back over a dashed aim line, dives,
    /// then strides off to the next launch point.
    private func syncCharge(_ enemy: Enemy) {
        guard let charge = enemy.charge else {
            if chargeStage != nil {
                chargeStage = nil
                chargeTelegraph?.removeFromParent()
                chargeTelegraph = nil
                settle(enemy)
            }
            return
        }
        if charge.stage != chargeStage {
            chargeStage = charge.stage
            enter(.charge)
            switch charge.stage {
            case .windup:
                animator.play("chargeWindup", frames: frames("Attack"), sequence: [0, 1], fps: 4, playback: .once)
                flashSprite.removeAllActions()
                flashSprite.alpha = 0
                flashSprite.run(.repeatForever(.sequence([.fadeAlpha(to: 0.55, duration: 0.09), .fadeAlpha(to: 0, duration: 0.09)])), withKey: "chargeBlink")
            case .dash:
                flashSprite.removeAction(forKey: "chargeBlink")
                flashSprite.alpha = 1
                flashSprite.run(.fadeOut(withDuration: 0.2))
                animator.play("chargeDash", frames: frames("Dash"), sequence: [1, 2], fps: 14, playback: .loop)
                // Lets go of the rear-back: thrown along the dive, stretched.
                motion.shove(CGVector(dx: chargeAim.dx * radius * 0.3, dy: chargeAim.dy * radius * 0.3))
                motion.squash(-0.2)
            case .rebound, .home:
                animator.play("move", frames: frames("Move"), fps: 11, playback: .loop)
            }
        }

        guard charge.stage == .windup else {
            chargeTelegraph?.removeFromParent()
            chargeTelegraph = nil
            return
        }
        // Aim line from the boss to where it's about to land (engine is y-down, the scene y-up).
        let line = chargeTelegraph ?? {
            let node = SKShapeNode()
            node.strokeColor = Neon.coral
            node.lineWidth = 3
            node.lineCap = .round
            node.glowWidth = 2
            node.zPosition = -1
            addChild(node)
            chargeTelegraph = node
            return node
        }()
        let end = CGPoint(x: charge.target.x - enemy.position.x, y: enemy.position.y - charge.target.y)
        let reach = hypot(end.x, end.y)
        chargeAim = reach > 1 ? CGVector(dx: end.x / reach, dy: end.y / reach) : .zero
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addLine(to: end)
        let dashed = path.copy(dashingWithPhase: CGFloat(stateTime * 60), lengths: [14, 10])
        let reticle = CGMutablePath()
        reticle.addPath(dashed)
        reticle.addEllipse(in: CGRect(x: end.x - 22, y: end.y - 22, width: 44, height: 44))
        line.path = reticle
        let progress = min(1, stateTime / BossCharge.windup)
        line.alpha = 0.35 + 0.55 * CGFloat(progress)
    }

    // MARK: Boss finale

    /// Mirrors the evolved boss's script: the transformation, the Mecha's cannon spin-up and
    /// barrage, and the Seraph's four throws and re-summon. Idle stretches fall back to normal
    /// locomotion, drawn with the evolved frames.
    private func syncFinale(_ enemy: Enemy) {
        guard let finale = enemy.finale, finale.action != finaleAction else { return }
        let previous = finaleAction
        finaleAction = finale.action
        switch finale.action {
        case .transform:
            enter(.finale)
            animator.play("transform", frames: frames("Transform"), fps: 4 / BossFinale.transformDuration, playback: .once)
            flashSprite.removeAllActions()
            flashSprite.alpha = 0
            flashSprite.run(.repeatForever(.sequence([.fadeAlpha(to: 0.6, duration: 0.12), .fadeAlpha(to: 0.05, duration: 0.16)])), withKey: "transformBlink")
            motion.squash(0.25)
        case .idle, .noSwords:
            if previous == .transform {
                // The new form bursts out.
                flashSprite.removeAction(forKey: "transformBlink")
                flashSprite.alpha = 1
                flashSprite.run(.fadeOut(withDuration: 0.45))
                motion.squash(0.35)
            }
            evolved = true
            swordless = finale.action == .noSwords
            settle(enemy)
        case .turretSpin:
            enter(.finale)
            animator.play("turretSpin", frames: frames("TurretSpin"), fps: 12, playback: .loop)
            flashSprite.removeAllActions()
            flashSprite.alpha = 0
            flashSprite.run(.repeatForever(.sequence([.fadeAlpha(to: 0.4, duration: 0.08), .fadeAlpha(to: 0, duration: 0.08)])), withKey: "spinBlink")
        case .turretFire:
            flashSprite.removeAction(forKey: "spinBlink")
            flashSprite.alpha = 0
            enter(.finale)
            animator.play("turretFire", frames: frames("TurretAttack"), fps: 14, playback: .loop)
        case let .throwSword(slot):
            enter(.finale)
            swordless = false
            // The sword leaves on the clip's third frame, right when the engine releases it.
            animator.play("throw\(slot)", frames: frames("ThrowSword\(slot + 1)"), fps: 2 / BossFinale.swordRelease, playback: .once)
        case .summonSwords:
            enter(.finale)
            animator.play("summonSwords", frames: frames("SummonSwords"), fps: 4 / 0.8, playback: .once)
            flashSprite.removeAllActions()
            flashSprite.alpha = 0.7
            flashSprite.run(.fadeOut(withDuration: 0.5))
        }
    }

    // MARK: State machine

    private func frames(_ action: String) -> [SKTexture] {
        SpriteAnimations.frames(base, evolvedAction(action))
    }

    /// Once transformed, the ordinary clips map onto the evolved art (the Seraph has no evolved
    /// dash or hit frames, so it reuses its hover; without swords it uses the empty-handed set).
    private func evolvedAction(_ action: String) -> String {
        guard evolved else { return action }
        let mecha = base == BossVariant.mecha.animationBase
        let hover = swordless ? "NoSwordsIdle" : "EvolvedIdle"
        switch action {
        case "Idle": return hover
        case "Move": return swordless ? "NoSwordsIdle" : "EvolvedMove"
        case "Dash", "Dodge": return mecha ? "EvolvedDash" : (swordless ? "NoSwordsIdle" : "EvolvedMove")
        case "Hit": return mecha ? "EvolvedHit" : hover
        case "Attack": return mecha ? "TurretAttack" : hover
        default: return action
        }
    }

    private func enter(_ newState: State) {
        state = newState
        stateTime = 0
    }

    private var moveFPS: Double {
        switch kind {
        case .runner: 14
        case .bomber: 12
        case .tank, .shielded: 6
        case .boss: 7
        default: 9
        }
    }

    private func updateMotion(_ enemy: Enemy, dt: Double) {
        if let last = lastEnginePosition, dt > 0 {
            let instant = CGVector(dx: (enemy.position.x - last.x) / dt, dy: (enemy.position.y - last.y) / dt)
            let blend = CGFloat(min(1, dt * 10))
            velocity.dx += (instant.dx - velocity.dx) * blend
            velocity.dy += (instant.dy - velocity.dy) * blend
        }
        lastEnginePosition = enemy.position

        // Flyers bank into their sideways drift and harder into a change of it, on a spring
        // (late into the turn, a swing past level as it straightens); the boss leans half.
        motion.bankInto(isFrozen ? 0 : velocity.dx, dt: dt, scale: kind == .boss ? 0.5 : 1)
        bank = motion.bank

        // The runner and bomber art dives towards the lower left; it turns to face the way it
        // weaves, but only once the weave is well under way so it doesn't flicker at the turn.
        guard kind == .runner || kind == .bomber else { return }
        if abs(velocity.dx) > kind.flight.glide * 0.5 {
            targetFacing = velocity.dx > 0 ? -1 : 1
        }
        facing += (targetFacing - facing) * CGFloat(min(1, dt * 9))
        // Mid-turn the art narrows (it turns its edge to the camera) and flips at the midpoint.
        sprite.xScale = (facing >= 0 ? 1 : -1) * (0.8 + 0.2 * abs(facing))
    }

    private func updateState(_ enemy: Enemy, dt: Double, lineY: CGFloat) {
        let rate: Double = isFrozen ? 0 : (enemy.status.isSlowed ? 0.5 : 1)
        stateTime += dt
        hurtCooldown -= dt
        lungeCooldown -= dt
        let atPost = kind.holdsPosition && enemy.position.y >= enemy.holdY - 0.5

        switch state {
        case .entrance:
            if kind == .boss {
                if atPost, !isEmerging { land() }
            } else if animator.isFinished {
                // Lands from the drop-in with a jelly squash.
                motion.squash(EntryFeel.landingSquash)
                settle(enemy)
            }
        case .windup:
            // The engine resets its timer on phase changes; never hang in the wind-up pose.
            if stateTime > Self.windupLead + 0.35 { settle(enemy) }
        case .landing, .attack, .lunge, .dodge, .hurt, .enrage:
            if animator.isFinished { settle(enemy) }
        case .hydra, .charge, .finale:
            break
        case .move, .idle:
            // The evolved forms run their own script, so the regular wind-up cue is off.
            if !evolved, atPost, !isFrozen, enemy.attackTimer > 0, enemy.attackTimer < Self.windupLead {
                enter(.windup)
                animator.play("windup", frames: frames("Attack"), sequence: [0, 1], fps: 2 / Self.windupLead, playback: .once)
            } else if atPost, enemy.strafeDirection != lastStrafe, !isFrozen {
                // Turning at the arena edge reads as a sidestep.
                dodge(leanRight: enemy.strafeDirection > 0, fps: kind == .boss ? 10 : 12)
            } else if !kind.holdsPosition, lungeCooldown <= 0, !isFrozen, enemy.position.y + enemy.radius > lineY - 40 {
                enter(.lunge)
                lungeCooldown = 0.55
                animator.play("lunge", frames: frames("Attack"), fps: 12, playback: .once)
                // Rears back for a beat, then throws itself at the line.
                motion.rear()
                lungeStrikeIn = 0.09
            } else {
                locomotion(enemy)
            }
        }
        lastStrafe = enemy.strafeDirection

        // Dazed wings beat slowly and pick up as the child finds its speed.
        animator.update(dt * rate * Double(1 - DizzyStars.wingSlowdown * daze))

        // A wrap of the flying loop is one wingbeat: the body heaves with it.
        let step = animator.step
        if state == .move || state == .idle, animator.playback == .loop, step < lastBeatStep {
            motion.beat(state == .move ? 1 : 0.55)
        }
        lastBeatStep = step
    }

    private func settle(_ enemy: Enemy) {
        state = .move
        locomotion(enemy, force: true)
    }

    private func locomotion(_ enemy: Enemy, force: Bool = false) {
        let moving: Bool
        if kind.holdsPosition {
            // Shooters hover while they strafe slowly; the boss strides when it sweeps.
            moving = enemy.position.y < enemy.holdY - 0.5 || abs(velocity.dx) > 30
        } else {
            moving = true
        }
        let target: State = moving ? .move : .idle
        guard force || target != state else { return }
        enter(target)
        if moving {
            animator.play("move", frames: frames("Move"), fps: moveFPS, playback: .loop)
        } else {
            animator.play("idle", frames: frames("Idle"), fps: kind == .boss ? 6 : 7, playback: .loop)
        }
    }

    private func land() {
        enter(.landing)
        animator.play("landing", frames: frames("Dash"), sequence: [3, 3, 0], fps: 7, playback: .once)
        motion.squash(0.22)
        onCue?(.landed, self)
    }

    /// Dodge frames swerve right (frame 2) or left (frame 3); only the requested side is played.
    private func dodge(leanRight: Bool, fps: Double) {
        enter(.dodge)
        animator.play("dodge", frames: frames("Dodge"), sequence: [0, leanRight ? 1 : 2, 3], fps: fps, playback: .once)
    }

    // MARK: Procedural layer

    private func updateBody(_ enemy: Enemy, dt: Double) {
        let rate: Double = enemy.status.isFrozen ? 0 : (enemy.status.isSlowed ? 0.5 : 1)
        animTime += dt * rate
        let t = animTime

        // The frames carry the wingbeat; the body heaves on each beat and sags between them
        // (`beat`, by weight), over a soft hover. The jelly-like splitter pulses as it swims.
        let heft = motion.heft
        let bob = CGFloat(sin(t * (kind == .boss ? 1.6 : 2.6))) * heft.hover
        var breathe: CGFloat = 0
        switch kind {
        case .splitter: breathe = CGFloat(sin(t * 3.2)) * 0.035
        case .tank, .shielded, .boss: breathe = CGFloat(sin(t * 2.2)) * 0.02
        default: break
        }

        // Wind-up: it braces (compresses and shivers) until the shot kicks it back. The boss's
        // rampage rears back away from where it will dive.
        var brace: CGFloat = state == .windup ? CGFloat(min(1, stateTime / Self.windupLead)) : 0
        var rear = CGVector.zero
        if chargeStage == .windup {
            let p = CGFloat(min(1, stateTime / BossCharge.windup))
            brace = p
            let ease = p * p * (3 - 2 * p)
            rear = CGVector(dx: -chargeAim.dx * radius * 0.22 * ease, dy: -chargeAim.dy * radius * 0.22 * ease)
        }
        motion.update(dt: dt, brace: brace)
        if let wait = lungeStrikeIn {
            let left = wait - dt
            if left <= 0 {
                lungeStrikeIn = nil
                motion.strike()
            } else {
                lungeStrikeIn = left
            }
        }
        let squash = motion.squash
        let knock = motion.offset

        // Dazed: the head lolls from side to side (fading out with the daze).
        let sway = daze * DizzyStars.sway * CGFloat(sin(t * DizzyStars.swayRate))
        let lift = bob + emergeOffset.dy
        body.position = CGPoint(x: knock.dx + rear.dx + emergeOffset.dx, y: knock.dy + rear.dy + lift)
        body.zRotation = motion.tilt + bank + sway
        if dizzy != nil { updateDizzy(dt: dt * rate) }
        // Drop-in: drawn tall and narrow, easing back to round (the boss marches in instead).
        entryAge += dt
        let entry = kind == .boss ? 0 : CGFloat(max(0, 1 - entryAge / EntryFeel.stretchTime))
        let stretch = entry * entry * EntryFeel.stretch
        // Perspective: farther up the arena is drawn a touch smaller; banking turns the body.
        let depthGoal = Volume.farScale + (Volume.nearScale - Volume.farScale) * max(0, min(1, enemy.position.y / max(1, lineYCache)))
        depthScale += (depthGoal - depthScale) * CGFloat(min(1, dt * 4))
        let size = depthScale * emergeScale
        let turn = 1 - abs(bank) * Volume.turnSquash
        // Speed: a fast body is drawn a touch long along its travel (a diving runner reads
        // taller, a sideways sweep wider), giving back volume across it.
        let speed = hypot(velocity.dx, velocity.dy)
        let rush = kind == .boss ? 0 : min(EntryFeel.speedStretch, speed / EntryFeel.speedStretchAt)
        let vertical = speed > 1 ? abs(velocity.dy) / speed : 0
        let longY = rush * vertical, longX = rush * (1 - vertical)
        body.xScale = size * turn * max(0.6, 1 + breathe + squash - stretch * 0.6 + longX - longY * 0.5)
        body.yScale = size * max(0.6, 1 - breathe * 0.6 - squash + stretch + longY - longX * 0.5)

        // Contact shadow: smaller and fainter the higher the body is off the floor.
        let up = max(0, lift + knock.dy) / (radius * Volume.shadowLift)
        let contact = 1 / (1 + up)
        groundShadow.setScale(depthScale * (0.45 + 0.55 * contact))
        groundShadow.alpha = Depth.enemyShadowAlpha * (0.3 + 0.7 * contact) * emergePresence
    }

    // MARK: Hatching daze

    private func updateDaze(_ enemy: Enemy, time: Double) {
        let floor = CGFloat(Enemy.splitDazeSpeed)
        let next = max(0, min(1, (1 - enemy.hatchFactor(at: time)) / (1 - floor)))
        if next > 0.001 {
            if dizzy == nil { buildDizzy() }
            daze = next
        } else {
            daze = 0
            hatched = true
            wakeUp()
        }
    }

    /// Three little stars circling over the head: built once per hatchling, gone when it wakes.
    private func buildDizzy() {
        let halo = SKNode()
        halo.position = CGPoint(x: 0, y: radius * DizzyStars.height)
        body.addChild(halo)
        dizzyStars = (0..<DizzyStars.count).map { _ in
            let star = SKSpriteNode(texture: SceneTextures.star, size: CGSize(width: DizzyStars.size, height: DizzyStars.size))
            star.color = DizzyStars.color
            star.colorBlendFactor = 1
            star.blendMode = .add
            star.setScale(0)
            halo.addChild(star)
            return star
        }
        dizzy = halo
        dizzyAge = 0
        dizzyAngle = CGFloat(enemyID % 7) * 0.9
    }

    /// Orbit on a flat ellipse so it reads as a ring around the head: the near half (lower on
    /// screen) is bigger, brighter and drawn over the body; the far half goes behind it.
    private func updateDizzy(dt: Double) {
        dizzyAge += dt
        dizzyAngle += CGFloat(dt) * DizzyStars.spin
        // Pops in with a small overshoot, holds while the child hangs, fades as it speeds up.
        let p = CGFloat(min(1, dizzyAge / DizzyStars.popTime))
        let pop = p < 1 ? 1 + 0.25 * sin(p * .pi) : 1
        let grow = min(1, p * 1.4) * pop
        let fade = min(1, daze * DizzyStars.fadeGain)
        let rx = radius * DizzyStars.orbitX
        let ry = radius * DizzyStars.orbitY
        for (i, star) in dizzyStars.enumerated() {
            let a = dizzyAngle + CGFloat(i) * 2 * .pi / CGFloat(DizzyStars.count)
            let depth = sin(a)   // -1 = nearest (front, lower), +1 = farthest
            star.position = CGPoint(x: cos(a) * rx, y: depth * ry)
            star.zPosition = depth < 0 ? DizzyStars.frontZ : -0.3
            star.setScale(grow * (0.85 - 0.2 * depth))
            star.alpha = fade * (0.8 - 0.25 * depth)
            star.zRotation = -dizzyAngle * 1.3
        }
    }

    /// Full speed: a quick squash as it snaps out of it, and the stars fly off.
    private func wakeUp() {
        motion.squash(DizzyStars.wakeSquash)
        guard let halo = dizzy else { return }
        dizzy = nil
        for star in dizzyStars {
            let out = CGVector(dx: star.position.x * 0.8, dy: star.position.y * 0.8 + 6)
            let fly = SKAction.move(by: out, duration: DizzyStars.scatterTime)
            fly.timingMode = .easeOut
            star.run(.group([fly, .fadeOut(withDuration: DizzyStars.scatterTime), .scale(to: 0.3, duration: DizzyStars.scatterTime)]))
        }
        dizzyStars = []
        halo.run(.sequence([.wait(forDuration: DizzyStars.scatterTime + 0.02), .removeFromParent()]))
    }

    private func updateTint(_ enemy: Enemy, dt: Double) {
        if flashTime > 0 {
            flashTime -= dt
            sprite.color = .white
            sprite.colorBlendFactor = 0.6
        } else if enemy.status.isFrozen {
            sprite.color = UIColor(red: 0.6, green: 0.9, blue: 1, alpha: 1)
            sprite.colorBlendFactor = 0.75
        } else if enemy.status.isBurning {
            let flicker = 0.4 + 0.2 * sin(CACurrentMediaTime() * 20)
            sprite.color = UIColor(red: 1, green: 0.45, blue: 0.1, alpha: 1)
            sprite.colorBlendFactor = flicker
        } else if enemy.status.isPoisoned {
            sprite.color = UIColor(red: 0.45, green: 1, blue: 0.3, alpha: 1)
            sprite.colorBlendFactor = 0.5
        } else if enemy.status.isSlowed {
            sprite.color = UIColor(red: 0.55, green: 0.8, blue: 1, alpha: 1)
            sprite.colorBlendFactor = 0.4
        } else {
            applyTint()
        }
    }

    private func applyTint() {
        if let baseTint {
            sprite.color = baseTint
            sprite.colorBlendFactor = 0.55
        } else {
            sprite.colorBlendFactor = 0
        }
    }
}

/// The split Hydra: three independent snakes, each with its own animator. The nest (the joined
/// body) stays out of sight until they gather back. Lives as a child of the boss node, so offsets
/// are relative to the boss position.
final class HydraRig: SKNode {
    private static let bases = ["SpriteBossHydraSnakeLeft", "SpriteBossHydraSnakeCenter", "SpriteBossHydraSnakeRight"]

    private var snakes: [SKSpriteNode] = []
    private var flashes: [SKSpriteNode] = []
    private var animators: [FrameAnimator] = []
    private var shownPoses: [HydraState.HeadPose?] = [nil, nil, nil]
    private var hurtCooldown: [Double] = [0, 0, 0]
    private var hurtTime: [Double] = [0, 0, 0]
    private var lastOffsets: [CGPoint] = []
    private let accent: UIColor

    init(side: CGFloat, accent: UIColor) {
        self.accent = accent
        super.init()
        isHidden = true

        let snakeSide = side * 1.1
        for (index, base) in Self.bases.enumerated() {
            let snake = SKSpriteNode(color: .clear, size: CGSize(width: snakeSide, height: snakeSide))
            // The head sits low in the frame and the neck rises behind it towards the core.
            snake.anchorPoint = CGPoint(x: 0.45, y: 0.33)
            snake.zPosition = index == 1 ? 0.3 : 0.2
            let flash = SKSpriteNode(color: .white, size: snake.size)
            flash.anchorPoint = snake.anchorPoint
            flash.colorBlendFactor = 1
            flash.blendMode = .add
            flash.alpha = 0
            flash.zPosition = 0.1
            snake.addChild(flash)
            let animator = FrameAnimator(sprite: snake)
            animator.followers = [flash]
            animator.play("idle", frames: SpriteAnimations.frames(base, "Idle"), fps: 7, playback: .loop)
            addChild(snake)
            snakes.append(snake)
            flashes.append(flash)
            animators.append(animator)
        }
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError() }

    func show(burst: Bool) {
        guard isHidden else { return }
        isHidden = false
        shownPoses = [nil, nil, nil]
        lastOffsets = []
        guard burst else { return }
        // The snakes tear loose with a flash at each neck.
        for snake in snakes { snake.setScale(0.6) }
        for snake in snakes { snake.run(.scale(to: 1, duration: 0.18)) }
        self.burst(at: .zero, scale: 1.8)
    }

    func hide() {
        isHidden = true
    }

    /// `headings` turn each snake to face where it is going (0 = facing down, as drawn).
    func update(offsets: [CGPoint], poses: [HydraState.HeadPose], headings: [Double], dt: Double) {
        for i in 0..<min(3, offsets.count) {
            let snake = snakes[i]
            let previous = lastOffsets.count == 3 ? lastOffsets[i] : offsets[i]
            snake.position = offsets[i]
            // Face the way it's slithering (off the arena, or across it in a lunge); otherwise
            // just lean into the direction of travel.
            let vx = dt > 0 ? (offsets[i].x - previous.x) / CGFloat(dt) : 0
            let lean = max(-0.35, min(0.35, -vx / 900))
            let heading = i < headings.count ? CGFloat(headings[i]) : 0
            let turning = abs(heading) > 0.001
            let goal = turning ? heading : lean
            let delta = atan2(sin(goal - snake.zRotation), cos(goal - snake.zRotation))
            snake.zRotation += delta * CGFloat(min(1, dt * (turning ? 18 : 10)))

            hurtCooldown[i] -= dt
            hurtTime[i] -= dt
            if hurtTime[i] <= 0 { apply(poses[i], to: i) }
            animators[i].update(dt)
        }
        lastOffsets = offsets
    }

    /// `point` is in this rig's space; the nearest snake recoils.
    func takeHit(at point: CGPoint?, critical: Bool) {
        var target = 1
        if let point {
            var best = CGFloat.infinity
            for (i, snake) in snakes.enumerated() {
                let d = hypot(point.x - snake.position.x, point.y - snake.position.y)
                if d < best {
                    best = d
                    target = i
                }
            }
        }
        let flash = flashes[target]
        flash.removeAllActions()
        flash.alpha = critical ? 1 : 0.8
        flash.run(FXActions.fadeOut(critical ? 0.16 : 0.1))
        guard hurtCooldown[target] <= 0, shownPoses[target] != .strike, shownPoses[target] != .dash else { return }
        hurtCooldown[target] = 0.5
        hurtTime[target] = 0.22
        shownPoses[target] = nil
        animators[target].play("hurt", frames: SpriteAnimations.frames(Self.bases[target], "Hit"), fps: 18, playback: .once)
    }

    /// Phase change while split: every snake flares at once.
    func flashAll() {
        for flash in flashes {
            flash.removeAllActions()
            flash.alpha = 1
            flash.run(.fadeOut(withDuration: 0.35))
        }
        for snake in snakes { burst(at: snake.position, scale: 1) }
    }

    func burst(at point: CGPoint, scale: CGFloat) {
        let host: SKNode = parent ?? self
        let flare = SKSpriteNode(texture: SceneTextures.flare, size: CGSize(width: 70 * scale, height: 70 * scale))
        flare.color = Neon.lime
        flare.colorBlendFactor = 0.8
        flare.blendMode = .add
        flare.position = host === self ? point : CGPoint(x: point.x + position.x, y: point.y + position.y)
        flare.zPosition = 3
        flare.setScale(0.3)
        host.addChild(flare)
        flare.run(.sequence([
            .group([.scale(to: 1.2, duration: 0.12), .rotate(byAngle: 0.8, duration: 0.24)]),
            .group([.scale(to: 0.8, duration: 0.14), .fadeOut(withDuration: 0.14)]),
            .removeFromParent(),
        ]))
    }

    private func apply(_ pose: HydraState.HeadPose, to i: Int) {
        guard shownPoses[i] != pose else { return }
        shownPoses[i] = pose
        let base = Self.bases[i]
        let animator = animators[i]
        switch pose {
        case .idle:
            animator.play("idle", frames: SpriteAnimations.frames(base, "Idle"), fps: 7, playback: .loop)
        case .move:
            animator.play("move", frames: SpriteAnimations.frames(base, "Move"), fps: 9, playback: .loop)
        case .coil:
            animator.play("coil", frames: SpriteAnimations.frames(base, "Attack"), sequence: [0, 1], fps: 5, playback: .once)
        case .dash:
            animator.play("dash", frames: SpriteAnimations.frames(base, "Dash"), sequence: [1, 2], fps: 12, playback: .loop)
        case .strike:
            animator.play("strike", frames: SpriteAnimations.frames(base, "Attack"), sequence: [2, 3], fps: 9, playback: .once)
            let muzzle = SKSpriteNode(texture: SceneTextures.flare, size: CGSize(width: 46, height: 46))
            muzzle.color = accent
            muzzle.colorBlendFactor = 0.7
            muzzle.blendMode = .add
            muzzle.position = CGPoint(x: 0, y: -14)
            muzzle.setScale(0.3)
            muzzle.zPosition = 2
            snakes[i].addChild(muzzle)
            muzzle.run(.sequence([
                .group([.scale(to: 1.1, duration: 0.05), .rotate(byAngle: 0.5, duration: 0.12)]),
                .group([.scale(to: 0.6, duration: 0.08), .fadeOut(withDuration: 0.08)]),
                .removeFromParent(),
            ]))
        }
    }
}

/// Warns where a hidden Hydra snake is about to burst in: a blinking "!" on the arena edge, a
/// glow at the breach and a dashed lane (with a faint band as wide as the bite) along the line the
/// lunge will take. Lime while the aim still follows the hero, coral once it has locked in.
/// Lives in the scene's fx layer, in scene coordinates.
final class HydraAlertNode: SKNode {
    private static let laneLength: CGFloat = 1600
    private static let badgeFrames = (1...4).map { SKTexture(imageNamed: String(format: "SpriteAlertExclamation_%02d", $0)) }

    private let lane = SKShapeNode()
    private let band: SKSpriteNode
    private let breach = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: 96, height: 96))
    private let badge = SKSpriteNode(texture: HydraAlertNode.badgeFrames.first, size: CGSize(width: 52, height: 52))
    private var locked = false
    private var time = 0.0

    /// `biteWidth` is how wide the lunge's path is where it can catch the hero.
    init(biteWidth: CGFloat) {
        band = SKSpriteNode(color: .white, size: CGSize(width: biteWidth, height: Self.laneLength))
        super.init()
        zPosition = 2

        band.anchorPoint = CGPoint(x: 0.5, y: 1)
        band.colorBlendFactor = 1
        band.blendMode = .add
        band.alpha = 0
        addChild(band)

        let path = CGMutablePath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: 0, y: -Self.laneLength))
        lane.path = path.copy(dashingWithPhase: 0, lengths: [16, 11])
        lane.lineWidth = 3
        lane.lineCap = .round
        lane.glowWidth = 2
        lane.alpha = 0
        addChild(lane)

        breach.colorBlendFactor = 1
        breach.blendMode = .add
        breach.alpha = 0
        addChild(breach)

        badge.zPosition = 1
        badge.setScale(0.2)
        badge.run(.repeatForever(.animate(with: Self.badgeFrames, timePerFrame: 0.09)))
        badge.run(.sequence([.scale(to: 1.3, duration: 0.1), .scale(to: 0.95, duration: 0.07), .scale(to: 1, duration: 0.06)]), withKey: "pop")
        addChild(badge)
        apply(color: Neon.lime)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError() }

    /// `heading` is the lunge direction (0 = straight down the screen, positive toward +x).
    func update(edge: CGPoint, heading: CGFloat, badgeAt badgePoint: CGPoint, progress: Double, locked isLocked: Bool, dt: Double) {
        time += dt
        for node in [lane, band] as [SKNode] {
            node.position = edge
            node.zRotation = heading
        }
        breach.position = edge
        badge.position = badgePoint

        if isLocked, !locked {
            locked = true
            apply(color: Neon.coral)
            badge.removeAction(forKey: "pop")
            badge.setScale(1.35)
            badge.run(.scale(to: 1.1, duration: 0.08), withKey: "pop")
        }
        let p = CGFloat(progress)
        // Blinks faster and faster as the bite gets closer.
        let blink = CGFloat(0.5 + 0.5 * sin(time * (locked ? 34 : 10 + 16 * progress)))
        lane.alpha = locked ? 0.55 + 0.4 * blink : 0.2 + 0.35 * p
        band.alpha = locked ? 0.1 + 0.08 * blink : 0.03 + 0.06 * p
        breach.alpha = 0.35 + 0.45 * blink
        breach.setScale(0.8 + 0.35 * p + 0.15 * blink)
        badge.alpha = locked ? 0.6 + 0.4 * blink : 1
    }

    /// The snake is out: flash and fade away.
    func dismiss() {
        removeAllActions()
        run(.sequence([.fadeOut(withDuration: 0.14), .removeFromParent()]))
    }

    private func apply(color: UIColor) {
        lane.strokeColor = color
        band.color = color
        breach.color = color
    }
}

/// Player shot: its type's animated art over a tinted glow, stretched along its velocity, squashing on impacts.
final class BallNode: SKNode {
    private(set) var ballID = 0
    private(set) var type: BallType = .basic
    /// Soft additive halo in the shot's color, so the player's shots glow and enemy shots don't.
    private let glow = SKSpriteNode(texture: SceneTextures.glow)

    /// Animated projectile art, nose along the flight path.
    private let shot = SKSpriteNode()
    let trail = SKEmitterNode()
    /// Heated balls shed slow, rising embers behind them: a second emitter, built once and
    /// idle (birth rate 0) while the ball is cold, so pooled nodes never spawn emitters.
    private let embers = SKEmitterNode()
    /// White-hot to red: the hot trail reads as burning, not as one more red streak.
    private static let hotTrailColors = SKKeyframeSequence(
        keyframeValues: [UIColor(red: 1, green: 0.85, blue: 0.45, alpha: 1), BallNode.hotColor, UIColor(red: 0.55, green: 0.05, blue: 0.02, alpha: 1)],
        times: [0, 0.35, 1])
    private static let emberColors = SKKeyframeSequence(
        keyframeValues: [UIColor(red: 1, green: 0.78, blue: 0.3, alpha: 1), UIColor(red: 1, green: 0.32, blue: 0.1, alpha: 1), UIColor(red: 0.6, green: 0.06, blue: 0.02, alpha: 1)],
        times: [0, 0.4, 1])
    private var squashTime = 1.0
    private var spawnTime = 1.0
    /// Heated by a ricochet: glows red and throbs so the hero sees it coming back.
    private(set) var isHot = false
    private var hotTime = 0.0
    private(set) var radius: CGFloat = 7
    /// Carrying a stolen Seraph sword.
    private var hasSword = false
    /// A stuck mine blinking toward its blast.
    private var arming = false
    private var armTime = 0.0
    /// Tiro de Tabela charge: walls banked this flight (0…`BankCharge.maxLevel`), 0 when the run
    /// has no bank bonus. Shown as pips around the ball and a bigger, whiter halo.
    private(set) var bankLevel = 0
    private let bankRing = SKSpriteNode(texture: SceneTextures.bankPips[0])
    /// The ball flies above the floor: its shadow trails down-right of it, under the enemies.
    private let groundShadow = Depth.makeShadow(radius: 7, size: Depth.ballShadowSize, offset: Depth.ballShadowOffset, alpha: Depth.ballShadowAlpha)
    private var bankTime = 1.0
    private var bankSpin: CGFloat = 0
    static let hotColor = UIColor(red: 1, green: 0.22, blue: 0.12, alpha: 1)

    override init() {
        super.init()
        glow.colorBlendFactor = 1
        glow.blendMode = .add
        glow.alpha = 0.6

        trail.particleTexture = SceneTextures.spark
        trail.particleLifetime = 0.22
        trail.particleAlpha = 0.75
        trail.particleAlphaSpeed = -3.4
        trail.particleScale = 0.55
        trail.particleScaleSpeed = -2.2
        trail.particleColorBlendFactor = 1
        trail.particleBlendMode = .add
        trail.zPosition = -1
        addChild(trail)

        embers.particleTexture = SceneTextures.spark
        embers.particleBirthRate = 0
        embers.particleLifetime = 0.5
        embers.particleLifetimeRange = 0.2
        embers.particleSpeed = 22
        embers.particleSpeedRange = 18
        embers.emissionAngleRange = .pi * 2
        // Scene space is y-up: embers float up a little as they cool.
        embers.yAcceleration = 60
        embers.particlePositionRange = CGVector(dx: 6, dy: 6)
        embers.particleAlpha = 0.95
        embers.particleAlphaSpeed = -1.8
        embers.particleScale = 0.32
        embers.particleScaleRange = 0.12
        embers.particleScaleSpeed = -0.5
        embers.particleColorBlendFactor = 1
        embers.particleColorSequence = Self.emberColors
        embers.particleBlendMode = .add
        embers.zPosition = -1
        addChild(embers)
        groundShadow.zPosition = -2.6
        addChild(groundShadow)
        addChild(glow)
        bankRing.color = BankCharge.color
        bankRing.colorBlendFactor = 1
        bankRing.blendMode = .add
        bankRing.isHidden = true
        addChild(bankRing)
        addChild(shot)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError() }

    func configure(ball: Ball, trailTarget: SKNode) {
        ballID = ball.id
        setType(ball.type, radius: ball.radius)
        trail.targetNode = trailTarget
        trail.resetSimulation()
        embers.targetNode = trailTarget
        embers.resetSimulation()
        alpha = 1
        setScale(1)
        removeAllActions()
        spawnTime = 0
        squashTime = 1
        setHot(ball.isHot)
        bankLevel = 0
        bankTime = 1
        bankRing.isHidden = true
    }

    /// Walls banked this flight with the Tiro de Tabela bonus on (0 = hide). `animated` pops the
    /// pips when the level climbs; Prisma copies and fresh nodes take their level silently.
    func setBank(_ level: Int, animated: Bool) {
        let level = max(0, min(BankCharge.maxLevel, level))
        guard level != bankLevel else { return }
        let climbed = level > bankLevel
        bankLevel = level
        bankRing.texture = SceneTextures.bankPips[level]
        if animated && climbed { bankTime = 0 }
        applyTint()
    }

    func setType(_ newType: BallType, radius: CGFloat) {
        type = newType
        self.radius = radius
        groundShadow.size = CGSize(width: radius * Depth.ballShadowSize.width, height: radius * Depth.ballShadowSize.height)
        groundShadow.position = CGPoint(x: radius * Depth.ballShadowOffset.dx, y: radius * Depth.ballShadowOffset.dy)
        let frames = SpriteAnimations.projectileFrames(newType.shotArt)
        shot.texture = frames[0]
        let sizeMult: CGFloat = newType.isFusion ? 6.4 : 6.0
        shot.size = CGSize(width: radius * sizeMult, height: radius * sizeMult)
        shot.run(.repeatForever(.animate(with: frames, timePerFrame: 1.0 / 14)), withKey: "frames")
        applyTint()
    }

    func setSword(_ on: Bool) {
        guard on != hasSword else { return }
        hasSword = on
        applyTint()
    }

    func setArming(_ on: Bool) {
        guard on != arming else { return }
        arming = on
        armTime = 0
    }

    func setHot(_ hot: Bool) {
        guard hot != isHot else { return }
        isHot = hot
        hotTime = 0
        applyTint()
    }

    private func applyTint() {
        let color = isHot ? Self.hotColor : (hasSword ? Neon.magenta : type.uiColor)
        let big = isHot || hasSword
        // A banked ball's halo swells and whitens a step per wall; heated balls keep their own
        // warning look (and hide the pips), since a hot ball is a threat first.
        let bank = big ? 0 : CGFloat(bankLevel)
        glow.color = color.mixed(with: .white, by: BankCharge.glowWhitenPerWall * bank)
        let halo = radius * (big ? 6 : 4 + BankCharge.glowGrowPerWall * bank)
        glow.size = CGSize(width: halo, height: halo)
        glow.alpha = big ? 0.9 : 0.6 + BankCharge.glowAlphaPerWall * bank
        bankRing.isHidden = bankLevel == 0 || isHot
        let ringSide = 2 * radius * BankCharge.ringRadius / SceneTextures.bankPipRadiusRatio
        bankRing.size = CGSize(width: ringSide, height: ringSide)
        // New balls borrow another shot's art; a tint in their own color sets them apart.
        shot.color = isHot ? Self.hotColor : (hasSword ? Neon.magenta : type.uiColor)
        shot.colorBlendFactor = isHot ? 0.7 : (hasSword ? 0.45 : (type.tintsArt ? 0.55 : 0))
        // Every shot leaves a trail: the basic one a thin cyan streak, attribute shots a fuller
        // one in their own cool hue (fusions the richest), and heated ricochets a red warning.
        trail.particleColor = isHot ? Self.hotColor : type.trailColor
        trail.particleColorSequence = isHot ? Self.hotTrailColors : nil
        trail.particleBirthRate = isHot ? 80 : (type == .basic ? 60 : (type.isFusion ? 110 : 90))
        trail.particleLifetime = isHot ? 0.3 : (type == .basic ? 0.22 : (type.isFusion ? 0.34 : 0.28))
        trail.particleScale = radius / 12 * (isHot ? 1.4 : (type == .basic ? 0.9 : (type.isFusion ? 1.25 : 1.1)))
        trail.particleAlpha = type == .basic && !isHot ? 0.75 : 0.85
        // ~26 embers/s per hot ball (at most 3 hot at once): sparse enough not to hide threats.
        embers.particleBirthRate = isHot ? 26 : 0
        embers.particleScale = 0.32 * radius / 7
    }

    /// Velocity is in engine space (y-down).
    func update(velocity: CGVector, dt: Double) {
        let speed = hypot(velocity.dx, velocity.dy)
        // The art points up; turn its nose along the velocity.
        shot.zRotation = atan2(-velocity.dy, velocity.dx) - .pi / 2

        let stretch = min(0.3, speed / 2400)
        squashTime += dt
        let impact = 0.32 * CGFloat(exp(-squashTime * 18) * cos(squashTime * 42))

        spawnTime += dt
        var pop: CGFloat = 1
        if spawnTime < 0.18 {
            // 0.2 → 1.3 overshoot, then settle to 1.
            let p = CGFloat(spawnTime / 0.18)
            pop = p < 0.6 ? 0.2 + 1.1 * (1 - pow(1 - p / 0.6, 2)) : 1.3 - 0.3 * (p - 0.6) / 0.4
        }

        // Local y is the travel direction once rotated.
        shot.yScale = (1 + stretch - impact) * pop
        shot.xScale = (1 - stretch * 0.6 + impact) * pop
        var throb: CGFloat = 1
        if isHot {
            hotTime += dt
            throb = 1 + 0.25 * CGFloat(sin(hotTime * 18))
        } else if arming {
            armTime += dt
            throb = 1 + 0.45 * CGFloat(abs(sin(armTime * (10 + 14 * armTime))))
        }
        glow.setScale(pop * throb)

        if !bankRing.isHidden {
            bankTime += dt
            let capped = bankLevel >= BankCharge.maxLevel
            bankSpin += BankCharge.spin * (capped ? BankCharge.cappedSpinBoost : 1) * CGFloat(dt)
            bankRing.zRotation = -bankSpin
            // Spring pop on each new wall, with a bright flash that settles to the level's alpha.
            let t = bankTime
            let spring = BankCharge.pop * CGFloat(exp(-t * 12) * cos(t * 30))
            let breathe = capped ? BankCharge.cappedBreathe * CGFloat(sin(t * 7)) : 0
            bankRing.setScale(pop * (1 + spring + breathe))
            let base = BankCharge.ringAlpha(level: bankLevel)
            bankRing.alpha = base + (1 - base) * CGFloat(exp(-t * 9))
            bankRing.colorBlendFactor = 1 - 0.8 * CGFloat(exp(-t * 14))
        }
    }

    /// Impact squash (flattens along the travel direction, then springs back).
    func squash() {
        squashTime = 0
    }
}

/// Tiro de Tabela (bank shot) charge on a ball, presentation only: the rule lives in
/// `GameEngine` (damage × 1 + bankShot · min(5, wall bounces)). One pip lights per wall, the
/// ring closes at the cap, and the halo grows with it, so the bonus reads before the hit lands.
enum BankCharge {
    static let maxLevel = 5
    /// The Tabela Perfeita card's colour, so the pips read as that upgrade.
    static let color = Neon.magenta
    /// Pip ring radius, in ball radii.
    static let ringRadius: CGFloat = 2.4
    /// Halo growth per wall (in ball radii on a 4-radius halo), alpha and whitening per wall.
    static let glowGrowPerWall: CGFloat = 0.3
    static let glowAlphaPerWall: CGFloat = 0.06
    static let glowWhitenPerWall: CGFloat = 0.07
    /// Ring turn rate (rad/s); it spins faster once closed.
    static let spin: CGFloat = 1.6
    static let cappedSpinBoost: CGFloat = 2.2
    static let pop: CGFloat = 0.45
    static let cappedBreathe: CGFloat = 0.06

    /// Resting alpha of the pips: faint at 1 wall, bright when closed.
    static func ringAlpha(level: Int) -> CGFloat {
        level >= maxLevel ? 0.85 : 0.45 + 0.07 * CGFloat(level - 1)
    }
}

/// Look and timing of the shielded enemy's guard arc (presentation only; the rule is in
/// `GameEngine`: hits from below the centre while the ball rises deal `shieldedBlock`).
/// The stunned look of a splitter child while it hatches (`Enemy.hatchFactor` < 1), so the
/// player reads the window to shoot it before it dives. Visual only.
private enum DizzyStars {
    static let count = 3
    static let color = UIColor(red: 1, green: 0.93, blue: 0.55, alpha: 1)
    /// Star side in points (front of the orbit; the far side draws ~25% smaller).
    static let size: CGFloat = 13
    /// Orbit center above the body, and its half-width / half-height, in enemy radii.
    static let height: CGFloat = 1.6
    static let orbitX: CGFloat = 1.15
    static let orbitY: CGFloat = 0.32
    /// Radians per second (~1.4 turns).
    static let spin: CGFloat = 9
    static let popTime = 0.14
    /// Stars stay at full until the daze is half gone, then fade with it.
    static let fadeGain: CGFloat = 2
    /// Head sway in radians and its rate (rad/s of the sine).
    static let sway: CGFloat = 0.2
    static let swayRate = 10.0
    /// Wing animation speed lost at full daze (0.6 = beats at 40%).
    static let wingSlowdown: CGFloat = 0.6
    static let wakeSquash: CGFloat = 0.16
    /// Near-half stars draw over the aim reticle (fx layer 5 + reticle 2 = global 7; enemies
    /// sit at 1): its line and ticks ran right through the orbit (auto ring at radius + 8,
    /// orange lock at + 14), hiding the very cue that says "shoot it now". Under the text layer.
    static let frontZ: CGFloat = 6.4
    static let scatterTime = 0.16
}

private enum ShieldGuard {
    static let color = UIColor(red: 0.45, green: 0.75, blue: 1, alpha: 1)
    /// Half the arc's opening, in radians (about 130 degrees in total).
    static let halfSpan: CGFloat = .pi * 0.36
    static let outerInset: CGFloat = 7
    static let innerInset: CGFloat = 1
    static let lineWidth: CGFloat = 4
    static let glowWidth: CGFloat = 3
    static let plateAlpha: CGFloat = 0.2
    static let plateFlashAlpha: CGFloat = 0.65
    static let flashTime: Double = 0.2
    static let pop: CGFloat = 0.22
}

extension UIColor {
    /// Linear mix in RGB; `amount` 0 keeps self, 1 gives `other`.
    func mixed(with other: UIColor, by amount: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = min(1, max(0, amount))
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }
}

/// Wave transitions drawn under the action: a band of light that sweeps across the arena and a
/// glowing gate along the top edge, where enemies drop in. Persistent nodes, reused every wave;
/// additive and kept under enemies, balls and shots, so a transition never hides a threat.
final class ArenaTransition: SKNode {
    private let band = SKSpriteNode(texture: SceneTextures.glow)
    private let core = SKSpriteNode(color: .white, size: CGSize(width: 1, height: 2))
    private let gate = SKSpriteNode(texture: SceneTextures.glow)
    private let gateLine = SKSpriteNode(color: .white, size: CGSize(width: 1, height: 2))

    private enum Feel {
        static let bandHeight: CGFloat = 110
        static let bandAlpha: CGFloat = 0.5
        static let coreAlpha: CGFloat = 0.85
        static let gateHeight: CGFloat = 150
        static let gateAlpha: CGFloat = 0.7
        static let gateLow: CGFloat = 0.22
    }

    override init() {
        super.init()
        for node in [band, core, gate, gateLine] {
            node.blendMode = .add
            node.colorBlendFactor = 1
            node.alpha = 0
            addChild(node)
        }
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError() }

    /// A soft band with a bright hairline at its heart, gliding from `fromY` to `toY` (scene
    /// space) with ease-in-out and fading at both ends.
    func sweep(width: CGFloat, from fromY: CGFloat, to toY: CGFloat, color: UIColor, duration: Double) {
        let hold = max(0, duration - 0.3)
        for (node, height, peak) in [(band, Feel.bandHeight, Feel.bandAlpha), (core, 2, Feel.coreAlpha)] {
            node.removeAllActions()
            node.size = CGSize(width: width * (node === band ? 1.4 : 1), height: height)
            node.position = CGPoint(x: width / 2, y: fromY)
            node.color = node === core ? color.mixed(with: .white, by: 0.5) : color
            node.alpha = 0
            let move = SKAction.moveTo(y: toY, duration: duration)
            move.timingMode = .easeInEaseOut
            node.run(.group([
                move,
                .sequence([.fadeAlpha(to: peak, duration: 0.08), .wait(forDuration: hold), .fadeOut(withDuration: 0.22)]),
            ]))
        }
    }

    /// The top edge lights up and breathes `pulses` times (the boss gets three), then dims away.
    func openGate(width: CGFloat, topY: CGFloat, color: UIColor, pulses: Int) {
        gate.removeAllActions()
        gateLine.removeAllActions()
        gate.size = CGSize(width: width * 1.5, height: Feel.gateHeight)
        gate.position = CGPoint(x: width / 2, y: topY)
        gate.color = color
        gate.yScale = 0.4
        gateLine.size = CGSize(width: width, height: 2)
        gateLine.position = CGPoint(x: width / 2, y: topY - 1)
        gateLine.color = color.mixed(with: .white, by: 0.4)
        let open = SKAction.scaleY(to: 1, duration: 0.18)
        open.timingMode = .easeOut
        let pulse = SKAction.sequence([
            .fadeAlpha(to: Feel.gateAlpha, duration: 0.1),
            .fadeAlpha(to: Feel.gateLow, duration: 0.24),
        ])
        gate.run(.group([open, .sequence([.repeat(pulse, count: max(1, pulses)), .fadeOut(withDuration: 0.6)])]))
        gateLine.run(.sequence([
            .repeat(.sequence([.fadeAlpha(to: 1, duration: 0.1), .fadeAlpha(to: 0.4, duration: 0.24)]), count: max(1, pulses)),
            .fadeOut(withDuration: 0.6),
        ]))
    }
}
