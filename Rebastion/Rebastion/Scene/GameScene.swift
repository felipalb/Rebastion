import SpriteKit
import UIKit

/// Renders the engine state and turns engine events into juice (particles, numbers, shake, sound, haptics).
/// The engine uses a y-down coordinate system; `point(_:)` converts to SpriteKit's y-up space.
final class GameScene: SKScene {
    let engine: GameEngine
    let feedback: FeedbackHub
    var showDamageNumbers = true

    private let cameraNode = SKCameraNode()
    private let background = SKSpriteNode()
    private let groundLayer = SKNode()
    private let enemyLayer = SKNode()
    private let ballLayer = SKNode()
    private let bulletLayer = SKNode()
    private let fxLayer = SKNode()
    private let textLayer = SKNode()
    private let heroLayer = SKNode()
    private let overlay = SKSpriteNode(color: .white, size: .zero)
    /// Depth layers (see `Depth`): floor rings under the enemies and tumbling debris just above
    /// the floor, both under balls and shots.
    private let floorLayer = SKNode()
    private let debrisLayer = SKNode()
    private lazy var floorRings = FloorRings(layer: floorLayer)
    private lazy var shards = DepthShards(layer: debrisLayer)
    /// The boss wave's opening (see `BossCinematic`): the variant, whether the boss has spawned
    /// yet, and where its body starts (over the boss in the intro art), measured on its first
    /// entrance frame.
    private var bossCinematic: (variant: BossVariant, spawned: Bool)?
    private var bossEmergeFrom: (offset: CGVector, scale: CGFloat)?
    /// The boss tears out of its intro art: it roars once its node is up (`syncBossEmergence`).
    private var bossRoarPending = false
    /// Embers thrown off the burning edge of the intro art into the arena (one emitter, moved
    /// around the burn every frame while it runs; built on the first boss).
    private var burnEmbers: SKEmitterNode?
    /// The arena flooded with the intro's color: hangs from the top edge, grows down to cover
    /// the arena and drains back up. Under every character, ball and shot.
    private let bossFlood = SKSpriteNode(texture: GameScene.floodTexture)
    /// Camera dolly: the arena camera starts this much zoomed in and eases back to 1 (wave
    /// openings and the boss landing), with a small roll that settles with it.
    private var dolly = (time: 1.0, duration: 1.0, from: CGFloat(1), roll: CGFloat(0))
    /// The point a dolly zooms on (scene space); nil = the arena's center.
    private var dollyFocus: CGPoint?
    /// The ultimate's shared beat: freeze, shadow, column of light, floor wave (`UltimateMoment`).
    private let ultimateMoment = UltimateMoment()

    private enum GroundSegmentState {
        case intact
        case cracked
        case broken
    }
    /// The part of the 256 px ground art kept on screen (texture space, y-up): the deck from its
    /// hazard-striped rim down to the panel seam (rows 80…192). The base below is cut off so the
    /// HUD reads cleanly right under the floor.
    private static let groundCrop = CGRect(x: 0, y: 0.25, width: 1, height: 0.4375)
    private var groundFrameCache: [String: [SKTexture]] = [:]
    private var groundSegments: [SKSpriteNode] = []
    private var groundStates: [GroundSegmentState] = []

    private let hero = SKSpriteNode(color: .clear, size: CGSize(width: 88, height: 88))
    private let heroGlow = SKSpriteNode(texture: SceneTextures.glow)
    private let heroShadow = SKSpriteNode(texture: SceneTextures.glow)
    private lazy var gearRig = HeroGearRig(heroSize: hero.size.width, anchorY: hero.anchorPoint.y)
    private var renderedGear: [HeroGearSlot: UpgradeRarity] = [:]
    private var renderedCharacter: HeroCharacter?
    private var aimDots: [SKSpriteNode] = []
    private let reticle = SKShapeNode(circleOfRadius: 10)
    private let reticleTicks = SKShapeNode()
    /// Reticle turns orange while the player has locked a target by tapping it.
    private var reticleManual = false
    /// Radius and style the reticle path was last built for (see `sizeReticle`).
    private var reticleSize: (radius: CGFloat, manual: Bool) = (0, false)
    private enum ReticleStyle {
        /// The reticle's line thickens with its target up to this × at `peakRadius` (as the old
        /// scaled one did on a regular enemy), then thins back to `bigGrowth` by `bigRadius`, so
        /// on the boss it reads as a crisp line instead of a band over its body.
        static let maxStrokeGrowth: CGFloat = 2
        static let peakRadius: CGFloat = 20
        static let bigGrowth: CGFloat = 1.3
        static let bigRadius: CGFloat = 48
        /// On big targets the ticks reach this far inside and outside the line.
        static let tickReach: CGFloat = 8
    }
    /// Crosshair left where the player tapped empty arena to free-aim.
    private let aimMarker = SKShapeNode(circleOfRadius: 12)
    private static let aimDotCount = 16
    private static let autoAimDots = 7
    private var touchStart: (point: CGPoint, time: TimeInterval)?
    /// Breathing ring around the hero while the ultimate is charged.
    private let pulseAura = SKShapeNode(circleOfRadius: 40)
    /// Swirling marks over the hero's head while the evolved Seraph has the controls inverted.
    private let confusionRig = SKNode()
    /// Open-side hits of this run that already floated the gold "▲" ricochet hint.
    private var ricochetHintsShown = 0
    /// Ultimate fuse: time to the next ring closing on the hero, and the aura's beat phase
    /// (it speeds up as the fuse burns).
    private var ultimateFuseTimer = 0.0
    private var ultimateAuraPhase = 0.0
    /// The fuse stays mute until this scene time, so its first ticks never talk over the
    /// "ultimate full" chime.
    private var ultimateFuseQuietUntil = 0.0

    /// The full ultimate waiting for its moment (`engine.ultimateHoldRatio` 0 → 1): rings close
    /// on the hero every 0.55 s at first, every 0.15 s just before the forced shot, and grow
    /// bolder; the aura beats from 7 to 21 rad/s. Each ring ticks (`playFuseTick`), climbing a
    /// fifth with the ratio, except in the `quietAfterReady` s after the "full" chime.
    private enum UltimateFuse {
        static let slowEvery = 0.55
        static let fastEvery = 0.15
        static let ringFrom: CGFloat = 72
        static let ringTo: CGFloat = 16
        static let auraSlow = 7.0
        static let auraFast = 21.0
        static let quietAfterReady = 0.45
    }
    /// XP motes: a kill sends 1 (elite 3, boss 8) small hero-blue sparks out of the enemy that
    /// swoop into the hero (quadratic Bézier from the kill, through a point thrown up and out,
    /// to the hero's current spot, eased in), stretched along their motion. Each landing blinks
    /// the hero and the `gem` chime climbs while they keep landing. Pooled; the cap drops in a
    /// busy field, and they draw under the bullets, so they never hide a threat.
    private enum XPMotes {
        static let cap = 18
        static let busyCap = 8
        static let size: CGFloat = 10
        static let flight: ClosedRange<Double> = 0.42...0.6
        static let throwDistance: ClosedRange<CGFloat> = 40...90
        /// Stretch along the motion: +1 per `stretchSpeed` pt/s, up to `maxStretch`.
        static let stretchSpeed: CGFloat = 700
        static let maxStretch: CGFloat = 2.6
        static let fadeIn = 0.08
        static let gemStreakWindow = 0.6
        static let gemVolume: Float = 0.3
        static let gemSteps = 12
    }
    private struct XPMote {
        let node: SKSpriteNode
        let start: CGPoint
        let control: CGPoint
        let duration: Double
        var age = 0.0
        var last: CGPoint
    }
    private var xpMotes: [XPMote] = []
    private var xpMotePool: [SKSpriteNode] = []
    private var xpGemStep = 0
    private var xpLastGem = -Double.infinity

    /// Slow neon motes drifting up the empty arena while it doubles as the home screen.
    private let menuMotes = SKEmitterNode()
    private static let menuMoteRate: CGFloat = 1.6

    private var enemyNodes: [Int: EnemyNode] = [:]
    /// Persistent visuals for the new powers: vortices, buried swords, elite affixes, the
    /// Muralha barrier, the Espelho shimmer, the Sobrecarga tint and the Mecha's arm cannons.
    private var vortexNodes: [Int: SKNode] = [:]
    private var stuckSwordNodes: [Int: SKNode] = [:]
    private var affixNodes: [Int: SKShapeNode] = [:]
    private var powerClock = 0.0
    private var cannonSmokeTimer = [0.0, 0.0]
    private lazy var barrierNode: SKSpriteNode = {
        let node = SKSpriteNode(color: UltimateKind.bulwark.tint, size: CGSize(width: 10, height: 5))
        node.alpha = 0
        node.blendMode = .add
        let glow = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: 10, height: 46))
        glow.name = "glow"
        glow.color = UltimateKind.bulwark.tint
        glow.colorBlendFactor = 1
        glow.blendMode = .add
        glow.alpha = 0.7
        node.addChild(glow)
        self.fxLayer.addChild(node)
        return node
    }()
    private lazy var mirrorRing: SKShapeNode = {
        let node = SKShapeNode(circleOfRadius: 36)
        node.strokeColor = UltimateKind.mirror.tint
        node.lineWidth = 3
        node.glowWidth = 5
        node.fillColor = UIColor(white: 1, alpha: 0.06)
        node.alpha = 0
        self.fxLayer.addChild(node)
        return node
    }()
    private lazy var overclockTint: SKSpriteNode = {
        let node = SKSpriteNode(color: UltimateKind.overclock.tint, size: self.size)
        node.blendMode = .add
        node.alpha = 0
        node.zPosition = 12
        self.addChild(node)
        return node
    }()
    private lazy var cannonMarks: [SKNode] = (0..<2).map { _ in
        let node = SKNode()
        let bg = SKSpriteNode(color: UIColor(white: 0, alpha: 0.6), size: CGSize(width: 34, height: 6))
        let fill = SKSpriteNode(color: UIColor(red: 1, green: 0.6, blue: 0.15, alpha: 1), size: CGSize(width: 32, height: 4))
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.position = CGPoint(x: -16, y: 0)
        fill.name = "fill"
        bg.addChild(fill)
        bg.name = "bar"
        bg.position = CGPoint(x: 0, y: -30)
        node.addChild(bg)
        node.isHidden = true
        node.zPosition = 3
        self.fxLayer.addChild(node)
        return node
    }
    /// Edge alerts for the Hydra snakes about to lunge, by head.
    private var hydraAlerts: [Int: HydraAlertNode] = [:]
    private var ballNodes: [Int: BallNode] = [:]
    private var bulletNodes: [Int: BulletEntry] = [:]
    private var ballPool: [BallNode] = []
    /// Red glow on the floor where a heated ball falling back will land, by ball id, with its
    /// white-hot core.
    private var hotLandingMarks: [Int: HotMark] = [:]
    private var hotLandingPool: [HotMark] = []
    /// The ids seen this frame by each sync pass, emptied in place every frame (a fresh `Set`
    /// per pass was a handful of allocations per frame with a crowd on screen).
    private var liveEnemyIDs = Set<Int>()
    private var liveBallIDs = Set<Int>()
    private var liveMarkIDs = Set<Int>()
    private var liveBulletIDs = Set<Int>()
    private var bulletPools: [String: [SKSpriteNode]] = [:]
    private var labelPool: [SKLabelNode] = []
    private var activeLabels = 0
    private var activeEmitters = 0
    private var activeRings = 0
    private var ringPool: [SKSpriteNode] = []
    private static let maxActiveRings = 40
    private var activeFlares = 0
    private var flarePool: [SKSpriteNode] = []
    private static let maxActiveFlares = 48
    /// Muzzle glows, one per launch (up to ~7 a second, more with Sobrecarga), reused instead
    /// of a fresh sprite each shot. Each lives 0.1 s, so a handful covers any fire rate.
    private var muzzleGlowPool: [SKSpriteNode] = []
    private static let maxMuzzleGlowPool = 12
    /// Live everyday flares, so a new flash on the same spot boosts the one already there
    /// instead of stacking into a white blob. Showcase flares are not listed.
    private var mergeableFlares: [SKSpriteNode] = []
    private enum FlareMerge {
        /// A new flash this close to a live one reinforces it.
        static let radius: CGFloat = 20
        /// The host only takes the boost while still bright (not in its fade-out tail).
        static let minHostAlpha: CGFloat = 0.35
        /// Each boost grows the host this much (up to the size the new flash could have had).
        static let growth: CGFloat = 1.12
        /// A merged flare never passes this multiple of the size the new flash could have had.
        static let maxGrowth: CGFloat = 1.3
        /// Each boost moves the tint this far toward white (brighter), down to `minTint`.
        static let whiten: CGFloat = 0.2
        static let minTint: CGFloat = 0.2
    }
    /// Texts above the hero (level, heal, damage, gear) come one after another and stack
    /// upward, so several in the same frame stay readable. Damage never waits.
    private enum HeroText {
        /// Delay between two queued texts.
        static let interval: TimeInterval = 0.2
        /// At most this many on screen; the oldest fades out fast to make room.
        static let maxVisible = 3
        /// Queued gear lines past this are folded into one "+N ITENS" line.
        static let maxPending = 4
        static let gap: CGFloat = 5
        static let baseHeight: CGFloat = 76
        static let edgeMargin: CGFloat = 10
        static let pushDuration: TimeInterval = 0.12
        /// Queued texts tick when they appear (their event already sounded when it happened), one
        /// E major scale step higher per item in a row, topping out at the octave.
        static let tickSteps = 8
        /// A small second line under a callout (why the ultimate fired), riding with it.
        static let subtitleSize: CGFloat = 12
        static let subtitleGap: CGFloat = 3
    }
    private struct HeroTextItem {
        let text: String
        let color: UIColor
        let fontSize: CGFloat
        let gear: Bool
        var subtitle: (text: String, color: UIColor)? = nil

        /// Slot height in the stack: the title, plus the second line when there is one.
        var height: CGFloat { fontSize + (subtitle == nil ? 0 : HeroText.subtitleSize + HeroText.subtitleGap) }
    }
    private var heroTextPending: [HeroTextItem] = []
    private var heroTextVisible: [(node: SKNode, height: CGFloat)] = []
    private var heroTextOverflow = 0
    private var heroTextDraining = false
    /// Queued texts shown in the current run of the queue; picks the tick's scale step.
    private var heroTextTickStep = 0
    /// Flares this big are rare, deliberate moments (boss, ultimate, nova): they skip the cap.
    private static let flareCapExemptSize: CGFloat = 100
    /// Readability across the whole field: the more flashes are already on screen, the smaller
    /// and dimmer a new everyday flash gets, so a late-wave chain doesn't bury enemies and shots
    /// under 200 pt stars. Showcase moments (ultimate, boss death and evolution, cannon down)
    /// skip it. Visual only; damage and hitboxes are untouched.
    private enum FieldClarity {
        /// Live flares + rings + emitters where the crowd cap starts and where it's full.
        static let calmLoad: CGFloat = 10
        static let busyLoad: CGFloat = 40
        /// Everyday flares never pass `calmFlareMaxSide`; at full crowd they shrink toward
        /// `busyFlareMaxSide` and peak at these alphas (small hit flares keep more punch).
        static let calmFlareMaxSide: CGFloat = 120
        static let busyFlareMaxSide: CGFloat = 64
        static let busyFlareAlpha: CGFloat = 0.6
        static let busySmallFlareAlpha: CGFloat = 0.85
        /// Blast glow: same idea. The ring still marks the real blast radius.
        static let calmExplosionMaxSide: CGFloat = 180
        static let busyExplosionMaxSide: CGFloat = 120
        static let busyExplosionAlpha: CGFloat = 0.6
    }
    private var activeBoltSegments = 0
    private var boltPool: [SKSpriteNode] = []
    private static let maxBoltSegments = 96

    /// Readability around the boss: flashes step back and damage numbers gather into one tally,
    /// so the boss and its shots stay visible. Visual only; damage and hitboxes are untouched.
    private enum BossClarity {
        /// Effects step back fully within `inner` × boss radius and not at all past `outer`
        /// (the sprite reaches ~1.67 × radius).
        static let inner: CGFloat = 1.8
        static let outer: CGFloat = 2.8
        /// At full focus a flare shrinks toward this side and peaks at this alpha (small hit
        /// flares keep more of their punch).
        static let flareMaxSide: CGFloat = 90
        static let flareAlpha: CGFloat = 0.5
        static let smallFlareAlpha: CGFloat = 0.8
        static let explosionMaxSide: CGFloat = 110
        static let explosionAlpha: CGFloat = 0.4
        /// Rings on the boss lose this share of their alpha (they still read as the telegraph).
        static let ringDim: CGFloat = 0.35
        /// Hits within this × radius of the boss count toward its tally.
        static let tallyReach: CGFloat = 1.6
        /// Seconds the tally holds after the last hit before it rises and fades.
        static let tallyHold = 0.55
        static let tallyFontSize: CGFloat = 19
    }
    /// fxLayer sits above bullets (5 vs 4). Big flashes drop to 3.8: still over balls (3), under
    /// the shots, so a blast never hides an incoming bullet.
    private static let underBulletsZ: CGFloat = -1.2
    /// Flares at least this big draw under the bullets.
    private static let flareUnderBulletsSize: CGFloat = 40
    /// Hi-res thin ring for big rings on the boss (stroke ~4 pt at a 110 pt radius instead of ~11
    /// pt plus glow). Margins leave room for the glow, so it isn't clipped square at the edges.
    private static let thinRingRadiusRatio: CGFloat = 116 / 128
    /// Away from the boss, rings reaching at least this radius use the thin texture (the small
    /// one's stroke passes ~10 pt there).
    private static let thinRingMinRadius: CGFloat = 90
    private static let thinRing: SKTexture = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { context in
            let cg = context.cgContext
            let rect = CGRect(x: 12, y: 12, width: 232, height: 232)
            cg.setShadow(offset: .zero, blur: 6, color: UIColor.white.cgColor)
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(4)
            cg.strokeEllipse(in: rect)
            cg.setShadow(offset: .zero, blur: 0, color: nil)
            cg.strokeEllipse(in: rect)
        }
        return SKTexture(image: image)
    }()
    private var bossZoneCache: (time: Double, zone: (center: CGPoint, radius: CGFloat)?) = (-1, nil)
    private var bossTally: SKLabelNode?
    private var bossTallyAmount = 0.0
    /// Recent damage-number spots, so numbers landing on the same spot fan out instead of stacking.
    private var recentLabelSpots: [(point: CGPoint, time: Double)] = []

    private var lastUpdate: TimeInterval?
    private var hitStop = 0.0
    private var slowMotion = 0.0
    private var trauma: CGFloat = 0
    /// A heavy, directional camera hit (points, y up) on a spring, on top of the random shake:
    /// the boss landing, its death and the ultimate push the view down and it settles back.
    private var cameraKick = MotionSpring(frequency: 3.6, damping: 0.42)
    /// FÚRIA TOTAL (`FuryCinematic`): seconds since the card started; keeps running past the
    /// card while the color drains out of the arena. Nil when idle.
    private var furyClock: Double?
    private var sceneTime = 0.0

    // Procedural hero animation state.
    private var heroPrevX: CGFloat?
    private var heroVelocity: CGFloat = 0
    private var runPhase = 0.0
    /// Recoil, steps, lean and hit reactions on springs (see `HeroMotion`).
    private var heroMotion = HeroMotion()
    private var heroFacing: CGFloat = 1
    private var heroTargetFacing: CGFloat = 1

    // Frame animation: movement uses the dash frames, launches drive the shoot cycle, damage plays the hit frames.
    private enum HeroPose {
        case idle
        case surprised
        case dashIn
        case dash
        case dashOut
        case shoot
        case shootOut
        case hurt
    }
    private lazy var heroAnimator = FrameAnimator(sprite: hero)
    private var heroPose: HeroPose = .idle
    private var heroDashDirection: CGFloat = 1
    private var heroSlowTime = 0.0
    private var heroLastShot = -10.0
    private var heroMoveDustTimer = 0.0
    private var heroMoveDustToggle = false
    /// How long the hero has been on the move, and the way it went, to puff dust when it settles.
    private var heroMoveTime = 0.0
    private var heroMoveSign: CGFloat = 1
    private var heroLastStopDust = -10.0
    /// Motion feel on top of the frames: stretch along the dash and pooled speed lines behind
    /// a fast dash (recoil, steps, lean and the brake are `heroMotion`).
    private var heroStretch: CGFloat = 0
    private var heroStreakTimer = 0.0
    private var heroStreakPool: [SKSpriteNode] = []
    private var activeHeroStreaks = 0
    /// Wave transitions (sweep and top gate) and the rifts enemies drop in through.
    private let arenaTransition = ArenaTransition()
    private var riftPool: [SKSpriteNode] = []
    private var activeRifts = 0

    private enum MotionFeel {
        /// Dash stretch: up to 10% wider (and 6% shorter), reached at 320 pt/s.
        static let dashStretchMax: CGFloat = 0.1
        /// How much of the body's lean and squash pivots on the soles (1 = feet fully planted).
        static let footPlant: CGFloat = 0.85
        static let dashStretchSpeed: CGFloat = 3200
        /// Crouch on the push-off and on the brake (`HeroMotion.squash` units).
        static let pushSquash: CGFloat = 0.08
        static let brakeSquash: CGFloat = 0.1
        /// The body leans into the push-off and is thrown forward on the brake (radians).
        static let pushTip: CGFloat = 0.08
        static let brakeTip: CGFloat = 0.16
        static let streakEvery = 0.045
        static let streakMinSpeed: CGFloat = 260
        static let maxStreaks = 8
        static let maxRifts = 10
    }

    init(engine: GameEngine, feedback: FeedbackHub) {
        self.engine = engine
        self.feedback = feedback
        super.init(size: CGSize(width: 390, height: 640))
        scaleMode = .resizeFill
        anchorPoint = .zero
        backgroundColor = Neon.background
        buildGraph()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError() }

    // MARK: Setup

    private func buildGraph() {
        addChild(cameraNode)
        camera = cameraNode

        background.zPosition = -10
        background.anchorPoint = .zero
        addChild(background)

        groundLayer.zPosition = -2
        addChild(groundLayer)
        buildGroundSegments()

        for (layer, z) in [(enemyLayer, 1), (ballLayer, 3), (bulletLayer, 4), (fxLayer, 5), (heroLayer, 6), (textLayer, 8)] as [(SKNode, CGFloat)] {
            layer.zPosition = z
            addChild(layer)
        }
        // Under enemies, balls and shots: a transition never covers a threat.
        arenaTransition.zPosition = 0.5
        addChild(arenaTransition)
        floorLayer.zPosition = 0.6
        addChild(floorLayer)
        debrisLayer.zPosition = 0.7
        addChild(debrisLayer)
        bossFlood.anchorPoint = CGPoint(x: 0.5, y: 1)
        bossFlood.colorBlendFactor = 1
        bossFlood.zPosition = 0.4
        bossFlood.isHidden = true
        addChild(bossFlood)
        addChild(ultimateMoment.root)

        heroShadow.size = CGSize(width: 54, height: 16)
        heroShadow.color = .black
        heroShadow.colorBlendFactor = 1
        heroShadow.alpha = 0.55
        heroShadow.zPosition = -1
        heroLayer.addChild(heroShadow)

        pulseAura.strokeColor = Neon.primary
        pulseAura.lineWidth = 3
        pulseAura.glowWidth = 6
        pulseAura.fillColor = Neon.primary.withAlphaComponent(0.08)
        pulseAura.blendMode = .add
        pulseAura.zPosition = -0.5
        pulseAura.isHidden = true
        heroLayer.addChild(pulseAura)
        buildConfusionRig()

        heroGlow.size = CGSize(width: 110, height: 110)
        heroGlow.color = Neon.primary
        heroGlow.colorBlendFactor = 1
        heroGlow.blendMode = .add
        heroGlow.alpha = 0.25
        heroLayer.addChild(heroGlow)

        // Frames are 512 px with padding; 88 pt keeps the character the size the single sprite had.
        hero.anchorPoint = CGPoint(x: 0.5, y: 0.36)
        heroLayer.addChild(hero)
        hero.addChild(gearRig.back)
        hero.addChild(gearRig.front)
        renderedGear = engine.heroGear
        gearRig.set(renderedGear)
        heroAnimator.play("idle", frames: SpriteAnimations.frames("SpriteHero", "Idle"), fps: 6, playback: .loop)

        SpriteAnimations.enqueue("SpriteHero", actions: SpriteAnimations.heroActions)
        SpriteAnimations.enqueue("SpriteGround", actions: SpriteAnimations.groundActions)
        for kind in EnemyKind.allCases {
            SpriteAnimations.enqueue(kind.animationBase)
        }
        let shotArt = BallType.allCases.map(\.shotArt) + EnemyKind.allCases.map(\.shotArt)
            + BossVariant.allCases.map(\.shotArt) + BulletKind.allCases.filter { !$0.isBossOnly }.map(\.art)
        for art in shotArt {
            SpriteAnimations.enqueueProjectile(art)
        }

        for i in 0..<Self.aimDotCount {
            let dot = SKSpriteNode(texture: SceneTextures.spark, size: CGSize(width: 8, height: 8))
            dot.color = Neon.primary
            dot.colorBlendFactor = 1
            dot.blendMode = .add
            dot.alpha = max(0.2, 0.75 - CGFloat(i) * 0.04)
            aimDots.append(dot)
            heroLayer.addChild(dot)
        }

        reticle.strokeColor = Neon.primary.withAlphaComponent(0.8)
        reticle.zPosition = 2
        reticle.isHidden = true
        reticleTicks.strokeColor = Neon.primary
        reticle.addChild(reticleTicks)
        sizeReticle(radius: 10, manual: false)
        reticle.run(.repeatForever(.rotate(byAngle: .pi, duration: 1.4)))
        fxLayer.addChild(reticle)

        aimMarker.strokeColor = Neon.accent
        aimMarker.lineWidth = 3
        aimMarker.glowWidth = 3
        aimMarker.fillColor = Neon.accent.withAlphaComponent(0.15)
        aimMarker.zPosition = 2
        aimMarker.isHidden = true
        let cross = UIBezierPath()
        for (from, to) in [(CGPoint(x: -20, y: 0), CGPoint(x: -6, y: 0)), (CGPoint(x: 6, y: 0), CGPoint(x: 20, y: 0)),
                           (CGPoint(x: 0, y: -20), CGPoint(x: 0, y: -6)), (CGPoint(x: 0, y: 6), CGPoint(x: 0, y: 20))] {
            cross.move(to: from)
            cross.addLine(to: to)
        }
        let crossNode = SKShapeNode(path: cross.cgPath)
        crossNode.strokeColor = Neon.accent
        crossNode.lineWidth = 2
        aimMarker.addChild(crossNode)
        aimMarker.run(.repeatForever(.sequence([.scale(to: 1.12, duration: 0.45), .scale(to: 1, duration: 0.45)])))
        fxLayer.addChild(aimMarker)

        menuMotes.particleTexture = SceneTextures.spark
        menuMotes.particleBirthRate = Self.menuMoteRate
        menuMotes.particleLifetime = 16
        menuMotes.particleLifetimeRange = 6
        menuMotes.particleSpeed = 34
        menuMotes.particleSpeedRange = 18
        menuMotes.emissionAngle = .pi / 2
        menuMotes.emissionAngleRange = 0.25
        menuMotes.xAcceleration = 0
        menuMotes.particleScale = 0.22
        menuMotes.particleScaleRange = 0.14
        menuMotes.particleBlendMode = .add
        menuMotes.particleColorBlendFactor = 1
        menuMotes.particleColorSequence = SKKeyframeSequence(
            keyframeValues: [Neon.heroBlue, Neon.heroNavy, Neon.heroOrange],
            times: [0, 0.5, 1]
        )
        menuMotes.particleAlphaSequence = SKKeyframeSequence(
            keyframeValues: [0, 0.55, 0.4, 0] as [NSNumber],
            times: [0, 0.15, 0.7, 1]
        )
        menuMotes.zPosition = -5
        addChild(menuMotes)

        overlay.anchorPoint = .zero
        overlay.alpha = 0
        overlay.zPosition = 20
        overlay.blendMode = .alpha
        addChild(overlay)
    }

    override func didMove(to view: SKView) {
        view.isMultipleTouchEnabled = false
        layoutForSize()
        feedback.haptics.prepare()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        layoutForSize()
    }

    private func layoutForSize() {
        guard size.width > 10, size.height > 10 else { return }
        engine.setArenaSize(size)
        let o = Depth.overscan
        let backSize = CGSize(width: size.width + 2 * o, height: size.height + 2 * o)
        background.texture = SceneTextures.background(size: backSize, groundTopY: engine.heroY + Self.heroFootDrop + o, inset: o)
        background.size = backSize
        background.position = CGPoint(x: -o, y: -o)
        layoutGroundSegments()
        overlay.size = CGSize(width: size.width + 80, height: size.height + 80)
        overlay.position = CGPoint(x: -40, y: -40)
        cameraNode.position = CGPoint(x: size.width / 2, y: size.height / 2)
        // Motes rise from just under the defense line and fill the arena from the first frame.
        menuMotes.position = CGPoint(x: size.width / 2, y: size.height - engine.heroY - 30)
        menuMotes.particlePositionRange = CGVector(dx: size.width, dy: 0)
        menuMotes.resetSimulation()
        menuMotes.advanceSimulationTime(12)
    }

    private func point(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: size.height - p.y)
    }

    // MARK: Frame

    override func update(_ currentTime: TimeInterval) {
        let raw = min(1.0 / 30.0, currentTime - (lastUpdate ?? currentTime))
        lastUpdate = currentTime
        var dt = raw
        if slowMotion > 0 {
            slowMotion -= raw
            dt *= 0.35
        }
        sceneTime += raw
        // Leaving the home screen stops new motes; the ones in flight drift away on their own.
        menuMotes.particleBirthRate = engine.phase == .menu ? Self.menuMoteRate : 0
        if engine.phase == .menu, groundStates.contains(where: { $0 != .intact }) {
            resetGround(animated: false)
        }

        if hitStop > 0 {
            hitStop -= raw
        } else {
            engine.update(deltaTime: dt)
        }

        // Hit-stop freezes the procedural animation too, so impacts read as a beat.
        let animDT = hitStop > 0 ? 0 : dt
        SpriteAnimations.warmUp()
        handle(engine.drainEvents())
        syncEnemies(animDT)
        syncHydraAlerts(raw)
        syncBalls(animDT)
        syncBullets()
        syncPowers(raw)
        syncHero(raw)
        syncXPMotes(animDT)
        syncBossCinematic()
        syncFuryFlood(raw)
        shards.update(animDT)
        syncUltimateFuse(raw)
        updateShake(raw)
        syncMusic()
    }

    /// Combat music intensity (0…1): the larger of danger (how close the nearest enemy is to
    /// the barrier, from halfway down) and crowd (enemies on the field / 24), weighted 0.65,
    /// plus run progress (wave 1 → 21) at 0.25 and a 0.15 kick in Frenesi and Enxame waves.
    private enum MusicIntensity {
        static let crowd = 24.0
        static let dangerFrom = 0.45
        static let dangerSpan = 0.5
        static let threatWeight = 0.65
        static let progressWaves = 20.0
        static let progressWeight = 0.25
        static let modifierBonus = 0.15
    }

    /// Background music follows the run: drone and heartbeat on the home screen (with a war
    /// drum far away) and whenever there is nothing to shoot (between waves, pause, card pick),
    /// the war (taikos and strings, then the field snare and the brass) while enemies are on the
    /// field (more layers with danger, crowd, wave and modifier), the boss entrance (sudden
    /// silence, a riser over the boss's descent, an impact on its landing), the boss cue while
    /// a boss lives (heavier at each of its phases), silent at game over.
    private func syncMusic() {
        let mood: SoundEngine.MusicMood
        switch engine.phase {
        case .menu:
            mood = .menu
            musicBossLanding = nil
        case .playing:
            if let remaining = bossEntranceMusicRemaining() {
                mood = .bossEntrance(remaining: remaining)
            } else if engine.bossHealthRatio != nil {
                // The furthest phase among living bosses (the Hydra can split into several).
                let phase = engine.enemies.reduce(1) { $1.kind == .boss && $1.isAlive ? max($0, $1.bossPhase) : $0 }
                mood = .boss(phase: phase)
            } else if engine.enemies.isEmpty {
                mood = .calm
            } else {
                mood = .combat(intensity: combatMusicIntensity())
            }
        case .paused, .choosingUpgrade:
            mood = .calm
        case .gameOver:
            mood = .silent
            musicBossLanding = nil
        }
        feedback.sound.updateMusic(mood)
    }

    /// Seconds from a boss wave's start to the boss's spawn above the arena (the boss card's
    /// lead-in, Engineering's timeline in `AGENT_SYNC`: `.waveStarted` → 2.2 s → `.bossSpawned`
    /// → `GameEngine.bossEntranceDuration` → `.bossArrived`). Only used while the card is up;
    /// from the spawn on, the engine's own `bossEntranceElapsed` gives the exact count.
    private static let bossSpawnLead = 2.2
    /// Engine time the opening boss should land at, while its entrance music runs.
    private var musicBossLanding: Double?

    /// Seconds until the boss lands (`.bossArrived`) while a boss wave is opening: from the
    /// card (`bossIntroElapsed`) through the descent (`bossEntranceElapsed`), and across the
    /// short gap between them on the engine clock. Nil outside an entrance.
    private func bossEntranceMusicRemaining() -> Double? {
        let entrance = GameEngine.bossEntranceDuration
        if let elapsed = engine.bossEntranceElapsed {
            musicBossLanding = engine.time + entrance - elapsed
        } else if let intro = engine.bossIntroElapsed {
            musicBossLanding = engine.time + Self.bossSpawnLead - intro + entrance
        } else if let landing = musicBossLanding, landing - engine.time > entrance {
            // Card gone, boss not spawned yet: keep counting.
        } else {
            musicBossLanding = nil
        }
        return musicBossLanding.map { max(0, $0 - engine.time) }
    }

    private func combatMusicIntensity() -> Float {
        typealias K = MusicIntensity
        let barrier = Double(max(1, engine.barrierY))
        let nearest = engine.enemies.reduce(0.0) { $1.isAlive ? max($0, Double($1.position.y) / barrier) : $0 }
        let danger = min(1, max(0, (nearest - K.dangerFrom) / K.dangerSpan))
        let crowd = min(1, Double(engine.enemies.count) / K.crowd)
        let progress = min(1, Double(engine.wave - 1) / K.progressWaves)
        let modifier = engine.waveModifier == .frenzy || engine.waveModifier == .swarm ? K.modifierBonus : 0
        return Float(min(1, max(danger, crowd) * K.threatWeight + progress * K.progressWeight + modifier))
    }

    // MARK: Sync

    private func syncEnemies(_ dt: Double) {
        liveEnemyIDs.removeAll(keepingCapacity: true)
        for enemy in engine.enemies {
            liveEnemyIDs.insert(enemy.id)
            let node: EnemyNode
            if let existing = enemyNodes[enemy.id] {
                node = existing
            } else {
                node = EnemyNode(enemy: enemy)
                node.onCue = { [weak self] cue, node in self?.enemyCue(cue, node: node) }
                enemyNodes[enemy.id] = node
                enemyLayer.addChild(node)
                // Dropping in from above the arena: a rift opens on the top edge.
                if enemy.kind != .boss, enemy.position.y <= enemy.radius {
                    spawnRift(atX: enemy.position.x, radius: enemy.radius,
                              color: enemy.isElite ? Neon.gold : enemy.kind.particleColor)
                }
            }
            node.position = point(enemy.position)
            node.sync(enemy, dt: dt, lineY: engine.heroY, time: engine.time)
            if enemy.kind != .boss, enemy.position.y + enemy.radius >= engine.heroY - 6 {
                crackGroundIfNeeded(at: enemy.position.x)
            }
        }
        for (id, node) in enemyNodes where !liveEnemyIDs.contains(id) {
            node.die()
            enemyNodes[id] = nil
        }
    }

    /// Puts up (and tracks) an alert for every hidden Hydra snake winding up a lunge, and clears
    /// it the moment the snake bursts in.
    private func syncHydraAlerts(_ dt: Double) {
        let hydra = engine.enemies.first { $0.hydra != nil }?.hydra
        for head in 0..<3 {
            guard let hydra, let warning = hydra.warning(head) else {
                hydraAlerts.removeValue(forKey: head)?.dismiss()
                continue
            }
            let node = hydraAlerts[head] ?? {
                let node = HydraAlertNode(biteWidth: (GameEngine.heroRadius + HydraState.headRadius * 0.8) * 2)
                fxLayer.addChild(node)
                hydraAlerts[head] = node
                return node
            }()
            let edge = point(hydra.edge[head])
            let heading = CGFloat(hydra.headings[head])
            // The "!" sits just inside the edge, on the lunge line, kept clear of the boss bar.
            var badge = CGPoint(x: edge.x + sin(heading) * 36, y: edge.y - cos(heading) * 36)
            badge.x = min(max(badge.x, 28), size.width - 28)
            badge.y = min(badge.y, size.height - 92)
            node.update(edge: edge, heading: heading, badgeAt: badge, progress: warning.progress, locked: warning.locked, dt: dt)
        }
    }

    /// Whether this run's balls gain damage per wall banked (Tabela Perfeita, or the Ricochete
    /// character's built-in bonus), read straight from the engine's own bonus.
    private var bankShotActive: Bool {
        engine.bankShotPerWall > 0
    }

    private func syncBalls(_ dt: Double) {
        liveBallIDs.removeAll(keepingCapacity: true)
        let banking = bankShotActive
        for ball in engine.balls {
            liveBallIDs.insert(ball.id)
            let node: BallNode
            let fresh: Bool
            if let existing = ballNodes[ball.id] {
                node = existing
                fresh = false
                if node.type != ball.type { node.setType(ball.type, radius: ball.radius) }
            } else {
                node = ballPool.popLast() ?? BallNode()
                node.configure(ball: ball, trailTarget: fxLayer)
                ballNodes[ball.id] = node
                ballLayer.addChild(node)
                fresh = true
            }
            if node.radius != ball.radius { node.setType(ball.type, radius: ball.radius) }
            node.setHot(ball.isHot)
            node.setBank(banking ? ball.wallBounces : 0, animated: !fresh)
            node.setSword(ball.swordUntil > engine.time)
            node.setArming(ball.mineTimer != nil)
            node.position = point(ball.position)
            node.update(velocity: ball.velocity, dt: dt)
        }
        for (id, node) in ballNodes where !liveBallIDs.contains(id) {
            fadeGhost(at: node.position, color: node.isHot ? BallNode.hotColor : node.type.uiColor, size: 22)
            node.removeFromParent()
            ballNodes[id] = nil
            if ballPool.count < 64 { ballPool.append(node) }
        }
        syncHotLandingMarks()
    }

    private static let hotCoreName = "hotCore"
    /// How long before a hot ball lands its floor mark starts to quicken and shimmer.
    private static let hotMarkUrgentTime = 0.4

    /// A hot ball's floor mark and its core, kept together so the per-frame update never
    /// searches the children by name.
    private struct HotMark {
        let node: SKSpriteNode
        let core: SKSpriteNode
    }

    /// Ids, the art pool and the children each frame turns or toggles, kept with the shot's
    /// node so the per-frame update never searches the children by name (that search was most
    /// of `syncBullets`).
    private struct BulletEntry {
        let node: SKSpriteNode
        let art: String
        /// The aimed or sword art that points along the flight path, if this art has one.
        let heading: SKNode?
        var ice: SKNode?
    }

    private func makeHotMark() -> HotMark {
        let node = SKSpriteNode(texture: SceneTextures.glow)
        node.color = BallNode.hotColor
        node.colorBlendFactor = 1
        node.blendMode = .add
        // White-hot core that lights up only in the last moments before impact.
        let core = SKSpriteNode(texture: SceneTextures.glow)
        core.name = Self.hotCoreName
        core.color = UIColor(red: 1, green: 0.78, blue: 0.4, alpha: 1)
        core.colorBlendFactor = 1
        core.blendMode = .add
        core.zPosition = 0.1
        node.addChild(core)
        return HotMark(node: node, core: core)
    }

    /// Telegraphs each heated ball on its way down: a red glow on the floor at the predicted
    /// landing spot (side-wall bounces folded in), brighter and wider as the ball closes in.
    private func syncHotLandingMarks() {
        liveMarkIDs.removeAll(keepingCapacity: true)
        let lineY = engine.heroY
        let width = engine.arenaSize.width
        var falling = 0
        var closest: CGFloat = 0
        for ball in engine.balls where ball.isHot && ball.velocity.dy > 0 && ball.position.y < lineY {
            liveMarkIDs.insert(ball.id)
            let hot = hotLandingMarks[ball.id] ?? {
                let hot = hotLandingPool.popLast() ?? makeHotMark()
                fxLayer.addChild(hot.node)
                hotLandingMarks[ball.id] = hot
                return hot
            }()
            let mark = hot.node
            let timeToLand = Double((lineY - ball.position.y) / ball.velocity.dy)
            let r = ball.radius
            let span = max(1, width - 2 * r)
            var u = (ball.position.x + ball.velocity.dx * CGFloat(timeToLand) - r)
                .truncatingRemainder(dividingBy: 2 * span)
            if u < 0 { u += 2 * span }
            if u > span { u = 2 * span - u }
            // 0 while far (≥ 1.2 s out), 1 on impact.
            let near = CGFloat(1 - min(1, timeToLand / 1.2))
            falling += 1
            closest = max(closest, near)
            // 0 until the last 0.4 s, 1 on impact: the mark quickens and shimmers like heat.
            let urgent = CGFloat(max(0, 1 - timeToLand / Self.hotMarkUrgentTime))
            let phase = sceneTime + Double(ball.id) * 0.37
            // Crossfade two fixed rates (16 → 30 rad/s) so the beat quickens without phase jumps.
            let wave = CGFloat(sin(phase * 16)) * (1 - urgent) + CGFloat(sin(phase * 30)) * urgent
            let pulse = 1 + (0.12 + 0.1 * urgent) * wave
            // Small heat tremor (≤ 1.5 pt sideways): never moves the mark off the landing spot.
            let tremor = 1.5 * urgent * CGFloat(sin(phase * 53) * 0.6 + sin(phase * 31) * 0.4)
            let shimmer = 1 + 0.2 * urgent * CGFloat(sin(phase * 41))
            mark.position = CGPoint(x: r + u + tremor, y: groundTopY + 4)
            mark.size = CGSize(width: (26 + 22 * near) * pulse, height: (10 + 4 * near) * shimmer)
            mark.alpha = 0.3 + 0.6 * near + 0.1 * urgent
            hot.core.alpha = 0.85 * urgent
            hot.core.size = CGSize(width: (10 + 8 * urgent) * pulse, height: 5 + 2 * urgent)
        }
        for (id, hot) in hotLandingMarks where !liveMarkIDs.contains(id) {
            hot.node.removeFromParent()
            hotLandingMarks[id] = nil
            hotLandingPool.append(hot)
        }
        // Ember sizzle while a hot ball falls: louder and crackling as it nears the floor.
        // Silent outside live play (pause, upgrade pick, game over).
        feedback.sound.updateSizzle(hotBalls: engine.phase == .playing ? falling : 0, nearness: Float(closest))
    }

    private func syncBullets() {
        liveBulletIDs.removeAll(keepingCapacity: true)
        for bullet in engine.bullets {
            liveBulletIDs.insert(bullet.id)
            var entry: BulletEntry
            if let existing = bulletNodes[bullet.id] {
                entry = existing
            } else {
                let node = bulletPools[bullet.art]?.popLast() ?? makeBulletNode(bullet.kind, art: bullet.art)
                // Splitting shots read bigger, their shards smaller.
                node.setScale(bullet.radius / bullet.kind.radius)
                // Shooter art points up and the sword art stands tip-up: either one is turned
                // along the flight path below. A pooled node can still wear its ice shell.
                let heading = node.childNode(withName: Self.aimedShotName) ?? node.childNode(withName: Self.swordShotName)
                entry = BulletEntry(node: node, art: bullet.art, heading: heading, ice: node.childNode(withName: Self.iceName))
                bulletNodes[bullet.id] = entry
                bulletLayer.addChild(node)
            }
            let node = entry.node
            node.position = point(bullet.position)
            if bullet.frozenUntil != nil, entry.ice == nil {
                let ice = makeIceNode(radius: bullet.kind.radius)
                node.addChild(ice)
                bulletNodes[bullet.id]?.ice = ice
            } else if bullet.frozenUntil == nil, let ice = entry.ice {
                ice.removeFromParent()
                bulletNodes[bullet.id]?.ice = nil
            }
            // Engine space is y-down.
            entry.heading?.zRotation = atan2(-bullet.velocity.dy, bullet.velocity.dx) - .pi / 2
            // A cracked heavy shot shrinks so the player sees it is one hit from breaking.
            if bullet.health < bullet.kind.health { node.setScale(0.75) }
            // A mortar throbs faster and faster as its fuse runs out.
            if bullet.trick == .fuse {
                let fuse = min(1, bullet.age / ShotTrick.fuseTime)
                let throb = 1 + 0.2 * fuse * sin(bullet.age * (8 + 30 * fuse))
                node.setScale(bullet.radius / bullet.kind.radius * CGFloat(throb))
            }
        }
        for (id, entry) in bulletNodes where !liveBulletIDs.contains(id) {
            entry.node.removeFromParent()
            bulletNodes[id] = nil
            if bulletPools[entry.art, default: []].count < 160 { bulletPools[entry.art, default: []].append(entry.node) }
        }
    }

    private static let aimedShotName = "aimedShot"
    private static let iceName = "ice"

    /// Campo Criogênico: a frozen shot wears a pale ice shell.
    private func makeIceNode(radius: CGFloat) -> SKNode {
        let node = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: radius * 5, height: radius * 5))
        node.name = Self.iceName
        node.color = BallType.cryoField.uiColor
        node.colorBlendFactor = 1
        node.blendMode = .add
        node.alpha = 0.85
        node.zPosition = 2
        let shell = SKShapeNode(circleOfRadius: radius * 1.5)
        shell.strokeColor = .white
        shell.lineWidth = 1.5
        shell.fillColor = UIColor(red: 0.7, green: 0.95, blue: 1, alpha: 0.35)
        node.addChild(shell)
        return node
    }

    // MARK: Powers

    private func syncPowers(_ dt: Double) {
        powerClock += dt
        syncVortices(dt)
        syncStuckSwords()
        syncAffixes()
        syncCannons(dt)

        // Muralha: a glowing line just above the hero, flickering as it runs out.
        let barrier = engine.barrierTimer
        if barrier > 0 || barrierNode.alpha > 0.01 {
            barrierNode.size.width = size.width
            barrierNode.childNode(withName: "glow").map { ($0 as? SKSpriteNode)?.size.width = size.width * 1.1 }
            barrierNode.position = CGPoint(x: size.width / 2, y: size.height - engine.barrierY)
            let target: CGFloat = barrier <= 0 ? 0 : (barrier < 1.2 ? CGFloat(0.45 + 0.55 * abs(sin(powerClock * 14))) : 0.9)
            barrierNode.alpha += (target - barrierNode.alpha) * CGFloat(min(1, dt * 12))
        }

        // Espelho: a shimmering shell around the hero.
        let mirror = engine.mirrorTimer
        if mirror > 0 || mirrorRing.alpha > 0.01 {
            mirrorRing.position = CGPoint(x: hero.position.x, y: hero.position.y + 14)
            mirrorRing.setScale(1 + 0.06 * CGFloat(sin(powerClock * 9)))
            mirrorRing.zRotation += CGFloat(dt) * 2
            let target: CGFloat = mirror <= 0 ? 0 : (mirror < 1 ? CGFloat(0.4 + 0.6 * abs(sin(powerClock * 16))) : 1)
            mirrorRing.alpha += (target - mirrorRing.alpha) * CGFloat(min(1, dt * 12))
        }

        // Sobrecarga Temporal: a pink wash over the slowed world.
        let tint: CGFloat = engine.isOverclocked ? CGFloat(0.1 + 0.03 * sin(powerClock * 6)) : 0
        if tint > 0 || overclockTint.alpha > 0.005 {
            overclockTint.size = size
            overclockTint.position = CGPoint(x: size.width / 2, y: size.height / 2)
            overclockTint.alpha += (tint - overclockTint.alpha) * CGFloat(min(1, dt * 8))
        }
    }

    private func syncVortices(_ dt: Double) {
        var alive = Set<Int>()
        for vortex in engine.vortices {
            alive.insert(vortex.id)
            let node = vortexNodes[vortex.id] ?? makeVortexNode(ultimate: vortex.isUltimate, color: vortex.isUltimate ? UltimateKind.singularity.tint : vortex.type.uiColor, id: vortex.id)
            node.position = point(vortex.position)
            let life = CGFloat(max(0, vortex.timeLeft / vortex.duration))
            // The black hole tightens as it nears collapse.
            let squeeze: CGFloat = vortex.isUltimate ? 0.75 + 0.25 * life : 1
            node.setScale(vortex.radius / 100 * squeeze)
            node.zRotation += CGFloat(dt) * (vortex.isUltimate ? 4 + 4 * (1 - life) : 4)
        }
        for (id, node) in vortexNodes where !alive.contains(id) {
            vortexNodes[id] = nil
            node.run(.sequence([.group([.scale(to: 0.05, duration: 0.14), .fadeOut(withDuration: 0.14)]), .removeFromParent()]))
        }
    }

    private func makeVortexNode(ultimate: Bool, color: UIColor, id: Int) -> SKNode {
        let node = SKNode()
        let glow = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: 230, height: 230))
        glow.color = color
        glow.colorBlendFactor = 1
        glow.blendMode = .add
        glow.alpha = ultimate ? 0.65 : 0.45
        node.addChild(glow)
        for k in 0..<3 {
            let path = CGMutablePath()
            let start = CGFloat(k) * 2 * .pi / 3
            path.addArc(center: .zero, radius: 88, startAngle: start, endAngle: start + 1.5, clockwise: false)
            path.addArc(center: .zero, radius: 46, startAngle: start + 2.2, endAngle: start + 1.6, clockwise: true)
            let arm = SKShapeNode(path: path)
            arm.strokeColor = k == 0 ? .white : color
            arm.lineWidth = ultimate ? 5 : 3
            arm.glowWidth = ultimate ? 4 : 2
            arm.lineCap = .round
            arm.alpha = 0.85
            node.addChild(arm)
        }
        if ultimate {
            let core = SKShapeNode(circleOfRadius: 30)
            core.fillColor = .black
            core.strokeColor = .white
            core.lineWidth = 2
            core.glowWidth = 6
            node.addChild(core)
        }
        node.setScale(0.05)
        node.zPosition = -0.5
        fxLayer.addChild(node)
        vortexNodes[id] = node
        return node
    }

    private func syncStuckSwords() {
        var alive = Set<Int>()
        for sword in engine.stuckSwords {
            alive.insert(sword.id)
            let node: SKNode
            if let existing = stuckSwordNodes[sword.id] {
                node = existing
            } else {
                node = makeSwordNode()
                // Tip down, buried in the floor.
                node.zRotation = .pi
                node.position = point(sword.position)
                node.setScale(0.85)
                fxLayer.addChild(node)
                stuckSwordNodes[sword.id] = node
            }
            node.position = point(sword.position)
            node.alpha = sword.timeLeft < 1.2 ? CGFloat(0.35 + 0.65 * abs(sin(sword.timeLeft * 12))) : 1
        }
        for (id, node) in stuckSwordNodes where !alive.contains(id) {
            stuckSwordNodes[id] = nil
            node.run(.sequence([.fadeOut(withDuration: 0.15), .removeFromParent()]))
        }
    }

    private func syncAffixes() {
        var alive = Set<Int>()
        for enemy in engine.enemies {
            guard let affix = enemy.affix else { continue }
            alive.insert(enemy.id)
            let node = affixNodes[enemy.id] ?? makeAffixNode(affix, radius: enemy.radius, id: enemy.id)
            node.position = point(enemy.position)
            switch affix {
            case .shield:
                // Engine angles grow clockwise on screen (y-down); the scene's grow counter-clockwise.
                node.zRotation = -CGFloat(enemy.shieldAngle)
            case .regen:
                // Pulses only while the heal runs; every hit pauses it, and the ring goes dim.
                if enemy.isRegenerating {
                    node.setScale(1 + 0.08 * CGFloat(sin(powerClock * 5)))
                    node.alpha = 0.9
                } else {
                    node.setScale(1)
                    node.alpha = enemy.health < enemy.maxHealth ? 0.25 : 0.45
                }
            case .reflect:
                node.alpha = enemy.reflectReady ? CGFloat(0.75 + 0.25 * sin(powerClock * 7)) : max(0, node.alpha - 0.08)
            }
        }
        for (id, node) in affixNodes where !alive.contains(id) {
            affixNodes[id] = nil
            node.removeFromParent()
        }
    }

    /// The shielded enemy whose guard absorbed a hit. The engine reports the bottom of the
    /// enemy (`position.y + radius`, engine space), so the nearest shielded one is the match.
    private func shieldedEnemyNode(blockingAt position: CGPoint) -> EnemyNode? {
        var best: (id: Int, distance: CGFloat)?
        for enemy in engine.enemies where enemy.shieldFacing != nil && enemy.isAlive {
            let dx = enemy.position.x - position.x
            let dy = enemy.position.y + enemy.radius - position.y
            let distance = dx * dx + dy * dy
            if distance < (best?.distance ?? enemy.radius * enemy.radius) { best = (enemy.id, distance) }
        }
        return best.flatMap { enemyNodes[$0.id] }
    }

    /// Scene point at the top of the `shielded` enemy hit on its open side at `position`
    /// (engine coordinates, y down), and its radius, for the open-side flash.
    private func shieldedEnemyTop(near position: CGPoint) -> (point: CGPoint, radius: CGFloat)? {
        var best: (enemy: Enemy, distance: CGFloat)?
        for enemy in engine.enemies where enemy.shieldFacing != nil && enemy.isAlive {
            let dx = enemy.position.x - position.x
            let dy = enemy.position.y - position.y
            let distance = dx * dx + dy * dy
            let reach = enemy.radius * 1.6
            if distance < (best?.distance ?? reach * reach) { best = (enemy, distance) }
        }
        guard let enemy = best?.enemy else { return nil }
        return (point(CGPoint(x: enemy.position.x, y: enemy.position.y - enemy.radius * 0.8)), enemy.radius)
    }

    private func makeAffixNode(_ affix: EliteAffix, radius: CGFloat, id: Int) -> SKShapeNode {
        let node: SKShapeNode
        switch affix {
        case .shield:
            let path = CGMutablePath()
            path.addArc(center: .zero, radius: radius + 9, startAngle: -CGFloat(GameEngine.shieldArc), endAngle: CGFloat(GameEngine.shieldArc), clockwise: false)
            node = SKShapeNode(path: path)
            node.strokeColor = Neon.gold
            node.lineWidth = 5
            node.glowWidth = 3
            node.lineCap = .round
        case .regen:
            node = SKShapeNode(circleOfRadius: radius + 6)
            node.strokeColor = Neon.lime
            node.lineWidth = 2
            node.glowWidth = 3
        case .reflect:
            node = SKShapeNode(circleOfRadius: radius + 7)
            node.strokeColor = UIColor(red: 0.85, green: 0.95, blue: 1, alpha: 1)
            node.fillColor = UIColor(white: 1, alpha: 0.08)
            node.lineWidth = 2.5
            node.glowWidth = 4
        }
        node.zPosition = 1
        fxLayer.addChild(node)
        affixNodes[id] = node
        return node
    }

    /// The evolved Mecha's arm cannons: a health bar under each, smoke once wrecked.
    private func syncCannons(_ dt: Double) {
        guard let boss = engine.enemies.first(where: { $0.kind == .boss && $0.isAlive && $0.cannonHealth.count == 2 && $0.finale?.isEvolved == true }) else {
            for mark in cannonMarks where !mark.isHidden { mark.isHidden = true }
            return
        }
        let full = max(1, boss.maxHealth * 0.07)
        for side in 0..<2 {
            let mark = cannonMarks[side]
            mark.isHidden = false
            let p = point(engine.cannonPosition(of: boss, side: side))
            mark.position = p
            let ratio = CGFloat(max(0, boss.cannonHealth[side] / full))
            let bar = mark.childNode(withName: "bar")
            bar?.isHidden = ratio <= 0
            bar?.childNode(withName: "fill")?.xScale = ratio
            if ratio <= 0 {
                cannonSmokeTimer[side] -= dt
                if cannonSmokeTimer[side] <= 0 {
                    cannonSmokeTimer[side] = 0.12
                    burst(at: p, color: UIColor(white: 0.35, alpha: 1), count: 2, speed: 50, lifetime: 0.6, scale: 0.6, angle: .pi / 2, spread: 0.8)
                    if Int(powerClock * 8) % 3 == 0 {
                        burst(at: p, color: .orange, count: 1, speed: 40, lifetime: 0.3, scale: 0.4, angle: .pi / 2, spread: 1)
                    }
                }
            }
        }
    }

    /// Engenheiro and Muralha: the listed slabs snap back up with a cyan flash.
    private func repairGround(_ indices: [Int]) {
        for i in indices where groundSegments.indices.contains(i) && groundStates[i] != .intact {
            groundStates[i] = .intact
            let segment = groundSegments[i]
            segment.removeAllActions()
            segment.position.y = groundTopY - 14
            segment.run(.moveTo(y: groundTopY, duration: 0.18))
            startGroundIdleLoop(on: segment, phaseOffset: i)
            segment.color = Neon.cyan
            segment.colorBlendFactor = 0.7
            segment.run(.customAction(withDuration: 0.4) { node, elapsed in
                (node as? SKSpriteNode)?.colorBlendFactor = max(0, 0.7 * (1 - elapsed / 0.4))
            })
            burst(at: CGPoint(x: segment.position.x, y: groundTopY), color: Neon.cyan, count: 14, speed: 160, lifetime: 0.4, scale: 0.45, angle: .pi / 2, spread: 1.6)
        }
    }
    private static let swordShotName = "swordShot"

    /// The evolved Seraph's thrown sword: its own art, big, under a hot pink glow.
    private func makeSwordNode() -> SKSpriteNode {
        let node = SKSpriteNode(color: .clear, size: CGSize(width: 40, height: 40))
        let halo = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: 70, height: 70))
        halo.color = Neon.magenta
        halo.colorBlendFactor = 1
        halo.blendMode = .add
        halo.alpha = 0.6
        halo.run(.repeatForever(.sequence([
            .group([.scale(to: 1.25, duration: 0.1), .fadeAlpha(to: 0.85, duration: 0.1)]),
            .group([.scale(to: 0.9, duration: 0.1), .fadeAlpha(to: 0.4, duration: 0.1)]),
        ])))
        node.addChild(halo)
        let frames = SpriteAnimations.projectileFrames(BulletKind.sword.art)
        let sword = SKSpriteNode(texture: frames[0], size: CGSize(width: 96, height: 96))
        sword.zPosition = 1
        sword.name = Self.swordShotName
        sword.run(.repeatForever(.animate(with: frames, timePerFrame: 1.0 / 12)))
        node.addChild(sword)
        return node
    }

    /// The evolved Mecha's cannonball: a real iron ball, tumbling, wrapped in a faint fiery haze.
    private func makeCannonballNode() -> SKSpriteNode {
        let node = SKSpriteNode(color: .clear, size: CGSize(width: 28, height: 28))
        let haze = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: 44, height: 44))
        haze.color = UIColor(red: 1, green: 0.42, blue: 0.08, alpha: 1)
        haze.colorBlendFactor = 1
        haze.blendMode = .add
        haze.alpha = 0.55
        haze.run(.repeatForever(.sequence([
            .group([.scale(to: 1.15, duration: 0.12), .fadeAlpha(to: 0.7, duration: 0.12)]),
            .group([.scale(to: 0.9, duration: 0.12), .fadeAlpha(to: 0.4, duration: 0.12)]),
        ])))
        node.addChild(haze)
        let ball = SKSpriteNode(texture: SceneTextures.cannonball, size: CGSize(width: 24, height: 24))
        ball.zPosition = 1
        ball.run(.repeatForever(.rotate(byAngle: .pi * 2, duration: 0.6)))
        node.addChild(ball)
        return node
    }

    /// Enemy shots: animated projectile art over a flashing halo, sized well above the player's
    /// balls so the eye can single them out in a crowded screen. Standard shots wear the
    /// shooter's own art and fly nose-first; the tougher kinds keep a shared, spinning look and
    /// halo color so unbreakable and dangerous shots read at a glance.
    private func makeBulletNode(_ kind: BulletKind, art: String) -> SKSpriteNode {
        if kind == .sword { return makeSwordNode() }
        if kind == .cannonball { return makeCannonballNode() }
        let (haloColor, side, spin, beat): (UIColor, CGFloat, Double, Double) = switch kind {
        case .standard: (UIColor(red: 1, green: 0.1, blue: 0.1, alpha: 1), art.contains("Boss") ? 42 : 36, 0, 0.14)
        case .armored: (UIColor(red: 0.6, green: 0.2, blue: 1, alpha: 1), 40, 1.6, 0.2)
        case .heavy: (UIColor(red: 1, green: 0.5, blue: 0, alpha: 1), 50, 1.1, 0.18)
        case .lethal, .sword, .cannonball: (UIColor(red: 1, green: 0, blue: 0.25, alpha: 1), 55, 0.5, 0.09)
        }
        let node = SKSpriteNode(color: .clear, size: CGSize(width: side + 2, height: side + 2))
        let halo = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: side * 1.6, height: side * 1.6))
        halo.color = haloColor
        halo.colorBlendFactor = 1
        halo.blendMode = .add
        halo.alpha = 0.7
        halo.run(.repeatForever(.sequence([
            .group([.scale(to: 1.2, duration: beat), .fadeAlpha(to: 0.95, duration: beat)]),
            .group([.scale(to: 0.85, duration: beat), .fadeAlpha(to: 0.45, duration: beat)]),
        ])))
        node.addChild(halo)
        if kind == .lethal {
            // Contracting warning ring so the run-ending shot is impossible to miss.
            let warning = SKShapeNode(circleOfRadius: side * 0.75)
            warning.strokeColor = .white
            warning.lineWidth = 2
            warning.fillColor = .clear
            warning.run(.repeatForever(.sequence([
                .group([.scale(to: 1.5, duration: 0), .fadeAlpha(to: 0, duration: 0)]),
                .group([.scale(to: 1, duration: 0.35), .fadeAlpha(to: 0.9, duration: 0.35)]),
            ])))
            node.addChild(warning)
        }
        let frames = SpriteAnimations.projectileFrames(art)
        let shot = SKSpriteNode(texture: frames[0], size: CGSize(width: side, height: side))
        shot.zPosition = 1
        shot.run(.repeatForever(.animate(with: frames, timePerFrame: 1.0 / 12)))
        if spin > 0 {
            shot.run(.repeatForever(.rotate(byAngle: .pi * 2, duration: spin)))
        } else {
            shot.name = Self.aimedShotName
        }
        node.addChild(shot)
        return node
    }

    private func syncHero(_ dt: Double) {
        let position = point(engine.heroPosition)

        // Horizontal velocity drives lean, run bob and facing.
        let instant = heroPrevX.map { (engine.heroX - $0) / CGFloat(max(dt, 0.001)) } ?? 0
        heroPrevX = engine.heroX
        heroVelocity += (instant - heroVelocity) * CGFloat(min(1, dt * 12))
        let moving = min(1, abs(heroVelocity) / 220)
        runPhase += dt * 14 * Double(moving)

        updateHeroPose(dt)
        updateHeroMovementDust(hitStop > 0 ? 0 : dt)

        // Idle art faces left: flip when aiming (or moving) right. Dash and shoot frames are already directional.
        let aimX = cos(engine.aimAngle)
        if engine.aimTargetID != nil, abs(aimX) > 0.3 {
            heroTargetFacing = aimX > 0 ? -1 : 1
        } else if abs(heroVelocity) > 40 {
            heroTargetFacing = heroVelocity > 0 ? -1 : 1
        }
        heroFacing += (heroTargetFacing - heroFacing) * CGFloat(min(1, dt * 16))
        // Turning in place: the art narrows to its edge and flips at the midpoint (no copy).
        let facingScale = heroPose == .idle ? (heroFacing >= 0 ? 1 : -1) * (0.82 + 0.18 * abs(heroFacing)) : 1

        let stretchGoal = heroIsDashing ? min(MotionFeel.dashStretchMax, abs(heroVelocity) / MotionFeel.dashStretchSpeed) : 0
        heroStretch += (stretchGoal - heroStretch) * CGFloat(min(1, dt * 18))

        let motionDT = hitStop > 0 ? 0 : dt
        heroMotion.update(dt: motionDT, velocity: heroVelocity,
                          grounded: heroPose != .surprised && heroPose != .hurt)
        let push = heroMotion.offset
        let squash = heroMotion.squash

        // The frames carry gait and breathing; these only add weight on top.
        let breath = CGFloat(sin(sceneTime * 2.6))
        let breathAmount: CGFloat = heroPose == .idle ? 0.015 : 0
        let bob = heroPose == .idle ? CGFloat(abs(sin(runPhase))) * 2 * moving : 0

        hero.position = CGPoint(x: position.x + push.dx, y: position.y + push.dy + bob)
        hero.xScale = facingScale * (1 - breath * breathAmount * 0.5 + squash * 0.75) * (1 + heroStretch)
        hero.yScale = (1 + breath * breathAmount - squash) * (1 - heroStretch * 0.6)
        hero.zRotation = max(-0.3, min(0.3, heroMotion.tilt))
        // Weight on the feet (player 2026-12-22 #3 (f)): the lean and the squash pivot on the
        // soles, not on the middle of the sprite, so a crouch sinks the body into its legs, a
        // stretch rises off them and a lean tips the body over planted feet instead of
        // sliding them. `footPlant` < 1 leaves a little sway at the feet.
        let sole = Self.heroFootDrop * hero.yScale
        hero.position.x -= MotionFeel.footPlant * sole * sin(hero.zRotation)
        hero.position.y += MotionFeel.footPlant * (sole * cos(hero.zRotation) - Self.heroFootDrop)

        // Contact shadow: stretched along a dash, pulled under the recoil and the lean, smaller
        // and fainter as the body lifts, and squashed as the body squashes.
        let stretch = heroPose == .dash ? min(0.35, abs(heroVelocity) / 900) : 0
        let lift = max(0, bob + push.dy)
        let contact = 1 / (1 + lift / 24)
        heroShadow.position = CGPoint(x: position.x + push.dx * 0.5 - heroVelocity * 0.02 - heroMotion.tilt * 30,
                                      y: position.y - 19)
        heroShadow.xScale = (0.55 + 0.45 * contact) * (1 - breath * 0.03 + stretch + squash * 0.6)
        heroShadow.yScale = (0.55 + 0.45 * contact) * (1 - breath * 0.03)
        heroShadow.alpha = 0.55 * (0.4 + 0.6 * contact)

        heroGlow.position = CGPoint(x: position.x, y: position.y + bob)
        hero.alpha = engine.heroInvulnerability > 0 ? (sin(sceneTime * 32) > 0 ? 0.35 : 1) : 1
        heroGlow.alpha = 0.18 + 0.04 * breath + 0.1 * CGFloat(engine.specialEnergy) + (engine.canPulse ? 0.15 * CGFloat(sin(sceneTime * 6) + 1) : 0)
        heroGlow.setScale(1 + breath * 0.04)
        if !confusionRig.isHidden {
            confusionRig.position = CGPoint(x: position.x, y: position.y + 44 + bob)
        }
        pulseAura.isHidden = !engine.canPulse
        if engine.canPulse {
            let beat = CGFloat(sin(ultimateAuraPhase))
            pulseAura.position = CGPoint(x: position.x, y: position.y + 14 + bob)
            pulseAura.setScale(1 + 0.08 * beat)
            pulseAura.alpha = 0.7 + 0.3 * beat
            pulseAura.strokeColor = beat > 0 ? engine.config.ultimate.tint : .white
        }

        if renderedCharacter != engine.config.character {
            let swapped = renderedCharacter != nil
            renderedCharacter = engine.config.character
            heroGlow.color = engine.config.character.tint
            if swapped { heroTransform() }
        }
        if heroMotion.hurtWhite {
            // The impact frame: white for a beat, then the coral fade.
            hero.color = .white
            hero.colorBlendFactor = 0.9
        } else if heroMotion.hurtTint > 0 {
            hero.color = Neon.coral
            hero.colorBlendFactor = 0.75 * heroMotion.hurtTint
        } else {
            hero.color = engine.config.character.tint
            hero.colorBlendFactor = engine.config.character == .vanguard ? 0 : 0.35
        }
        updateGear(dt)

        let freeAim = engine.manualAimPoint
        let showAim = engine.phase == .playing && (engine.aimTargetID != nil || freeAim != nil)
        // Same clamp the engine applies at launch, so the guide shows where balls really go.
        let angle = min(max(engine.aimAngle, -.pi + 0.22), -0.22)
        let origin = CGPoint(x: engine.heroX, y: engine.heroY - 18)
        let width = engine.arenaSize.width
        let visibleDots = freeAim == nil ? Self.autoAimDots : Self.aimDotCount
        for (i, dot) in aimDots.enumerated() {
            dot.isHidden = !showAim || i >= visibleDots
            let distance = 34 + CGFloat(i) * 17 + CGFloat(fmod(sceneTime * 40, 17))
            // Free aim previews the bank shot: the guide folds back off the side walls.
            var x = origin.x + cos(angle) * distance
            if freeAim != nil, width > 0 {
                x = x.truncatingRemainder(dividingBy: 2 * width)
                if x < 0 { x += 2 * width }
                if x > width { x = 2 * width - x }
            }
            dot.position = point(CGPoint(x: x, y: origin.y + sin(angle) * distance))
        }
        if engine.phase == .playing, let freeAim {
            aimMarker.isHidden = false
            aimMarker.position = point(freeAim)
        } else {
            aimMarker.isHidden = true
        }
        let manual = engine.manualTargetID != nil || freeAim != nil
        if manual != reticleManual {
            reticleManual = manual
            let color = manual ? Neon.accent : Neon.primary
            reticle.strokeColor = color.withAlphaComponent(manual ? 1 : 0.8)
            reticleTicks.strokeColor = color
            aimDots.forEach { $0.color = color }
        }
        if showAim, let id = engine.aimTargetID, let target = engine.enemies.first(where: { $0.id == id }) {
            reticle.isHidden = false
            reticle.position = point(target.position)
            sizeReticle(radius: target.radius + (manual ? 14 : 8), manual: manual)
        } else {
            reticle.isHidden = true
        }
    }

    /// Sizes the reticle by its path, not by scale: scaling the 10 pt circle also scaled its
    /// stroke and ticks, so on the boss it swelled into a fat donut with square tabs (~21 pt
    /// stroke). Now the stroke follows `ReticleStyle` (no thicker than on a regular enemy, thinner
    /// on the boss) and the ticks stay short across the line. Rebuilt only when the radius changes.
    private func sizeReticle(radius: CGFloat, manual: Bool) {
        let key = (radius * 2).rounded() / 2
        guard key != reticleSize.radius || manual != reticleSize.manual else { return }
        reticleSize = (key, manual)
        let fade = min(1, max(0, (key - ReticleStyle.peakRadius) / (ReticleStyle.bigRadius - ReticleStyle.peakRadius)))
        let growth = min(ReticleStyle.maxStrokeGrowth, max(1, key / 10))
            + (ReticleStyle.bigGrowth - ReticleStyle.maxStrokeGrowth) * fade
        let stroke = (manual ? 3 : 2) * growth
        reticle.path = CGPath(ellipseIn: CGRect(x: -key, y: -key, width: key * 2, height: key * 2), transform: nil)
        reticle.lineWidth = stroke
        reticle.glowWidth = 2 * growth
        // Ticks cross the line: 0.6–1.4 × radius on small targets (the old look at 10 pt),
        // at most `tickReach` pt inside and outside on big ones.
        let inner = max(key * 0.6, key - ReticleStyle.tickReach)
        let outer = min(key * 1.4, key + ReticleStyle.tickReach)
        let tick = CGMutablePath()
        for i in 0..<4 {
            let angle = CGFloat(i) * .pi / 2
            tick.move(to: CGPoint(x: cos(angle) * inner, y: sin(angle) * inner))
            tick.addLine(to: CGPoint(x: cos(angle) * outer, y: sin(angle) * outer))
        }
        reticleTicks.path = tick
        reticleTicks.lineWidth = stroke
    }

    private func spawnXPMotes(at p: CGPoint, count: Int) {
        let cap = fieldCrowd() > 0.5 ? XPMotes.busyCap : XPMotes.cap
        for _ in 0..<count where xpMotes.count < cap {
            let node = xpMotePool.popLast() ?? {
                let node = SKSpriteNode(texture: SceneTextures.glow)
                node.size = CGSize(width: XPMotes.size, height: XPMotes.size)
                node.color = Neon.heroBlue.mixed(with: .white, by: 0.35)
                node.colorBlendFactor = 1
                node.blendMode = .add
                node.zPosition = Self.underBulletsZ
                return node
            }()
            // Thrown up and out of the kill first, so the swoop down reads as "coming to you".
            let angle = CGFloat.random(in: (.pi * 0.12)...(.pi * 0.88))
            let reach = CGFloat.random(in: XPMotes.throwDistance)
            let control = CGPoint(x: p.x + cos(angle) * reach, y: p.y + sin(angle) * reach)
            node.position = p
            node.alpha = 0
            node.xScale = 1
            fxLayer.addChild(node)
            xpMotes.append(XPMote(node: node, start: p, control: control,
                                  duration: .random(in: XPMotes.flight), last: p))
        }
    }

    private func syncXPMotes(_ dt: Double) {
        guard !xpMotes.isEmpty else { return }
        let target = CGPoint(x: hero.position.x, y: hero.position.y + 14)
        var landed = 0
        for i in xpMotes.indices.reversed() {
            xpMotes[i].age += dt
            let mote = xpMotes[i]
            let u = min(1, mote.age / mote.duration)
            guard u < 1 else {
                mote.node.removeFromParent()
                xpMotePool.append(mote.node)
                xpMotes.remove(at: i)
                landed += 1
                continue
            }
            // Ease-in along the curve: a lazy lift off the kill, then a fast dive into the hero.
            let e = CGFloat(u * u)
            let a = (1 - e) * (1 - e), b = 2 * (1 - e) * e, c = e * e
            let position = CGPoint(x: a * mote.start.x + b * mote.control.x + c * target.x,
                                   y: a * mote.start.y + b * mote.control.y + c * target.y)
            let dx = position.x - mote.last.x, dy = position.y - mote.last.y
            if dt > 0, dx != 0 || dy != 0 {
                mote.node.zRotation = atan2(dy, dx)
                mote.node.xScale = min(XPMotes.maxStretch, 1 + hypot(dx, dy) / CGFloat(dt) / XPMotes.stretchSpeed)
            }
            mote.node.position = position
            mote.node.alpha = CGFloat(min(1, mote.age / XPMotes.fadeIn))
            xpMotes[i].last = position
        }
        guard landed > 0 else { return }
        // Landings blink the hero (flares there merge into one) and ring the climbing chime.
        flare(at: target, color: Neon.heroBlue, size: 34 + 6 * CGFloat(min(3, landed)), duration: 0.12)
        // The sound engine spaces the glints and eases them down in a long stream (`GemMix`).
        let step = sceneTime - xpLastGem < XPMotes.gemStreakWindow ? min(XPMotes.gemSteps - 1, xpGemStep + 1) : 0
        if feedback.sound.playGem(step: step, landed: landed, volume: XPMotes.gemVolume) {
            xpGemStep = step
            xpLastGem = sceneTime
        }
    }

    private func syncUltimateFuse(_ dt: Double) {
        guard engine.canPulse else {
            ultimateFuseTimer = 0
            return
        }
        let ratio = engine.ultimateHoldRatio
        ultimateAuraPhase += dt * (UltimateFuse.auraSlow + (UltimateFuse.auraFast - UltimateFuse.auraSlow) * ratio)
        // Just holding (empty screen): the aura alone keeps the reminder.
        guard ratio > 0 else { return }
        ultimateFuseTimer -= dt
        guard ultimateFuseTimer <= 0 else { return }
        ultimateFuseTimer = UltimateFuse.slowEvery + (UltimateFuse.fastEvery - UltimateFuse.slowEvery) * ratio
        let center = CGPoint(x: hero.position.x, y: hero.position.y + 14)
        let tint = engine.config.ultimate.tint
        ring(at: center, color: ratio > 0.7 ? tint.mixed(with: .white, by: 0.4) : tint,
             from: UltimateFuse.ringFrom, to: UltimateFuse.ringTo, duration: 0.3, width: 2 + 2 * CGFloat(ratio))
        if sceneTime >= ultimateFuseQuietUntil {
            feedback.sound.playFuseTick(ratio: ratio)
        }
    }

    // MARK: Hero frame animation

    private func heroFrames(_ action: String) -> [SKTexture] {
        SpriteAnimations.frames("SpriteHero", action)
    }

    private var heroIsDashing: Bool { heroPose == .dashIn || heroPose == .dash }

    /// Movement → dash (anticipation, blur loop, brake); launches → shoot cycle; otherwise idle.
    private func updateHeroPose(_ dt: Double) {
        let speed = abs(heroVelocity)
        // While dashing, only a clear push the other way turns the hero around; the smoothed
        // velocity wobbling through zero as it brakes must not flicker between left and right art.
        let direction: CGFloat = heroIsDashing && heroVelocity * heroDashDirection > -120
            ? heroDashDirection
            : (heroVelocity >= 0 ? 1 : -1)
        let shooting = sceneTime - heroLastShot < 0.32

        // During the opening beat, hold the surprised "!!" pose unless the player dashes.
        if heroPose == .surprised {
            if speed > 75 {
                startHeroDash(direction: direction, reversing: false)
                heroAnimator.update(hitStop > 0 ? 0 : dt)
                return
            }
            if engine.runIntroElapsed != nil {
                heroAnimator.update(hitStop > 0 ? 0 : dt)
                return
            } else if shooting {
                enterHeroShoot()
            } else {
                enterHeroIdle()
            }
        }
        if heroPose == .hurt {
            guard heroAnimator.isFinished else {
                heroAnimator.update(hitStop > 0 ? 0 : dt)
                return
            }
            if shooting {
                enterHeroShoot()
            } else {
                enterHeroIdle()
            }
        }

        if heroIsDashing {
            heroSlowTime = speed < 40 ? heroSlowTime + dt : 0
        }
        let wantsDash = heroIsDashing ? heroSlowTime < 0.06 : speed > 75

        if wantsDash {
            if !heroIsDashing || direction != heroDashDirection {
                startHeroDash(direction: direction, reversing: heroIsDashing)
            } else if heroPose == .dashIn, heroAnimator.isFinished {
                heroPose = .dash
                heroAnimator.play("dash", frames: heroFrames(heroDashDirection > 0 ? "DashRight" : "DashLeft"), sequence: [1, 2], fps: 16, playback: .loop)
            }
            heroStreakTimer -= dt
            if heroStreakTimer <= 0, abs(heroVelocity) > MotionFeel.streakMinSpeed {
                heroStreakTimer = MotionFeel.streakEvery
                spawnHeroStreak()
            }
        } else if heroIsDashing {
            // Brake on the landing frame and kick up dust ahead of the feet; the body crouches
            // and tips forward, then springs back upright.
            heroMotion.squash(MotionFeel.brakeSquash)
            heroMotion.tip(-heroDashDirection * MotionFeel.brakeTip)
            heroPose = .dashOut
            heroAnimator.play("dashOut", frames: heroFrames(heroDashDirection > 0 ? "DashRight" : "DashLeft"), sequence: [3], fps: 9, playback: .once)
            heroDust(direction: heroDashDirection, count: 8)
            heroStopDust(direction: heroDashDirection, strength: 1)
            // Come out of the dash facing the way it went (idle art faces left).
            heroFacing = heroDashDirection > 0 ? -1 : 1
            heroTargetFacing = heroFacing
        } else {
            switch heroPose {
            case .dashOut where heroAnimator.isFinished:
                if shooting {
                    enterHeroShoot()
                } else {
                    enterHeroIdle()
                }
            case .shoot where !shooting:
                heroPose = .shootOut
                heroAnimator.play("shootOut", frames: heroFrames("Shoot"), sequence: [0], fps: 9, playback: .once)
            case .shootOut where heroAnimator.isFinished:
                enterHeroIdle()
            default:
                break
            }
        }
        heroAnimator.update(hitStop > 0 ? 0 : dt)
    }

    private func startHeroDash(direction: CGFloat, reversing: Bool) {
        heroPose = .dashIn
        heroDashDirection = direction
        heroSlowTime = 0
        heroAnimator.play("dashIn", frames: heroFrames(direction > 0 ? "DashRight" : "DashLeft"), sequence: [0], fps: 20, playback: .once)
        heroDust(direction: -direction, count: reversing ? 12 : 8)
        heroStreakTimer = 0
        if !reversing {
            // Crouch into the push-off and lean into the run.
            heroMotion.squash(MotionFeel.pushSquash)
            heroMotion.tip(-direction * MotionFeel.pushTip)
        }
        if reversing {
            // Hard cut back: a squash and a flare at the feet.
            heroMotion.squash(0.12)
            heroMotion.tip(-direction * MotionFeel.brakeTip)
            flare(at: CGPoint(x: hero.position.x, y: hero.position.y - 14), color: engine.config.character.tint, size: 30, duration: 0.12)
        }
    }

    private func enterHeroIdle() {
        heroPose = .idle
        heroAnimator.play("idle", frames: heroFrames("Idle"), fps: 6, playback: .loop)
    }

    private func enterHeroHurt() {
        heroPose = .hurt
        heroAnimator.play("hurt", frames: heroFrames("Hit"), fps: 14, playback: .once)
    }

    private func enterHeroSurprised() {
        heroPose = .surprised
        heroAnimator.play("surprised", frames: heroFrames("Surprised"), sequence: [0, 1, 2, 1, 2, 1, 2, 3], fps: 7, playback: .once)
    }

    /// Pops animated pixel-art "!!" exclamation marks above the hero at the start of a run.
    private func spawnHeroSurprisedAlert() {
        let frames = (1...4).map { index -> SKTexture in
            let name = String(format: "SpriteAlertExclamation_%02d", index)
            return SKTexture(imageNamed: name)
        }
        let badge = SKSpriteNode(texture: frames.first, size: CGSize(width: 64, height: 64))
        badge.position = CGPoint(x: hero.position.x, y: hero.position.y + 68)
        badge.zPosition = 4
        badge.setScale(0.2)
        heroLayer.addChild(badge)

        let anim = SKAction.repeatForever(.animate(with: frames, timePerFrame: 0.11))
        badge.run(anim, withKey: "exclAnim")

        let popIn = SKAction.sequence([
            .scale(to: 1.28, duration: 0.12),
            .scale(to: 0.96, duration: 0.08),
            .scale(to: 1.08, duration: 0.08),
            .scale(to: 1.0, duration: 0.08)
        ])
        let follow = SKAction.customAction(withDuration: 1.45) { [weak self] node, _ in
            guard let self else { return }
            node.position.x = self.hero.position.x
        }
        let fadeOut = SKAction.group([
            .fadeOut(withDuration: 0.22),
            .scale(to: 0.4, duration: 0.22)
        ])
        badge.run(.sequence([
            .group([popIn, follow]),
            fadeOut,
            .removeFromParent()
        ]))
    }

    private func enterHeroShoot() {
        heroPose = .shoot
        // Fire → recoil → charge, then hold the charge until the next launch restarts it.
        heroAnimator.play("shoot", frames: heroFrames("Shoot"), sequence: [2, 3, 1], fps: 22, playback: .once)
    }

    /// Called for every launch, in sync with the muzzle flash.
    private func heroDidShoot(color: UIColor) {
        heroLastShot = sceneTime
        guard !heroIsDashing, heroPose != .dashOut, heroPose != .hurt else { return }
        enterHeroShoot()
        // Twin shoulder cannons flare on the firing frame.
        for side: CGFloat in [-1, 1] {
            let tip = CGPoint(x: hero.position.x + side * 20, y: hero.position.y + 38)
            flare(at: tip, color: color, size: 22, duration: 0.08, rotation: .pi / 2)
        }
    }

    // MARK: Confusion (evolved Seraph)

    /// Two magenta arrows chasing each other in a circle over the hero's head: left and right
    /// are swapped while it spins.
    private func buildConfusionRig() {
        confusionRig.zPosition = 6
        confusionRig.isHidden = true
        let spinner = SKNode()
        spinner.name = "spinner"
        for i in 0..<2 {
            let arrow = SKLabelNode(text: i == 0 ? "⇄" : "?")
            arrow.fontName = "AvenirNext-Heavy"
            arrow.fontSize = i == 0 ? 22 : 16
            arrow.fontColor = Neon.magenta
            arrow.verticalAlignmentMode = .center
            arrow.horizontalAlignmentMode = .center
            arrow.position = CGPoint(x: i == 0 ? -14 : 14, y: 0)
            spinner.addChild(arrow)
        }
        let halo = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: 70, height: 40))
        halo.color = Neon.magenta
        halo.colorBlendFactor = 1
        halo.blendMode = .add
        halo.alpha = 0.35
        halo.zPosition = -1
        confusionRig.addChild(halo)
        confusionRig.addChild(spinner)
        heroLayer.addChild(confusionRig)
    }

    private func setConfused(_ on: Bool) {
        let spinner = confusionRig.childNode(withName: "spinner")
        if on {
            confusionRig.isHidden = false
            confusionRig.removeAllActions()
            confusionRig.setScale(0.2)
            confusionRig.alpha = 0
            confusionRig.run(.group([.scale(to: 1, duration: 0.2), .fadeIn(withDuration: 0.2)]))
            spinner?.removeAllActions()
            spinner?.run(.repeatForever(.sequence([
                .scaleX(to: -1, duration: 0.45),
                .scaleX(to: 1, duration: 0.45),
            ])), withKey: "swap")
            hero.run(.sequence([.colorize(with: Neon.magenta, colorBlendFactor: 0.6, duration: 0.1),
                                .colorize(withColorBlendFactor: 0, duration: 0.4)]))
        } else {
            confusionRig.run(.sequence([.group([.scale(to: 0.2, duration: 0.2), .fadeOut(withDuration: 0.2)]), .hide()]))
        }
    }

    /// Picking another character on the home screen: the hero flashes into the new color.
    private func heroTransform() {
        let tint = engine.config.character.tint
        let center = CGPoint(x: hero.position.x, y: hero.position.y + 14)
        heroMotion.squash(0.14)
        flare(at: center, color: tint, size: 110, duration: 0.3)
        ring(at: center, color: tint, from: 12, to: 90, duration: 0.4, width: 4)
        burst(at: center, color: tint, count: 22, speed: 170, lifetime: 0.5, scale: 0.4, angle: .pi / 2, spread: .pi)
        feedback.sound.play(.select, volume: 0.6)
        feedback.haptics.impact(.medium)
    }

    /// A thin speed line left behind the dashing hero: it trails off backwards and thins out.
    /// Pooled and capped at `MotionFeel.maxStreaks`.
    private func spawnHeroStreak() {
        guard activeHeroStreaks < MotionFeel.maxStreaks else { return }
        let streak = heroStreakPool.popLast() ?? {
            let node = SKSpriteNode(color: .white, size: CGSize(width: 1, height: 2))
            node.blendMode = .add
            node.colorBlendFactor = 1
            node.zPosition = -0.6
            return node
        }()
        let back = -heroDashDirection
        streak.anchorPoint = CGPoint(x: back > 0 ? 0 : 1, y: 0.5)
        streak.size = CGSize(width: CGFloat.random(in: 18...34), height: CGFloat.random(in: 1.5...2.5))
        streak.position = CGPoint(x: hero.position.x + back * 14, y: hero.position.y + CGFloat.random(in: -12...18))
        streak.color = engine.config.character.tint.mixed(with: .white, by: 0.5)
        streak.alpha = 0.7
        streak.xScale = 1
        heroLayer.addChild(streak)
        activeHeroStreaks += 1
        let drift = SKAction.moveBy(x: back * 26, y: 0, duration: 0.18)
        drift.timingMode = .easeOut
        streak.run(.sequence([
            .group([drift, .scaleX(to: 0.2, duration: 0.18), .fadeOut(withDuration: 0.18)]),
            .removeFromParent(),
        ])) { [weak self, weak streak] in
            guard let self else { return }
            self.activeHeroStreaks -= 1
            if let streak { self.heroStreakPool.append(streak) }
        }
    }

    /// A flat glow on the top edge where an enemy drops in: it opens wide and closes in 0.3 s.
    /// Pooled and capped at `MotionFeel.maxRifts`, dimmer when the field is busy.
    private func spawnRift(atX x: CGFloat, radius: CGFloat, color: UIColor) {
        guard activeRifts < MotionFeel.maxRifts else { return }
        let rift = riftPool.popLast() ?? {
            let node = SKSpriteNode(texture: SceneTextures.glow)
            node.blendMode = .add
            node.colorBlendFactor = 1
            return node
        }()
        rift.color = color
        rift.size = CGSize(width: radius * 5, height: radius * 3)
        rift.position = CGPoint(x: x, y: size.height)
        rift.xScale = 0.3
        rift.yScale = 0.5
        rift.alpha = 0.85 * (1 - 0.5 * fieldCrowd())
        arenaTransition.addChild(rift)
        activeRifts += 1
        let open = SKAction.scaleX(to: 1.2, duration: 0.3)
        open.timingMode = .easeOut
        rift.run(.sequence([
            .group([open, .scaleY(to: 0.15, duration: 0.3), .fadeOut(withDuration: 0.3)]),
            .removeFromParent(),
        ])) { [weak self, weak rift] in
            guard let self else { return }
            self.activeRifts -= 1
            if let rift, self.riftPool.count < MotionFeel.maxRifts { self.riftPool.append(rift) }
        }
    }

    /// Wave colors, matching the wave banner's tint.
    // MARK: Boss cinematic

    /// Top 78% solid, the bottom fading out: the flood's leading edge is soft.
    private static let floodTexture: SKTexture = {
        let size = CGSize(width: 4, height: 128)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.white.cgColor, UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.78, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        return SKTexture(image: image)
    }()

    /// The scene's half of `BossCinematic`, on the engine's continuous opening clock
    /// (`bossOpeningElapsed`, no gap from the wave's start to the landing): the flood over the
    /// arena, full through the spawn, drained after it, and the boss's way out of the art.
    private func syncBossCinematic() {
        guard let cinematic = bossCinematic else { return }
        guard let opening = engine.bossOpeningElapsed else {
            endBossCinematic()
            return
        }
        typealias C = BossCinematic
        let entrance = max(0, opening - GameEngine.bossSpawnLead)
        let flood = C.smooth(C.ramp(opening, 0, C.floodEnd))
        let drain = C.smooth(C.ramp(entrance, C.drainStart, C.drainEnd))
        if cinematic.spawned, engine.bossEntranceElapsed != nil {
            syncBossEmergence(entrance, variant: cinematic.variant)
        }
        syncBurnEmbers(entrance: opening >= GameEngine.bossSpawnLead ? entrance : nil, variant: cinematic.variant)
        layoutFlood(cover: flood * (1 - drain), strength: flood * (1 - drain * drain))
    }

    /// The flood sprite from the top of the arena down to `cover` (0…1), at `strength` of its
    /// full opacity. Reduce Motion: the color only fades, it doesn't sweep.
    private func layoutFlood(cover: Double, strength: Double) {
        let o: CGFloat = 40
        bossFlood.isHidden = strength <= 0.001
        bossFlood.position = CGPoint(x: size.width / 2, y: size.height + o)
        bossFlood.size = CGSize(width: size.width + 2 * o, height: (size.height + 2 * o) * 1.25)
        bossFlood.yScale = Depth.reduceMotion ? 1 : max(0.001, CGFloat(cover))
        bossFlood.alpha = BossCinematic.floodAlpha * CGFloat(strength)
    }

    /// FÚRIA TOTAL opens like the boss wave (`FuryCinematic`): the arena floods with the boss's
    /// intro color, the card opens from the boss (SwiftUI, around `FuryCinematic.focus`), burns
    /// away from it, and the color drains up out of the arena as the fight resumes.
    private func startFury() {
        furyClock = 0
        bossFlood.color = BossCinematic.tint(engine.bossVariant)
        FuryCinematic.focus = nil
        guard let view, let window = view.window,
              let boss = engine.enemies.first(where: { $0.kind == .boss && $0.isAlive }) else { return }
        let p = enemyNodes[boss.id]?.position ?? point(boss.position)
        FuryCinematic.focus = view.convert(convertPoint(toView: p), to: window)
    }

    private func syncFuryFlood(_ raw: Double) {
        guard var clock = furyClock, bossCinematic == nil else { return }
        typealias F = FuryCinematic
        if let card = engine.spellCutInElapsed {
            clock = card
        } else if engine.phase == .playing {
            clock = max(clock, GameEngine.spellCutInDuration) + raw
        }
        guard clock < F.drainEnd, engine.phase != .menu, engine.phase != .gameOver else {
            furyClock = nil
            bossFlood.isHidden = true
            return
        }
        furyClock = clock
        let flood = BossCinematic.smooth(BossCinematic.ramp(clock, 0, F.floodEnd))
        let drain = BossCinematic.smooth(BossCinematic.ramp(clock, F.drainStart, F.drainEnd))
        layoutFlood(cover: flood * (1 - drain), strength: flood * (1 - drain * drain))
    }

    /// The boss's body starts over the boss in the intro art (same place, same size, so the art
    /// burning away uncovers it), swells a little toward the camera as it breaks out, then glides
    /// back to its post, shrinking into the distance; its floor shadow firms up as it arrives.
    /// The boss is untouchable for the whole entrance, so the drawn body may leave the engine's
    /// position; from `.bossArrived` on it is back on it.
    private func syncBossEmergence(_ entrance: Double, variant: BossVariant) {
        guard let boss = engine.enemies.first(where: { $0.kind == .boss && $0.isAlive }),
              let node = enemyNodes[boss.id] else { return }
        typealias C = BossCinematic
        let post = point(CGPoint(x: boss.position.x, y: boss.holdY))
        node.position = post
        if Depth.reduceMotion {
            // No break-out: the engine's own smooth descent, from above the arena.
            node.setEmergence(offset: CGVector(dx: 0, dy: boss.holdY - boss.position.y), scale: 1, presence: 1)
            return
        }
        let from = bossEmergeFrom ?? emergeStart(node: node, post: post, variant: variant)
        bossEmergeFrom = from
        if bossRoarPending {
            bossRoarPending = false
            node.roar()
        }
        let move = CGFloat(C.smoother(C.ramp(entrance, C.moveStart, C.moveEnd)))
        let swell = 1 + C.breakSwell * CGFloat(sin(.pi * C.ramp(entrance, 0, C.moveStart + 0.4)))
        let scale = (from.scale + (1 - from.scale) * move) * swell
        node.setEmergence(offset: CGVector(dx: from.offset.dx * (1 - move), dy: from.offset.dy * (1 - move)),
                          scale: scale, presence: move)
    }

    /// Where the boss is in the intro art, in this scene: the art fills the window
    /// (`BossCinematic.bossOnScreen`), so it goes window → view → scene (camera included).
    private func emergeStart(node: EnemyNode, post: CGPoint, variant: BossVariant) -> (offset: CGVector, scale: CGFloat) {
        guard let view, let window = view.window else { return (.zero, 1) }
        let art = BossCinematic.bossOnScreen(variant, in: window.bounds.size, zoom: BossCinematic.holdZoom)
        let center = convertPoint(fromView: view.convert(art.center, from: nil))
        let foot = convertPoint(fromView: view.convert(CGPoint(x: art.center.x, y: art.center.y + art.height), from: nil))
        let height = abs(center.y - foot.y)
        let body = BossCinematic.spriteBody(variant)
        let scale = max(1, height / max(1, node.frameSide * body.height))
        // The body's center sits this far above the node's anchor at scale 1.
        let lift = (1 - body.centerFromTop - node.frameAnchorY) * node.frameSide
        return (CGVector(dx: center.x - post.x, dy: center.y - post.y - lift * scale), scale)
    }

    private func endBossCinematic() {
        bossCinematic = nil
        bossEmergeFrom = nil
        bossRoarPending = false
        bossFlood.isHidden = true
        burnEmbers?.particleBirthRate = 0
    }

    /// While the intro art burns away around the boss, embers fly off its edge into the arena
    /// (player 2026-12-22 #3 (e): the art and the arena as one piece). The emitter hops to a new
    /// spot on the burn ring every frame, aimed outward, so the sparks trace the whole edge.
    private func syncBurnEmbers(entrance: Double?, variant: BossVariant) {
        guard !Depth.reduceMotion, let entrance, let view, let window = view.window else {
            burnEmbers?.particleBirthRate = 0
            return
        }
        let burn = BossCinematic.burn(variant, in: window.bounds.size, entrance: entrance)
        guard burn.progress > 0.02, burn.progress < 0.97 else {
            burnEmbers?.particleBirthRate = 0
            return
        }
        let emitter = burnEmbers ?? makeBurnEmbers()
        burnEmbers = emitter
        let angle = CGFloat.random(in: 0..<(2 * .pi))
        let edge = CGPoint(x: burn.center.x + cos(angle) * burn.radius, y: burn.center.y + sin(angle) * burn.radius)
        let center = convertPoint(fromView: view.convert(burn.center, from: nil))
        let spot = convertPoint(fromView: view.convert(edge, from: nil))
        emitter.position = spot
        emitter.emissionAngle = atan2(spot.y - center.y, spot.x - center.x)
        emitter.particleColor = BossCinematic.tint(variant).mixed(with: UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1), by: 0.7)
        // Thick while the burn is small and slow, thinning as it races out.
        emitter.particleBirthRate = 260 * CGFloat(1 - burn.progress * 0.6)
    }

    private func makeBurnEmbers() -> SKEmitterNode {
        let emitter = SKEmitterNode()
        emitter.particleTexture = SceneTextures.spark
        emitter.particleBirthRate = 0
        emitter.particleLifetime = 0.75
        emitter.particleLifetimeRange = 0.4
        emitter.particleSpeed = 110
        emitter.particleSpeedRange = 70
        emitter.emissionAngleRange = 0.9
        emitter.yAcceleration = -240
        emitter.particleAlpha = 0.95
        emitter.particleAlphaSpeed = -1.2
        emitter.particleScale = 0.4
        emitter.particleScaleRange = 0.18
        emitter.particleScaleSpeed = -0.35
        emitter.particleColorBlendFactor = 1
        emitter.particleBlendMode = .add
        emitter.zPosition = 0.2
        emitter.targetNode = fxLayer
        fxLayer.addChild(emitter)
        return emitter
    }

    /// `.bossArrived`: the entrance is over and the boss is at its post.
    private func bossArrived() {
        let wasEmerging = bossCinematic?.spawned == true
        endBossCinematic()
        guard wasEmerging, let boss = engine.enemies.first(where: { $0.kind == .boss && $0.isAlive }) else { return }
        let node = enemyNodes[boss.id]
        node?.setEmergence(offset: .zero, scale: 1, presence: 1)
        bossLanding(at: node?.position ?? point(boss.position), radius: boss.radius)
    }

    /// The boss hits the floor: rings on the floor plane, dust thrown sideways, debris with
    /// volume, a flash, a camera punch and the heavy thud.
    private func bossLanding(at p: CGPoint, radius: CGFloat) {
        let color = engine.bossVariant.color
        let feet = CGPoint(x: p.x, y: p.y - radius * 0.55)
        floorRings.spawn(at: feet, color: .white, from: radius * 0.8, to: radius * 4.6, duration: 0.55)
        floorRings.spawn(at: feet, color: color, from: radius * 0.6, to: radius * 3.4, duration: 0.8)
        floorRings.spawn(at: feet, color: Neon.coral, from: radius * 0.4, to: radius * 2.2, duration: 0.45, alpha: 0.6)
        let dust = UIColor(red: 0.55, green: 0.58, blue: 0.68, alpha: 1)
        // Dust in two layers: a fast skirt thrown along the floor, and a slow, heavy cloud
        // that rolls out after it and hangs a moment.
        burst(at: feet, color: dust, count: 14, speed: 240, lifetime: 0.55, scale: 0.65, angle: 0, spread: 0.6)
        burst(at: feet, color: dust, count: 14, speed: 240, lifetime: 0.55, scale: 0.65, angle: .pi, spread: 0.6)
        burst(at: feet, color: dust.withAlphaComponent(0.7), count: 8, speed: 90, lifetime: 1.1, scale: 1.1, angle: 0, spread: 0.9)
        burst(at: feet, color: dust.withAlphaComponent(0.7), count: 8, speed: 90, lifetime: 1.1, scale: 1.1, angle: .pi, spread: 0.9)
        shards.spawn(at: feet, color: UIColor(red: 0.42, green: 0.46, blue: 0.58, alpha: 1), count: 10, size: 13, power: 1.6)
        shards.spawn(at: feet, color: color, count: 6, size: 10, power: 1.3)
        flare(at: p, color: .white, size: radius * 4, duration: 0.18, showcase: true)
        screenFlash(color: color, alpha: 0.16)
        cameraDolly(zoom: 0.06, duration: 0.6, roll: 0.02)
        // The weight lands: the whole view is shoved down and bounces back.
        cameraThud(-14)
        addTrauma(0.45)
        hitStop = max(hitStop, 0.07)
        feedback.haptics.impact(.heavy)
        feedback.sound.play(.breach, volume: 0.9)
        feedback.sound.play(.eliteKill, volume: 0.7)
    }

    private func waveTint(_ modifier: WaveModifier) -> UIColor {
        switch modifier {
        case .standard: Neon.primary
        case .frenzy: Neon.coral
        case .armored: UIColor(red: 0.66, green: 0.76, blue: 0.95, alpha: 1)
        case .swarm: Neon.lime
        }
    }

    /// Wave start: the top edge opens and a band of light runs down to mid-field (the boss
    /// wave gets a red gate that pulses three times and a slower sweep down to the barrier).
    private func waveOpening(boss: Bool) {
        let width = size.width, top = size.height
        let barrier = size.height - engine.barrierY
        if boss {
            // The arena floods with the intro's color instead (`syncBossCinematic`).
            bossCinematic = (engine.bossVariant, false)
            bossEmergeFrom = nil
            bossFlood.color = BossCinematic.tint(engine.bossVariant)
        } else {
            let modifier = engine.waveModifier
            let tint = waveTint(modifier)
            arenaTransition.openGate(width: width, topY: top, color: tint, pulses: modifier == .standard ? 1 : 2)
            arenaTransition.sweep(width: width, from: top, to: top - (top - barrier) * 0.55, color: tint, duration: 0.55)
        }
    }

    /// Wave cleared: a golden band rises from the barrier to the top, and a ring leaves the hero.
    private func waveClosing() {
        let barrier = size.height - engine.barrierY
        arenaTransition.sweep(width: size.width, from: barrier, to: size.height + 30, color: Neon.gold, duration: 0.7)
        ring(at: CGPoint(x: hero.position.x, y: hero.position.y + 14), color: Neon.gold, from: 14, to: 150, duration: 0.55, width: 3)
    }

    /// Dust kicked from the hero's feet; `direction` is where it flies (±1 horizontally).
    private func heroDust(direction: CGFloat, count: Int) {
        let feetY = point(engine.heroPosition).y - 18
        let feet = CGPoint(x: hero.position.x, y: feetY)
        let dirSign: CGFloat = direction >= 0 ? 1 : -1

        // Animated pixel-art directional dash dust wave (SpriteHero_Dust_01..04).
        let frames = SpriteAnimations.frames("SpriteHero", "Dust")
        if let first = frames.first {
            let dust = SKSpriteNode(texture: first, size: CGSize(width: 66, height: 66))
            // Anchor aligns the bottom sole contact line (y_grid = 49 in 64x64) with the hero's feet.
            dust.anchorPoint = CGPoint(x: 0.30, y: 0.23)
            dust.position = CGPoint(x: feet.x + dirSign * 4, y: feet.y)
            dust.xScale = dirSign
            dust.zPosition = -0.3
            heroLayer.addChild(dust)
            let frameDuration = 1.0 / 16.0
            let totalDuration = frameDuration * Double(frames.count)
            let drift = SKAction.moveBy(x: dirSign * 18, y: 2, duration: totalDuration)
            drift.timingMode = .easeOut
            dust.run(.sequence([
                .group([
                    .animate(with: frames, timePerFrame: frameDuration),
                    drift,
                    .sequence([.wait(forDuration: totalDuration * 0.65), .fadeOut(withDuration: totalDuration * 0.35)])
                ]),
                .removeFromParent()
            ]))
        }

        burst(at: feet, color: UIColor(white: 0.85, alpha: 1), count: max(4, count / 2), speed: 110, lifetime: 0.28, scale: 0.3, angle: direction > 0 ? 0.25 : .pi - 0.25, spread: 0.85)
    }

    /// The settling cloud (SpriteHeroDust) at the hero's feet when a dash, dodge or walk ends:
    /// it billows up slightly ahead of the hero (momentum carries it), swells and fades.
    private func heroStopDust(direction: CGFloat, strength: CGFloat) {
        guard sceneTime - heroLastStopDust > 0.18 else { return }
        heroLastStopDust = sceneTime
        let dirSign: CGFloat = direction >= 0 ? 1 : -1
        let feetY = point(engine.heroPosition).y - 18
        let side = 44 + 22 * strength
        let cloud = SKSpriteNode(imageNamed: "SpriteHeroDust")
        cloud.texture?.filteringMode = .nearest
        cloud.size = CGSize(width: side, height: side)
        // The cloud's base sits ~18% up the art; the streak trails toward the motion.
        cloud.anchorPoint = CGPoint(x: 0.5, y: 0.18)
        cloud.position = CGPoint(x: hero.position.x + dirSign * 10, y: feetY)
        cloud.xScale = dirSign * 0.55
        cloud.yScale = 0.45
        cloud.alpha = 0.95
        cloud.zPosition = -0.25
        heroLayer.addChild(cloud)
        let life = 0.36 + 0.12 * Double(strength)
        let swell = SKAction.group([
            .scaleX(to: dirSign * 1.05, duration: life * 0.55),
            .scaleY(to: 1, duration: life * 0.55),
        ])
        swell.timingMode = .easeOut
        let drift = SKAction.moveBy(x: dirSign * 12 * strength, y: 4, duration: life)
        drift.timingMode = .easeOut
        cloud.run(.sequence([
            .group([
                swell,
                drift,
                .sequence([.wait(forDuration: life * 0.45), .fadeOut(withDuration: life * 0.55)]),
            ]),
            .removeFromParent(),
        ]))
        // A couple of footstep puffs kicked out behind for weight.
        let frames = SpriteAnimations.frames("SpriteHero", "MoveDust")
        guard let first = frames.first else { return }
        for side in [-1.0, 1.0] as [CGFloat] where strength > 0.7 || side == -dirSign {
            let puff = SKSpriteNode(texture: first, size: CGSize(width: 36, height: 36))
            puff.anchorPoint = CGPoint(x: 0.5, y: 0.24)
            puff.position = CGPoint(x: hero.position.x + side * 12, y: feetY)
            puff.xScale = side
            puff.alpha = 0.8
            puff.zPosition = -0.35
            heroLayer.addChild(puff)
            puff.run(.sequence([
                .group([
                    .animate(with: frames, timePerFrame: 1.0 / 16.0),
                    .moveBy(x: side * 10, y: 2, duration: 0.25),
                    .sequence([.wait(forDuration: 0.15), .fadeOut(withDuration: 0.1)]),
                ]),
                .removeFromParent(),
            ]))
        }
    }

    /// Spawns pixel-art footstep & dash-glide dust puffs near the hero's feet while moving across the ground.
    private func updateHeroMovementDust(_ dt: Double) {
        guard dt > 0 else { return }
        let speed = abs(heroVelocity)
        guard speed > 28 else {
            heroMoveDustTimer = 0
            // Walked somewhere and stopped: a small cloud settles at the feet (dashes brake on their own).
            if heroMoveTime > 0.12, !heroIsDashing, heroPose != .dashOut {
                heroStopDust(direction: heroMoveSign, strength: min(1, 0.55 + heroMoveTime))
            }
            heroMoveTime = 0
            return
        }
        heroMoveTime += dt
        heroMoveSign = heroVelocity >= 0 ? 1 : -1
        heroMoveDustTimer -= dt
        guard heroMoveDustTimer <= 0 else { return }

        let dashing = heroIsDashing || speed > 175
        heroMoveDustTimer = dashing ? 0.065 : 0.115
        heroMoveDustToggle.toggle()

        let moveSign: CGFloat = heroVelocity >= 0 ? 1 : -1
        let kickSign: CGFloat = -moveSign
        let feetY = point(engine.heroPosition).y - 18

        // During high-speed dashes, alternate compact directional dash plumes and footstep puffs.
        let useDashPlume = dashing && heroMoveDustToggle
        let frames = SpriteAnimations.frames("SpriteHero", useDashPlume ? "Dust" : "MoveDust")
        guard let first = frames.first else { return }

        let sideSize: CGFloat = useDashPlume ? 50 : 42
        let puff = SKSpriteNode(texture: first, size: CGSize(width: sideSize, height: sideSize))
        puff.anchorPoint = useDashPlume ? CGPoint(x: 0.30, y: 0.23) : CGPoint(x: 0.5, y: 0.24)
        puff.position = CGPoint(x: hero.position.x + kickSign * (dashing ? 10 : 6), y: feetY + (heroMoveDustToggle ? 1 : -1))
        puff.xScale = kickSign
        puff.alpha = dashing ? 0.92 : 0.82
        puff.zPosition = -0.35
        heroLayer.addChild(puff)

        let frameDuration = dashing ? (1.0 / 18.0) : (1.0 / 15.0)
        let totalDuration = frameDuration * Double(frames.count)
        let drift = SKAction.moveBy(x: kickSign * (dashing ? 14 : 7), y: 3, duration: totalDuration)
        drift.timingMode = .easeOut
        puff.run(.sequence([
            .group([
                .animate(with: frames, timePerFrame: frameDuration),
                drift,
                .sequence([.wait(forDuration: totalDuration * 0.6), .fadeOut(withDuration: totalDuration * 0.4)])
            ]),
            .removeFromParent()
        ]))
    }

    // MARK: Ground platform & breach breaking

    private func buildGroundSegments() {
        groundLayer.removeAllChildren()
        groundSegments.removeAll()
        groundStates = Array(repeating: .intact, count: GameEngine.groundSegmentCount)
        let idleFrames = groundFrames("Idle")
        for i in 0..<GameEngine.groundSegmentCount {
            let segment = SKSpriteNode(texture: idleFrames.first)
            // Hangs from its top edge, which sits right under the hero's feet.
            segment.anchorPoint = CGPoint(x: 0.5, y: 1)
            groundLayer.addChild(segment)
            groundSegments.append(segment)
            startGroundIdleLoop(on: segment, phaseOffset: i)
        }
    }

    /// How far the hero's soles sit below its center: the art's lowest opaque row is 14.3% up its
    /// 88 pt frame, anchored at 0.36.
    private static let heroFootDrop: CGFloat = 19

    /// Scene y of the floor's top edge: right under the hero's soles.
    private var groundTopY: CGFloat { size.height - engine.heroY - Self.heroFootDrop }

    /// Ground frames cropped to the deck strip, crisp pixels.
    private func groundFrames(_ action: String) -> [SKTexture] {
        if let cached = groundFrameCache[action] { return cached }
        let frames = SpriteAnimations.frames("SpriteGround", action).map { full -> SKTexture in
            let cropped = SKTexture(rect: Self.groundCrop, in: full)
            cropped.filteringMode = .nearest
            return cropped
        }
        if !frames.isEmpty { groundFrameCache[action] = frames }
        return frames
    }

    private func layoutGroundSegments() {
        guard !groundSegments.isEmpty, size.width > 10 else { return }
        let count = CGFloat(groundSegments.count)
        let segW = ceil(size.width / count) + 1
        // Keep the art's pixel aspect, but always reach the bottom of the arena.
        let natural = segW * Self.groundCrop.height
        let height = max(natural, groundTopY + 1)
        for (i, segment) in groundSegments.enumerated() {
            segment.size = CGSize(width: segW, height: height)
            segment.position = CGPoint(x: (CGFloat(i) + 0.5) * (size.width / count), y: groundTopY)
        }
    }

    private func startGroundIdleLoop(on segment: SKSpriteNode, phaseOffset: Int) {
        let frames = groundFrames("Idle")
        guard !frames.isEmpty else { return }
        let shifted = (0..<frames.count).map { frames[($0 + phaseOffset) % frames.count] }
        segment.removeAction(forKey: "groundAnim")
        segment.texture = shifted.first
        segment.run(.repeatForever(.animate(with: shifted, timePerFrame: 0.24)), withKey: "groundAnim")
    }

    private func groundIndex(forX x: CGFloat) -> Int {
        guard size.width > 1, !groundSegments.isEmpty else { return 0 }
        let raw = Int((x / size.width) * CGFloat(groundSegments.count))
        return min(max(raw, 0), groundSegments.count - 1)
    }

    /// Early stress fracture right as an enemy touches the defense line (the ground's top edge).
    private func crackGroundIfNeeded(at x: CGFloat) {
        let index = groundIndex(forX: x)
        guard groundStates.indices.contains(index), groundStates[index] == .intact else { return }
        groundStates[index] = .cracked
        let segment = groundSegments[index]
        segment.removeAction(forKey: "groundAnim")
        let breakFrames = groundFrames("Break")
        if let first = breakFrames.first {
            segment.texture = first
        }
        segment.run(.sequence([
            .moveBy(x: 0, y: -2, duration: 0.04),
            .moveTo(y: groundTopY, duration: 0.08)
        ]))
    }

    /// How hard the deck reacts to an escape. `full` = it cost a life; `light` = it slipped
    /// through inside the escape grace (same break, smaller dip, tint and debris).
    private enum BreachImpact {
        case full, light
        var dip: CGFloat { self == .full ? -5 : -2.5 }
        var tint: CGFloat { self == .full ? 0.45 : 0.25 }
        var debrisSide: CGFloat { self == .full ? 96 : 70 }
        var debrisGrow: CGFloat { self == .full ? 1.16 : 1.06 }
        var debrisAlpha: CGFloat { self == .full ? 1 : 0.75 }
    }

    /// Full 4-frame ground-breaking animation + flying floor chunks when an enemy crosses past the defense line.
    private func breakGround(at enginePos: CGPoint, impact: BreachImpact = .full) {
        let index = groundIndex(forX: enginePos.x)
        if groundStates.indices.contains(index) {
            groundStates[index] = .broken
            let segment = groundSegments[index]
            segment.removeAction(forKey: "groundAnim")
            let breakFrames = groundFrames("Break")
            if !breakFrames.isEmpty {
                // Play all 4 breaking frames and hold on frame 04 (the broken cratered bastion deck).
                segment.run(.animate(with: breakFrames, timePerFrame: 0.075, resize: false, restore: false), withKey: "groundAnim")
            }
            segment.color = Neon.coral
            let tint = impact.tint
            segment.colorBlendFactor = tint
            segment.run(.sequence([
                .group([
                    .moveBy(x: 0, y: impact.dip, duration: 0.05),
                    .customAction(withDuration: 0.14) { node, elapsed in
                        (node as? SKSpriteNode)?.colorBlendFactor = max(0, tint * (1 - elapsed / 0.14))
                    }
                ]),
                .moveTo(y: groundTopY, duration: 0.12)
            ]))
        }

        // Also spawn the animated flying floor-parts & dust burst overlay at the exact breach X!
        let debrisFrames = SpriteAnimations.frames("SpriteGround", "Debris")
        if let first = debrisFrames.first {
            let impactPoint = CGPoint(x: enginePos.x, y: groundTopY - 2)
            let debris = SKSpriteNode(texture: first, size: CGSize(width: impact.debrisSide, height: impact.debrisSide))
            debris.anchorPoint = CGPoint(x: 0.5, y: 0.28)
            debris.alpha = impact.debrisAlpha
            debris.position = impactPoint
            debris.zPosition = 2
            fxLayer.addChild(debris)
            let frameDuration = 0.075
            let total = frameDuration * Double(debrisFrames.count)
            debris.run(.sequence([
                .group([
                    .animate(with: debrisFrames, timePerFrame: frameDuration),
                    .scale(to: impact.debrisGrow, duration: total),
                    .sequence([.wait(forDuration: total * 0.72), .fadeOut(withDuration: total * 0.28)])
                ]),
                .removeFromParent()
            ]))
        }
    }

    /// Restores broken or cracked ground segments back to intact.
    private func resetGround(animated: Bool) {
        for i in groundSegments.indices where groundStates[i] != .intact {
            groundStates[i] = .intact
            let segment = groundSegments[i]
            segment.position.y = groundTopY
            startGroundIdleLoop(on: segment, phaseOffset: i)
            if animated {
                segment.color = Neon.cyan
                segment.colorBlendFactor = 0.55
                segment.run(.customAction(withDuration: 0.28) { node, elapsed in
                    (node as? SKSpriteNode)?.colorBlendFactor = max(0, 0.55 * (1 - elapsed / 0.28))
                })
            } else {
                segment.colorBlendFactor = 0
            }
        }
    }

    private func enemyCue(_ cue: EnemyNode.Cue, node: EnemyNode) {
        switch cue {
        case .landed:
            // The boss's own landing shockwave is `bossLanding` (on `.bossArrived`).
            guard node.kind != .boss else { return }
            let feet = CGPoint(x: node.position.x, y: node.position.y - node.kind.radius * 0.9)
            ring(at: feet, color: .white, from: 20, to: 140, duration: 0.35, width: 5)
            burst(at: feet, color: UIColor(white: 0.85, alpha: 1), count: 18, speed: 200, lifetime: 0.4, scale: 0.5, angle: 0, spread: .pi * 2)
            addTrauma(0.3)
            feedback.haptics.impact(.heavy)
        }
    }

    // MARK: Hero gear

    private func updateGear(_ dt: Double) {
        // Equip events keep this in step; a new run clears the armor without one.
        if renderedGear != engine.heroGear {
            renderedGear = engine.heroGear
            gearRig.set(renderedGear)
        }
        let pose: HeroGearRig.Pose = switch heroPose {
        case .idle: .idle
        case .surprised: .surprised
        case .dashIn, .dash, .dashOut: heroDashDirection > 0 ? .dashRight : .dashLeft
        case .shoot, .shootOut: .shoot
        case .hurt: .hit
        }
        let white = heroMotion.hurtWhite
        gearRig.update(
            pose: pose,
            frame: heroAnimator.frame,
            dt: hitStop > 0 ? 0 : dt,
            tint: white ? .white : Neon.coral,
            tintAmount: white ? 0.9 : 0.75 * heroMotion.hurtTint
        )
    }

    private func gearEquipped(_ slot: HeroGearSlot, rarity: UpgradeRarity) {
        renderedGear[slot] = rarity
        gearRig.equip(slot, rarity: rarity)
        let color = rarity.uiColor
        let center = CGPoint(x: hero.position.x, y: hero.position.y + 16)
        let big = rarity >= .legendary
        ring(at: center, color: color, from: 8, to: big ? 150 : 100, duration: 0.5, width: big ? 6 : 4)
        burst(at: center, color: color, count: big ? 34 : 18, speed: big ? 260 : 180, lifetime: 0.6, scale: 0.55)
        flare(at: center, color: color, size: big ? 90 : 60, duration: 0.2)
        if rarity == .fusion {
            // Fusion pieces get the whole spectrum.
            for (i, hue) in stride(from: 0.0, to: 1.0, by: 1.0 / 6).enumerated() {
                let tint = UIColor(hue: hue, saturation: 0.8, brightness: 1, alpha: 1)
                run(.wait(forDuration: Double(i) * 0.05)) { [weak self] in
                    guard let self else { return }
                    ring(at: center, color: tint, from: 10, to: 70 + CGFloat(i) * 22, duration: 0.45, width: 3)
                }
            }
        }
        enqueueHeroText(HeroTextItem(text: "\(slot.title) · \(rarity.label)", color: color, fontSize: 14, gear: true))
        switch rarity {
        case .common, .rare:
            feedback.sound.play(.select)
            feedback.haptics.impact(.medium)
        case .legendary:
            feedback.sound.play(.levelUp)
            feedback.haptics.impact(.heavy)
            addTrauma(0.25)
        case .fusion:
            feedback.sound.play(.fusion)
            feedback.haptics.notify(.success)
            addTrauma(0.35)
        }
    }

    private func gearSetCompleted(_ rarity: UpgradeRarity) {
        let color = rarity.uiColor
        let ghost = SKSpriteNode(texture: GearTextures.texture(gearRig.equippedHeroName(rarity)), size: hero.size)
        ghost.anchorPoint = hero.anchorPoint
        ghost.position = hero.position
        ghost.xScale = hero.xScale < 0 ? -1 : 1
        ghost.color = color
        ghost.colorBlendFactor = 0.6
        ghost.blendMode = .add
        ghost.alpha = 0.9
        ghost.zPosition = 1
        heroLayer.addChild(ghost)
        let grow = SKAction.scaleX(to: ghost.xScale * 2.4, y: 2.4, duration: 0.8)
        grow.timingMode = .easeOut
        ghost.run(.sequence([.group([grow, .fadeOut(withDuration: 0.8)]), .removeFromParent()]))

        let center = CGPoint(x: hero.position.x, y: hero.position.y + 16)
        ring(at: center, color: color, from: 10, to: max(size.width, size.height) * 0.6, duration: 0.8, width: 8)
        ring(at: center, color: .white, from: 10, to: 200, duration: 0.5, width: 4)
        burst(at: center, color: color, count: 60, speed: 340, lifetime: 0.9, scale: 0.7)
        screenFlash(color: color, alpha: 0.3)
        feedback.sound.play(.fusion)
        feedback.haptics.notify(.success)
        addTrauma(0.4)
    }

    /// Big floating text above the hero for things the player must notice (lives, ultimate).
    /// Why the ultimate went off, as a small line under its name (nil: no line). The blast
    /// already flashes and stops time, so the reason is only words and the sound's tail.
    private func ultimateReason(_ trigger: UltimateTrigger?) -> (text: String, color: UIColor)? {
        switch trigger {
        case .boss: ("NO CHEFE", Neon.gold)
        case .crowd: ("NA HORDA", .white)
        case .low: ("PERTO DA LINHA", Neon.coral)
        case .urgent: ("SALVOU A LINHA", Neon.coral)
        case .shots: ("CONTRA OS TIROS", .white)
        case .floor: ("CHÃO REFEITO", .white)
        case .hold: ("PAVIO NO FIM", UIColor(white: 0.75, alpha: 1))
        case nil: nil
        }
    }

    private func ultimateBlast(_ kind: UltimateKind, at p: CGPoint, trigger: UltimateTrigger?) {
        let reach = max(size.width, size.height)
        heroCallout(kind.title.uppercased(), color: kind.tint, size: 34, urgent: true, subtitle: ultimateReason(trigger))
        // The MOMENT (player 2026-12-22 #3 (d)), the same beat for all eight: the world freezes
        // with the hero crouched on the charge, the arena drops into shadow under everything
        // that moves, a column of light bursts up from the hero and a shockwave runs along the
        // floor; then time comes back in slow motion as the hero springs up out of the crouch.
        let foot = CGPoint(x: hero.position.x, y: groundTopY)
        hitStop = max(hitStop, UltimateMoment.Feel.freeze)
        slowMotion = max(slowMotion, UltimateMoment.Feel.freeze + UltimateMoment.Feel.slowTail)
        heroMotion.brace(crouch: 0.2, release: 0.18)
        heroMotion.shove(CGVector(dx: 0, dy: 12))
        ultimateMoment.fire(tint: kind.tint, foot: foot, arena: size, reduceMotion: Depth.reduceMotion)
        flare(at: CGPoint(x: hero.position.x, y: hero.position.y + 14), color: kind.tint, size: 170, duration: 0.3, showcase: true)
        flare(at: CGPoint(x: hero.position.x, y: hero.position.y + 14), color: .white, size: 90, duration: 0.16, showcase: true)
        // Embers thrown up out of the light and dust blown off the floor both ways.
        burst(at: CGPoint(x: hero.position.x, y: hero.position.y + 6), color: kind.tint, count: 34, speed: 300,
              lifetime: 0.75, scale: 0.45, angle: .pi / 2, spread: .pi * 0.45)
        heroDust(direction: 1, count: 10)
        heroDust(direction: -1, count: 10)
        // The hit is felt in the camera: a heavy shove down and a punch-in on the hero (the
        // hero stays put, the arena swells around it), not painted over the field.
        cameraThud(-16)
        cameraDolly(zoom: 0.075, duration: 0.75, focus: CGPoint(x: hero.position.x, y: hero.position.y + 40))
        // A second thump of the war drum lands as time comes back.
        run(.sequence([.wait(forDuration: UltimateMoment.Feel.freeze), .run { [weak self] in
            self?.feedback.haptics.impact(.heavy)
            self?.cameraThud(-6)
        }]))
        // The arena is already in shadow under the light: the screen-wide flashes stay faint
        // (a white wash over the shadow only greys the picture out).
        switch kind {
        case .pulse:
            ring(at: p, color: .white, from: 20, to: reach * 1.1, duration: 0.55, width: 10)
            ring(at: p, color: kind.tint, from: 10, to: reach * 0.8, duration: 0.45, width: 6)
            screenFlash(color: .white, alpha: 0.115)
            addTrauma(0.55)
        case .stasis:
            ring(at: p, color: kind.tint, from: 20, to: reach * 1.2, duration: 0.8, width: 14)
            ring(at: p, color: .white, from: 10, to: reach * 0.6, duration: 0.5, width: 4)
            screenFlash(color: kind.tint, alpha: 0.1)
            addTrauma(0.25)
        case .storm:
            screenFlash(color: kind.tint, alpha: 0.085)
            addTrauma(0.7)
        case .swarm:
            ring(at: p, color: kind.tint, from: 10, to: 140, duration: 0.4, width: 6)
            burst(at: p, color: kind.tint, count: 40, speed: 280, lifetime: 0.5, scale: 0.5, angle: .pi / 2, spread: .pi * 0.8)
            addTrauma(0.35)
        case .singularity:
            // Implodes: rings rushing inward to the spot.
            ring(at: p, color: kind.tint, from: reach * 0.55, to: 16, duration: 0.5, width: 8)
            ring(at: p, color: .white, from: reach * 0.35, to: 8, duration: 0.38, width: 3)
            flare(at: p, color: kind.tint, size: 160, duration: 0.25, showcase: true)
            screenFlash(color: kind.tint, alpha: 0.075)
            addTrauma(0.4)
        case .mirror:
            let center = CGPoint(x: hero.position.x, y: hero.position.y + 14)
            ring(at: center, color: .white, from: 120, to: 36, duration: 0.35, width: 6)
            ring(at: center, color: kind.tint, from: 20, to: reach * 0.6, duration: 0.5, width: 4)
            screenFlash(color: .white, alpha: 0.085)
            addTrauma(0.2)
        case .bulwark:
            let line = size.height - engine.barrierY
            for i in 0..<6 {
                let x = size.width * (CGFloat(i) + 0.5) / 6
                burst(at: CGPoint(x: x, y: line), color: kind.tint, count: 8, speed: 180, lifetime: 0.45, scale: 0.5, angle: .pi / 2, spread: 0.9)
            }
            ring(at: p, color: kind.tint, from: 20, to: reach * 0.7, duration: 0.5, width: 6)
            screenFlash(color: kind.tint, alpha: 0.075)
            addTrauma(0.35)
        case .overclock:
            ring(at: p, color: kind.tint, from: reach, to: 30, duration: 0.45, width: 10)
            ring(at: p, color: .white, from: 20, to: reach * 0.8, duration: 0.6, width: 3)
            screenFlash(color: kind.tint, alpha: 0.115)
            addTrauma(0.25)
        }
        feedback.sound.playUltimate(trigger)
        feedback.haptics.impact(.heavy)
    }

    /// `urgent` texts (damage, the ultimate the player just fired) show at once; the rest wait
    /// their turn in the hero text queue.
    private func heroCallout(_ text: String, color: UIColor, size fontSize: CGFloat, urgent: Bool = false,
                             subtitle: (text: String, color: UIColor)? = nil) {
        enqueueHeroText(HeroTextItem(text: text, color: color, fontSize: fontSize, gear: false, subtitle: subtitle), urgent: urgent)
    }

    private func enqueueHeroText(_ item: HeroTextItem, urgent: Bool = false) {
        if urgent || !heroTextDraining {
            showHeroText(item)
            if !heroTextDraining { scheduleHeroTextDrain() }
            return
        }
        heroTextPending.append(item)
        // Too many waiting: the newest gear line folds into the "+N ITENS" summary.
        while heroTextPending.count > HeroText.maxPending,
              let index = heroTextPending.lastIndex(where: { $0.gear }) {
            heroTextPending.remove(at: index)
            heroTextOverflow += 1
        }
    }

    private func scheduleHeroTextDrain() {
        heroTextDraining = true
        run(.wait(forDuration: HeroText.interval)) { [weak self] in self?.drainHeroText() }
    }

    private func drainHeroText() {
        if !heroTextPending.isEmpty {
            showHeroText(heroTextPending.removeFirst())
            feedback.sound.play(.heroTick, variant: min(heroTextTickStep, HeroText.tickSteps - 1), volume: 0.9)
            heroTextTickStep += 1
        } else if heroTextOverflow > 0 {
            showHeroText(HeroTextItem(text: "+\(heroTextOverflow) ITENS", color: .white, fontSize: 14, gear: true))
            feedback.sound.play(.heroMore)
            heroTextOverflow = 0
        } else {
            heroTextDraining = false
            heroTextTickStep = 0
            return
        }
        scheduleHeroTextDrain()
    }

    private func showHeroText(_ item: HeroTextItem) {
        // The new text takes the bottom slot; the ones on screen slide up by its height.
        if let below = heroTextVisible.last {
            let push = SKAction.moveBy(x: 0, y: (item.height + below.height) * 0.5 + HeroText.gap, duration: HeroText.pushDuration)
            push.timingMode = .easeOut
            for entry in heroTextVisible { entry.node.run(push) }
        }
        if heroTextVisible.count >= HeroText.maxVisible {
            let oldest = heroTextVisible.removeFirst().node
            oldest.removeAction(forKey: "life")
            oldest.run(.sequence([.fadeOut(withDuration: 0.12), .removeFromParent()]))
        }
        let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        label.text = item.text
        label.fontSize = item.fontSize
        label.fontColor = item.color
        var width = label.frame.width
        if let subtitle = item.subtitle {
            // Under the title, inside the same slot, so it rises, pops and fades with it.
            let line = SKLabelNode(fontNamed: "AvenirNext-Heavy")
            line.verticalAlignmentMode = .center
            line.horizontalAlignmentMode = .center
            line.text = subtitle.text
            line.fontSize = HeroText.subtitleSize
            line.fontColor = subtitle.color
            line.position = CGPoint(x: 0, y: -(item.fontSize + HeroText.subtitleSize) * 0.5 - HeroText.subtitleGap)
            let lineShadow = SKLabelNode(fontNamed: "AvenirNext-Heavy")
            lineShadow.verticalAlignmentMode = .center
            lineShadow.horizontalAlignmentMode = .center
            lineShadow.text = subtitle.text
            lineShadow.fontSize = HeroText.subtitleSize
            lineShadow.fontColor = .black
            lineShadow.alpha = 0.7
            lineShadow.position = CGPoint(x: 1, y: -1.5)
            lineShadow.zPosition = -1
            line.addChild(lineShadow)
            label.addChild(line)
            width = max(width, line.frame.width)
        }
        let half = min(width * 0.5 + HeroText.edgeMargin, size.width * 0.5)
        // The slot is centred on the base height; a second line lifts the title by its share.
        label.position = CGPoint(x: min(max(hero.position.x, half), size.width - half),
                                 y: hero.position.y + HeroText.baseHeight + (item.height - item.fontSize) * 0.5)
        label.setScale(item.gear ? 0.5 : 0.4)
        label.zPosition = 2
        let shadow = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        shadow.verticalAlignmentMode = .center
        shadow.horizontalAlignmentMode = .center
        shadow.text = item.text
        shadow.fontSize = item.fontSize
        shadow.fontColor = .black
        shadow.alpha = 0.7
        shadow.position = CGPoint(x: 1.5, y: -2)
        shadow.zPosition = -1
        label.addChild(shadow)
        textLayer.addChild(label)
        heroTextVisible.append((label, item.height))
        let life: SKAction
        if item.gear {
            let rise = SKAction.moveBy(x: 0, y: 30, duration: 1.1)
            rise.timingMode = .easeOut
            life = .group([rise, .sequence([.scale(to: 1.15, duration: 0.1), .scale(to: 1, duration: 0.1)]),
                           .sequence([.wait(forDuration: 0.7), .fadeOut(withDuration: 0.4)])])
        } else {
            let rise = SKAction.moveBy(x: 0, y: 36, duration: 1.2)
            rise.timingMode = .easeOut
            life = .group([.sequence([.scale(to: 1.25, duration: 0.12), .scale(to: 1, duration: 0.1)]), rise,
                           .sequence([.wait(forDuration: 0.85), .fadeOut(withDuration: 0.35)])])
        }
        let release = SKAction.run { [weak self, weak label] in
            guard let self, let label else { return }
            self.heroTextVisible.removeAll { $0.node === label }
        }
        label.run(.sequence([life, release, .removeFromParent()]), withKey: "life")
    }

    private func gearLabel(_ text: String, color: UIColor, at position: CGPoint) {
        let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        label.text = text
        label.fontSize = 14
        label.fontColor = color
        label.position = position
        label.setScale(0.5)
        textLayer.addChild(label)
        let rise = SKAction.moveBy(x: 0, y: 30, duration: 1.1)
        rise.timingMode = .easeOut
        label.run(.sequence([
            .group([rise, .sequence([.scale(to: 1.15, duration: 0.1), .scale(to: 1, duration: 0.1)])]),
            .removeFromParent(),
        ]))
        label.run(.sequence([.wait(forDuration: 0.7), .fadeOut(withDuration: 0.4)]))
    }

    /// Splitter death: two short lime jets fanning down-left and down-right (where the two fast
    /// runners head), so the player learns a splitter killed low drops runners right on top of them.
    private func splitterSplitCue(at p: CGPoint) {
        for side: CGFloat in [-1, 1] {
            burst(at: CGPoint(x: p.x + side * 8, y: p.y), color: Neon.lime, count: 7, speed: 320,
                  lifetime: 0.2, scale: 0.32, angle: -.pi / 2 + side * 0.55, spread: 0.18)
        }
        feedback.sound.play(.splitterSplit, volume: 0.5)
    }

    /// The ricochet hint: a gold "▲" that rises off the top of a `shielded` hit from above and fades.
    private func ricochetChevron(at top: CGPoint, radius: CGFloat) {
        let w = RicochetHint.width
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -w / 2, y: -w * 0.32))
        path.addLine(to: CGPoint(x: 0, y: w * 0.42))
        path.addLine(to: CGPoint(x: w / 2, y: -w * 0.32))
        path.closeSubpath()
        let chevron = SKShapeNode(path: path)
        chevron.fillColor = Neon.gold
        chevron.strokeColor = UIColor.white.withAlphaComponent(0.85)
        chevron.lineWidth = 1.5
        chevron.glowWidth = 2
        chevron.position = CGPoint(x: top.x, y: top.y + radius * 0.4)
        chevron.alpha = 0
        chevron.setScale(0.6)
        textLayer.addChild(chevron)
        let rise = SKAction.moveBy(x: 0, y: RicochetHint.rise, duration: RicochetHint.duration)
        rise.timingMode = .easeOut
        let pop = SKAction.scale(to: 1, duration: 0.12)
        pop.timingMode = .easeOut
        chevron.run(.sequence([
            .group([rise, pop, .sequence([
                .fadeIn(withDuration: 0.08),
                .wait(forDuration: RicochetHint.duration - 0.38),
                .fadeOut(withDuration: 0.3),
            ])]),
            .removeFromParent(),
        ]))
    }

    // MARK: Events → juice

    private func handle(_ events: [GameEvent]) {
        let sound = feedback.sound
        let haptics = feedback.haptics
        for event in events {
            switch event {
            case let .ballLaunched(type, origin, angle):
                muzzleFlash(at: point(origin), angle: -angle, color: type.uiColor)
                heroDidShoot(color: type.uiColor)
                // The shared "thup" coloured by the ball's family, so a mixed volley reads by ear.
                sound.playLaunch(type.gearSlot, volume: 0.3)
            case let .wallBounce(position, bounces):
                // Tiro de Tabela: walls 1…5 of this flight each add damage, so each gets a step
                // more flourish and a ting a step higher; past the cap the knock is plain again.
                let walls = bankShotActive && bounces <= BankCharge.maxLevel ? bounces : 0
                let banked = wallImpact(at: position, bankWalls: walls)
                // Side walls knock a "tok" that climbs with the impact height; the ceiling has its
                // own brighter "tonk", so a bank shot reads apart by ear.
                sound.playBounce(ceiling: isCeiling(position), height: 1 - Double(position.y / max(1, engine.heroY)), volume: 0.25)
                if banked { sound.playBankCharge(walls: walls, volume: 0.25) }
            case let .hit(enemyID, position, damage, critical, type, combo):
                let p = point(position)
                hitImpact(at: p, enemy: enemyNodes[enemyID], color: type.uiColor, critical: critical)
                damageLabel(damage, at: p, color: critical ? Neon.gold : .white, critical: critical)
                if critical {
                    sound.playCrit(combo: combo, volume: 0.7)
                    haptics.impact(.rigid, intensity: 0.7, minInterval: 0.08)
                    addTrauma(0.06)
                } else {
                    sound.playHit(combo: combo, volume: 0.55)
                    haptics.impact(.light, intensity: 0.45, minInterval: 0.07)
                }
            case let .dot(position, damage, type):
                damageLabel(damage, at: point(position), color: type.uiColor, critical: false, small: true)
            case let .shieldBlock(position):
                burst(at: point(position), color: Neon.cyan, count: 6, speed: 140, lifetime: 0.2, scale: 0.3)
                shieldedEnemyNode(blockingAt: position)?.shieldBlocked()
                sound.play(.shieldBlock, volume: 0.6)
            case let .shieldBypassed(position, streak):
                // Open side: a quick gold flash on top of the enemy (away from its blue plate) and
                // a bright snap, so a ricochet from above reads as the right answer.
                if let top = shieldedEnemyTop(near: position) {
                    flare(at: top.point, color: Neon.gold, size: top.radius * 1.5, duration: 0.12)
                    ring(at: top.point, color: Neon.gold, from: top.radius * 0.3, to: top.radius * 0.95, duration: 0.18, width: 2)
                    // Teach the ricochet without text: only the first few open-side hits of a run
                    // float a gold "▲" up from the top, saying "from above".
                    if ricochetHintsShown < RicochetHint.limit {
                        ricochetHintsShown += 1
                        ricochetChevron(at: top.point, radius: top.radius)
                    }
                }
                // Hits in a row climb the music's mode (C# D E F# G#, capped), like the combo,
                // a touch softer per step so the higher snaps don't get louder.
                let step = RicochetHint.snapSteps[min(max(streak, 1), RicochetHint.snapSteps.count) - 1]
                sound.play(.shieldBypass, volume: 0.55 * (1 - 0.03 * Float(step) / 2), pitch: pow(2, Float(step) / 12))
            case let .chain(from, to, type):
                lightning(from: point(from), to: point(to), color: type.uiColor)
                sound.play(.zap, volume: 0.5)
            case let .explosion(position, radius, type):
                explosion(at: point(position), radius: radius, color: type.uiColor)
                sound.play(.explosion, volume: 0.7)
                haptics.impact(.medium, intensity: 0.7, minInterval: 0.08)
                addTrauma(0.12)
            case let .freeze(position):
                burst(at: point(position), color: UIColor(red: 0.7, green: 0.95, blue: 1, alpha: 1), count: 10, speed: 90, lifetime: 0.4, scale: 0.4)
                sound.play(.freeze, volume: 0.6)
            case let .enemyKilled(position, kind, elite, radius, _, combo):
                let p = point(position)
                // Combo tier 0–6 fattens the ring; the kill pop climbs the music's mode with the
                // chain (`playKill`), so a chain audibly and visibly climbs.
                let comboTier = min(6, combo / 4)
                burst(at: p, color: kind.particleColor, count: elite ? 40 : 18, speed: elite ? 260 : 170, lifetime: elite ? 0.7 : 0.45, scale: elite ? 0.8 : 0.55)
                ring(at: p, color: kind.particleColor, from: radius * 0.6, to: radius * 2.2, duration: 0.25, width: 3 + CGFloat(comboTier) * 0.3)
                // White core pop: a brief flash that sells the burst without hiding the arena.
                flare(at: p, color: .white, size: radius * (elite ? 3.4 : 2.4), duration: elite ? 0.14 : 0.09, rotation: .random(in: 0...(.pi)), showcase: kind == .boss)
                if kind == .splitter { splitterSplitCue(at: p) }
                // Chips with volume tumble out of the pop; fewer (or none) in a busy field.
                let chips = kind == .boss ? 0 : Int((CGFloat(elite ? 7 : 4) * (1 - 0.75 * fieldCrowd())).rounded())
                shards.spawn(at: p, color: kind.particleColor, count: chips, size: radius * 0.42, power: elite ? 1.2 : 0.85,
                             cap: shards.count > 24 ? 0 : DepthShards.cap)
                spawnXPMotes(at: p, count: kind == .boss ? 8 : (elite ? 3 : 1))
                if elite || kind == .boss {
                    sound.play(.eliteKill)
                    haptics.impact(.heavy, minInterval: 0.08)
                    hitStop = max(hitStop, 0.045)
                    addTrauma(0.18)
                } else {
                    sound.playKill(combo: combo, volume: 0.6)
                    haptics.impact(.medium, intensity: 0.5, minInterval: 0.06)
                }
            case let .enemyEscaped(position, costLife):
                if costLife {
                    breakGround(at: position)
                    screenFlash(color: Neon.coral, alpha: 0.35)
                    burst(at: point(position), color: Neon.coral, count: 20, speed: 200, lifetime: 0.5, scale: 0.6)
                    sound.play(.hurt)
                    haptics.notify(.error)
                    addTrauma(0.35)
                } else {
                    // Slipped through inside the escape grace: the deck still cracks and a small
                    // coral ring marks the spot, but no red flash, no "ow" and no error buzz,
                    // because no life was lost.
                    let p = point(position)
                    breakGround(at: position, impact: .light)
                    burst(at: p, color: Neon.coral, count: 8, speed: 120, lifetime: 0.35, scale: 0.4)
                    ring(at: CGPoint(x: p.x, y: groundTopY), color: Neon.coral, from: 6, to: 34, duration: 0.3, width: 2)
                    sound.play(.breach, volume: 0.8)
                    haptics.impact(.light, intensity: 0.6, minInterval: 0.12)
                    addTrauma(0.08)
                }
            case let .enemyShot(position):
                nearestEnemyNode(to: point(position), within: 80)?.attack()
                sound.play(.enemyShot, volume: 0.4)
            case let .bulletBlocked(position):
                let p = point(position)
                flare(at: p, color: Neon.coral, size: 26, duration: 0.1)
                burst(at: p, color: Neon.coral, count: 4, speed: 80, lifetime: 0.18, scale: 0.25)
                nearestBallNode(to: p, within: 24)?.squash()
            case let .shotBurst(position, ring):
                let p = point(position)
                flare(at: p, color: Neon.coral, size: ring ? 44 : 22, duration: ring ? 0.18 : 0.1)
                burst(at: p, color: Neon.coral, count: ring ? 10 : 4, speed: ring ? 120 : 70, lifetime: 0.22, scale: 0.25)
                if ring { addTrauma(0.12) }
            case let .heroHurt(damage, lethal):
                enterHeroHurt()
                heroMotion.hurt(lethal: lethal)
                screenFlash(color: lethal ? .white : Neon.coral, alpha: lethal ? 0.8 : (damage > 1 ? 0.6 : 0.45))
                burst(at: hero.position, color: Neon.coral, count: lethal ? 60 : 24 * damage, speed: 220, lifetime: 0.5, scale: 0.6)
                heroCallout(lethal ? "FATAL!" : "−\(damage) ♥", color: Neon.coral, size: lethal ? 34 : (damage > 1 ? 30 : 26), urgent: true)
                sound.play(.hurt)
                haptics.notify(.error)
                addTrauma(lethal ? 1 : (damage > 1 ? 0.7 : 0.5))
            case .heal:
                ring(at: hero.position, color: Neon.lime, from: 10, to: 70, duration: 0.45, width: 4)
                heroCallout("+1 ♥", color: Neon.lime, size: 24)
                sound.play(.heal)
                haptics.notify(.success)
            case let .ultimate(kind, position):
                sound.stop(.fuseTick)
                ultimateBlast(kind, at: point(position), trigger: engine.lastUltimateTrigger)
            case let .vortexOpened(position, radius, ultimate):
                ring(at: point(position), color: ultimate ? UltimateKind.singularity.tint : BallType.gravity.uiColor, from: radius * 1.2, to: 10, duration: 0.35, width: 3)
                sound.play(.zap, volume: 0.4)
            case let .vortexCollapsed(position, radius, ultimate):
                let p = point(position)
                let color = ultimate ? UltimateKind.singularity.tint : BallType.supernova.uiColor
                flare(at: p, color: .white, size: radius * (ultimate ? 2.4 : 1.4), duration: 0.2, showcase: ultimate)
                ring(at: p, color: color, from: 10, to: radius * 1.3, duration: 0.4, width: ultimate ? 8 : 4)
                burst(at: p, color: color, count: ultimate ? 50 : 16, speed: ultimate ? 360 : 200, lifetime: 0.6, scale: 0.6)
                if ultimate {
                    screenFlash(color: color, alpha: 0.4)
                    addTrauma(0.6)
                    hitStop = max(hitStop, 0.06)
                    sound.play(.explosion)
                    haptics.impact(.heavy)
                } else {
                    addTrauma(0.12)
                    sound.play(.explosion, volume: 0.5)
                }
            case let .mineStuck(position):
                ring(at: point(position), color: BallType.mine.uiColor, from: 6, to: 28, duration: 0.2, width: 2)
                sound.play(.shield, volume: 0.35)
            case let .bulletFrozen(position):
                burst(at: point(position), color: BallType.cryoField.uiColor, count: 6, speed: 70, lifetime: 0.3, scale: 0.3)
                sound.play(.freeze, volume: 0.35)
            case let .groundRepaired(indices):
                repairGround(indices)
                sound.play(.heal, volume: 0.6)
            case let .cannonDamaged(position):
                flare(at: point(position), color: .orange, size: 30, duration: 0.08)
            case let .cannonDestroyed(position, _):
                let p = point(position)
                explosion(at: p, radius: 60, color: .orange)
                flare(at: p, color: .white, size: 140, duration: 0.18, showcase: true)
                burst(at: p, color: UIColor(white: 0.4, alpha: 1), count: 24, speed: 200, lifetime: 0.7, scale: 0.7)
                addTrauma(0.45)
                hitStop = max(hitStop, 0.07)
                sound.play(.explosion)
                haptics.impact(.heavy)
            case let .swordStuck(position):
                let p = point(position)
                burst(at: p, color: UIColor(white: 0.85, alpha: 1), count: 12, speed: 150, lifetime: 0.35, scale: 0.4, angle: .pi / 2, spread: 1.4)
                ring(at: p, color: Neon.magenta, from: 10, to: 50, duration: 0.25, width: 3)
                addTrauma(0.15)
                sound.play(.shield, volume: 0.5)
            case let .swordStolen(position):
                let p = point(position)
                flare(at: p, color: Neon.magenta, size: 90, duration: 0.15)
                ring(at: p, color: Neon.magenta, from: 10, to: 70, duration: 0.3, width: 4)
                gearLabel("ESPADA ROUBADA!", color: Neon.magenta, at: CGPoint(x: min(max(p.x, 80), size.width - 80), y: p.y + 34))
                sound.play(.fusion, volume: 0.6)
                haptics.impact(.medium)
            case let .affixBlock(position):
                let p = point(position)
                flare(at: p, color: Neon.gold, size: 36, duration: 0.1)
                burst(at: p, color: Neon.gold, count: 5, speed: 90, lifetime: 0.2, scale: 0.3)
                sound.play(.shield, volume: 0.5)
            case let .affixReflect(position):
                let p = point(position)
                ring(at: p, color: .white, from: 8, to: 46, duration: 0.22, width: 3)
                flare(at: p, color: .white, size: 40, duration: 0.1)
                sound.play(.shield, volume: 0.6)
            case let .mirrorReflect(position):
                let p = point(position)
                flare(at: p, color: .white, size: 44, duration: 0.12)
                ring(at: p, color: UltimateKind.mirror.tint, from: 6, to: 40, duration: 0.2, width: 2)
                // The mirror bends the ball back up the field like a bank: the glassy ceiling "tonk".
                sound.play(.ceilingBounce, volume: 0.5)
            case let .barrierBlock(position):
                let p = point(position)
                flare(at: p, color: UltimateKind.bulwark.tint, size: 34, duration: 0.1)
                burst(at: p, color: UltimateKind.bulwark.tint, count: 5, speed: 90, lifetime: 0.25, scale: 0.3, angle: .pi / 2, spread: 1.2)
                sound.play(.shield, volume: 0.4)
            case let .prismSplit(position, type):
                let p = point(position)
                flare(at: p, color: type.uiColor, size: 44, duration: 0.12)
                for color in [Neon.coral, Neon.gold, Neon.lime, Neon.cyan, Neon.magenta] {
                    burst(at: p, color: color, count: 2, speed: 110, lifetime: 0.25, scale: 0.3)
                }
                sound.play(.zap, volume: 0.35)
            case let .ballHeated(position):
                let p = point(position)
                ring(at: p, color: BallNode.hotColor, from: 6, to: 30, duration: 0.22, width: 2.5)
                burst(at: p, color: BallNode.hotColor, count: 6, speed: 120, lifetime: 0.28, scale: 0.32)
                // Its own "catching fire" whoosh, no longer the enemy-shot zap.
                sound.play(.ignite, volume: 0.7)
                haptics.impact(.rigid, intensity: 0.55, minInterval: 0.15)
            case let .echoShot(position):
                ring(at: point(position), color: Neon.cyan, from: 8, to: 34, duration: 0.18, width: 2)
            case .spellCutIn:
                startFury()
                sound.play(.bossAlarm)
                haptics.notify(.warning)
            case .pactSealed:
                screenFlash(color: Neon.coral, alpha: 0.3)
                sound.play(.bossWarn, volume: 0.6)
                haptics.notify(.warning)
            case .pulseReady:
                ultimateFuseQuietUntil = sceneTime + UltimateFuse.quietAfterReady
                let center = CGPoint(x: hero.position.x, y: hero.position.y + 14)
                let tint = engine.config.ultimate.tint
                ring(at: center, color: tint, from: 10, to: 110, duration: 0.5, width: 5)
                ring(at: center, color: .white, from: 10, to: 160, duration: 0.7, width: 3)
                burst(at: center, color: tint, count: 24, speed: 200, lifetime: 0.5, scale: 0.5)
                if engine.config.coachUltimate {
                    heroCallout("ULTIMATE CHEIA!", color: tint, size: 22)
                }
                sound.play(.combo, variant: 3)
                haptics.notify(.success)
            case .targetLocked(_, let position):
                let center = point(position)
                ring(at: center, color: Neon.accent, from: 60, to: 14, duration: 0.25, width: 4)
                burst(at: center, color: Neon.accent, count: 10, speed: 120, lifetime: 0.3, scale: 0.35)
                sound.play(.select)
                haptics.impact(.rigid, intensity: 0.8)
            case let .aimPointSet(position):
                let center = point(position)
                ring(at: center, color: Neon.accent, from: 44, to: 10, duration: 0.22, width: 3)
                sound.play(.select, volume: 0.7)
                haptics.impact(.rigid, intensity: 0.6)
            case .targetReleased:
                sound.play(.select, volume: 0.5)
                haptics.impact(.light, intensity: 0.5)
            case .levelUp:
                // Kept small (player: "too much on screen" when the level-up, the full ultimate
                // and the card sheet land together): the sheet that opens right after already
                // says "NÍVEL N", so no callout here. The hero straightens up with the new
                // strength, one ring, a few sparks rising.
                let center = CGPoint(x: hero.position.x, y: hero.position.y + 14)
                heroMotion.squash(-0.12)
                heroMotion.shove(CGVector(dx: 0, dy: 6))
                ring(at: center, color: Neon.primary, from: 10, to: 110, duration: 0.45, width: 4)
                burst(at: center, color: Neon.primary, count: 10, speed: 150, lifetime: 0.5, scale: 0.4, angle: .pi / 2, spread: 1.1)
                sound.play(.levelUp)
                haptics.notify(.success)
            case let .comboMilestone(value):
                let tier = [10, 25, 50, 100, 200].firstIndex { value <= $0 } ?? 4
                sound.play(.combo, variant: tier)
                haptics.impact(.medium)
            case let .waveStarted(wave, isBoss):
                if isBoss {
                    let base = engine.bossVariant.animationBase
                    SpriteAnimations.evictBosses(except: base)
                    SpriteAnimations.enqueue(base)
                    if engine.bossVariant == .hydra { SpriteAnimations.enqueueHydra() }
                    SpriteAnimations.enqueueFinale(engine.bossVariant)
                    sound.play(.bossAlarm)
                    haptics.notify(.warning)
                } else {
                    sound.play(.waveStart, volume: 0.7)
                    if (wave + 1) % 5 == 0 { BossIntroArt.prepare(BossVariant.forWave(wave + 1)) }
                }
                waveOpening(boss: isBoss)
                // The camera eases back out over the arena as the wave opens.
                cameraDolly(zoom: isBoss ? 0.07 : 0.035, duration: isBoss ? 1.1 : 0.7, roll: isBoss ? 0.025 : 0)
            case .waveCleared:
                // Broken slabs stay broken for the rest of the run.
                waveClosing()
                sound.play(.waveClear)
                haptics.notify(.success)
            case .bossSpawned:
                // The boss comes out of its intro art (`syncBossEmergence`); the shockwave waits
                // for its arrival at the post (`bossLanding`).
                if bossCinematic == nil { bossCinematic = (engine.bossVariant, true) }
                bossCinematic?.spawned = true
                bossEmergeFrom = nil
                // It tears out of the art: the arena takes the jolt with it.
                bossRoarPending = true
                cameraThud(-9)
                addTrauma(0.22)
                sound.play(.bossWarn, variant: 1, volume: 0.35)
                haptics.impact(.medium)
            case .bossPhase:
                enemyNodes.values.first { $0.kind == .boss }?.enrage()
                addTrauma(0.35)
                screenFlash(color: Neon.coral, alpha: 0.25)
                sound.play(.bossAlarm, volume: 0.8)
                haptics.impact(.heavy)
            case let .hydraForm(form, position):
                hydraForm(form, at: point(position))
            case let .hydraLunge(position):
                let p = point(position)
                ring(at: p, color: Neon.lime, from: 6, to: 46, duration: 0.2, width: 3)
                burst(at: p, color: Neon.lime, count: 10, speed: 170, lifetime: 0.25, scale: 0.35, angle: -.pi / 2, spread: 1.6)
                addTrauma(0.18)
                haptics.impact(.light, intensity: 0.6)
            case .hydraWarning:
                sound.play(.bossWarn, variant: 1, volume: 0.3)
                haptics.impact(.light, intensity: 0.5)
            case let .hydraStrike(position):
                let p = point(position)
                flare(at: p, color: Neon.lime, size: 70, duration: 0.16)
                burst(at: p, color: Neon.lime, count: 14, speed: 220, lifetime: 0.3, scale: 0.4)
                addTrauma(0.15)
                sound.play(.enemyShot, volume: 0.7)
                haptics.impact(.medium, intensity: 0.6)
            case let .bossCharge(position):
                let p = point(position)
                ring(at: p, color: Neon.coral, from: 60, to: 14, duration: 0.3, width: 3)
                sound.play(.bossWarn, volume: 0.45)
                haptics.impact(.medium, intensity: 0.6)
            case let .bossSlam(position):
                let p = point(position)
                ring(at: p, color: Neon.coral, from: 20, to: 150, duration: 0.32, width: 5)
                burst(at: p, color: UIColor(white: 0.85, alpha: 1), count: 20, speed: 230, lifetime: 0.4, scale: 0.5)
                addTrauma(0.38)
                haptics.impact(.heavy)
            case let .bossTransform(position):
                let p = point(position)
                let color = engine.bossVariant.color
                ring(at: p, color: color, from: 170, to: 30, duration: 0.6, width: 4)
                ring(at: p, color: .white, from: 120, to: 20, duration: 0.45, width: 2)
                screenFlash(color: color, alpha: 0.3)
                addTrauma(0.3)
                sound.play(.bossWarn)
                haptics.notify(.warning)
            case let .bossEvolved(position):
                let p = point(position)
                let color = engine.bossVariant.color
                flare(at: p, color: .white, size: 260, duration: 0.3, showcase: true)
                ring(at: p, color: color, from: 30, to: 260, duration: 0.5, width: 6)
                burst(at: p, color: color, count: 40, speed: 320, lifetime: 0.7, scale: 0.7)
                screenFlash(color: .white, alpha: 0.45)
                addTrauma(0.55)
                sound.play(.explosion)
                haptics.impact(.heavy)
            case let .turretSpin(position):
                let p = point(position)
                ring(at: p, color: .orange, from: 110, to: 24, duration: 0.6, width: 3)
                sound.play(.bossWarn, volume: 0.5)
                haptics.impact(.medium, intensity: 0.7)
            case let .cannonShot(position):
                let p = point(position)
                flare(at: p, color: UIColor(red: 1, green: 0.6, blue: 0.15, alpha: 1), size: 34, duration: 0.07)
                burst(at: p, color: UIColor(white: 0.55, alpha: 1), count: 2, speed: 60, lifetime: 0.3, scale: 0.4, angle: -.pi / 2, spread: 1.2)
                addTrauma(0.035)
                sound.play(.enemyShot, volume: 0.35)
            case let .swordThrown(position):
                let p = point(position)
                flare(at: p, color: Neon.magenta, size: 60, duration: 0.12)
                burst(at: p, color: Neon.magenta, count: 8, speed: 110, lifetime: 0.3, scale: 0.35)
                sound.play(.zap, volume: 0.5)
                haptics.impact(.light, intensity: 0.6)
            case let .swordDart(position):
                let p = point(position)
                ring(at: p, color: Neon.magenta, from: 8, to: 50, duration: 0.18, width: 3)
                sound.play(.enemyShot, volume: 0.55)
                haptics.impact(.medium, intensity: 0.5)
            case let .controlsInverted(on):
                setConfused(on)
                if on {
                    screenFlash(color: Neon.magenta, alpha: 0.22)
                    sound.play(.freeze, volume: 0.7)
                    haptics.notify(.warning)
                }
            case let .ultimateJammed(on):
                if on {
                    let p = CGPoint(x: hero.position.x, y: hero.position.y + 14)
                    burst(at: p, color: .orange, count: 14, speed: 140, lifetime: 0.4, scale: 0.35)
                    sound.play(.shield, volume: 0.7)
                    haptics.notify(.error)
                }
            case let .bossDefeated(position):
                bossDeath(at: point(position))
                sound.play(.bossDown)
                haptics.notify(.success)
                hitStop = 0.25
                slowMotion = 0.9
                addTrauma(0.6)
            case .upgradeChosen:
                // The card's pick sound and haptic play in `UpgradeView` on the tap itself.
                break
            case .bossArrived:
                // End of the boss's entrance (Engineering hook): the boss hits the floor.
                bossArrived()
            case let .fusion(type):
                ring(at: hero.position, color: type.uiColor, from: 10, to: 220, duration: 0.7, width: 8)
                ring(at: hero.position, color: .white, from: 10, to: 160, duration: 0.5, width: 4)
                burst(at: hero.position, color: type.uiColor, count: 50, speed: 300, lifetime: 0.8, scale: 0.7)
                screenFlash(color: type.uiColor, alpha: 0.35)
                sound.play(.fusion)
                haptics.notify(.success)
            case let .gearEquipped(slot, rarity):
                gearEquipped(slot, rarity: rarity)
            case let .gearSetCompleted(rarity):
                gearSetCompleted(rarity)
            case .gameOver:
                sound.play(.gameOver)
                haptics.notify(.error)
                addTrauma(0.6)
            case .runStarted:
                resetGround(animated: false)
                shards.clear()
                ultimateMoment.reset()
                endBossCinematic()
                furyClock = nil
                // Menu → run: the camera dives in over the arena and settles.
                cameraDolly(zoom: 0.09, duration: 0.9, roll: -0.03)
                for mote in xpMotes {
                    mote.node.removeFromParent()
                    xpMotePool.append(mote.node)
                }
                xpMotes.removeAll()
                ricochetHintsShown = 0
                // The hero jumps in a startled "!!" reaction before Wave 1 enemies drop in.
                let center = CGPoint(x: hero.position.x, y: hero.position.y + 14)
                let tint = engine.config.character.tint
                enterHeroSurprised()
                heroMotion.reset()
                heroMotion.squash(0.16)
                flare(at: center, color: .white, size: 110, duration: 0.25)
                ring(at: center, color: tint, from: 12, to: 180, duration: 0.45, width: 4)
                heroDust(direction: -1, count: 8)
                heroDust(direction: 1, count: 8)
                haptics.impact(.medium)
                run(.wait(forDuration: 0.26)) { [weak self] in
                    guard let self, self.engine.phase == .playing else { return }
                    self.heroMotion.shove(CGVector(dx: 0, dy: 8))
                    self.heroMotion.squash(-0.14)
                    self.spawnHeroSurprisedAlert()
                    self.feedback.sound.play(.bossWarn, volume: 0.45)
                    self.feedback.haptics.notify(.warning)
                    self.addTrauma(0.22)
                }
            }
        }
    }

    // MARK: Animated impacts

    /// Muzzle flash, cone sparks and hero recoil. `angle` is in scene space.
    private func muzzleFlash(at origin: CGPoint, angle: CGFloat, color: UIColor) {
        let direction = CGVector(dx: cos(angle), dy: sin(angle))
        let tip = CGPoint(x: origin.x + direction.dx * 14, y: origin.y + direction.dy * 14)

        heroMotion.shot(direction: direction)

        flare(at: tip, color: color, size: 34, duration: 0.09, rotation: angle)
        let glow = muzzleGlowPool.popLast() ?? {
            let node = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: 30, height: 30))
            node.colorBlendFactor = 1
            node.blendMode = .add
            return node
        }()
        glow.color = color
        glow.setScale(1)
        glow.alpha = 1
        glow.position = tip
        fxLayer.addChild(glow)
        glow.run(FXActions.swellAndRemove(to: 1.5, duration: 0.1)) { [weak self, weak glow] in
            guard let self, let glow, self.muzzleGlowPool.count < Self.maxMuzzleGlowPool else { return }
            self.muzzleGlowPool.append(glow)
        }
        burst(at: tip, color: color, count: 6, speed: 160, lifetime: 0.16, scale: 0.28, angle: angle, spread: 0.55)
    }

    /// The Hydra tearing apart, its snakes heading home, and the shockwave when it knots back up.
    private func hydraForm(_ form: HydraState.Form, at p: CGPoint) {
        let sound = feedback.sound
        let haptics = feedback.haptics
        switch form {
        case .splitting:
            addTrauma(0.3)
            haptics.impact(.medium)
            sound.play(.bossWarn, volume: 0.6)
        case .split:
            ring(at: p, color: Neon.lime, from: 20, to: 200, duration: 0.45, width: 6)
            burst(at: p, color: Neon.lime, count: 36, speed: 260, lifetime: 0.6, scale: 0.55)
            screenFlash(color: Neon.lime, alpha: 0.22)
            addTrauma(0.5)
            haptics.impact(.heavy)
            sound.play(.eliteKill, volume: 0.7)
        case .merging:
            ring(at: p, color: Neon.magenta, from: 220, to: 30, duration: 0.5, width: 3)
            haptics.impact(.medium)
        case .joined:
            ring(at: p, color: Neon.lime, from: 20, to: 240, duration: 0.5, width: 7)
            ring(at: p, color: .white, from: 10, to: 150, duration: 0.35, width: 3)
            burst(at: p, color: Neon.magenta, count: 28, speed: 240, lifetime: 0.5, scale: 0.5)
            addTrauma(0.45)
            haptics.impact(.heavy)
            sound.play(.bossWarn, variant: 1, volume: 0.5)
        }
    }

    /// Directional sparks, a spinning flare, a small ring, ball squash and the enemy's own hit reaction.
    private func hitImpact(at p: CGPoint, enemy: EnemyNode?, color: UIColor, critical: Bool) {
        // Direction from the impact into the enemy (balls mostly come from below).
        var into = CGVector(dx: 0, dy: 1)
        if let enemy {
            let dx = enemy.position.x - p.x
            let dy = enemy.position.y - p.y
            let length = hypot(dx, dy)
            if length > 2 { into = CGVector(dx: dx / length, dy: dy / length) }
            enemy.takeHit(direction: into, critical: critical, at: p)
        }
        let outward = atan2(-into.dy, -into.dx)
        burst(at: p, color: color, count: critical ? 14 : 6, speed: critical ? 220 : 140, lifetime: critical ? 0.3 : 0.22, scale: critical ? 0.45 : 0.32, angle: outward, spread: critical ? 2.2 : 1.3)
        flare(at: p, color: critical ? .white : color, size: critical ? 64 : 34, duration: critical ? 0.16 : 0.1, rotation: .random(in: 0...(.pi)))
        ring(at: p, color: critical ? Neon.gold : color, from: 4, to: critical ? 34 : 18, duration: critical ? 0.22 : 0.14, width: critical ? 3 : 2)
        nearestBallNode(to: p, within: 22)?.squash()
    }

    /// Engine-space position of a ball touching the left, right or top wall.
    /// A wall bounce away from both side walls hit the ceiling (engine coordinates).
    private func isCeiling(_ position: CGPoint) -> Bool {
        position.x >= 14 && position.x <= size.width - 14
    }

    /// Wall knock flash. `bankWalls` 1…5 adds the Tiro de Tabela step (magenta ring that grows
    /// per wall, a burst and white ring at the cap). Returns whether that step showed: it is
    /// skipped on heated balls, which keep their own warning look.
    @discardableResult
    private func wallImpact(at position: CGPoint, bankWalls: Int = 0) -> Bool {
        let p = point(position)
        let inward: CGFloat
        if position.x < 14 {
            inward = 0
        } else if position.x > size.width - 14 {
            inward = .pi
        } else {
            inward = -.pi / 2
        }
        let ball = nearestBallNode(to: p, within: 24)
        let color = ball?.type.uiColor ?? .white
        ball?.squash()
        flare(at: p, color: color, size: 22, duration: 0.08, rotation: inward)
        burst(at: p, color: color, count: 4, speed: 120, lifetime: 0.16, scale: 0.25, angle: inward, spread: 1.2)
        ring(at: p, color: color, from: 3, to: 12, duration: 0.12, width: 1.5)
        guard bankWalls > 0, ball?.isHot != true else { return false }
        let step = CGFloat(bankWalls)
        ring(at: p, color: BankCharge.color, from: 4, to: 12 + 3 * step, duration: 0.14 + 0.02 * Double(step), width: 1.5 + 0.3 * step)
        if bankWalls >= BankCharge.maxLevel {
            ring(at: p, color: .white, from: 6, to: 32, duration: 0.24, width: 2.5)
            burst(at: p, color: BankCharge.color, count: 8, speed: 170, lifetime: 0.22, scale: 0.3, angle: inward, spread: 2.4)
        }
        return true
    }

    /// Spinning star flash. Pooled like `ring(...)`: a mass clear used to spawn hundreds of
    /// fresh sprites per frame. Past the cap small flares are skipped (sparks and rings still
    /// mark the spot); big showcase flares always play. On the boss they shrink and dim, and big
    /// ones draw under the bullets, so the boss and its shots stay readable. Everyday flares
    /// also follow `FieldClarity`: a size ceiling that tightens, and a peak that dims, as the
    /// screen fills up. `showcase` flares (ultimate, boss death) keep their full size.
    private func flare(at position: CGPoint, color: UIColor, size requested: CGFloat, duration: Double, rotation: CGFloat = 0, showcase: Bool = false) {
        let focus = bossFocus(at: position)
        let crowd = showcase ? 0 : fieldCrowd()
        var side = requested + (min(requested, BossClarity.flareMaxSide) - requested) * focus
        if !showcase {
            side = min(side, FieldClarity.calmFlareMaxSide + (FieldClarity.busyFlareMaxSide - FieldClarity.calmFlareMaxSide) * crowd)
            if let host = mergeableFlares.first(where: {
                $0.parent != nil && $0.alpha > FlareMerge.minHostAlpha && hypot($0.position.x - position.x, $0.position.y - position.y) < FlareMerge.radius
            }) {
                reinforce(host, upTo: side)
                return
            }
        }
        guard activeFlares < Self.maxActiveFlares || showcase || requested >= Self.flareCapExemptSize else { return }
        let flare = flarePool.popLast() ?? {
            let node = SKSpriteNode(texture: SceneTextures.flare)
            node.blendMode = .add
            return node
        }()
        let small = requested < Self.flareUnderBulletsSize
        let floor = small ? BossClarity.smallFlareAlpha : BossClarity.flareAlpha
        let busyFloor = small ? FieldClarity.busySmallFlareAlpha : FieldClarity.busyFlareAlpha
        flare.size = CGSize(width: side, height: side)
        flare.color = color
        flare.colorBlendFactor = color == .white ? 0 : 0.65
        flare.alpha = min(1 + (floor - 1) * focus, 1 + (busyFloor - 1) * crowd)
        flare.zPosition = requested >= Self.flareUnderBulletsSize || focus > 0 ? Self.underBulletsZ : 0
        flare.position = position
        flare.zRotation = rotation
        flare.setScale(0.3)
        fxLayer.addChild(flare)
        activeFlares += 1
        if !showcase { mergeableFlares.append(flare) }
        flare.run(FXActions.flare(duration: duration)) { [weak self, weak flare] in
            guard let self else { return }
            self.activeFlares -= 1
            guard let flare else { return }
            self.mergeableFlares.removeAll { $0 === flare }
            if self.flarePool.count < Self.maxActiveFlares { self.flarePool.append(flare) }
        }
    }

    /// A second flash on a live flare's spot: the flare grows a step (a pop, since its scale
    /// action is still running on top) and turns whiter (brighter), instead of a new sprite.
    private func reinforce(_ host: SKSpriteNode, upTo side: CGFloat) {
        let current = host.size.width
        let target = max(current, min(current * FlareMerge.growth, side * FlareMerge.maxGrowth))
        host.size = CGSize(width: target, height: target)
        host.colorBlendFactor = max(FlareMerge.minTint, host.colorBlendFactor - FlareMerge.whiten)
    }

    private func fadeGhost(at position: CGPoint, color: UIColor, size side: CGFloat) {
        let ghost = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: side, height: side))
        ghost.color = color
        ghost.colorBlendFactor = 1
        ghost.blendMode = .add
        ghost.position = position
        ghost.alpha = 0.8
        ballLayer.addChild(ghost)
        ghost.run(FXActions.swellAndRemove(to: 0.2, duration: 0.14))
    }

    private func nearestBallNode(to p: CGPoint, within limit: CGFloat) -> BallNode? {
        var best: BallNode?
        var bestDistance = limit
        for node in ballNodes.values {
            let distance = hypot(node.position.x - p.x, node.position.y - p.y)
            if distance < bestDistance {
                bestDistance = distance
                best = node
            }
        }
        return best
    }

    private func nearestEnemyNode(to p: CGPoint, within limit: CGFloat) -> EnemyNode? {
        var best: EnemyNode?
        var bestDistance = limit
        for node in enemyNodes.values {
            let distance = hypot(node.position.x - p.x, node.position.y - p.y)
            if distance < bestDistance {
                bestDistance = distance
                best = node
            }
        }
        return best
    }

    // MARK: Effects

    private func burst(at position: CGPoint, color: UIColor, count: Int, speed: CGFloat, lifetime: CGFloat, scale: CGFloat, angle: CGFloat = 0, spread: CGFloat = .pi * 2) {
        guard activeEmitters < 48 else { return }
        let emitter = SKEmitterNode()
        emitter.particleTexture = SceneTextures.spark
        emitter.numParticlesToEmit = count
        emitter.particleBirthRate = CGFloat(count) * 40
        emitter.particleLifetime = lifetime
        emitter.particleLifetimeRange = lifetime * 0.6
        emitter.particleSpeed = speed
        emitter.particleSpeedRange = speed * 0.7
        emitter.emissionAngle = angle
        emitter.emissionAngleRange = spread
        emitter.particleAlphaSpeed = -1 / lifetime
        emitter.particleScale = scale
        emitter.particleScaleRange = scale * 0.5
        emitter.particleScaleSpeed = -scale / lifetime
        emitter.particleColor = color
        emitter.particleColorBlendFactor = 1
        emitter.particleBlendMode = .add
        emitter.position = position
        fxLayer.addChild(emitter)
        activeEmitters += 1
        emitter.run(FXActions.emitterLife(Double(lifetime) * 1.7)) { [weak self] in
            self?.activeEmitters -= 1
        }
    }

    /// Expanding shockwave ring. Pooled sprites sharing one texture, so dozens of wall and hit
    /// rings per second batch into a single draw instead of one glow shape node each.
    private func ring(at position: CGPoint, color: UIColor, from start: CGFloat, to end: CGFloat, duration: Double, width: CGFloat) {
        guard activeRings < Self.maxActiveRings else { return }
        let ring = ringPool.popLast() ?? {
            let node = SKSpriteNode(texture: SceneTextures.ring)
            node.colorBlendFactor = 1
            node.blendMode = .add
            return node
        }()
        // Big rings use the thin hi-res texture: the stroke of the small one grows with the ring,
        // so stretched past ~40 pt on the boss (cannon spin-up, transform) or ~90 pt anywhere
        // (fusion, heal, blasts) it swells into a fat donut over everything under it.
        let focus = bossFocus(at: position)
        let reach = max(start, end)
        let thin = reach >= (focus > 0 ? Self.flareUnderBulletsSize : Self.thinRingMinRadius)
        ring.texture = thin ? Self.thinRing : SceneTextures.ring
        // Sized so the stroke sits on a 10 pt radius at scale 1, as the old shape node did.
        let side = 20 / (thin ? Self.thinRingRadiusRatio : SceneTextures.ringRadiusRatio)
        ring.size = CGSize(width: side, height: side)
        ring.color = color
        ring.alpha = min(1, 0.55 + 0.15 * width) * (1 - BossClarity.ringDim * focus)
        ring.zPosition = focus > 0 ? Self.underBulletsZ : 0
        ring.position = position
        ring.setScale(start / 10)
        fxLayer.addChild(ring)
        activeRings += 1
        ring.run(FXActions.ring(endScale: end / 10, duration: duration)) { [weak self, weak ring] in
            guard let self else { return }
            self.activeRings -= 1
            if let ring, self.ringPool.count < Self.maxActiveRings { self.ringPool.append(ring) }
        }
    }

    /// The ring still marks the real blast radius; only the soft glow steps back on the boss.
    private func explosion(at position: CGPoint, radius: CGFloat, color: UIColor) {
        let focus = bossFocus(at: position)
        let crowd = fieldCrowd()
        let full = radius * 2.6
        let side = min(full + (min(full, BossClarity.explosionMaxSide) - full) * focus,
                       FieldClarity.calmExplosionMaxSide + (FieldClarity.busyExplosionMaxSide - FieldClarity.calmExplosionMaxSide) * crowd)
        let peak = min(1 + (BossClarity.explosionAlpha - 1) * focus, 1 + (FieldClarity.busyExplosionAlpha - 1) * crowd)
        let flash = SKSpriteNode(texture: SceneTextures.glow, size: CGSize(width: side, height: side))
        flash.color = color
        flash.colorBlendFactor = 1
        flash.blendMode = .add
        flash.position = position
        flash.alpha = peak
        // Under the bullets (still over balls): the glow never hides a shot.
        flash.zPosition = Self.underBulletsZ
        flash.setScale(0.4)
        fxLayer.addChild(flash)
        flash.run(.sequence([
            .group([.scale(to: 1, duration: 0.12), .fadeAlpha(to: 0.9 * peak, duration: 0.05)]),
            .fadeOut(withDuration: 0.25),
            .removeFromParent(),
        ]))
        ring(at: position, color: color, from: radius * 0.3, to: radius, duration: 0.3, width: 4)
        burst(at: position, color: color, count: focus > 0.5 ? 12 : 22, speed: radius * 3.2, lifetime: 0.4, scale: 0.6)
    }

    /// 0 while the field is calm, easing to 1 as live flares, rings and emitters pile up.
    private func fieldCrowd() -> CGFloat {
        let load = CGFloat(activeFlares + activeRings + activeEmitters)
        let t = min(1, max(0, (load - FieldClarity.calmLoad) / (FieldClarity.busyLoad - FieldClarity.calmLoad)))
        return t * t * (3 - 2 * t)
    }

    /// Where the living boss is this frame (scene space) and its body radius. Cached per frame.
    private func bossZone() -> (center: CGPoint, radius: CGFloat)? {
        if bossZoneCache.time != sceneTime {
            let boss = engine.phase == .playing ? engine.enemies.first { $0.kind == .boss && $0.isAlive } : nil
            bossZoneCache = (sceneTime, boss.map { (point($0.position), $0.radius) })
        }
        return bossZoneCache.zone
    }

    /// 1 on and right around the living boss, easing to 0 a little past its sprite.
    private func bossFocus(at p: CGPoint) -> CGFloat {
        guard let zone = bossZone(), zone.radius > 0 else { return 0 }
        let reach = hypot(p.x - zone.center.x, p.y - zone.center.y) / zone.radius
        let t = min(1, max(0, (BossClarity.outer - reach) / (BossClarity.outer - BossClarity.inner)))
        return t * t * (3 - 2 * t)
    }

    /// Jagged bolt between two points, drawn as pooled sprite segments sharing one beam texture
    /// so chain-heavy builds batch into a single draw instead of a glow shape node per bolt.
    private func lightning(from start: CGPoint, to end: CGPoint, color: UIColor) {
        let segments = 6
        guard activeBoltSegments + segments <= Self.maxBoltSegments else { return }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max(1, hypot(dx, dy))
        let normal = CGPoint(x: -dy / length, y: dx / length)
        var points = [start]
        for i in 1..<segments {
            let t = CGFloat(i) / CGFloat(segments)
            let offset = CGFloat.random(in: -12...12)
            points.append(CGPoint(x: start.x + dx * t + normal.x * offset, y: start.y + dy * t + normal.y * offset))
        }
        points.append(end)
        for i in 0..<segments {
            let a = points[i], b = points[i + 1]
            let segment = boltPool.popLast() ?? {
                let node = SKSpriteNode(texture: SceneTextures.beam)
                node.colorBlendFactor = 1
                node.blendMode = .add
                return node
            }()
            segment.color = color
            segment.alpha = 1
            // Overlap a little so the joints don't show gaps; 9 pt tall ≈ old 2.5 pt line + glow.
            segment.size = CGSize(width: hypot(b.x - a.x, b.y - a.y) + 2, height: 9)
            segment.position = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            segment.zRotation = atan2(b.y - a.y, b.x - a.x)
            fxLayer.addChild(segment)
            activeBoltSegments += 1
            segment.run(FXActions.fadeAndRemove(0.18)) { [weak self, weak segment] in
                guard let self else { return }
                self.activeBoltSegments -= 1
                if let segment, self.boltPool.count < Self.maxBoltSegments { self.boltPool.append(segment) }
            }
        }
    }

    /// The boss goes down in layers (the impact pause, `hitStop` and `slowMotion`, is set by the
    /// caller): a white core and a shock ring at once, the camera punched in and down, then a
    /// spiral of blasts working outward through the body, debris and dust on the floor. Nothing
    /// stays up long, so the field reads again within a second.
    private func bossDeath(at position: CGPoint) {
        let color = engine.bossVariant.color
        let feet = CGPoint(x: position.x, y: position.y - 40)
        flare(at: position, color: .white, size: 190, duration: 0.28, showcase: true)
        ring(at: position, color: .white, from: 20, to: max(size.width, size.height), duration: 0.8, width: 8)
        floorRings.spawn(at: feet, color: color, from: 30, to: 280, duration: 0.9)
        floorRings.spawn(at: feet, color: .white, from: 20, to: 190, duration: 0.6, alpha: 0.7)
        screenFlash(color: .white, alpha: 0.32)
        cameraDolly(zoom: 0.08, duration: 1.5, roll: Bool.random() ? 0.03 : -0.03)
        cameraThud(-16)
        // Blasts on a golden-angle spiral, each a step farther out and a touch softer.
        let blasts = 7
        for i in 0..<blasts {
            let angle = CGFloat(i) * 2.4 + 0.6
            let reach = 12 + CGFloat(i) * 11
            let p = CGPoint(x: position.x + cos(angle) * reach, y: position.y + sin(angle) * reach * 0.8)
            run(.sequence([
                .wait(forDuration: 0.06 + Double(i) * 0.1),
                .run { [weak self] in
                    guard let self else { return }
                    self.explosion(at: p, radius: 48 + CGFloat(i) * 4, color: i.isMultiple(of: 2) ? Neon.coral : color)
                    self.feedback.sound.play(.explosion, volume: 0.75 - 0.05 * Float(i), pitch: 1 - 0.03 * Float(i))
                    self.addTrauma(0.12)
                    self.cameraThud(-3)
                },
            ]))
        }
        // The body breaks up: debris with volume and a dust skirt on the floor.
        shards.spawn(at: position, color: color, count: 10, size: 14, power: 1.6)
        shards.spawn(at: position, color: UIColor(red: 0.42, green: 0.46, blue: 0.58, alpha: 1), count: 8, size: 11, power: 1.3)
        let dust = UIColor(red: 0.55, green: 0.58, blue: 0.68, alpha: 0.8)
        burst(at: feet, color: dust, count: 10, speed: 160, lifetime: 0.8, scale: 0.9, angle: 0, spread: 0.7)
        burst(at: feet, color: dust, count: 10, speed: 160, lifetime: 0.8, scale: 0.9, angle: .pi, spread: 0.7)
    }

    private func screenFlash(color: UIColor, alpha: CGFloat) {
        overlay.removeAllActions()
        overlay.color = color
        overlay.alpha = alpha
        overlay.run(FXActions.fadeOut(0.3))
    }

    /// Floating damage number. On the boss, hits add into one tally beside it; elsewhere numbers
    /// landing on one spot fan out, and small ones fade sooner.
    private func damageLabel(_ amount: Double, at position: CGPoint, color: UIColor, critical: Bool, small: Bool = false) {
        guard showDamageNumbers else { return }
        if let zone = bossZone(), hypot(position.x - zone.center.x, position.y - zone.center.y) <= zone.radius * BossClarity.tallyReach {
            addToBossTally(amount, zone: zone, critical: critical)
            return
        }
        guard activeLabels < 60 else { return }
        // Fan out: each number already on this spot pushes the new one up and to alternate sides.
        recentLabelSpots.removeAll { sceneTime - $0.time > 0.2 }
        let crowd = recentLabelSpots.reduce(0) { hypot($1.point.x - position.x, $1.point.y - position.y) < 22 ? $0 + 1 : $0 }
        // A fifth plain number on one spot adds nothing readable.
        if crowd >= 4, !critical { return }
        if recentLabelSpots.count >= 16 { recentLabelSpots.removeFirst() }
        recentLabelSpots.append((position, sceneTime))
        let fanSide: CGFloat = crowd.isMultiple(of: 2) ? 1 : -1
        let fan = CGPoint(x: fanSide * 12 * CGFloat((crowd + 1) / 2), y: 10 * CGFloat(crowd))
        let label = labelPool.popLast() ?? {
            let l = SKLabelNode(fontNamed: "AvenirNext-Heavy")
            l.verticalAlignmentMode = .center
            l.horizontalAlignmentMode = .center
            return l
        }()
        label.removeAllActions()
        label.text = amount >= 10 ? "\(Int(amount.rounded()))" : String(format: "%.0f", max(1, amount))
        label.fontSize = critical ? 26 : (small ? 13 : 17)
        label.fontColor = color
        label.alpha = 1
        label.horizontalAlignmentMode = .center
        label.position = CGPoint(x: position.x + fan.x + CGFloat.random(in: -6...6), y: position.y + 8 + fan.y)
        label.setScale(critical ? 0.4 : 0.7)
        textLayer.addChild(label)
        activeLabels += 1

        // Rise, pop, hold and fade per style, shared (`FXActions`); the sideways drift is a
        // whole point in −14…14.
        let style: FXActions.LabelStyle = critical ? .critical : (small ? .small : .plain)
        label.run(FXActions.damageLabel(style, dx: Int.random(in: -14...14))) { [weak self, weak label] in
            guard let self, let label else { return }
            self.activeLabels -= 1
            if self.labelPool.count < 80 { self.labelPool.append(label) }
        }
    }

    /// One running number beside the boss instead of a stack over its body and shots. Each hit
    /// adds, pops it (bigger and gold on a crit) and restarts the hold; then it rises and fades.
    private func addToBossTally(_ amount: Double, zone: (center: CGPoint, radius: CGFloat), critical: Bool) {
        let tally = bossTally ?? {
            let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
            label.verticalAlignmentMode = .center
            label.fontSize = BossClarity.tallyFontSize
            bossTally = label
            return label
        }()
        if tally.parent == nil {
            bossTallyAmount = 0
            // Pick the roomier side once per tally, so it doesn't hop as the boss drifts.
            tally.horizontalAlignmentMode = zone.center.x <= size.width / 2 ? .left : .right
            tally.fontColor = .white
            textLayer.addChild(tally)
        }
        bossTallyAmount += amount
        tally.text = "\(Int(bossTallyAmount.rounded()))"
        let side: CGFloat = tally.horizontalAlignmentMode == .left ? 1 : -1
        let x = zone.center.x + side * (zone.radius * 1.75 + 12)
        tally.position = CGPoint(x: min(max(x, 24), size.width - 24), y: zone.center.y + zone.radius * 0.4)
        tally.alpha = 1

        tally.removeAction(forKey: "pop")
        tally.setScale(1)
        tally.run(.sequence([
            .scale(to: critical ? 1.4 : 1.15, duration: critical ? 0.06 : 0.05),
            .scale(to: 1, duration: critical ? 0.14 : 0.1),
        ]), withKey: "pop")
        if critical {
            tally.fontColor = Neon.gold
            tally.run(.sequence([.wait(forDuration: 0.22), .run { [weak tally] in tally?.fontColor = .white }]), withKey: "tint")
        }

        let rise = SKAction.moveBy(x: 0, y: 22, duration: 0.35)
        rise.timingMode = .easeOut
        tally.run(.sequence([
            .wait(forDuration: BossClarity.tallyHold),
            .group([rise, .fadeOut(withDuration: 0.35)]),
            .removeFromParent(),
        ]), withKey: "life")
    }

    // MARK: Shake

    private func addTrauma(_ amount: CGFloat) {
        guard feedback.screenShake else { return }
        trauma = min(1, trauma + amount)
    }

    private func updateShake(_ dt: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        var shake = CGPoint.zero
        var shakeRoll: CGFloat = 0
        if trauma > 0 {
            trauma = max(0, trauma - CGFloat(dt) * 1.7)
            let magnitude = 16 * trauma * trauma
            shake = CGPoint(x: CGFloat.random(in: -1...1) * magnitude, y: CGFloat.random(in: -1...1) * magnitude)
            shakeRoll = CGFloat.random(in: -1...1) * 0.02 * trauma * trauma
        }
        cameraKick.step(toward: 0, dt: dt)
        cameraNode.position = CGPoint(x: center.x + shake.x, y: center.y + shake.y + cameraKick.value)
        // Dolly back out to the arena with an ease-out, the roll settling with it.
        dolly.time = min(dolly.duration, dolly.time + dt)
        let k = CGFloat(1 - pow(1 - dolly.time / dolly.duration, 3))
        let zoom = dolly.from + (1 - dolly.from) * k
        cameraNode.setScale(zoom)
        if let focus = dollyFocus {
            // Zoom on the focus: it stays put on screen while the rest of the arena swells out.
            cameraNode.position.x += (focus.x - center.x) * (1 - zoom)
            cameraNode.position.y += (focus.y - center.y) * (1 - zoom)
            if dolly.time >= dolly.duration { dollyFocus = nil }
        }
        cameraNode.zRotation = shakeRoll + dolly.roll * (1 - k)
        // Parallax: the floor art is "far", so it follows a share of the shake and drifts
        // against the hero, while everything on the floor moves with the camera.
        let o = Depth.overscan
        let heroShift = Depth.reduceMotion ? 0 : -(hero.position.x - center.x) * Depth.heroParallax
        background.position = CGPoint(x: -o + shake.x * Depth.shakeParallax + heroShift, y: -o + shake.y * Depth.shakeParallax)
    }

    /// Pushes the camera by `points` (− = down, the weight of a hit) and lets it spring back.
    private func cameraThud(_ points: CGFloat) {
        guard !Depth.reduceMotion, feedback.screenShake else { return }
        cameraKick.punch(points)
    }

    /// Starts a camera dolly: zoomed in by `zoom` (0.06 = 6%) and easing out over `duration`.
    private func cameraDolly(zoom: CGFloat, duration: Double, roll: CGFloat = 0, focus: CGPoint? = nil) {
        guard !Depth.reduceMotion, feedback.screenShake else { return }
        dolly = (0, duration, 1 - zoom, roll)
        dollyFocus = focus
    }

    // MARK: Touch

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let view else { return }
        let location = touch.location(in: view)
        touchStart = (location, touch.timestamp)
        engine.beginDrag(at: location.x)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let view else { return }
        engine.drag(to: touch.location(in: view).x)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        engine.endDrag()
        // A short tap that barely moved picks a target; anything else was a drag.
        if let start = touchStart, let touch = touches.first, let view {
            let location = touch.location(in: view)
            let dx = location.x - start.point.x
            let dy = location.y - start.point.y
            let elapsed = touch.timestamp - start.time
            // The ultimate fires on its own (`GameEngine.updateUltimate`), no gesture.
            if hypot(dx, dy) < 14, elapsed < 0.35 {
                engine.selectTarget(at: location)
            }
        }
        touchStart = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        engine.endDrag()
        touchStart = nil
    }
}

/// Timing of the gold "▲" ricochet hint and of the open-side snap's climb.
private enum RicochetHint {
    /// Open-side hits per run that float the chevron (the first few only, then it trusts you).
    static let limit = 3
    static let width: CGFloat = 14
    static let rise: CGFloat = 26
    static let duration = 0.6
    /// Semitones of the music's mode (C# D E F# G#) per open-side hit in a row; caps at G#.
    static let snapSteps: [Float] = [0, 1, 3, 5, 7]
}
