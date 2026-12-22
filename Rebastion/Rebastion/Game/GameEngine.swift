import Foundation
import Observation
import CoreGraphics

// MARK: - Simulation entities

struct StatusEffects {
    var burnDPS = 0.0
    var burnTime = 0.0
    var slow = 0.0
    var slowTime = 0.0
    var freezeTime = 0.0
    var poisonStacks = 0
    var poisonDPS = 0.0
    var poisonTime = 0.0

    var isFrozen: Bool { freezeTime > 0 }
    var isBurning: Bool { burnTime > 0 }
    var isPoisoned: Bool { poisonTime > 0 && poisonStacks > 0 }
    var isSlowed: Bool { slowTime > 0 }
}

/// The Neon Hydra fights joined, as one big boss that strafes and spits like the others, until its
/// full fury (phase 3). From then on it cycles: it tears itself into three snakes (left, center, right) that slither off the
/// arena through its edges, leaving nothing behind (the nest only reappears when they knot back
/// together). From out of sight they ambush the
/// hero: an alert lights up on the edge where a snake is about to burst back in, then it lunges
/// across the arena along that line and out the far side. Then they knot back together with a
/// shockwave. Health stays shared: every head hits the same bar.
struct HydraState {
    enum Form: Equatable {
        case joined
        /// The body pulls apart (Split frames forward).
        case splitting
        /// Three snakes on the loose; the nest is out of sight.
        case split
        /// Heads gather back (`gatherDuration`), then the body knots up (Split frames reversed).
        case merging
    }

    /// What each loose snake is up to while the Hydra is split.
    enum Ambush: Equatable {
        /// Slithering off the arena through its nearest edge.
        case leaving
        /// Out of sight, waiting for its turn.
        case lurking
        /// About to burst back in: the alert is up on `edge`, the aim tracks the hero until it locks.
        case warning
        /// Lunging in from `edge` across the arena along `heading`, then out the far side.
        case striking
    }

    enum HeadPose: Equatable {
        case idle
        case move
        /// Drawing back before a strike.
        case coil
        case dash
        case strike
    }

    static let splitDuration = 0.6
    static let gatherDuration = 0.55
    static let knotDuration = 0.5
    static let headRadius: CGFloat = 24
    /// How far past the arena edge a snake hides, so none of its body shows.
    static let hideMargin: CGFloat = 140
    /// Share of the warning during which the aim still follows the hero; after it the line is set.
    static let aimLockShare = 0.72

    var form: Form = .joined
    var formTime = 0.0
    var cycle = 0
    var stepTimer = 0.0
    /// Left, center, right head positions (engine space). Meaningful outside `.joined`.
    var heads: [CGPoint] = [.zero, .zero, .zero]
    var poses: [HeadPose] = [.idle, .idle, .idle]
    var poseTimers: [Double] = [0, 0, 0]
    /// Direction each head faces, in radians: 0 is straight down, positive turns toward +x.
    var headings: [Double] = [0, 0, 0]
    var ambush: [Ambush] = [.leaving, .leaving, .leaving]
    var ambushTime: [Double] = [0, 0, 0]
    /// Leaving: where the snake slips out of sight. Warning/striking: where its lunge starts.
    var ambushFrom: [CGPoint] = [.zero, .zero, .zero]
    /// Where the lunge crosses into the arena: the spot the alert marks.
    var edge: [CGPoint] = [.zero, .zero, .zero]
    var warnDuration: [Double] = [1, 1, 1]
    /// One hit per lunge at most.
    var connected: [Bool] = [false, false, false]
    /// Side the last lunge came from (-1 from the left, 1 from the right), to vary the next one.
    var lastSide: CGFloat = 0
    var lastHead: Int?

    /// True while the three snakes are the targets instead of the joined body.
    var exposesHeads: Bool {
        switch form {
        case .split: true
        case .merging: formTime < Self.gatherDuration
        default: false
        }
    }

    /// Warning progress of a head (0…1), and whether its aim has locked in.
    func warning(_ head: Int) -> (progress: Double, locked: Bool)? {
        guard form == .split, ambush[head] == .warning else { return nil }
        let progress = min(1, ambushTime[head] / max(0.01, warnDuration[head]))
        return (progress, progress >= Self.aimLockShare)
    }

    /// Where each head sits in the last Split frame, relative to the boss center, so the snakes
    /// take over seamlessly from the joined art (drawn at `radius * 2.9 * 1.15`).
    static func gatherOffsets(radius: CGFloat) -> [CGPoint] {
        let side = radius * 2.9 * 1.15
        return [
            CGPoint(x: -0.32 * side, y: 0),
            CGPoint(x: 0.02 * side, y: 0.065 * side),
            CGPoint(x: 0.3 * side, y: 0),
        ]
    }
}

/// The first boss's final-phase rampage: four all-out charges straight at the hero, each from a
/// different side of the arena, before it floats back to its post.
struct BossCharge {
    enum Stage { case windup, dash, rebound, home }
    static let count = 4
    static let windup = 0.55
    static let dash = 0.34
    static let rebound = 0.42
    static let home = 0.8

    var stage: Stage = .windup
    var time = 0.0
    var done = 0
    var from: CGPoint
    var target: CGPoint
    /// One hit per charge at most.
    var connected = false
}

/// The Mecha's and the Seraph's full-fury form: a one-off transformation, then a looping
/// special attack, stepped by the engine so the scene can play the matching clip.
struct BossFinale {
    enum Action: Equatable {
        case transform
        case idle
        /// Mecha: the arm cannons spin up (telegraph).
        case turretSpin
        /// Mecha: the cannon barrage.
        case turretFire
        /// Seraph: throws one of its four swords (0 outer left, 1 outer right, 2 inner left, 3 inner right).
        case throwSword(Int)
        /// Seraph: empty-handed for a beat after the fourth throw.
        case noSwords
        /// Seraph: the swords re-form around it.
        case summonSwords
    }
    static let transformDuration = 1.6
    static let throwDuration = 0.58
    /// When the sword leaves in a throw clip (the art lets go on its third frame).
    static let swordRelease = 0.3

    var action: Action = .transform
    var time = 0.0
    var shotTimer = 0.0
    var shots = 0
    /// The sword of the current throw is already in the air.
    var released = false

    /// Past the transformation: the evolved powers are on.
    var isEvolved: Bool { action != .transform }

    mutating func begin(_ next: Action) {
        action = next
        time = 0
        shotTimer = 0
        released = false
    }
}

/// What sets off a full ultimate charge (raw values name it in the `-autoPlay` report).
enum UltimateTrigger: String {
    case boss = "chefe", crowd = "multidão", low = "embaixo", urgent = "urgente"
    case shots = "tiros", floor = "chão", hold = "teto"
}

/// Elite modifiers: past a threat level, some elites roll one.
enum EliteAffix: CaseIterable {
    /// A shield orbits the elite and blocks balls coming from its side.
    case shield
    /// Heals a share of its health every second.
    case regen
    /// Bounces the first ball that touches it without taking damage.
    case reflect
}

/// A pull well: left by Gravitacional/Supernova balls, or opened by the Singularidade.
struct Vortex: Identifiable {
    let id: Int
    var position: CGPoint
    var radius: CGFloat
    var timeLeft: Double
    let duration: Double
    /// Pull speed (points per second) at the center.
    var pull: CGFloat
    /// Damage per second to enemies inside.
    var dps = 0.0
    /// Collapse blast; no blast when the damage is 0.
    var blastRadius: CGFloat = 0
    var blastDamage = 0.0
    let type: BallType
    /// The ultimate also drags enemy shots in and swallows them.
    var eatsBullets = false
    var isUltimate = false
}

/// A Seraph sword that missed and stuck in the ground. A ball touching it takes the sword.
struct StuckSword: Identifiable {
    let id: Int
    var position: CGPoint
    var timeLeft: Double
}

struct Enemy: Identifiable {
    let id: Int
    let kind: EnemyKind
    var position: CGPoint
    var health: Double
    let maxHealth: Double
    let radius: CGFloat
    var speed: CGFloat
    let isElite: Bool
    var status = StatusEffects()
    var holdY: CGFloat = 0
    var attackTimer = 0.0
    var summonTimer = 0.0
    var spiralAngle = 0.0
    var strafeDirection: CGFloat = 1
    var bossPhase = 1
    var bossVariant: BossVariant = .void
    var lastHitType: BallType = .basic
    var plagueCarrier = false
    var dotBuffer = 0.0
    var dotTick = 0.0
    var dotType: BallType = .fire
    var wobbleSeed: Double = 0
    var hydra: HydraState?
    var charge: BossCharge?
    var finale: BossFinale?
    /// Countdown to the next rampage (first boss, final phase).
    var rampageTimer = 0.0
    var affix: EliteAffix?
    /// Reflective elites bounce only the first ball.
    var reflectReady = true
    /// Where the rotating shield faces (engine-space radians, y down).
    var shieldAngle = 0.0
    /// Regenerating elites stop healing for a moment after each hit (seconds left).
    var regenPause = 0.0
    /// Engine time when this enemy hatched from a dead splitter; nil for every other spawn.
    var splitBornAt: Double?

    /// Descent speed multiplier of a splitter child `age` seconds after hatching: dazed at 10%
    /// for `splitDaze` seconds, then a smoothstep up to full speed at `splitHatchTime`.
    /// Children of a splitter killed near the line used to cross it before anyone could react
    /// (11% of those born under 150 pt escaped, against 0.2% of the rest); the hatch gives
    /// ~0.6 s more. 1 for every other enemy.
    func hatchFactor(at time: Double) -> CGFloat {
        guard let born = splitBornAt else { return 1 }
        let t = min(1, max(0, (time - born - Self.splitDaze) / (Self.splitHatchTime - Self.splitDaze)))
        return CGFloat(Self.splitDazeSpeed + (1 - Self.splitDazeSpeed) * t * t * (3 - 2 * t))
    }
    static let splitDaze = 0.3
    static let splitHatchTime = 1.0
    static let splitDazeSpeed = 0.1
    /// Evolved Mecha arm cannons' health (left, right). A destroyed cannon stops firing.
    var cannonHealth: [Double] = []
    /// Mecha: volleys still due in its current burst (phase 1 fires them in quick succession)
    /// and the line the whole burst is locked on.
    var burstLeft = 0
    var burstAngle: CGFloat = 0

    var isAlive: Bool { health > 0 }
    /// A regenerating elite that is healing right now (hurt and not paused by a recent hit).
    var isRegenerating: Bool { affix == .regen && regenPause <= 0 && health < maxHealth }
    /// Where a shielded enemy's shield faces, in engine radians (y down): straight down (π/2),
    /// toward the hero, and it never turns. A ball moving up that hits its lower half deals
    /// `GameEngine.shieldedBlock` of its damage; from above or the sides it takes full damage.
    /// Nil for every other kind (the elite `shield` affix is `shieldAngle`).
    var shieldFacing: Double? { kind == .shielded ? .pi / 2 : nil }
}

struct Ball: Identifiable {
    let id: Int
    var type: BallType
    var position: CGPoint
    var velocity: CGVector
    var pierceLeft: Int
    var wallBounces = 0
    var age = 0.0
    var immunities: [(id: Int, until: Double)] = []
    var isTemporary = false
    var radius: CGFloat = 7
    /// Heated by a wall ricochet: it hurts the hero if it falls back onto them.
    var isHot = false
    /// Prisma: how many times this ball's line has split already.
    var generation = 0
    /// Elástico: enemies pierced since the last wall bounce.
    var growth = 0
    /// Ricochete Afiado: wall bounces banked since the last hit.
    var sharpStacks = 0
    /// Reflected and counter-strike balls steer toward the nearest enemy.
    var homing = false
    /// Mina: stuck (to an enemy, or in place) and counting down to the blast.
    var mineTimer: Double?
    var stuckEnemyID: Int?
    var stuckOffset: CGVector = .zero
    /// The mine already blew this flight.
    var mineSpent = false
    /// A stolen Seraph sword rides this ball until this engine time.
    var swordUntil = 0.0
}

struct Bullet: Identifiable {
    let id: Int
    let kind: BulletKind
    var position: CGPoint
    var velocity: CGVector
    var radius: CGFloat
    var health: Int
    /// Sprite frames base (`<art>_01…04`): the shooter's own shot, or the kind's shared art.
    let art: String
    /// Last ball that cracked this bullet, so one pass only counts once.
    var lastBallID: Int?
    /// The shooter's signature behavior, and its tier when fired.
    var trick: ShotTrick = .none
    var tier = 1
    /// Seconds since it was fired; times forks, fuses, homing and lunges.
    var age = 0.0
    /// Speed a surging or lunging shot works up to.
    var cruise: CGFloat = 0
    /// Campo Criogênico: frozen in the air (a shield block) until this engine time.
    var frozenUntil: Double?
    /// Fired by a boss (its volleys, rings, spiral, the Mecha's cannons, the Seraph's swords).
    var fromBoss = false

    /// Whether a player ball swats this shot out of the air. Most shots fly through the balls:
    /// a hero standing still used to hide behind its own stream of balls and cancel nearly
    /// every shot (player feedback 2026-12-22 #3). Boss shots never break (their fury least of
    /// all). Only the big orange heavy shot (two hits) and the shatter shot (it bursts into
    /// shards when broken) are meant to be shot down; a Magnético ball also breaks the rest of
    /// the horde's shots, plain and armored.
    func swattable(magnetic: Bool) -> Bool {
        guard !fromBoss, kind != .lethal, kind != .sword, kind != .cannonball else { return false }
        if kind == .heavy || trick == .shatter { return true }
        return magnetic
    }
}

/// Stat multipliers derived from passives, character and lab upgrades.
struct Modifiers {
    var damage = 1.0
    var ballSpeed: CGFloat = 520
    var launchInterval = 0.14
    var critChance = 0.05
    var critMultiplier = 2.5
    var pierce = 0
    var pulseDamage = 1.0
    var pulseGain = 1.0
    var chill = 0.0
    var enemyHealth = 1.0
    var scoreBonus = 0.0
    var coreGain = 1.0
    var eliteBonus = 0.0
    var lifeStealEvery = 0
    var lastStand = 0.0
    var bankShot = 0.0
    var xpGain = 1.0
    var maxSlots = 4
    /// Contra-golpe: ultimate charge per swatted shot, and whether swats can come back as balls.
    var swatCharge = 0.0
    var swatReturns = false
    /// Eco: every Nth launch is doubled (0 = off).
    var echoEvery = 0
    /// Ricochete Afiado: crit chance per banked wall bounce.
    var sharpCrit = 0.0
    /// Pact curses.
    var enemySpeed: CGFloat = 1
    var enemyFireRate = 1.0
}

// MARK: - Engine

@MainActor
@Observable
final class GameEngine {
    // Observed: things the SwiftUI HUD displays. They change at most a few times per second.
    private(set) var phase: GamePhase = .menu
    private(set) var wave = 1
    private(set) var level = 1
    private(set) var score = 0
    private(set) var lives = 3
    private(set) var experience = 0
    private(set) var combo = 0
    private(set) var bestCombo = 0
    /// The ultimate's charge (0…1) as the HUD sees it: `ultimateCharge` in steps of
    /// `chargeShownStep`, so the SwiftUI HUD redraws a few times a second instead of on every
    /// frame while it charges by time. Exactly 1 when full.
    private(set) var specialEnergy = 0.0
    /// Full charge waiting for its moment. Observed on its own so the root view (which shows the
    /// hint and the glowing edges) only redraws when this flips, never as the bar fills.
    private(set) var ultimateFull = false
    /// The precise charge the rules run on, every step. Not observed: it changes every frame
    /// from wave 3 on, and observing it made the whole SwiftUI tree redraw 60–120 times a second.
    @ObservationIgnored private(set) var ultimateCharge = 0.0 {
        didSet { publishCharge() }
    }
    static let chargeShownStep = 0.005
    /// Whole seconds left before the Pulse can charge again (0 = charging normally).
    private(set) var pulseCooldownSeconds = 0
    /// Seconds a full charge has been waiting with enemies in view; it fires by itself at
    /// `ultimateMaxHold` at the latest. 0 while charging or with the screen empty.
    @ObservationIgnored private(set) var ultimateHold = 0.0
    /// 0 → 1 as a waiting full charge nears its forced release (for a fuse/countdown look);
    /// 0 while it is only stored (empty screen). The upgrade sheet and the pause freeze it where
    /// it is (the hold doesn't run there) instead of snapping the fuse back to unburnt and
    /// burning it again on the way out.
    var ultimateHoldRatio: Double {
        ultimateFull ? min(1, ultimateHold / Self.ultimateMaxHold) : 0
    }
    /// What set off the last ultimate; read it on `.ultimate(kind, origin)`.
    @ObservationIgnored private(set) var lastUltimateTrigger: UltimateTrigger?
    private(set) var waveModifier: WaveModifier = .standard
    private(set) var upgradeChoices: [UpgradeOption] = []
    private(set) var upgradeContext: UpgradeContext = .levelUp
    private(set) var upgradeLockRemaining = 0.0
    private(set) var banner: Banner?
    /// Seconds into the opening hero surprise beat at the start of a run, nil once finished.
    private(set) var runIntroElapsed: Double?
    /// Seconds into the boss intro card, nil when none is showing. Only advances while playing.
    private(set) var bossIntroElapsed: Double?
    /// Seconds into the boss's entrance (see `bossEntranceDuration`), nil when no boss is
    /// entering. Starts with `.bossSpawned`, ends with `.bossArrived`.
    private(set) var bossEntranceElapsed: Double?
    /// 0 → 1 through the boss's entrance, nil outside it. The boss's height follows it exactly:
    /// `y = −r + (holdY + r) · s`, with `s = p²(3 − 2p)` and x at the arena's middle.
    var bossEntranceProgress: Double? {
        bossEntranceElapsed.map { min(1, $0 / Self.bossEntranceDuration) }
    }
    /// One continuous clock over a boss wave's whole opening, from `.waveStarted(isBoss: true)`
    /// to `.bossArrived`, nil outside it: it equals `bossIntroElapsed` through the intro, holds no
    /// gap between the intro's end and the spawn, and is `bossSpawnLead + bossEntranceElapsed`
    /// once the boss has spawned. Only advances while playing, like the clocks it covers.
    private(set) var bossOpeningElapsed: Double?
    /// Seconds into the boss's spell card before its full-fury form, nil when none is showing.
    private(set) var spellCutInElapsed: Double?
    /// True while `updateBoss` runs, so every shot it fires is tagged `fromBoss`.
    @ObservationIgnored private var firingBoss = false
    private(set) var bossHealthRatio: Double?
    private(set) var bossVariant: BossVariant = .void
    private(set) var ballLevels: [BallType: Int] = [:]
    private(set) var basicBallCount = 2
    private(set) var passiveLevels: [Passive: Int] = [:]
    /// Armor equipped on the hero, one piece per slot at the best rarity picked for it.
    private(set) var heroGear: [HeroGearSlot: UpgradeRarity] = [:]
    /// Lowest rarity across a complete armor set, nil until every slot holds a piece.
    private(set) var gearSetRarity: UpgradeRarity?
    private(set) var finalStats: RunStats?
    private(set) var config = RunConfig()
    /// Times the player free-aimed this run. The boss aim tip watches it to know it was learned.
    private(set) var manualAimCount = 0
    /// First run only: enemies are on screen but none in the auto-aim lane, and the player has
    /// not dragged or tapped yet. The HUD spells out "drag to move, tap to aim".
    private(set) var showsMoveHint = false
    @ObservationIgnored private var playerSteered = false
    @ObservationIgnored private var laneEmptyTime = 0.0
    /// The evolved Seraph swaps the hero's left and right while it lives.
    private(set) var controlsInverted = false
    /// The evolved Mecha jams the reactor: the ultimate gains no charge while it lives.
    private(set) var ultimateJammed = false

    // Not observed: per-frame simulation state, read directly by the SpriteKit scene.
    @ObservationIgnored private(set) var enemies: [Enemy] = []
    @ObservationIgnored private(set) var balls: [Ball] = []
    @ObservationIgnored private(set) var bullets: [Bullet] = []
    @ObservationIgnored private(set) var heroX: CGFloat = 200
    @ObservationIgnored private(set) var arenaSize = CGSize(width: 390, height: 640)
    @ObservationIgnored private(set) var aimTargetID: Int?
    @ObservationIgnored private(set) var aimAngle: CGFloat = -.pi / 2
    /// Enemy the player tapped. Overrides auto-aim until it dies, leaves the screen or is tapped again.
    @ObservationIgnored private(set) var manualTargetID: Int?
    /// Spot the player tapped on empty arena. Balls fly toward it (great for wall bank shots)
    /// until it is tapped again, an enemy is picked, or the wave ends.
    @ObservationIgnored private(set) var manualAimPoint: CGPoint?
    /// Slow-motion beat between "level up!" and the upgrade screen, so the pause reads as a reward.
    @ObservationIgnored private(set) var levelUpBeat: Double?
    @ObservationIgnored private(set) var heroInvulnerability = 0.0
    @ObservationIgnored private(set) var time = 0.0
    @ObservationIgnored private(set) var ammoCount = 0

    @ObservationIgnored private var events: [GameEvent] = []
    /// The enemies the ultimate can see this frame, refilled in place every frame: a fresh
    /// `filter` here was a large (kernel-mapped) allocation per frame with a crowd on screen.
    @ObservationIgnored private var ultimateView: [Enemy] = []
    @ObservationIgnored private var rng = SeededGenerator(seed: 1)
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var ammo: [BallType] = []
    @ObservationIgnored private var mods = Modifiers()
    @ObservationIgnored private var heroTargetX: CGFloat = 200
    @ObservationIgnored private var dragAnchor: (touch: CGFloat, hero: CGFloat)?
    /// Where the finger was last seen, to re-anchor the drag when the controls flip mid-swipe.
    @ObservationIgnored private var lastTouchX: CGFloat?
    @ObservationIgnored private var launchTimer = 0.0
    @ObservationIgnored private var spawnTimer = 0.0
    @ObservationIgnored private var spawnRemaining = 0
    /// Counts down after an escape costs a life; more escapes in the meantime cost nothing.
    @ObservationIgnored private var escapeGrace = 0.0
    @ObservationIgnored private var bossPending = false
    @ObservationIgnored private var waveClearTimer: Double?
    @ObservationIgnored private var comboTimer = 0.0
    @ObservationIgnored private var bannerTimer = 0.0
    @ObservationIgnored private var nextBannerID = 1
    @ObservationIgnored private var pendingLevelUps = 0
    @ObservationIgnored private var pendingChest = false
    @ObservationIgnored private var killsSinceHeal = 0
    @ObservationIgnored private var vampireKills = 0
    @ObservationIgnored private var stats = RunStats()
    @ObservationIgnored private var pulseCooldown = 0.0
    @ObservationIgnored private var lethalWarned = false
    /// Adaptive difficulty, in waves: how far ahead of (or behind) the real wave the enemies are
    /// tuned. Clean waves push it up, lost lives pull it down, so the run settles just above
    /// what the player can comfortably handle.
    @ObservationIgnored private var edge = 0.0
    @ObservationIgnored private var hurtThisWave = false
    @ObservationIgnored private var introducedShots: Set<BulletKind> = []
    @ObservationIgnored private var introducedTricks: Set<String> = []
    /// Whether this run already showed the "NOVO INIMIGO" banner for the shielded enemy.
    @ObservationIgnored private var shieldedIntroduced = false
    /// Open-side hits on `shielded` enemies in a row; a shield block resets it.
    @ObservationIgnored private var shieldBypassStreak = 0
    @ObservationIgnored private var announcedTier = 1
    @ObservationIgnored private var hotBallsAnnounced = false
    @ObservationIgnored private(set) var vortices: [Vortex] = []
    @ObservationIgnored private(set) var stuckSwords: [StuckSword] = []
    /// Espelho: seconds left turning shots that would hit the hero into balls.
    @ObservationIgnored private(set) var mirrorTimer = 0.0
    /// Muralha: seconds left on the barrier above the hero.
    @ObservationIgnored private(set) var barrierTimer = 0.0
    /// Sobrecarga Temporal: seconds left of slow motion for everything but the hero's balls.
    @ObservationIgnored private(set) var overclockTimer = 0.0
    @ObservationIgnored private var pactCurses: [PactCurse] = []
    @ObservationIgnored private var pendingPact = false
    @ObservationIgnored private var launchCount = 0
    @ObservationIgnored private var bonusCores = 0
    /// Balls spawned mid-step (splits, reflections, counter-strikes), added after the ball pass.
    @ObservationIgnored private var spawnedBalls: [Ball] = []

    static let maxBalls = 90
    static let spellCutInDuration = 1.1
    static let mirrorDuration = 4.0
    static let barrierDuration = 6.0
    static let overclockDuration = 5.0
    static let singularityDuration = 3.0
    /// How fast the world runs during Sobrecarga Temporal.
    static let overclockWorldScale = 0.35
    static let cannonRadius: CGFloat = 20
    static let swordStuckDuration = 6.0
    static let swordBallDuration = 5.0
    static let stuckSwordRadius: CGFloat = 18
    /// Half-width of the rotating shield, in radians.
    static let shieldArc = 0.8
    /// Share of a ball's damage that gets through a shielded enemy's shield (see `shieldFacing`).
    static let shieldedBlock = 0.2
    /// Elites take twice the health, but a shielded one already soaks over half its hits at 20%
    /// (the shield faces the hero), so 2× on top stacked two toughness multipliers. It was the
    /// straggler that outlived the wave: 16.5% of them escaped (10 long runs, mostly waves 17+)
    /// against 3–8% for the other elites. At 1.5× it's 7.7%, in line with them, and still the
    /// toughest elite to break from below.
    static let shieldedEliteHealth = 1.5
    /// Regen elites heal 5% of their health a second, but stop for this long after any hit
    /// (even one a shield soaks up), so steady fire holds the healing off.
    static let regenPauseAfterHit = 1.0
    /// Muralha barrier line, a little above the hero.
    var barrierY: CGFloat { heroY - 78 }
    var isOverclocked: Bool { overclockTimer > 0 }
    private var currentLaunchInterval: Double { mods.launchInterval / (overclockTimer > 0 ? 3 : 1) }

    static let maxBullets = 140
    /// Most enemies alive at once before the spawner waits for room. A swarm refills the moment
    /// one falls, so it sits at its cap all wave long: a lower cap keeps that constant pressure
    /// near a normal wave's peak (34 to 35 on waves 16 to 19), where an uncapped swarm reached 71.
    static let maxLiveEnemies = 40
    static let maxLiveEnemiesSwarm = 34
    /// After an escape costs a life, further escapes within this window are free.
    static let escapeGraceDuration = 0.7
    static let edgeRange = -3.0...4.0
    /// Past this score enemies may fire run-ending shots.
    static let lethalScoreThreshold = 300_000
    static let heroRadius: CGFloat = 16
    /// Half-width of the auto-aim lane beyond the enemy's own radius, before it widens with height.
    static let autoAimLane: CGFloat = 30
    /// After a Pulse the reactor overheats and gains no charge for this long.
    static let pulseCooldownDuration = 12.0
    /// Charge per second while enemies are in view, boss fights included (kills add on top).
    /// On its own: 70 s.
    static let ultimateChargePerSecond = 1.0 / 70
    /// First wave whose fight time charges the ultimate (before it, only kills do).
    static let ultimateTimeChargeFromWave = 2
    /// Longest a full charge waits for a good moment with any enemy in view before going off
    /// by itself (player feedback 2026-12-22 #3 (d): it used to stay full and silent with only
    /// 1–2 enemies on screen, and through whole boss fights)...
    static let ultimateMaxHold = 3.5
    /// ...unless one of these comes first: a full charge fires at once with this many enemies
    /// in view...
    static let ultimateCrowd = 10
    /// ...or this many in the lower half of the arena...
    static let ultimateLowCrowd = 3
    /// ...or one this many seconds from the hero's line.
    static let ultimateUrgentSeconds = 1.2
    /// Espelho also fires for a volley of this many shots in the air.
    static let ultimateMirrorShots = 4
    /// Fits inside the lead-in before a boss wave's first spawn.
    static let bossIntroDuration = 2.1
    /// The boss's entrance, from its spawn above the arena to its hold height: a fixed beat for
    /// the cinematic and the music. The boss can't hurt or be hurt, no shot flies, balls can't
    /// heat and the ultimate neither charges nor fires; the escorts are due right as it ends.
    /// 3 s: the old walk-in took ~4 s at 40 pt/s with no rule around it, and the escorts' 3 s
    /// timer already marked the start of the fight.
    static let bossEntranceDuration = 3.0
    /// From a boss wave's `.waveStarted(isBoss: true)` to its `.bossSpawned`, in real time (the
    /// intro card plays inside it). The music's riser counts on it.
    static let bossSpawnLead = 2.2
    /// Opening beat: the hero's surprised "!" reaction before the first enemies drop in.
    static let runIntroDuration = 2.15

    var heroY: CGFloat { arenaSize.height - 64 }
    /// How far the drawn floor's top edge sits below `heroY`: under the hero's soles (same value
    /// as `GameScene.heroFootDrop`, which lays the floor art out).
    static let floorDrop: CGFloat = 19
    /// Engine y of the drawn floor's top edge. Returning balls land on it (player feedback
    /// 2026-12-22 #3 (c): they used to vanish at `heroY`, 12 pt above the floor they fall to).
    var floorY: CGFloat { heroY + Self.floorDrop }

    /// The ground platform under the hero is split into this many slabs across the arena.
    static let groundSegmentCount = 4
    /// How sluggishly the hero follows the finger while crossing a hole in the ground (1 = normal).
    static let holeSpeedFactor: CGFloat = 0.35
    /// Ground slabs smashed by enemies that got through. They stay broken until the run ends.
    @ObservationIgnored private(set) var brokenGround: Set<Int> = []

    func groundSegment(forX x: CGFloat) -> Int {
        guard arenaSize.width > 1 else { return 0 }
        let raw = Int((x / arenaSize.width) * CGFloat(Self.groundSegmentCount))
        return min(max(raw, 0), Self.groundSegmentCount - 1)
    }

    /// True while the hero is walking over a broken slab.
    var heroInHole: Bool { brokenGround.contains(groundSegment(forX: heroX)) }
    var heroPosition: CGPoint { CGPoint(x: heroX, y: heroY) }
    var experienceNeeded: Int { Int(18 + Double(level - 1) * 12 + pow(Double(level), 1.6)) }
    var comboMultiplier: Double { min(10, 1 + Double(combo) / 5) }
    var canPulse: Bool { phase == .playing && ultimateFull }

    /// Mirrors `ultimateCharge` into the observed `specialEnergy`/`ultimateFull`, writing them
    /// only when the shown value moves (an observed write always invalidates its readers).
    private func publishCharge() {
        let full = ultimateCharge >= 1
        if full != ultimateFull { ultimateFull = full }
        let shown = full ? 1 : (max(0, ultimateCharge) / Self.chargeShownStep).rounded(.down) * Self.chargeShownStep
        if shown != specialEnergy { specialEnergy = shown }
    }
    var isBossWave: Bool { wave % 5 == 0 }

    /// Debug builds only: launching with `-bossTest hydra` (or void, mecha, seraph) starts every
    /// run straight on that boss's wave with a god-mode hero (never loses lives, hits much harder,
    /// extra balls), and the run is not recorded.
    static var bossTest: BossVariant? {
        #if DEBUG
        guard let name = UserDefaults.standard.string(forKey: "bossTest")?.lowercased() else { return nil }
        return BossVariant.allCases.first { "\($0)" == name }
        #else
        return nil
        #endif
    }
    /// Boss test god mode: damage multiplier and extra basic balls. Tune to taste.
    #if DEBUG
    static let autoPick = UserDefaults.standard.bool(forKey: "autoPick")
    #endif
    static let bossTestDamage = 5.0
    static let bossTestExtraBalls = 2
    /// 1 for the first boss (wave 5), 2 for the second, and so on.
    private var bossTier: Int { max(1, wave / 5) }
    var specialSlotsUsed: Int { ballLevels.count }
    var maxSlots: Int { mods.maxSlots }

    /// Owned special balls sorted for display (fusions first).
    var ownedSpecialBalls: [(type: BallType, level: Int)] {
        ballLevels
            .map { (type: $0.key, level: $0.value) }
            .sorted { lhs, rhs in
                if lhs.type.isFusion != rhs.type.isFusion { return lhs.type.isFusion }
                return lhs.type.rawValue < rhs.type.rawValue
            }
    }

    private var baseDamage: Double { 10 * (1 + 0.04 * Double(level - 1)) }

    /// Bank-shot bonus per wall the ball has hit this flight (Tabela Perfeita, or the Ricochet
    /// hero's built-in bonus): a hit deals `1 + bankShotPerWall · min(bankShotMaxWalls, walls)`.
    /// 0 means no bonus. Read-only, for the scene to show the charge without copying the rule.
    var bankShotPerWall: Double { mods.bankShot }
    static let bankShotMaxWalls = 5

    /// The opening waves run behind the clock: a lag that fades out by wave 13, so the first
    /// waves and the first boss leave room to learn before the curve proper takes over.
    private var warmUp: Double {
        2.5 * max(0, 1 - Double(wave - 1) / 12)
    }

    /// The wave the enemies are tuned for: the real wave, minus the warm-up, shifted by the
    /// player's `edge`. Purchased upgrades, heroes and ultimates don't change it: difficulty
    /// only grows as the run advances. Drives enemy toughness, speed, spawn rate, mix, shot
    /// types and bosses.
    private var threat: Double { max(1, Double(wave) - warmUp + edge) }

    /// Share of the horde's shot attempts that actually fire: none early on, then creeping up
    /// with the threat so grunts and tanks harass the hero instead of only walking down.
    private var hordeFireChance: Double { min(0.35, max(0, 0.03 * (threat - 3))) }

    /// Enemy toughness: +17% per threat point up to `lateThreat`, then +11%. The player's build
    /// saturates around there (upgrades run out), so the steeper rate would turn the late run
    /// into a cliff where each wave is ~20% harder with nothing to answer it.
    private var healthScale: Double {
        let modifierScale = switch waveModifier {
        case .armored: Self.armoredHealth
        case .frenzy: Self.frenzyHealth
        default: 1.0
        }
        let early = min(threat, Self.lateThreat) - 1
        let late = max(0, threat - Self.lateThreat)
        return pow(1.17, early) * pow(1.11, late) * modifierScale * mods.enemyHealth
    }
    static let lateThreat = 25.0

    private var descentSpeed: CGFloat {
        let modifierScale: CGFloat = switch waveModifier {
        case .frenzy: Self.frenzySpeed
        case .armored: Self.armoredSpeed
        default: 1
        }
        return (30 + 2.2 * CGFloat(min(threat, 40))) * modifierScale * CGFloat(max(0.3, 1 - mods.chill)) * mods.enemySpeed
    }

    /// Wave modifiers change how a wave plays, not how much it asks: what one side adds, the
    /// other gives a little back. Escape pressure goes with health × speed (more to chew through,
    /// less time to do it). It was 1.55 for both (frenzy only sped up, armored only toughened),
    /// and those waves cost 2–5× the lives of a standard one. Now 1.35 × 0.85 ≈ 1.15: Frenesi is
    /// fast and fragile, Blindados tough and heavy.
    static let frenzySpeed: CGFloat = 1.35
    static let frenzyHealth = 0.85
    static let armoredHealth = 1.35
    static let armoredSpeed: CGFloat = 0.85

    /// Tier of the enemies' signature shots (`ShotTrick`): 1 from the start, then 2 and 3 as
    /// the threat climbs. It follows the threat both ways, so a struggling player sees it ease.
    private var trickTier: Int { threat >= 15 ? 3 : (threat >= 8 ? 2 : 1) }

    /// Enemy projectiles get faster as the run goes on.
    private var bulletSpeedScale: CGFloat { 1 + 0.012 * CGFloat(min(threat, 40)) }

    /// Chance that a ball's flight heats up on its first wall ricochet, so it can hurt the hero
    /// on the way back. None in the opening threat, then easing toward ~32% and flattening out
    /// (10% at threat 4, 19% at 8, 27% at 15; it was 24% at most, 12% at 8): a real risk to
    /// read, never a wall of red. Rolled once per flight, not per bounce (the 2026-12-16 fix:
    /// per-bounce rolls made ~17 at once).
    private var ricochetHeatChance: Double {
        guard threat > 1.5 else { return 0 }
        return 0.32 * (1 - exp(-(threat - 1.5) / 7))
    }

    /// Most heated balls allowed in the air at once: 1, then 2 from threat 6, 3 from 10.5.
    private var maxHotBalls: Int {
        guard threat > 1.5 else { return 0 }
        return min(3, 1 + Int((threat - 1.5) / 4.5))
    }

    /// Tougher threat makes bosses attack more often: multiplies their attack intervals.
    private var bossTempo: Double { max(0.55, 1.2 - 0.03 * threat) }

    /// Bosses met at a low threat (the first one, or a struggling player) come in lighter.
    private var bossHealthEase: Double { min(1, 0.5 + 0.065 * threat) }

    /// Pulse charge per kill shrinks as waves get longer, so it stays a once-per-wave tool.
    private var pulseChargeScale: Double { 1 / (1 + 0.1 * Double(wave - 1)) }

    // MARK: Lifecycle

    func start(config: RunConfig) {
        FontWarmUp.startOnce()
        #if DEBUG
        var config = config
        if let kind = Self.debugUltKind { config.ultimate = kind }
        if let hero = Self.debugCharacter { config.character = hero }
        #endif
        self.config = config
        rng = SeededGenerator(seed: config.seed)
        #if DEBUG
        if let seed = Self.debugSeed { rng = SeededGenerator(seed: seed) }
        #endif
        nextID = 1
        wave = 1
        level = 1
        score = 0
        experience = 0
        combo = 0
        bestCombo = 0
        comboTimer = 0
        killsSinceHeal = 0
        vampireKills = 0
        enemies = []
        balls = []
        bullets = []
        events = [.runStarted]
        ammo = []
        passiveLevels = [:]
        ballLevels = [:]
        heroGear = [:]
        gearSetRarity = nil
        finalStats = nil
        banner = nil
        runIntroElapsed = 0
        bossIntroElapsed = nil
        bossEntranceElapsed = nil
        bossOpeningElapsed = nil
        bossHealthRatio = nil
        upgradeChoices = []
        pendingLevelUps = 0
        pendingChest = false
        waveClearTimer = nil
        heroInvulnerability = 0
        escapeGrace = 0
        time = 0
        pulseCooldown = 0
        pulseCooldownSeconds = 0
        ultimateHold = 0
        lastUltimateTrigger = nil
        controlsInverted = false
        ultimateJammed = false
        lethalWarned = false
        edge = 0
        hurtThisWave = false
        introducedShots = []
        introducedTricks = []
        shieldedIntroduced = false
        shieldBypassStreak = 0
        announcedTier = 1
        hotBallsAnnounced = false
        stats = RunStats()
        brokenGround = []
        vortices = []
        stuckSwords = []
        mirrorTimer = 0
        barrierTimer = 0
        overclockTimer = 0
        spellCutInElapsed = nil
        pactCurses = []
        pendingPact = false
        launchCount = 0
        bonusCores = 0
        spawnedBalls = []

        lives = 3 + config.labLevel(.vitality)
        basicBallCount = 2
        switch config.character {
        case .vanguard:
            break
        case .ricochet:
            break
        case .pyra:
            lives -= 1
            basicBallCount = 1
            ballLevels[.fire] = 1
            ballLevels[.explosive] = 1
        case .glacius:
            basicBallCount = 1
            ballLevels[.ice] = 1
        }
        if config.labLevel(.headStart) > 0 {
            let candidates = BallType.elemental.filter { ballLevels[$0] == nil }
            if let pick = candidates.randomElement(using: &rng) {
                ballLevels[pick] = 1
            }
        }
        if Self.bossTest != nil { basicBallCount += Self.bossTestExtraBalls }
        stats.discoveredBalls = Set(ballLevels.keys)

        recomputeModifiers()
        ultimateCharge = min(1, 0.15 * Double(config.labLevel(.reactor)))
        // The run picks up wherever the player left the hero on the home screen.
        heroTargetX = heroX
        manualTargetID = nil
        manualAimPoint = nil
        manualAimCount = 0
        showsMoveHint = false
        playerSteered = false
        laneEmptyTime = 0
        levelUpBeat = nil
        syncRoster()
        phase = .playing
        if let boss = Self.bossTest, let index = BossVariant.allCases.firstIndex(of: boss) {
            lives = 99
            startWave((index + 1) * 5)
        } else {
            #if DEBUG
            debugDamage = [:]
            debugRunClock = 0
            debugSpawns = [:]
            debugEscapes = [:]
            debugWaveEscapes = (0, 0)
            debugShieldHits = (0, 0)
            debugHatch = DebugHatch()
            debugAmmo = DebugAmmo()
            debugFlow = DebugFlow()
            debugUlt = DebugUlt()
            debugShots = DebugShots()
            debugBoss = DebugBoss()
            if let testLives = Self.testLives { lives = testLives }
            if let first = Self.waveTest {
                debugStartAtWave(first)
                return
            }
            #endif
            startWave(1)
        }
    }

    func setArenaSize(_ size: CGSize) {
        guard size.width > 50, size.height > 200 else { return }
        let changed = size != arenaSize
        arenaSize = size
        if changed {
            heroX = phase == .menu ? size.width / 2 : min(max(heroX, 24), size.width - 24)
            heroTargetX = heroX
        }
    }

    func pause() {
        guard phase == .playing else { return }
        phase = .paused
        dragAnchor = nil
    }

    func resume() {
        guard phase == .paused else { return }
        phase = .playing
    }

    func abandonRun() {
        guard phase == .paused || phase == .playing || phase == .choosingUpgrade else { return }
        finishRun()
    }

    func returnToMenu() {
        phase = .menu
        enemies = []
        balls = []
        bullets = []
        banner = nil
        runIntroElapsed = nil
        bossIntroElapsed = nil
        bossEntranceElapsed = nil
        bossOpeningElapsed = nil
        bossHealthRatio = nil
        heroGear = [:]
        gearSetRarity = nil
        heroInvulnerability = 0
        ultimateCharge = 0
        ultimateHold = 0
        lastUltimateTrigger = nil
        controlsInverted = false
        ultimateJammed = false
        manualTargetID = nil
        manualAimPoint = nil
        levelUpBeat = nil
        aimTargetID = nil
        vortices = []
        stuckSwords = []
        mirrorTimer = 0
        barrierTimer = 0
        overclockTimer = 0
        spellCutInElapsed = nil
        // The hero jogs back to the middle of the home screen.
        heroTargetX = arenaSize.width / 2
    }

    /// Dresses the idle hero on the home screen as the character the next run will use.
    func preview(_ config: RunConfig) {
        guard phase == .menu else { return }
        self.config = config
    }

    func drainEvents() -> [GameEvent] {
        // Handing the buffer out makes the next `removeAll(keepingCapacity:)` copy it, so a
        // quiet frame returns the empty literal and allocates nothing.
        guard !events.isEmpty else { return [] }
        defer { events.removeAll(keepingCapacity: true) }
        return events
    }

    // MARK: Input

    func beginDrag(at x: CGFloat) {
        guard phase == .playing || phase == .menu else { return }
        if phase == .playing { markSteered() }
        dragAnchor = (x, heroTargetX)
        lastTouchX = x
    }

    func drag(to x: CGFloat) {
        guard phase == .playing || phase == .menu, let anchor = dragAnchor else { return }
        lastTouchX = x
        // The evolved Seraph's curse: swiping right walks the hero left, and vice versa.
        let direction: CGFloat = controlsInverted ? -1 : 1
        heroTargetX = min(max(anchor.hero + (x - anchor.touch) * 1.25 * direction, 24), arenaSize.width - 24)
    }

    func endDrag() {
        dragAnchor = nil
        lastTouchX = nil
    }

    /// Locks the aim on the enemy under a tap (generous hit area). Tapping the locked enemy
    /// again releases it back to auto-aim.
    /// A tap picks an enemy to focus, or, on empty arena, a point to aim at. Tapping the current
    /// focus again hands control back to auto-aim.
    func selectTarget(at point: CGPoint) {
        guard phase == .playing else { return }
        markSteered()
        let hit = enemies
            .filter { $0.position.y + $0.radius > 0 && $0.position.y < heroY }
            .map { (enemy: $0, distance: hypot($0.position.x - point.x, $0.position.y - point.y)) }
            .filter { $0.distance <= $0.enemy.radius + 24 }
            .min { $0.distance < $1.distance }
        if let enemy = hit?.enemy {
            manualAimPoint = nil
            if enemy.id == manualTargetID {
                manualTargetID = nil
                events.append(.targetReleased)
            } else {
                manualTargetID = enemy.id
                events.append(.targetLocked(enemyID: enemy.id, position: enemy.position))
            }
            return
        }
        if let current = manualAimPoint, hypot(current.x - point.x, current.y - point.y) < 36 {
            releaseAimPoint()
            return
        }
        // Keep the point above the hero so the shot always travels up the arena.
        let aim = CGPoint(
            x: min(max(point.x, 0), arenaSize.width),
            y: min(point.y, heroY - 40)
        )
        manualTargetID = nil
        manualAimPoint = aim
        manualAimCount += 1
        events.append(.aimPointSet(aim))
    }

    private func markSteered() {
        playerSteered = true
        if showsMoveHint { showsMoveHint = false }
    }

    /// Times how long the auto-aim has had nothing to shoot while enemies are in view, and
    /// raises the first-run move hint after a moment of that.
    private func updateMoveHint(_ dt: Double, laneEmpty: Bool) {
        guard config.coachUltimate, !playerSteered else { return }
        laneEmptyTime = laneEmpty ? laneEmptyTime + dt : 0
        let show = laneEmptyTime > 1.5
        if show != showsMoveHint { showsMoveHint = show }
    }

    private func releaseAimPoint() {
        guard manualAimPoint != nil else { return }
        manualAimPoint = nil
        events.append(.targetReleased)
    }

    // MARK: Ultimate (automatic)

    /// The ultimate fires on its own. It charges with time in a fight plus kills, and once full
    /// it waits for a moment worth the shot (see `ultimateTrigger`), up to `ultimateMaxHold`
    /// seconds with enemies in view. An empty screen keeps it stored.
    private func updateUltimate(_ dt: Double, visible: [Enemy]) {
        #if DEBUG
        if appstoreSlowMo { return }
        #endif
        // The boss's entrance holds the ultimate as it is: no charge, no shot.
        guard bossEntranceElapsed == nil else { return }
        guard waveClearTimer == nil, !visible.isEmpty else {
            if ultimateHold != 0 { ultimateHold = 0 }
            return
        }
        if ultimateCharge < 1 {
            if timeChargesUltimate(visible) {
                gainPulseEnergy(Self.ultimateChargePerSecond * dt, waveScaled: false)
            }
            return
        }
        ultimateHold = min(ultimateHold + dt, Self.ultimateMaxHold)
        if let trigger = ultimateTrigger(visible) {
            fireUltimate(trigger)
        }
    }

    /// Time adds charge from `ultimateTimeChargeFromWave` on, boss fights included (they last
    /// 1–3 minutes, and kills alone left the ultimate silent through them). Kills always charge.
    private func timeChargesUltimate(_ visible: [Enemy]) -> Bool {
        wave >= Self.ultimateTimeChargeFromWave
    }

    /// Why a full charge goes off now: a boss, a crowd, a crowd low on the screen or an enemy
    /// about to get through; Espelho also for a volley of shots, Muralha for a broken floor;
    /// else the end of `ultimateMaxHold` with any enemy in view. Nil keeps it waiting.
    private func ultimateTrigger(_ visible: [Enemy]) -> UltimateTrigger? {
        #if DEBUG
        if Self.debugUltHold { return nil }
        #endif
        if visible.contains(where: { $0.kind == .boss }) { return .boss }
        if visible.count >= Self.ultimateCrowd { return .crowd }
        let low = visible.count { $0.position.y > heroY * 0.5 }
        if low >= Self.ultimateLowCrowd { return .low }
        let urgent = visible.contains { enemy in
            enemy.kind != .shooter && Double((heroY - enemy.position.y) / max(enemy.speed, 1)) < Self.ultimateUrgentSeconds
        }
        if urgent { return .urgent }
        switch config.ultimate {
        case .mirror where bullets.count >= Self.ultimateMirrorShots: return .shots
        case .bulwark where !brokenGround.isEmpty: return .floor
        default: break
        }
        if ultimateHold >= Self.ultimateMaxHold { return .hold }
        return nil
    }

    private func fireUltimate(_ trigger: UltimateTrigger) {
        guard canPulse else { return }
        ultimateCharge = 0
        ultimateHold = 0
        lastUltimateTrigger = trigger
        pulseCooldown = Self.pulseCooldownDuration
        pulseCooldownSeconds = Int(pulseCooldown.rounded(.up))
        let kind = config.ultimate
        var origin = heroPosition
        #if DEBUG
        debugNoteUltimate(trigger)
        #endif
        switch kind {
        case .pulse: firePulseNova()
        case .stasis: fireStasis()
        case .storm: fireStorm()
        case .swarm: fireSwarm()
        case .singularity:
            origin = singularityPoint
            fireSingularity(at: origin)
        case .mirror: fireMirror()
        case .bulwark: fireBulwark()
        case .overclock: overclockTimer = Self.overclockDuration
        }
        events.append(.ultimate(kind, origin))
        processDeaths()
    }

    /// Where the Singularidade opens: the tapped spot, else the densest knot of the horde (the
    /// middle of the most enemies within its pull), else the focused enemy or up the aim line.
    private var singularityPoint: CGPoint {
        if let point = manualAimPoint { return point }
        if let knot = densestKnot(radius: 190) { return knot }
        if let id = manualTargetID ?? aimTargetID, let enemy = enemies.first(where: { $0.id == id }) {
            return CGPoint(x: enemy.position.x, y: max(60, enemy.position.y))
        }
        let reach = heroY * 0.55
        return CGPoint(x: min(max(heroX + cos(aimAngle) * reach, 50), arenaSize.width - 50),
                       y: max(80, heroY + sin(aimAngle) * reach))
    }

    /// The middle of the largest group of on-screen enemies within `radius` of one of them;
    /// nil with fewer than two together.
    private func densestKnot(radius: CGFloat) -> CGPoint? {
        let field = enemies.filter { $0.isAlive && $0.kind != .boss && $0.position.y + $0.radius > 0 && $0.position.y < heroY }
        var best: (count: Int, center: CGPoint)?
        for anchor in field {
            let group = field.filter { distance($0.position, anchor.position) <= radius }
            guard group.count >= 2, group.count > (best?.count ?? 0) else { continue }
            let x = group.reduce(0) { $0 + $1.position.x } / CGFloat(group.count)
            let y = group.reduce(0) { $0 + $1.position.y } / CGFloat(group.count)
            best = (group.count, CGPoint(x: x, y: max(60, y)))
        }
        return best?.center
    }

    /// A black hole that drags in the horde and its shots, then collapses in one blast.
    private func fireSingularity(at point: CGPoint) {
        vortices.append(Vortex(
            id: makeID(), position: point, radius: 190, timeLeft: Self.singularityDuration,
            duration: Self.singularityDuration, pull: 170, dps: 4 * healthScale * mods.pulseDamage,
            blastRadius: 175, blastDamage: 26 * healthScale * mods.pulseDamage, type: .gravity,
            eatsBullets: true, isUltimate: true
        ))
    }

    private func fireMirror() {
        mirrorTimer = Self.mirrorDuration
        heroInvulnerability = max(heroInvulnerability, 0.3)
    }

    /// Rebuilds every slab (cracked ones too) and raises the barrier.
    private func fireBulwark() {
        barrierTimer = Self.barrierDuration
        brokenGround = []
        events.append(.groundRepaired(Array(0..<Self.groundSegmentCount)))
    }

    private func clearBullets() {
        for bullet in bullets {
            events.append(.bulletBlocked(bullet.position))
        }
        bullets.removeAll()
    }

    private func firePulseNova() {
        let damage = 24 * healthScale * mods.pulseDamage
        for index in enemies.indices {
            // Bosses shrug off most of the blast: the Pulse is a panic button, not a boss killer.
            let scale = enemies[index].kind == .boss ? 0.35 : 1
            damageEnemy(at: index, amount: damage * scale, type: .basic)
            if enemies[index].kind != .boss {
                enemies[index].position.y = max(-enemies[index].radius, enemies[index].position.y - 60)
            }
        }
        clearBullets()
        let count = 12
        for i in 0..<count {
            let angle = CGFloat.pi + CGFloat.pi * (CGFloat(i) + 0.5) / CGFloat(count)
            spawnUltimateBall(angle: angle, pierce: 2 + mods.pierce, speedScale: 1.1)
        }
    }

    /// Time stops for the horde; bosses only crawl, since a frozen boss would trivialize the fight.
    private func fireStasis() {
        let damage = 8 * healthScale * mods.pulseDamage
        for index in enemies.indices {
            if enemies[index].kind == .boss {
                enemies[index].status.slow = max(enemies[index].status.slow, 0.7)
                enemies[index].status.slowTime = max(enemies[index].status.slowTime, 4)
            } else {
                enemies[index].status.freezeTime = max(enemies[index].status.freezeTime, 4 * mods.pulseDamage.squareRoot())
            }
            damageEnemy(at: index, amount: damage, type: .ice)
        }
        clearBullets()
    }

    /// Three bolts per visible enemy. The boss-killer of the set, but it leaves bullets alone.
    private func fireStorm() {
        let damage = 14 * healthScale * mods.pulseDamage
        for index in enemies.indices where enemies[index].position.y + enemies[index].radius > 0 {
            let scale = enemies[index].kind == .boss ? 0.6 : 1
            let target = enemies[index].position
            for _ in 0..<3 {
                damageEnemy(at: index, amount: damage * scale, type: .lightning)
            }
            let sky = CGPoint(x: target.x + rng.range(-40...40), y: -20)
            events.append(.chain(from: sky, to: target, type: .lightning))
        }
    }

    /// A dense, piercing volley along the current aim, so it rewards aiming at what matters.
    private func fireSwarm() {
        let count = 24
        for i in 0..<count {
            let spread = 0.35 * (CGFloat(i) / CGFloat(count - 1) * 2 - 1)
            spawnUltimateBall(angle: aimAngle + spread, pierce: 3 + mods.pierce, speedScale: 1.0 + 0.25 * CGFloat(i % 3))
        }
    }

    private func spawnUltimateBall(angle: CGFloat, pierce: Int, speedScale: CGFloat) {
        let speed = mods.ballSpeed * speedScale
        var ball = Ball(
            id: makeID(),
            type: .basic,
            position: heroPosition,
            velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed),
            pierceLeft: pierce
        )
        ball.isTemporary = true
        ball.radius = 6
        balls.append(ball)
    }

    func choose(_ option: UpgradeOption) {
        guard phase == .choosingUpgrade, upgradeLockRemaining <= 0, upgradeChoices.contains(option) else { return }
        let gear = gearPreview(for: option)
        apply(option)
        events.append(.upgradeChosen)
        if gear.isUpgrade, !option.isPact {
            equipGear(gear.slot, rarity: gear.rarity)
        }
        upgradeChoices = []
        if case .pact = option {
            presentUpgrade(.pactReward)
            return
        }
        if !presentNextPending() {
            phase = .playing
            #if DEBUG
            DebugFrameProbe.shared.mark("fecha", for: 0.6)
            #endif
        }
    }

    /// Opens the next queued choice: level-ups first, then the boss chest, then the pact altar.
    @discardableResult
    private func presentNextPending() -> Bool {
        if pendingLevelUps > 0 {
            presentUpgrade(.levelUp)
        } else if pendingChest {
            pendingChest = false
            presentUpgrade(.bossChest)
        } else if pendingPact {
            pendingPact = false
            presentUpgrade(.pact)
        } else {
            return false
        }
        return true
    }

    #if DEBUG
    var appstoreSlowMo = false
    /// `-autoPlay` report: lives lost by source this run.
    @ObservationIgnored fileprivate var debugDamage: [DebugDamageSource: Int] = [:]
    @ObservationIgnored fileprivate var debugFastForwarding = false
    @ObservationIgnored fileprivate var debugRunClock = 0.0
    @ObservationIgnored fileprivate var debugPeak = DebugPeak()
    /// `-autoPlay` report: enemies spawned and escaped this run, by kind (elites apart).
    @ObservationIgnored fileprivate var debugSpawns: [String: Int] = [:]
    @ObservationIgnored fileprivate var debugEscapes: [String: Int] = [:]
    /// Escapes in the current wave: all of them, and the ones that cost a life.
    @ObservationIgnored fileprivate var debugWaveEscapes = (all: 0, costly: 0)
    /// Ball hits on shielded enemies this run: into the shield (from below) or on the open side.
    @ObservationIgnored fileprivate var debugShieldHits = (blocked: 0, open: 0)
    @ObservationIgnored fileprivate var debugHatch = DebugHatch()
    @ObservationIgnored fileprivate var debugAmmo = DebugAmmo()
    @ObservationIgnored fileprivate var debugFlow = DebugFlow()
    @ObservationIgnored fileprivate var debugUlt = DebugUlt()
    @ObservationIgnored fileprivate var debugShots = DebugShots()
    @ObservationIgnored fileprivate var debugBoss = DebugBoss()
    /// `-pickDelay`: real seconds the current upgrade sheet has been up.
    @ObservationIgnored fileprivate var debugPickWait = 0.0
    /// `-levelUpStress`: playing time since the last forced level-up.
    @ObservationIgnored fileprivate var debugStressClock = 0.0
    /// `-autoRuns` / `-autoPause`: real seconds in the current game-over, menu or pause beat, the
    /// runs finished so far, and real seconds played since the last forced pause.
    @ObservationIgnored fileprivate var debugLifecycleClock = 0.0
    @ObservationIgnored fileprivate var debugRunsDone = 0
    @ObservationIgnored fileprivate var debugPauseClock = 0.0
    /// The boss opening clock's last value and largest step this opening (`-frameProbe` check).
    @ObservationIgnored fileprivate var debugOpening = (last: 0.0, maxStep: 0.0)
    /// `-furyTest S`: the boss this clock belongs to and its seconds at the post so far.
    @ObservationIgnored fileprivate var debugFury = (bossID: -1, clock: 0.0)
    #endif

    // MARK: Update loop

    func update(deltaTime rawDelta: Double) {
        #if DEBUG
        if DebugFrameProbe.enabled, DebugFrameProbe.shared.context == nil {
            DebugFrameProbe.shared.context = { [unowned self] in
                String(format: "onda %d %@ t=%.1f inim=%d bolas=%d tiros=%d%@", wave, "\(phase)", time,
                       enemies.count, balls.count, bullets.count, ultimateFull ? " ult cheia" : "")
            }
            DebugFrameProbe.shared.start()
        }
        if !debugFastForwarding { debugLifecycle(rawDelta) }
        // `-simSpeed N`: validation runs step the engine N times per frame.
        if Self.simSpeed > 1, !debugFastForwarding {
            debugFastForwarding = true
            defer { debugFastForwarding = false }
            for _ in 0..<Self.simSpeed { update(deltaTime: rawDelta) }
            return
        }
        let effectiveRaw = appstoreSlowMo ? rawDelta * 0.05 : rawDelta
        #else
        let effectiveRaw = rawDelta
        #endif
        if phase == .choosingUpgrade, upgradeLockRemaining > 0 {
            upgradeLockRemaining = max(0, upgradeLockRemaining - effectiveRaw)
        }
        #if DEBUG
        // `-autoPick YES`: validation runs take the first non-pact choice on their own, so a
        // simulator run can reach the game-over screen without taps.
        if phase == .choosingUpgrade { debugPickWait += effectiveRaw } else { debugPickWait = 0 }
        if Self.autoPick || Self.autoPlay, phase == .choosingUpgrade, upgradeLockRemaining <= 0,
           debugPickWait >= Self.debugPickDelay,
           let option = (Self.autoPlay ? autopilotPick() : nil)
               ?? upgradeChoices.first(where: { !$0.isPact }) ?? upgradeChoices.first {
            choose(option)
        }
        #endif
        let dt = min(effectiveRaw, 1.0 / 30.0)
        if phase == .playing, let beat = levelUpBeat {
            // No slow motion here: slowing the action reads as dying. The hero just can't be hit.
            levelUpBeat = beat - dt
            heroInvulnerability = max(heroInvulnerability, 0.3)
        }
        if phase == .menu {
            // The home screen is the arena without enemies: the hero can still be dragged around.
            heroX += (heroTargetX - heroX) * CGFloat(min(1, dt * 18))
            return
        }
        guard phase == .playing else { return }
        // The boss's spell card freezes the fight; the full-fury form starts when it's over.
        if let cut = spellCutInElapsed {
            let next = cut + dt
            if next < Self.spellCutInDuration {
                spellCutInElapsed = next
            } else {
                spellCutInElapsed = nil
                beginFinale()
            }
            return
        }
        time += dt
        #if DEBUG
        debugLevelUpStress(dt)
        let debugEventMark = events.count
        defer {
            debugTrackBoss(since: debugEventMark)
            debugMarkMoments(since: debugEventMark)
        }
        debugRunClock += dt
        if Self.autoPlay {
            runAutopilot()
            debugNoteAmmo(dt)
            debugNoteFlowTime(dt)
        }
        #endif

        // Crossing a hole in the ground drags the hero down until they reach solid floor again.
        let followRate = 18 * (heroInHole ? Self.holeSpeedFactor : 1)
        heroX += (heroTargetX - heroX) * CGFloat(min(1, dt * Double(followRate)))
        heroInvulnerability = max(0, heroInvulnerability - dt)

        updateBanner(dt)
        updateRunIntro(dt)
        updateBossIntro(dt)
        updateBossEntrance(dt)
        updateBossOpening(dt)
        updateCombo(dt)
        updatePulseCooldown(dt)
        updateTimedPowers(dt)
        // Sobrecarga Temporal slows the world; the hero and their balls keep full speed.
        let world = overclockTimer > 0 ? dt * Self.overclockWorldScale : dt
        updateSpawning(world, real: dt)
        updateEnemies(world)
        updateLaunching(dt)
        updateBalls(dt)
        updateVortices(dt)
        updateBullets(world)
        updateStuckSwords(dt)
        flushSpawnedBalls()
        processDeaths()
        updateBossPowers()
        ultimateView.removeAll(keepingCapacity: true)
        for enemy in enemies where enemy.isAlive && enemy.position.y + enemy.radius > 0 && enemy.position.y < heroY {
            ultimateView.append(enemy)
        }
        updateUltimate(dt, visible: ultimateView)
        #if DEBUG
        if Self.autoPlay { debugNoteUltWait(dt, visible: ultimateView) }
        #endif
        updateBossBar()
        checkWaveClear(dt)
        warnLethalShots()

        if lives <= 0 {
            finishRun()
            return
        }
        guard pendingLevelUps > 0 || pendingChest || pendingPact else { return }
        // Let the "level up" burst land around the hero before the choice slides in.
        guard let beat = levelUpBeat else {
            levelUpBeat = Self.levelUpBeatDuration
            return
        }
        guard beat <= 0 else { return }
        levelUpBeat = nil
        presentNextPending()
    }

    private func updateTimedPowers(_ dt: Double) {
        mirrorTimer = max(0, mirrorTimer - dt)
        barrierTimer = max(0, barrierTimer - dt)
        overclockTimer = max(0, overclockTimer - dt)
    }

    private func flushSpawnedBalls() {
        guard !spawnedBalls.isEmpty else { return }
        balls += spawnedBalls.prefix(max(0, Self.maxBalls - balls.count))
        spawnedBalls.removeAll(keepingCapacity: true)
    }

    /// A temporary ball that hunts the nearest enemy: Espelho reflections and Contra-golpe swats.
    private func queueHomingBall(at position: CGPoint) {
        guard balls.count + spawnedBalls.count < Self.maxBalls else { return }
        let target = enemies
            .filter { $0.isAlive && $0.position.y + $0.radius > 0 }
            .min { distance($0.position, position) < distance($1.position, position) }
        let angle = target.map { atan2($0.position.y - position.y, $0.position.x - position.x) } ?? -.pi / 2
        let speed = mods.ballSpeed
        var ball = Ball(
            id: makeID(),
            type: .basic,
            position: position,
            velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed),
            pierceLeft: 1 + mods.pierce
        )
        ball.isTemporary = true
        ball.homing = true
        ball.radius = 6
        spawnedBalls.append(ball)
    }

    static let levelUpBeatDuration = 0.45

    // MARK: Waves

    private func startWave(_ number: Int) {
        wave = number
        if number > 1 { releaseAimPoint() }
        stats.wave = number
        waveClearTimer = nil
        hurtThisWave = false
        if isBossWave || number == 1 {
            waveModifier = .standard
        } else {
            let roll = rng.range(0...1.0)
            waveModifier = roll < 0.5 ? .standard : (roll < 0.67 ? .frenzy : (roll < 0.84 ? .armored : .swarm))
            #if DEBUG
            if let forced = Self.forcedModifier { waveModifier = forced }
            #endif
        }
        if isBossWave {
            bossPending = true
            spawnRemaining = 3 + number / 2
            spawnTimer = Self.bossSpawnLead
            bossVariant = BossVariant.forWave(number)
            bossIntroElapsed = 0
            bossOpeningElapsed = 0
            // The boss's name is on its intro card.
            showBanner(title: "CHEFE · ONDA \(number)", subtitle: nil, style: .boss, duration: 2.4)
        } else {
            bossPending = false
            let base = 6 + 2.8 * Double(number)
            spawnRemaining = Int(base * (waveModifier == .swarm ? 1.45 : 1))
            spawnTimer = number == 1 ? 1.65 : 0.6
            // Only the wave change: no modifier name, hint or preview (player feedback 2026-12-21).
            showBanner(title: "ONDA \(number)", subtitle: nil, style: .wave, duration: 1.6)
        }
        events.append(.waveStarted(wave: number, isBoss: isBossWave))
        #if DEBUG
        debugLogWave()
        #endif
    }

    /// Clean waves raise the edge, a little more after a boss. Hurt waves still nudge it up a
    /// bit (the penalty already landed in `loseLife`), so the challenge keeps climbing. The
    /// first waves are clean for almost anyone, so they count for less.
    private func adaptAfterWave() {
        let ramp = min(1, Double(wave) / 5)
        let gain = (hurtThisWave ? 0.05 : (isBossWave ? 0.5 : 0.3)) * ramp
        edge = min(Self.edgeRange.upperBound, edge + gain)
    }

    private func warnLethalShots() {
        guard !lethalWarned, score >= Self.lethalScoreThreshold else { return }
        lethalWarned = true
        showBanner(title: "TIROS LETAIS", subtitle: "Estrelas pretas matam na hora", style: .boss, duration: 2.6)
    }

    private var spawnInterval: Double {
        let base = max(0.22, 0.85 - 0.032 * threat)
        return waveModifier == .swarm ? base * 0.55 : base
    }

    /// `real` is the frame's unscaled time: the boss's lead-in ignores Sobrecarga, so the
    /// music and the cinematic can count on `bossSpawnLead`.
    private func updateSpawning(_ dt: Double, real: Double) {
        guard waveClearTimer == nil else { return }
        spawnTimer -= bossPending ? real : dt
        guard spawnTimer <= 0 else { return }
        if bossPending {
            bossPending = false
            // Centered: the entrance is a set piece, and the strafe starts from the middle.
            spawn(kind: .boss, elite: false, at: CGPoint(x: arenaSize.width / 2, y: -EnemyKind.boss.radius))
            beginBossEntrance()
            spawnTimer = 3
            return
        }
        // The escorts wait for the boss to land.
        guard bossEntranceElapsed == nil else { return }
        // A full screen holds the next spawn (the timer stays due) until a kill makes room.
        let liveCap = waveModifier == .swarm ? Self.maxLiveEnemiesSwarm : Self.maxLiveEnemies
        guard spawnRemaining > 0, enemies.count < liveCap else { return }
        spawnRemaining -= 1
        spawnTimer = spawnInterval * rng.range(0.7...1.3)
        let kind = rollKind()
        let eliteChance = threat >= 3 ? min(0.4, (6 + threat + mods.eliteBonus) / 100) : 0
        spawn(kind: kind, elite: rng.chance(eliteChance))
    }

    private func rollKind() -> EnemyKind {
        let roll = rng.range(0...100.0)
        #if DEBUG
        if let forced = Self.forcedKind { return forced }
        #endif
        // Thresholds creep up with the threat, so grunts give way to tougher kinds over the run.
        let level = threat
        let late = min(level, 30)
        if level >= 6, roll < 6 + late * 0.3 { return .bomber }
        if level >= 5, roll < 16 + late * 0.5 { return .shielded }
        if level >= 3, roll < 26 + late * 0.8 { return .shooter }
        if level >= 4, roll < 36 + late * 0.8 { return .splitter }
        if level >= 3, roll < 50 + late * 0.8 { return .tank }
        if level >= 2, roll < 72 + late * 0.5 { return .runner }
        return .grunt
    }

    @discardableResult
    private func spawn(kind: EnemyKind, elite: Bool, at position: CGPoint? = nil) -> Int {
        let radius = kind.radius * (elite ? 1.2 : 1)
        let bossScale = kind == .boss ? (1 + 0.3 * Double(bossTier - 1)) * bossHealthEase * bossVariant.healthScale : 1
        let eliteScale = elite ? (kind == .shielded ? Self.shieldedEliteHealth : 2) : 1
        let health = kind.baseHealth * healthScale * bossScale * eliteScale
        let x = position?.x ?? rng.range((radius + 8)...max(radius + 9, arenaSize.width - radius - 8))
        let y = position?.y ?? -radius
        var enemy = Enemy(
            id: makeID(),
            kind: kind,
            position: CGPoint(x: x, y: y),
            health: health,
            maxHealth: health,
            radius: radius,
            speed: descentSpeed * CGFloat(kind.speedScale),
            isElite: elite
        )
        enemy.wobbleSeed = rng.range(0...(Double.pi * 2))
        if elite, kind != .boss, wave >= 5, rng.chance(min(0.75, 0.35 + 0.03 * Double(wave))) {
            enemy.affix = EliteAffix.allCases.randomElement(using: &rng)
            enemy.shieldAngle = rng.range(0...(Double.pi * 2))
        }
        switch kind {
        case .shooter:
            enemy.holdY = arenaSize.height * rng.range(0.12...0.42)
            enemy.attackTimer = rng.range(1.0...2.0)
            enemy.strafeDirection = rng.chance(0.5) ? 1 : -1
        case .boss:
            enemy.holdY = arenaSize.height * 0.16
            enemy.attackTimer = 2
            enemy.summonTimer = 7
            enemy.bossVariant = bossVariant
            if bossVariant == .hydra { enemy.hydra = HydraState() }
        default:
            enemy.attackTimer = rng.range(1.5...3.5)
        }
        enemies.append(enemy)
        #if DEBUG
        debugSpawns[debugKindKey(enemy), default: 0] += 1
        debugFlow.noteSpawn(enemy, wave: wave, time: time)
        #endif
        return enemy.id
    }

    private func checkWaveClear(_ dt: Double) {
        if let timer = waveClearTimer {
            let remaining = timer - dt
            if remaining <= 0 {
                startWave(wave + 1)
            } else {
                waveClearTimer = remaining
            }
            return
        }
        guard spawnRemaining == 0, !bossPending, enemies.isEmpty else { return }
        waveClearTimer = 2.2
        adaptAfterWave()
        let bonus = wave * 100
        score += bonus
        bullets.removeAll()
        events.append(.waveCleared)
        showBanner(title: "ONDA LIMPA", subtitle: "+\(bonus)", style: .clear, duration: 1.8)
        vortices.removeAll { !$0.isUltimate }
        stuckSwords = []
        if isBossWave {
            pendingChest = true
        } else if wave % 5 == 3 {
            pendingPact = true
        }
        if let crew = passiveLevels[.engineer], crew > 0, !brokenGround.isEmpty {
            let fixed = Array(brokenGround.sorted().prefix(crew))
            brokenGround.subtract(fixed)
            events.append(.groundRepaired(fixed))
        }
    }

    // MARK: Enemies

    private func updateEnemies(_ dt: Double) {
        let lineY = heroY
        escapeGrace = max(0, escapeGrace - dt)
        var escaped: [Int] = []
        for index in enemies.indices {
            // `updateBossEntrance` flies the boss in; nothing else touches it meanwhile.
            if enemies[index].kind == .boss, bossEntranceElapsed != nil { continue }
            var enemy = enemies[index]
            tickStatus(&enemy, dt: dt)

            let frozen = enemy.status.isFrozen && enemy.kind != .boss
            var slowFactor: CGFloat = 1
            if enemy.status.isSlowed {
                let slow = enemy.kind == .boss ? enemy.status.slow * 0.5 : enemy.status.slow
                slowFactor = CGFloat(max(0.15, 1 - slow))
            }
            let speed = frozen ? 0 : enemy.speed * slowFactor * enemy.hatchFactor(at: time)

            switch enemy.kind {
            case .shooter:
                if enemy.position.y < enemy.holdY {
                    enemy.position.y += speed * CGFloat(dt) * 1.4
                } else {
                    enemy.position.x += enemy.strafeDirection * 22 * slowFactor * CGFloat(frozen ? 0 : dt)
                    bounceOffWalls(&enemy, margin: 6)
                    if !frozen {
                        enemy.attackTimer -= dt * mods.enemyFireRate
                        if enemy.attackTimer <= 0 {
                            enemy.attackTimer = max(1.3, 2.5 - 0.05 * threat) + rng.range(0...0.6)
                            // Elite shooters fire a three-way spread.
                            fireAimed(from: enemy.position, speed: 190 * bulletSpeedScale, spread: enemy.isElite ? 0.2 : 0, count: enemy.isElite ? 3 : 1,
                                      art: enemy.kind.shotArt, trick: enemy.kind.shotTrick)
                            events.append(.enemyShot(enemy.position))
                        }
                    }
                }
            case .boss:
                firingBoss = true
                updateBoss(&enemy, dt: dt, speed: speed, slowFactor: slowFactor)
                firingBoss = false
            default:
                fly(&enemy, speed: speed, slowFactor: frozen ? 0 : slowFactor, dt: dt)
                if !frozen, enemy.kind != .runner, enemy.kind != .bomber { hordeAttack(&enemy, dt: dt) }
            }
            enemy.position.x = min(max(enemy.position.x, enemy.radius), arenaSize.width - enemy.radius)

            // The boss never escapes, even when its rampage carries it down onto the line.
            if enemy.kind != .boss, enemy.position.y - enemy.radius * 0.3 > lineY {
                escaped.append(enemy.id)
            }
            enemies[index] = enemy
        }
        if !escaped.isEmpty {
            // One life at most per grace window: a pack slipping through together (or right
            // behind) costs one life, not one each. The ground still breaks under every one.
            let lost = escapeGrace > 0 || bossEntranceElapsed != nil ? 0 : 1
            if lost > 0 { escapeGrace = Self.escapeGraceDuration }
            for (order, id) in escaped.enumerated() {
                if let enemy = enemies.first(where: { $0.id == id }) {
                    events.append(.enemyEscaped(enemy.position, costLife: lost > 0 && order == 0))
                    brokenGround.insert(groundSegment(forX: enemy.position.x))
                    #if DEBUG
                    debugNoteEscape(enemy, costLife: lost > 0 && order == 0)
                    #endif
                }
            }
            enemies.removeAll { escaped.contains($0.id) }
            #if DEBUG
            debugTally(.escaped, lost)
            if Self.autoPlay, escaped.count > lost {
                debugLog("escape sem custo: x\(escaped.count - lost) · onda \(wave) · t \(debugFormat(debugRunClock))s")
            }
            #endif
            loseLife(count: lost)
        }
    }

    /// The horde flies rather than marches: each wingbeat pushes the descent forward and lets it
    /// sag back, and the flyer weaves gently from side to side, bending away from the walls.
    private func fly(_ enemy: inout Enemy, speed: CGFloat, slowFactor: CGFloat, dt: Double) {
        let flight = enemy.kind.flight
        let surge = 1 + flight.surge * sin(time * flight.beat + enemy.wobbleSeed)
        enemy.position.y += speed * CGFloat(surge * dt)
        var glide = CGFloat(cos(time * flight.weave + enemy.wobbleSeed)) * flight.glide
        // Near a wall the weave only swings back towards the middle.
        let margin = enemy.radius + 12
        if enemy.position.x < margin { glide = abs(glide) }
        if enemy.position.x > arenaSize.width - margin { glide = -abs(glide) }
        enemy.position.x += glide * slowFactor * CGFloat(dt)
    }

    /// Grunts, tanks, splitters and shielded enemies take the odd shot at the hero while they
    /// walk down. They hold fire in the bottom third, so nothing fires point-blank. Each fires
    /// its own `ShotTrick`, so even the weakest enemy has a bite.
    private func hordeAttack(_ enemy: inout Enemy, dt: Double) {
        guard enemy.position.y > enemy.radius, enemy.position.y < heroY * 0.66 else { return }
        enemy.attackTimer -= dt * mods.enemyFireRate
        guard enemy.attackTimer <= 0 else { return }
        enemy.attackTimer = rng.range(2.6...4.2)
        guard rng.chance(hordeFireChance) else { return }
        fireAimed(from: enemy.position, speed: 165 * bulletSpeedScale, spread: 0.25, count: enemy.isElite ? 2 : 1,
                  art: enemy.kind.shotArt, trick: enemy.kind.shotTrick)
        events.append(.enemyShot(enemy.position))
    }

    /// Turns a strafing enemy around at the arena walls. The direction comes from which wall it is
    /// past (not a blind flip), and it is pulled back inside, so one that starts or ends up beyond
    /// a wall (spawned in the margin, dropped there by a charge) can't jitter in place forever.
    private func bounceOffWalls(_ enemy: inout Enemy, margin: CGFloat) {
        let low = enemy.radius + margin
        let high = max(low, arenaSize.width - enemy.radius - margin)
        if enemy.position.x <= low {
            enemy.position.x = low
            enemy.strafeDirection = 1
        } else if enemy.position.x >= high {
            enemy.position.x = high
            enemy.strafeDirection = -1
        }
    }

    private func updateBoss(_ boss: inout Enemy, dt: Double, speed: CGFloat, slowFactor: CGFloat) {
        if boss.charge != nil {
            updateBossCharge(&boss, dt: dt * Double(max(0.5, slowFactor)))
            return
        }
        if boss.position.y < boss.holdY {
            boss.position.y += max(speed, 40) * CGFloat(dt)
            return
        }
        #if DEBUG
        debugForceFury(&boss, dt: dt)
        #endif
        let ratio = boss.health / boss.maxHealth
        let newPhase = ratio > 0.66 ? 1 : (ratio > 0.33 ? 2 : 3)
        if newPhase != boss.bossPhase {
            boss.bossPhase = newPhase
            boss.attackTimer = 1
            if newPhase == 3 {
                boss.rampageTimer = 1.3
                // The Hydra's fury is the split: the countdown to the first one starts now.
                boss.hydra?.formTime = 0
            }
            events.append(.bossPhase(newPhase))
            let finale = newPhase == 3 && boss.bossVariant.hasFinale
            showBanner(title: newPhase == 2 ? "O CHEFE SE ENFURECE" : "FÚRIA TOTAL",
                       subtitle: finale ? boss.bossVariant.finaleSubtitle : nil,
                       style: .boss, duration: finale ? 2.4 : 1.4)
            if finale {
                // The spell card plays first; the transformation starts when it's over.
                spellCutInElapsed = 0
                events.append(.spellCutIn)
            }
        }
        if boss.finale != nil, updateFinale(&boss, dt: dt, slowFactor: slowFactor) { return }
        if boss.hydra != nil, updateHydra(&boss, dt: dt, slowFactor: slowFactor, phase: newPhase) { return }
        let strafe: CGFloat = (40 + 25 * CGFloat(newPhase) + 6 * CGFloat(bossTier - 1)) * slowFactor
        let tempo = bossTempo
        let shotSpeed = bulletSpeedScale
        let art = boss.bossVariant.shotArt
        boss.position.x += boss.strafeDirection * strafe * CGFloat(dt)
        bounceOffWalls(&boss, margin: 10)

        boss.attackTimer -= dt * mods.enemyFireRate
        switch newPhase {
        case 1:
            if boss.attackTimer <= 0 {
                switch boss.bossVariant {
                case .void:
                    boss.attackTimer = 1.7 * tempo
                    fireAimed(from: boss.position, speed: 200 * shotSpeed, spread: 0.22, count: 3, art: art)
                case .hydra:
                    // One aimed spit from each head.
                    boss.attackTimer = 1.8 * tempo
                    for offset: CGFloat in [-30, 0, 30] {
                        fireAimed(from: CGPoint(x: boss.position.x + offset, y: boss.position.y + 10), speed: 190 * shotSpeed, spread: 0, count: 1, art: art)
                    }
                case .mecha:
                    // A burst of three volleys down one line, locked on where the hero stood at
                    // the first: standing still eats all three, one step sideways clears them.
                    if boss.burstLeft > 0 {
                        boss.burstLeft -= 1
                    } else {
                        boss.burstLeft = Self.mechaBurstVolleys - 1
                        boss.burstAngle = atan2(heroY - boss.position.y, heroX - boss.position.x)
                    }
                    boss.attackTimer = boss.burstLeft > 0 ? Self.mechaBurstGap : 2.4 * tempo
                    fireAimed(from: boss.position, speed: 250 * shotSpeed, spread: 0.1, count: 5, art: art, angle: boss.burstAngle)
                case .seraph:
                    boss.attackTimer = 2 * tempo
                    fireAimed(from: boss.position, speed: 175 * shotSpeed, spread: 0.55, count: 7, art: art)
                }
                events.append(.enemyShot(boss.position))
            }
        case 2:
            if boss.attackTimer <= 0 {
                boss.attackTimer = 2.3 * tempo
                // Wider gaps than the old min(24, 8 + 0.8·threat): every shot of it now has to be
                // dodged, none is swatted.
                fireRing(from: boss.position, count: min(20, 7 + Int(threat * 0.65)), speed: 150 * shotSpeed, offset: boss.spiralAngle, art: art)
                boss.spiralAngle += 0.2
                events.append(.enemyShot(boss.position))
                // From the second boss on, rings are chased by an aimed burst.
                if bossTier >= 2 {
                    fireAimed(from: boss.position, speed: 210 * shotSpeed, spread: 0.16, count: 3, art: art)
                }
            }
            boss.summonTimer -= dt
            if boss.summonTimer <= 0 {
                boss.summonTimer = max(4, 7 - 0.6 * Double(bossTier - 1))
                // Later bosses call in tougher minions.
                let minion: EnemyKind = bossTier >= 3 ? .shooter : (bossTier >= 2 ? .runner : .grunt)
                for side: CGFloat in [-1, 1] {
                    spawn(kind: minion, elite: false, at: CGPoint(x: boss.position.x + side * 50, y: boss.position.y + 30))
                }
            }
        default:
            if boss.bossVariant == .void {
                boss.rampageTimer -= dt
                if boss.rampageTimer <= 0 {
                    boss.charge = BossCharge(from: boss.position, target: chargeTarget(for: boss))
                    events.append(.bossCharge(boss.position))
                    return
                }
            }
            boss.summonTimer -= dt
            if boss.summonTimer <= 0 {
                // The spiral tightens with the threat: sparse on the first boss, dense later on.
                // Balls no longer swat it (they used to clear about half of it), so it is drawn
                // ~1.6× sparser than the old 0.09–0.26 s: about the same shots reach the hero's
                // row, and now every one of them has to be dodged.
                boss.summonTimer = max(0.14, 0.38 - 0.013 * threat)
                // The evolved Seraph's swords are the attack to watch: its spiral thins out
                // around them.
                if boss.finale?.isEvolved == true { boss.summonTimer *= 2 }
                let angle = boss.spiralAngle
                boss.spiralAngle += 0.45
                fireBullet(from: boss.position, angle: CGFloat(angle), speed: 160 * shotSpeed, kind: rollBulletKind(allowLethal: false), art: art)
            }
            if boss.attackTimer <= 0 {
                // Spaced out a little since balls stopped swatting these (2 s, up to 5 shots).
                boss.attackTimer = 2.5 * tempo
                fireAimed(from: boss.position, speed: 220 * shotSpeed, spread: 0.18, count: min(4, 2 + Int(threat / 4)), art: art)
                events.append(.enemyShot(boss.position))
            }
        }
    }

    // MARK: Finale (evolved Mecha / Seraph)

    /// The Mecha's arm-cannon muzzles and the Seraph's four sword slots, measured on the art as
    /// fractions of the boss sprite's side, from its anchor (y grows downward).
    private static let cannonMuzzles = [CGPoint(x: -0.165, y: 0.07), CGPoint(x: 0.165, y: 0.07)]
    private static let swordSlots = [
        CGPoint(x: -0.31, y: 0.17), CGPoint(x: 0.31, y: 0.17),
        CGPoint(x: -0.24, y: 0.24), CGPoint(x: 0.25, y: 0.24),
    ]
    /// How long a thrown sword hangs in the air turning toward the hero before it darts.
    private static let swordHover = 0.42

    /// The Mecha's phase-1 burst: volleys per burst and the gap between them.
    static let mechaBurstVolleys = 3
    static let mechaBurstGap = 0.3

    /// Matches the scene's boss sprite size.
    private func bossSpriteSide(_ boss: Enemy) -> CGFloat { boss.radius * 2.9 * 1.15 }

    /// After the spell card: the Mecha or Seraph starts transforming into its full-fury form.
    private func beginFinale() {
        guard let i = enemies.firstIndex(where: { $0.kind == .boss && $0.isAlive && $0.finale == nil }) else { return }
        enemies[i].finale = BossFinale()
        if enemies[i].bossVariant == .mecha {
            let armor = enemies[i].maxHealth * 0.07
            enemies[i].cannonHealth = [armor, armor]
        }
        events.append(.bossTransform(enemies[i].position))
    }

    /// Where the evolved Mecha's arm cannon on that side sits right now.
    func cannonPosition(of boss: Enemy, side: Int) -> CGPoint {
        let muzzle = Self.cannonMuzzles[side]
        let size = bossSpriteSide(boss)
        return CGPoint(x: boss.position.x + muzzle.x * size, y: boss.position.y + muzzle.y * size)
    }

    /// Ball vs. the evolved Mecha's arm cannons: they take the hit on their own health.
    /// Returns true when the ball struck a cannon (and bounced off it).
    private func strikeCannons(_ ball: inout Ball) -> Bool {
        guard let i = enemies.firstIndex(where: { $0.kind == .boss && $0.isAlive && $0.finale?.isEvolved == true && !$0.cannonHealth.isEmpty }) else { return false }
        let boss = enemies[i]
        for side in 0..<2 where boss.cannonHealth[side] > 0 {
            let center = cannonPosition(of: boss, side: side)
            let reach = ball.radius + Self.cannonRadius
            let dx = ball.position.x - center.x
            let dy = ball.position.y - center.y
            let dist = hypot(dx, dy)
            guard dist < reach else { continue }
            let cannonID = -(boss.id * 2 + side)
            if ball.immunities.contains(where: { $0.id == cannonID }) { return false }
            ball.immunities.append((cannonID, time + 0.2))
            let traits = ball.type.traits(level: ballLevels[ball.type] ?? 1)
            let damage = baseDamage * mods.damage * traits.damage * (ball.swordUntil > time ? 2 : 1)
            enemies[i].cannonHealth[side] -= damage
            stats.damageDealt += damage
            events.append(.hit(enemyID: boss.id, position: ball.position, damage: damage, critical: false, type: ball.type, combo: combo))
            if enemies[i].cannonHealth[side] <= 0 {
                enemies[i].cannonHealth[side] = 0
                bonusCores += 8
                score += 500
                events.append(.cannonDestroyed(center, side: side))
                showBanner(title: "CANHÃO DESTRUÍDO", subtitle: "+8 núcleos", style: .clear, duration: 1.4)
            } else {
                events.append(.cannonDamaged(center))
            }
            let normal = dist > 0.001 ? CGVector(dx: dx / dist, dy: dy / dist) : CGVector(dx: 0, dy: 1)
            let dot = ball.velocity.dx * normal.dx + ball.velocity.dy * normal.dy
            if dot < 0 {
                ball.velocity.dx -= 2 * dot * normal.dx
                ball.velocity.dy -= 2 * dot * normal.dy
            }
            ball.position = CGPoint(x: center.x + normal.dx * (reach + 0.5), y: center.y + normal.dy * (reach + 0.5))
            return true
        }
        return false
    }

    /// Steps the evolved form. Returns true when it owns the whole frame (movement and attacks);
    /// the Seraph returns false once transformed so its full-fury spiral keeps going.
    private func updateFinale(_ boss: inout Enemy, dt: Double, slowFactor: CGFloat) -> Bool {
        guard var finale = boss.finale else { return false }
        defer { boss.finale = finale }
        let clock = dt * Double(max(0.35, slowFactor))
        finale.time += clock
        let side = bossSpriteSide(boss)

        if finale.action == .transform {
            // Hangs in place while it changes; nothing fires.
            if finale.time >= BossFinale.transformDuration {
                finale.begin(.idle)
                events.append(.bossEvolved(boss.position))
            }
            return true
        }

        switch boss.bossVariant {
        case .mecha:
            // Plants itself while the cannons fire; drifts between barrages.
            let pace: CGFloat = finale.action == .idle ? 1 : 0.3
            boss.position.x += boss.strafeDirection * (75 + 6 * CGFloat(bossTier - 1)) * slowFactor * pace * CGFloat(dt)
            bounceOffWalls(&boss, margin: 10)
            switch finale.action {
            case .idle:
                if finale.time >= 1.5 * bossTempo {
                    finale.begin(.turretSpin)
                    events.append(.turretSpin(boss.position))
                }
            case .turretSpin:
                if finale.time >= 0.75 { finale.begin(.turretFire) }
            case .turretFire:
                finale.shotTimer -= clock
                while finale.shotTimer <= 0 {
                    finale.shotTimer += max(0.055, 0.085 * bossTempo)
                    fireCannon(from: boss, finale: &finale, side: side)
                }
                if finale.time >= 3 { finale.begin(.idle) }
            default:
                finale.begin(.idle)
            }
            return true

        case .seraph:
            switch finale.action {
            case .idle:
                if finale.time >= 1.8 * bossTempo { finale.begin(.throwSword(0)) }
            case let .throwSword(slot):
                if !finale.released, finale.time >= BossFinale.swordRelease {
                    finale.released = true
                    throwSword(from: boss, slot: slot, side: side)
                }
                if finale.time >= BossFinale.throwDuration {
                    finale.begin(slot < 3 ? .throwSword(slot + 1) : .noSwords)
                }
            case .noSwords:
                if finale.time >= 1.1 { finale.begin(.summonSwords) }
            case .summonSwords:
                if finale.time >= 0.8 { finale.begin(.idle) }
            default:
                finale.begin(.idle)
            }
            return false

        case .void, .hydra:
            return false
        }
    }

    /// One iron ball from the arm cannons, alternating sides. The barrage sweeps across the
    /// hero's spot so standing still gets punished, but there are always lanes to slip through.
    private func fireCannon(from boss: Enemy, finale: inout BossFinale, side: CGFloat) {
        let arm = finale.shots % 2
        let muzzle = Self.cannonMuzzles[arm]
        finale.shots += 1
        // A wrecked arm stays silent.
        if boss.cannonHealth.count == 2, boss.cannonHealth[arm] <= 0 { return }
        let origin = CGPoint(x: boss.position.x + muzzle.x * side, y: boss.position.y + muzzle.y * side)
        let aim = atan2(heroY - origin.y, heroX - origin.x)
        let sweep = CGFloat(sin(finale.time * 4.2)) * 0.38
        let angle = aim + sweep + rng.range(CGFloat(-0.1)...CGFloat(0.1))
        let speed = rng.range(CGFloat(205)...CGFloat(265)) * bulletSpeedScale
        fireBullet(from: origin, angle: angle, speed: speed, kind: .cannonball, art: BulletKind.cannonball.art)
        events.append(.cannonShot(origin))
    }

    /// Lets go of one sword. It ignores the bullet cap: it is the attack the whole cycle builds to.
    private func throwSword(from boss: Enemy, slot: Int, side: CGFloat) {
        let offset = Self.swordSlots[slot]
        let origin = CGPoint(x: boss.position.x + offset.x * side, y: boss.position.y + offset.y * side)
        bullets.append(Bullet(
            id: makeID(),
            kind: .sword,
            position: origin,
            velocity: CGVector(dx: 0, dy: 20),
            radius: BulletKind.sword.radius,
            health: BulletKind.sword.health,
            art: BulletKind.sword.art,
            cruise: 480 * bulletSpeedScale,
            fromBoss: true
        ))
        #if DEBUG
        debugShots.noteFired(boss: true)
        #endif
        events.append(.swordThrown(origin))
    }

    /// A thrown sword hangs a beat turning to face the hero, then darts straight at them.
    private func steerSword(_ sword: inout Bullet, dt: Double, hero: CGPoint) {
        let before = sword.age
        sword.age += dt
        let aim = atan2(hero.y - sword.position.y, hero.x - sword.position.x)
        if sword.age < Self.swordHover {
            sword.velocity = CGVector(dx: cos(aim) * 22, dy: sin(aim) * 22)
        } else if before < Self.swordHover {
            sword.velocity = CGVector(dx: cos(aim) * sword.cruise, dy: sin(aim) * sword.cruise)
            events.append(.swordDart(sword.position))
        }
    }

    /// The evolved Seraph inverts the controls and the evolved Mecha jams the ultimate, for as
    /// long as they stand.
    private func updateBossPowers() {
        let evolved = enemies.first { $0.kind == .boss && $0.isAlive && $0.finale?.isEvolved == true }
        let inverted = evolved?.bossVariant == .seraph
        let jammed = evolved?.bossVariant == .mecha
        if inverted != controlsInverted {
            controlsInverted = inverted
            // Re-anchor a swipe in progress so the hero doesn't jump when the rules flip.
            if dragAnchor != nil, let x = lastTouchX { dragAnchor = (x, heroTargetX) }
            events.append(.controlsInverted(inverted))
        }
        if jammed != ultimateJammed {
            ultimateJammed = jammed
            events.append(.ultimateJammed(jammed))
        }
    }

    // MARK: Hydra

    /// Runs the Hydra's split/merge cycle. Returns true while the snakes are loose, so the
    /// ordinary joined-boss strafe and attacks are skipped.
    private func updateHydra(_ boss: inout Enemy, dt: Double, slowFactor: CGFloat, phase: Int) -> Bool {
        guard var hydra = boss.hydra else { return false }
        defer { boss.hydra = hydra }
        let clock = dt * Double(slowFactor)
        hydra.formTime += clock
        let gather = HydraState.gatherOffsets(radius: boss.radius)

        switch hydra.form {
        case .joined:
            // Stays in one piece until its full fury, like the other bosses' transformations. The
            // first split follows the "FÚRIA TOTAL" banner; after that it rests joined in between.
            guard phase >= 3 else { return false }
            let hold = hydra.cycle == 0 ? 1.6 : 5.0
            guard hydra.formTime >= hold else { return false }
            hydra.form = .splitting
            hydra.formTime = 0
            for i in 0..<3 {
                hydra.heads[i] = CGPoint(x: boss.position.x + gather[i].x, y: boss.position.y + gather[i].y)
                hydra.poses[i] = .idle
                hydra.poseTimers[i] = 0
                hydra.headings[i] = 0
            }
            events.append(.hydraForm(.splitting, boss.position))
            return true

        case .splitting:
            for i in 0..<3 {
                hydra.heads[i] = CGPoint(x: boss.position.x + gather[i].x, y: boss.position.y + gather[i].y)
            }
            guard hydra.formTime >= HydraState.splitDuration else { return true }
            hydra.form = .split
            hydra.formTime = 0
            // Time for the snakes to get out of sight before the first ambush.
            hydra.stepTimer = 1.1
            hydra.lastHead = nil
            for i in 0..<3 { beginLeaving(&hydra, head: i) }
            events.append(.hydraForm(.split, boss.position))
            if hydra.cycle == 0 {
                showBanner(title: "A HIDRA SE DIVIDE", subtitle: "Olho nas bordas: desvie dos botes", style: .boss, duration: 2.2)
            }
            return true

        case .split:
            // The (hidden) nest eases back to the middle, where the snakes regroup, while they hunt
            // from the edges.
            boss.position.x += (arenaSize.width / 2 - boss.position.x) * CGFloat(min(1, clock * 1.2))
            let hold = 8 + 0.5 * Double(phase - 1)
            let windingDown = hydra.formTime >= hold
            runAmbush(&hydra, clock: clock, phase: phase, scheduling: !windingDown)
            tickHeadPoses(&hydra, clock: clock)
            // Lunges already announced still land before the snakes head home.
            let busy = hydra.ambush.contains { $0 == .warning || $0 == .striking }
            if windingDown, !busy || hydra.formTime >= hold + 3 {
                hydra.form = .merging
                hydra.formTime = 0
                for i in 0..<3 {
                    hydra.ambush[i] = .lurking
                    hydra.poses[i] = .dash
                    hydra.poseTimers[i] = 0
                    hydra.headings[i] = 0
                }
                events.append(.hydraForm(.merging, boss.position))
            }
            return true

        case .merging:
            let targets = (0..<3).map { CGPoint(x: boss.position.x + gather[$0].x, y: boss.position.y + gather[$0].y) }
            steerHeads(&hydra, toward: targets, rate: 11, clock: clock, posing: false)
            guard hydra.formTime >= HydraState.gatherDuration + HydraState.knotDuration else { return true }
            hydra.form = .joined
            hydra.formTime = 0
            hydra.cycle += 1
            boss.attackTimer = 1.4
            // Knotting back up throws off a shockwave ring.
            let shot = bulletSpeedScale
            fireRing(from: boss.position, count: min(20, 10 + Int(threat * 0.5)), speed: 135 * shot,
                     offset: Double(hydra.cycle) * 0.37, art: boss.bossVariant.shotArt)
            events.append(.hydraForm(.joined, boss.position))
            return true
        }
    }

    /// Heads glide toward their targets (exponential approach). Poses follow the motion unless
    /// an attack pose is still playing.
    private func steerHeads(_ hydra: inout HydraState, toward targets: [CGPoint], rate: Double, clock: Double, posing: Bool = true) {
        let blend = CGFloat(1 - exp(-rate * clock))
        for i in 0..<3 {
            let from = hydra.heads[i]
            let to = targets[i]
            hydra.heads[i] = CGPoint(x: from.x + (to.x - from.x) * blend, y: from.y + (to.y - from.y) * blend)
            guard posing, hydra.poseTimers[i] <= 0 else { continue }
            let travel = hypot(to.x - from.x, to.y - from.y)
            hydra.poses[i] = travel > 70 ? .dash : (travel > 14 ? .move : .idle)
        }
    }

    private func tickHeadPoses(_ hydra: inout HydraState, clock: Double) {
        for i in 0..<3 where hydra.poseTimers[i] > 0 {
            hydra.poseTimers[i] -= clock
            if hydra.poseTimers[i] <= 0 { hydra.poses[i] = .idle }
        }
    }

    /// Off-screen spot each snake hides in between lunges: left and right just above the core's
    /// row, the center one over the top. Merging pulls them back from here, clear of the hero.
    private func hydraLair(_ head: Int) -> CGPoint {
        let margin = HydraState.hideMargin
        switch head {
        case 0: return CGPoint(x: -margin, y: arenaSize.height * 0.2)
        case 1: return CGPoint(x: arenaSize.width / 2, y: -margin)
        default: return CGPoint(x: arenaSize.width + margin, y: arenaSize.height * 0.2)
        }
    }

    private func beginLeaving(_ hydra: inout HydraState, head i: Int) {
        hydra.ambush[i] = .leaving
        hydra.ambushTime[i] = 0
        hydra.ambushFrom[i] = hydraLair(i)
        hydra.poses[i] = .dash
        hydra.poseTimers[i] = 0
    }

    /// Picks the angle of the next lunge (mostly from the other side than the last one) and puts
    /// the alert up where it will cross into the arena.
    private func beginWarning(_ hydra: inout HydraState, head i: Int, phase: Int) {
        let side: CGFloat
        if hydra.lastSide == 0 {
            side = rng.chance(0.5) ? 1 : -1
        } else {
            side = rng.chance(0.7) ? -hydra.lastSide : hydra.lastSide
        }
        hydra.lastSide = side
        hydra.lastHead = i
        // Never flatter than ~56° from vertical, so a sidestep always gets the hero out of its path.
        let tilt = rng.range(0.38...(phase >= 3 ? 1.0 : 0.95))
        // From the left (side -1) it travels toward +x.
        hydra.headings[i] = Double(-side) * tilt
        hydra.ambush[i] = .warning
        hydra.ambushTime[i] = 0
        let base = [1.05, 0.9, 0.78][min(2, phase - 1)]
        hydra.warnDuration[i] = base * min(1.1, max(0.8, bossTempo))
        hydra.poses[i] = .coil
        hydra.poseTimers[i] = 0
        aimLunge(&hydra, head: i)
        events.append(.hydraWarning(hydra.edge[i]))
    }

    /// Lines the lunge up through the hero at the head's current heading: traces back from the
    /// hero to the arena edge (the alert), then a bit further out of sight (the launch point).
    private func aimLunge(_ hydra: inout HydraState, head i: Int) {
        let target = heroPosition
        let heading = hydra.headings[i]
        let dx = CGFloat(sin(heading))
        let dy = CGFloat(cos(heading))
        var reach = target.y / max(0.05, dy)
        if dx > 0.001 {
            reach = min(reach, target.x / dx)
        } else if dx < -0.001 {
            reach = min(reach, (arenaSize.width - target.x) / -dx)
        }
        let edge = CGPoint(x: target.x - dx * reach, y: target.y - dy * reach)
        hydra.edge[i] = edge
        hydra.ambushFrom[i] = CGPoint(x: edge.x - dx * HydraState.hideMargin, y: edge.y - dy * HydraState.hideMargin)
        hydra.heads[i] = hydra.ambushFrom[i]
    }

    /// Steps every loose snake through its ambush, and sends the next one in when it is time.
    private func runAmbush(_ hydra: inout HydraState, clock: Double, phase: Int, scheduling: Bool) {
        let width = arenaSize.width
        let height = arenaSize.height
        let margin = HydraState.hideMargin
        for i in 0..<3 {
            hydra.ambushTime[i] += clock
            switch hydra.ambush[i] {
            case .leaving:
                let to = hydra.ambushFrom[i]
                let from = hydra.heads[i]
                let dx = to.x - from.x
                let dy = to.y - from.y
                let remaining = hypot(dx, dy)
                let step = CGFloat(clock) * (430 + 60 * CGFloat(phase))
                if remaining <= step || hydra.ambushTime[i] > 2.5 {
                    hydra.heads[i] = to
                    hydra.ambush[i] = .lurking
                    hydra.poses[i] = .idle
                } else {
                    hydra.heads[i] = CGPoint(x: from.x + dx / remaining * step, y: from.y + dy / remaining * step)
                    hydra.headings[i] = atan2(Double(dx), Double(dy))
                    if hydra.poseTimers[i] <= 0 { hydra.poses[i] = .dash }
                }

            case .lurking:
                break

            case .warning:
                // The aim follows the hero, then locks for the last stretch: that's the cue to move.
                if hydra.ambushTime[i] < hydra.warnDuration[i] * HydraState.aimLockShare {
                    aimLunge(&hydra, head: i)
                }
                hydra.poses[i] = .coil
                guard hydra.ambushTime[i] >= hydra.warnDuration[i] else { break }
                hydra.ambush[i] = .striking
                hydra.ambushTime[i] = 0
                hydra.connected[i] = false
                hydra.poses[i] = .dash
                events.append(.hydraStrike(hydra.edge[i]))

            case .striking:
                let speed = (800 + 110 * CGFloat(phase)) * CGFloat(clock)
                let heading = hydra.headings[i]
                let head = CGPoint(x: hydra.heads[i].x + CGFloat(sin(heading)) * speed,
                                   y: hydra.heads[i].y + CGFloat(cos(heading)) * speed)
                hydra.heads[i] = head
                if hydra.poseTimers[i] <= 0 { hydra.poses[i] = .dash }
                if !hydra.connected[i], heroInvulnerability <= 0,
                   distance(head, heroPosition) < Self.heroRadius + HydraState.headRadius * 0.8 {
                    hydra.connected[i] = true
                    heroInvulnerability = 1.5
                    strike(&hydra, head: i, hold: 0.25)
                    events.append(.hydraLunge(head))
                    events.append(.heroHurt(damage: 1, lethal: false))
                    #if DEBUG
                    debugTally(.hydra, 1)
                    #endif
                    loseLife(count: 1)
                }
                // Out the far side: it slips round to its lair, out of sight, for the next turn.
                if head.x < -margin || head.x > width + margin || head.y > height + margin {
                    hydra.heads[i] = hydraLair(i)
                    hydra.headings[i] = 0
                    hydra.ambush[i] = .lurking
                    hydra.ambushTime[i] = 0
                    hydra.poses[i] = .idle
                    hydra.poseTimers[i] = 0
                }
            }
        }

        guard scheduling else { return }
        hydra.stepTimer -= clock
        guard hydra.stepTimer <= 0 else { return }
        let ready = (0..<3).filter { hydra.ambush[$0] == .lurking }
        guard !ready.isEmpty else {
            hydra.stepTimer = 0.1
            return
        }
        let fresh = ready.filter { $0 != hydra.lastHead }
        let pool = fresh.isEmpty ? ready : fresh
        let head = pool[min(pool.count - 1, Int(rng.range(0...0.999) * Double(pool.count)))]
        beginWarning(&hydra, head: head, phase: phase)
        // Angrier, the next alert can come up while the last snake is still in the air.
        hydra.stepTimer = [1.45, 1.15, 0.9][min(2, phase - 1)] * bossTempo
    }

    private func strike(_ hydra: inout HydraState, head: Int, hold: Double = 0.32) {
        hydra.poses[head] = .strike
        hydra.poseTimers[head] = hold
    }

    /// Where a charge ends: right through the hero, all the way down at their feet.
    private func chargeTarget(for boss: Enemy) -> CGPoint {
        CGPoint(x: min(max(heroX, boss.radius), arenaSize.width - boss.radius), y: heroY)
    }

    private func updateBossCharge(_ boss: inout Enemy, dt: Double) {
        guard var charge = boss.charge else { return }
        charge.time += dt
        let tempo = bossTempo
        switch charge.stage {
        case .windup:
            // Rears back while tracking the hero; the aim locks in for the last moment.
            let duration = BossCharge.windup * tempo
            let p = CGFloat(min(1, charge.time / duration))
            boss.position = CGPoint(x: charge.from.x, y: charge.from.y - 16 * p)
            if charge.time < duration * 0.8 { charge.target = chargeTarget(for: boss) }
            if charge.time >= duration {
                charge.stage = .dash
                charge.time = 0
                charge.from = boss.position
                charge.connected = false
            }
        case .dash:
            let p = CGFloat(min(1, charge.time / BossCharge.dash))
            let eased = p * p
            boss.position = CGPoint(x: charge.from.x + (charge.target.x - charge.from.x) * eased,
                                    y: charge.from.y + (charge.target.y - charge.from.y) * eased)
            if !charge.connected, heroInvulnerability <= 0,
               distance(boss.position, heroPosition) < Self.heroRadius + boss.radius * 0.75 {
                charge.connected = true
                heroInvulnerability = 1.5
                events.append(.heroHurt(damage: 1, lethal: false))
                #if DEBUG
                debugTally(.bossCharge, 1)
                #endif
                loseLife(count: 1)
            }
            if p >= 1 {
                charge.done += 1
                charge.time = 0
                charge.from = boss.position
                events.append(.bossSlam(boss.position))
                if charge.done >= BossCharge.count {
                    charge.stage = .home
                    charge.target = CGPoint(x: arenaSize.width / 2, y: boss.holdY)
                } else {
                    // Bounces off to the other side, so the next charge comes in from a new angle.
                    charge.stage = .rebound
                    let fromLeft = boss.position.x > arenaSize.width / 2
                    let side = fromLeft ? rng.range(0.12...0.3) : rng.range(0.7...0.88)
                    charge.target = CGPoint(x: arenaSize.width * CGFloat(side),
                                            y: arenaSize.height * CGFloat(rng.range(0.16...0.42)))
                }
            }
        case .rebound, .home:
            let duration = charge.stage == .home ? BossCharge.home : BossCharge.rebound
            let p = CGFloat(min(1, charge.time / duration))
            let eased = 1 - (1 - p) * (1 - p)
            boss.position = CGPoint(x: charge.from.x + (charge.target.x - charge.from.x) * eased,
                                    y: charge.from.y + (charge.target.y - charge.from.y) * eased)
            if p >= 1 {
                if charge.stage == .home {
                    boss.charge = nil
                    boss.rampageTimer = 7 * tempo
                    boss.attackTimer = 1.2
                    boss.summonTimer = 0.6
                    return
                }
                charge.stage = .windup
                charge.time = 0
                charge.from = boss.position
                charge.target = chargeTarget(for: boss)
                events.append(.bossCharge(boss.position))
            }
        }
        boss.charge = charge
    }

    private func tickStatus(_ enemy: inout Enemy, dt: Double) {
        var dot = 0.0
        if enemy.status.burnTime > 0 {
            enemy.status.burnTime -= dt
            dot += enemy.status.burnDPS * dt
            enemy.dotType = .fire
        }
        if enemy.status.poisonTime > 0 {
            enemy.status.poisonTime -= dt
            dot += enemy.status.poisonDPS * Double(enemy.status.poisonStacks) * dt
            if enemy.status.burnTime <= 0 { enemy.dotType = .poison }
            if enemy.status.poisonTime <= 0 { enemy.status.poisonStacks = 0 }
        }
        enemy.status.slowTime = max(0, enemy.status.slowTime - dt)
        enemy.status.freezeTime = max(0, enemy.status.freezeTime - dt)
        switch enemy.affix {
        case .regen:
            if enemy.regenPause > 0 {
                enemy.regenPause -= dt
            } else if enemy.health > 0 {
                #if DEBUG
                debugFlow.noteHeal(enemy, amount: min(enemy.maxHealth - enemy.health, enemy.maxHealth * 0.05 * dt), wave: wave)
                #endif
                enemy.health = min(enemy.maxHealth, enemy.health + enemy.maxHealth * 0.05 * dt)
            }
        case .shield:
            enemy.shieldAngle += 2.4 * dt
        case .reflect, nil:
            break
        }
        if dot > 0 {
            #if DEBUG
            debugFlow.noteDamage(enemy, amount: dot, source: "dot", wave: wave)
            #endif
            enemy.health -= dot
            enemy.dotBuffer += dot
            stats.damageDealt += dot
        }
        enemy.dotTick += dt
        if enemy.dotTick >= 0.45 {
            enemy.dotTick = 0
            if enemy.dotBuffer >= 0.5 {
                events.append(.dot(position: enemy.position, damage: enemy.dotBuffer, type: enemy.dotType))
            }
            enemy.dotBuffer = 0
        }
    }

    // MARK: Bullets

    /// Picks a shot type for the current threat. Armored and heavy shots fade in from a tiny
    /// share past their debut level and grow with every level after; lethal ones only appear
    /// past `lethalScoreThreshold`.
    private func rollBulletKind(allowLethal: Bool) -> BulletKind {
        let roll = rng.range(0...1.0)
        var threshold = 0.0
        if allowLethal, score >= Self.lethalScoreThreshold {
            threshold += min(0.1, 0.025 + 0.01 * Double(score - Self.lethalScoreThreshold) / 100_000)
            if roll < threshold { return .lethal }
        }
        threshold += min(0.22, max(0, 0.015 * (threat - BulletKind.heavyDebut)))
        if roll < threshold { return .heavy }
        threshold += min(0.3, max(0, 0.02 * (threat - BulletKind.armoredDebut)))
        if roll < threshold { return .armored }
        return .standard
    }

    private func fireBullet(from origin: CGPoint, angle: CGFloat, speed: CGFloat, kind: BulletKind, art: String, trick: ShotTrick = .none) {
        guard bullets.count < Self.maxBullets, bossEntranceElapsed == nil else { return }
        if let intro = kind.introSubtitle, introducedShots.insert(kind).inserted {
            showBanner(title: "NOVO TIRO", subtitle: intro, style: .boss, duration: 2.6)
        }
        // Tricks ride on standard shots only; the tougher kinds keep their plain, readable rules.
        let trick = kind == .standard ? trick : .none
        let tier = trickTier
        if trick != .none { announce(trick, tier: tier) }
        let speed = speed * kind.speedScale
        let launch: CGFloat = switch trick {
        case .fuse: 0.7
        case .surge: 0.45
        case .lunge: 0.35
        default: 1
        }
        let cruise: CGFloat = switch trick {
        case .surge: speed * (1.1 + 0.2 * CGFloat(tier))
        case .lunge: speed * (0.85 + 0.15 * CGFloat(tier))
        default: 0
        }
        bullets.append(Bullet(
            id: makeID(),
            kind: kind,
            position: origin,
            velocity: CGVector(dx: cos(angle) * speed * launch, dy: sin(angle) * speed * launch),
            radius: trick == .shatter || trick == .fuse ? Self.trickRadius : kind.radius,
            health: kind.health,
            art: kind == .standard ? art : kind.art,
            trick: trick,
            tier: tier,
            cruise: cruise,
            fromBoss: firingBoss
        ))
        #if DEBUG
        debugShots.noteFired(boss: firingBoss)
        #endif
    }

    private static let trickRadius: CGFloat = 9
    private static let shardRadius: CGFloat = 4.5

    /// Introduces each trick the first time it fires, and calls out every new tier once.
    private func announce(_ trick: ShotTrick, tier: Int) {
        if tier > announcedTier {
            announcedTier = tier
            showBanner(title: "TIROS EVOLUÍRAM", subtitle: tier == 3 ? "NÍVEL MÁXIMO" : "MAIS ESTILHAÇOS, MAIS CURVAS", style: .boss, duration: 2.6)
        } else if let intro = trick.introSubtitle, introducedTricks.insert(intro).inserted {
            showBanner(title: "NOVO TIRO", subtitle: intro, style: .boss, duration: 2.6)
        }
    }

    /// Plain standard shots spawned from a trick shot: shards, forks and mortar rings.
    private func fragments(of bullet: Bullet, angles: [CGFloat], speed: CGFloat, radius: CGFloat, ballID: Int? = nil) -> [Bullet] {
        #if DEBUG
        for _ in angles { debugShots.noteFired(boss: bullet.fromBoss) }
        #endif
        return angles.map { angle in
            Bullet(
                id: makeID(),
                kind: .standard,
                position: bullet.position,
                velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed),
                radius: radius,
                health: 1,
                art: bullet.art,
                lastBallID: ballID,
                fromBoss: bullet.fromBoss
            )
        }
    }

    private func fan(_ count: Int, around angle: CGFloat, spread: CGFloat) -> [CGFloat] {
        let mid = CGFloat(count - 1) / 2
        return (0..<count).map { angle + (CGFloat($0) - mid) * spread }
    }

    /// A broken shatter shot bursts into shards fanned around its flight path, a little faster
    /// than the original. The ball that broke it can't swat them on the same pass.
    private func shatter(_ bullet: Bullet, by ballID: Int) {
        let heading = atan2(bullet.velocity.dy, bullet.velocity.dx)
        let speed = hypot(bullet.velocity.dx, bullet.velocity.dy) * 1.15
        let shards = fragments(of: bullet, angles: fan(2 + bullet.tier, around: heading, spread: 0.4),
                               speed: speed, radius: Self.shardRadius, ballID: ballID)
        bullets += shards.prefix(max(0, Self.maxBullets - bullets.count))
    }

    /// Runs a trick shot's timed behavior. Returns what it turns into when it detonates or
    /// forks (the shot itself is then removed), or nil while it keeps flying.
    private func advanceTrick(_ bullet: inout Bullet, dt: Double) -> [Bullet]? {
        bullet.age += dt
        let tier = CGFloat(bullet.tier)
        let speed = hypot(bullet.velocity.dx, bullet.velocity.dy)
        let heading = atan2(bullet.velocity.dy, bullet.velocity.dx)
        switch bullet.trick {
        case .none, .shatter:
            return nil
        case .fork:
            guard bullet.age >= 0.5 else { return nil }
            return fragments(of: bullet, angles: fan(bullet.tier + 1, around: heading, spread: 0.32),
                             speed: speed, radius: bullet.kind.radius)
        case .fuse:
            guard bullet.age >= ShotTrick.fuseTime else { return nil }
            let count = 4 + 2 * bullet.tier
            let offset = rng.range(0...1.0)
            let ring = (0..<count).map { CGFloat(offset) + .pi * 2 * CGFloat($0) / CGFloat(count) }
            return fragments(of: bullet, angles: ring, speed: 120 * bulletSpeedScale, radius: Self.shardRadius)
        case .homing:
            // Lets go once it's close, so a late sidestep still works.
            let target = atan2(heroY - bullet.position.y, heroX - bullet.position.x)
            guard bullet.age < 0.8 + 0.4 * Double(tier),
                  distance(bullet.position, heroPosition) > 140 else { return nil }
            let turn = remainder(target - heading, 2 * .pi)
            let step = min(abs(turn), (0.9 + 0.4 * tier) * CGFloat(dt))
            let angle = heading + (turn < 0 ? -step : step)
            bullet.velocity = CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed)
        case .surge:
            guard speed < bullet.cruise else { return nil }
            let boost = min(bullet.cruise / speed, 1 + 1.6 * CGFloat(dt))
            bullet.velocity.dx *= boost
            bullet.velocity.dy *= boost
        case .lunge:
            guard bullet.age >= 0.9 else {
                bullet.velocity.dx *= 1 - 1.5 * CGFloat(dt)
                bullet.velocity.dy *= 1 - 1.5 * CGFloat(dt)
                return nil
            }
            let angle = atan2(heroY - bullet.position.y, heroX - bullet.position.x)
            bullet.velocity = CGVector(dx: cos(angle) * bullet.cruise, dy: sin(angle) * bullet.cruise)
            bullet.trick = .none
        }
        return nil
    }

    /// One shot type per volley so a spread reads as a single threat. A lethal volley collapses
    /// to a single slow shot: it should be dodgeable, never a wall.
    private func fireAimed(from origin: CGPoint, speed: CGFloat, spread: CGFloat, count: Int, art: String, trick: ShotTrick = .none, angle: CGFloat? = nil) {
        let kind = rollBulletKind(allowLethal: true)
        let count = kind == .lethal ? 1 : count
        let base = angle ?? atan2(heroY - origin.y, heroX - origin.x)
        let mid = CGFloat(count - 1) / 2
        for i in 0..<count {
            fireBullet(from: origin, angle: base + (CGFloat(i) - mid) * spread, speed: speed, kind: kind, art: art, trick: trick)
        }
    }

    /// Rings mix shot types bullet by bullet, but never carry lethal shots.
    private func fireRing(from origin: CGPoint, count: Int, speed: CGFloat, offset: Double, art: String, trick: ShotTrick = .none) {
        for i in 0..<count {
            let angle = CGFloat(offset) + CGFloat.pi * 2 * CGFloat(i) / CGFloat(count)
            fireBullet(from: origin, angle: angle, speed: speed, kind: rollBulletKind(allowLethal: false), art: art, trick: trick)
        }
    }

    private func updateBullets(_ dt: Double) {
        let hero = heroPosition
        var damage = 0
        var lethal = false
        let bounds = CGRect(x: -20, y: -40, width: arenaSize.width + 40, height: arenaSize.height + 60)
        bullets.removeAll { !bounds.contains($0.position) || ($0.frozenUntil.map { $0 <= time } ?? false) }
        var spawned: [Bullet] = []
        let frozenSpots = bullets.filter { $0.frozenUntil != nil }.map { ($0.id, $0.position, $0.radius) }
        var thawed: Set<Int> = []
        for index in bullets.indices.reversed() {
            // Frozen shots hang in the air as a shield block.
            if bullets[index].frozenUntil != nil { continue }
            if bullets[index].trick != .none, let pieces = advanceTrick(&bullets[index], dt: dt) {
                events.append(.shotBurst(bullets[index].position, ring: bullets[index].trick == .fuse))
                bullets.remove(at: index)
                spawned += pieces
                continue
            }
            if bullets[index].kind == .sword { steerSword(&bullets[index], dt: dt, hero: hero) }
            bullets[index].position.x += bullets[index].velocity.dx * CGFloat(dt)
            bullets[index].position.y += bullets[index].velocity.dy * CGFloat(dt)
            let bullet = bullets[index]
            // An ice block soaks one shot and breaks with it.
            if !frozenSpots.isEmpty,
               let block = frozenSpots.first(where: { !thawed.contains($0.0) && distance($0.1, bullet.position) < $0.2 + bullet.radius }) {
                thawed.insert(block.0)
                events.append(.bulletBlocked(bullet.position))
                bullets.remove(at: index)
                continue
            }
            // The Muralha barrier stops anything coming down at the hero.
            if barrierTimer > 0, bullet.velocity.dy > 0, bullet.position.y >= barrierY, bullet.position.y < barrierY + 26 {
                events.append(.barrierBlock(bullet.position))
                bullets.remove(at: index)
                continue
            }
            if distance(bullet.position, hero) < Self.heroRadius + bullet.radius {
                bullets.remove(at: index)
                #if DEBUG
                debugShots.noteHeroContact(bullet)
                #endif
                // Espelho: the shot comes back as a ball hunting the horde.
                if mirrorTimer > 0 {
                    events.append(.mirrorReflect(bullet.position))
                    queueHomingBall(at: bullet.position)
                    continue
                }
                guard heroInvulnerability <= 0 else { continue }
                if bullet.kind == .lethal {
                    lethal = true
                } else {
                    damage = max(damage, bullet.kind.damage)
                }
                continue
            }
            // A sword that misses buries itself in the ground, ready to be stolen by a ball.
            if bullet.kind == .sword, bullet.age > Self.swordHover, bullet.position.y > heroY + 6 {
                bullets.remove(at: index)
                let spot = CGPoint(x: min(max(bullet.position.x, 24), arenaSize.width - 24), y: heroY - 20)
                stuckSwords.append(StuckSword(id: makeID(), position: spot, timeLeft: Self.swordStuckDuration))
                events.append(.swordStuck(spot))
            }
        }
        if !thawed.isEmpty { bullets.removeAll { thawed.contains($0.id) } }
        bullets += spawned.prefix(max(0, Self.maxBullets - bullets.count))
        if lethal || damage > 0 {
            let lost = lethal ? lives : min(damage, lives)
            heroInvulnerability = 1.5
            events.append(.heroHurt(damage: lost, lethal: lethal))
            #if DEBUG
            debugTally(lethal ? .lethalShot : .bullet, lost)
            #endif
            loseLife(count: lost)
        }
    }

    private func loseLife(count: Int) {
        // Boss test god mode: hits still flash, but nothing is ever lost.
        guard Self.bossTest == nil else { return }
        lives = max(0, lives - count)
        combo = 0
        comboTimer = 0
        if count > 0, heroInvulnerability <= 0 {
            heroInvulnerability = 0.6
        }
        if count > 0 {
            // Getting hurt eases the next spawns off right away.
            hurtThisWave = true
            edge = max(Self.edgeRange.lowerBound, edge - 0.6 * Double(min(count, 3)))
        }
    }

    // MARK: Balls

    private func updateLaunching(_ dt: Double) {
        launchTimer -= dt
        // One pass over the field, no arrays (this runs every frame): whether anything is in
        // view, the tapped target if it still is, and the lowest enemy in the hero's lane (the
        // first one on a tie, as `max(by:)` picked it).
        var anyVisible = false
        var manualIndex: Int?
        var laneIndex: Int?
        for i in enemies.indices where enemies[i].position.y + enemies[i].radius > 0 && isHittable(enemies[i]) {
            anyVisible = true
            if manualIndex == nil, let id = manualTargetID, enemies[i].id == id { manualIndex = i }
            if isInLane(enemies[i]), laneIndex.map({ enemies[$0].position.y < enemies[i].position.y }) ?? true {
                laneIndex = i
            }
        }
        if let point = manualAimPoint {
            aimTargetID = nil
            aimAngle = atan2(point.y - heroY, point.x - heroX)
            guard launchTimer <= 0, !ammo.isEmpty, anyVisible else { return }
            fireNext(angle: aimAngle)
            return
        }
        if manualIndex == nil { manualTargetID = nil }
        // Auto-aim only covers the hero's own lane: to hit the rest, move or tap.
        let targetIndex = manualIndex ?? laneIndex
        updateMoveHint(dt, laneEmpty: targetIndex == nil && anyVisible)
        guard let targetIndex else {
            aimTargetID = nil
            aimAngle = -.pi / 2
            guard launchTimer <= 0, !ammo.isEmpty, anyVisible else { return }
            fireNext(angle: aimAngle + rng.range(-0.04...0.04))
            return
        }
        let target = enemies[targetIndex]
        aimTargetID = target.id
        let dx = target.position.x - heroX
        let dy = min(target.position.y - heroY, -40)
        aimAngle = atan2(dy, dx)
        guard launchTimer <= 0, !ammo.isEmpty else { return }
        fireNext(angle: aimAngle + rng.range(-0.04...0.04))
    }

    /// Launches the next ball in the queue. Eco doubles every Nth launch with a temporary twin.
    private func fireNext(angle: CGFloat) {
        launchTimer = currentLaunchInterval
        let type = ammo.removeFirst()
        ammoCount = ammo.count
        launch(type: type, angle: angle)
        launchCount += 1
        if mods.echoEvery > 0, launchCount % mods.echoEvery == 0 {
            launch(type: type, angle: angle + 0.14, temporary: true)
            events.append(.echoShot(CGPoint(x: heroX, y: heroY - 18)))
        }
    }

    /// A narrow column above the hero that widens a little with distance.
    private func isInLane(_ enemy: Enemy) -> Bool {
        let reach = enemy.radius + Self.autoAimLane + 0.06 * max(0, heroY - enemy.position.y)
        return abs(enemy.position.x - heroX) <= reach
    }

    private func launch(type: BallType, angle rawAngle: CGFloat, temporary: Bool = false) {
        let traits = type.traits(level: ballLevels[type] ?? 1)
        // Keep launches pointing upward even when the target is level with the hero.
        let angle = min(max(rawAngle, -.pi + 0.22), -0.22)
        let speed = mods.ballSpeed * CGFloat(traits.speed)
        var ball = Ball(
            id: makeID(),
            type: type,
            position: CGPoint(x: heroX, y: heroY - 18),
            velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed),
            pierceLeft: traits.pierce + mods.pierce
        )
        ball.isTemporary = temporary
        balls.append(ball)
        events.append(.ballLaunched(type: type, origin: ball.position, angle: angle))
    }

    private func updateBalls(_ dt: Double) {
        var returned: [Int] = []
        for index in balls.indices {
            var ball = balls[index]
            ball.age += dt
            ball.immunities.removeAll { $0.until <= time }
            let traits = ball.type.traits(level: ballLevels[ball.type] ?? 1)
            // A stuck mine rides its enemy (or holds its spot) until the fuse runs out.
            if ball.mineTimer != nil {
                updateMine(&ball, traits: traits, dt: dt)
                balls[index] = ball
                continue
            }
            if ball.homing { steerHoming(&ball, dt: dt) }
            if traits.magnetRadius > 0 { pullShots(toward: ball, traits: traits, dt: dt) }
            let speed = hypot(ball.velocity.dx, ball.velocity.dy)
            let steps = max(1, Int(ceil(speed * CGFloat(dt) / 9)))
            let stepDT = CGFloat(dt) / CGFloat(steps)
            var didReturn = false

            for _ in 0..<steps {
                ball.position.x += ball.velocity.dx * stepDT
                ball.position.y += ball.velocity.dy * stepDT

                // Walls: left, right and top reflect. The bottom (hero line) returns the ball.
                if ball.position.x < ball.radius {
                    ball.position.x = ball.radius
                    ball.velocity.dx = abs(ball.velocity.dx)
                    ricochet(&ball)
                } else if ball.position.x > arenaSize.width - ball.radius {
                    ball.position.x = arenaSize.width - ball.radius
                    ball.velocity.dx = -abs(ball.velocity.dx)
                    ricochet(&ball)
                }
                if ball.position.y < ball.radius {
                    ball.position.y = ball.radius
                    ball.velocity.dy = abs(ball.velocity.dy)
                    ball.pierceLeft = max(ball.pierceLeft, ball.type.traits(level: ballLevels[ball.type] ?? 1).pierce + mods.pierce)
                    ricochet(&ball)
                }

                if !strikeCannons(&ball) {
                    collideWithEnemies(&ball)
                }
                if ball.mineTimer != nil { break }
                if !stuckSwords.isEmpty { stealSword(with: &ball) }

                // Balls swat only the shots meant to be shot down (`Bullet.swattable`); the rest,
                // boss shots above all, fly straight through them.
                if !bullets.isEmpty {
                    let magnetic = traits.magnetRadius > 0
                    for b in bullets.indices.reversed() {
                        let bullet = bullets[b]
                        guard bullet.frozenUntil == nil, bullet.lastBallID != ball.id,
                              bullet.swattable(magnetic: magnetic) else { continue }
                        let reach = ball.radius + bullet.radius - 1
                        guard abs(bullet.position.x - ball.position.x) < reach,
                              abs(bullet.position.y - ball.position.y) < reach else { continue }
                        events.append(.bulletBlocked(bullet.position))
                        if mods.swatCharge > 0 { gainPulseEnergy(mods.swatCharge) }
                        if bullet.health > 1 {
                            bullets[b].health -= 1
                            bullets[b].lastBallID = ball.id
                        } else {
                            #if DEBUG
                            debugShots.noteSwatted(bullet)
                            #endif
                            bullets.remove(at: b)
                            if bullet.trick == .shatter { shatter(bullet, by: ball.id) }
                            // Contra-golpe Nv 3: some swatted shots come back as balls.
                            if mods.swatReturns, rng.chance(0.4) { queueHomingBall(at: bullet.position) }
                        }
                    }
                }

                // A heated ball falling onto the hero burns them, then is caught as usual.
                if ball.isHot, ball.velocity.dy > 0,
                   distance(ball.position, heroPosition) < Self.heroRadius + ball.radius {
                    if heroInvulnerability <= 0 {
                        heroInvulnerability = 1.5
                        events.append(.heroHurt(damage: 1, lethal: false))
                        #if DEBUG
                        debugTally(.hotBall, 1)
                        #endif
                        loseLife(count: 1)
                    }
                    didReturn = true
                    break
                }

                if ball.velocity.dy > 0, ball.position.y + ball.radius >= floorY {
                    didReturn = true
                    break
                }
            }

            enforceMinimumVertical(&ball)
            if didReturn || ball.age > 14 || ball.position.y > arenaSize.height + 30 {
                returned.append(ball.id)
                if !ball.isTemporary {
                    ammo.append(ball.type)
                    #if DEBUG
                    debugAmmo.noteReturn(age: ball.age, wave: wave, timedOut: !didReturn)
                    #endif
                }
            }
            balls[index] = ball
        }
        if !returned.isEmpty {
            balls.removeAll { returned.contains($0.id) }
            ammoCount = ammo.count
        }
    }

    private func ricochet(_ ball: inout Ball) {
        ball.wallBounces += 1
        events.append(.wallBounce(ball.position, bounces: ball.wallBounces))
        let traits = ball.type.traits(level: ballLevels[ball.type] ?? 1)
        if mods.sharpCrit > 0 { ball.sharpStacks = min(8, ball.sharpStacks + 1) }
        // Elástico shrinks back on a wall.
        if ball.growth > 0 {
            ball.growth = 0
            ball.radius = ball.isTemporary ? 6 : 7
        }
        // Mina sticks to the wall it touches.
        if traits.mineFuse > 0, !ball.mineSpent {
            ball.mineTimer = traits.mineFuse
            ball.stuckEnemyID = nil
            ball.velocity = .zero
            events.append(.mineStuck(ball.position))
            return
        }
        // Prisma splits on a wall into temporary copies fanning out.
        if traits.splitCount > 0, ball.generation < traits.splitGenerations {
            ball.generation += 1
            let speed = hypot(ball.velocity.dx, ball.velocity.dy)
            let heading = atan2(ball.velocity.dy, ball.velocity.dx)
            for i in 0..<traits.splitCount {
                guard balls.count + spawnedBalls.count < Self.maxBalls else { break }
                let step = CGFloat(i / 2 + 1) * 0.32 * (i.isMultiple(of: 2) ? 1 : -1)
                var copy = Ball(
                    id: makeID(),
                    type: ball.type,
                    position: ball.position,
                    velocity: CGVector(dx: cos(heading + step) * speed, dy: sin(heading + step) * speed),
                    pierceLeft: ball.pierceLeft
                )
                copy.isTemporary = true
                copy.radius = 6
                copy.generation = ball.generation
                copy.wallBounces = ball.wallBounces
                spawnedBalls.append(copy)
            }
            events.append(.prismSplit(ball.position, type: ball.type))
        }
        // Only the player's own balls heat, once per flight (first ricochet), and only while the
        // screen holds fewer than `maxHotBalls`. Temporary copies (Prisma, Eco, Laser, homing)
        // never heat: they multiply into dozens and would turn the arena red.
        guard !ball.isHot, !ball.isTemporary, ball.wallBounces == 1, bossEntranceElapsed == nil,
              balls.count(where: \.isHot) < maxHotBalls,
              rng.chance(ricochetHeatChance) else { return }
        ball.isHot = true
        events.append(.ballHeated(ball.position))
        if !hotBallsAnnounced {
            hotBallsAnnounced = true
            showBanner(title: "RICOCHETE EM BRASA", subtitle: "Saia da marca vermelha no chão!", style: .boss, duration: 2.6)
        }
    }

    private func enforceMinimumVertical(_ ball: inout Ball) {
        let speed = hypot(ball.velocity.dx, ball.velocity.dy)
        guard speed > 0 else { return }
        let minimum = speed * 0.22
        if abs(ball.velocity.dy) < minimum {
            let sign: CGFloat = ball.velocity.dy >= 0 ? 1 : -1
            ball.velocity.dy = minimum * sign
            let dx = sqrt(max(0, speed * speed - minimum * minimum))
            ball.velocity.dx = ball.velocity.dx >= 0 ? dx : -dx
        }
    }

    /// Stuck mine: follows its enemy, then blows and drops back toward the hero.
    private func updateMine(_ ball: inout Ball, traits: BallTraits, dt: Double) {
        if let id = ball.stuckEnemyID {
            if let enemy = enemies.first(where: { $0.id == id && $0.isAlive }) {
                ball.position = CGPoint(x: enemy.position.x + ball.stuckOffset.dx, y: enemy.position.y + ball.stuckOffset.dy)
            } else {
                ball.stuckEnemyID = nil
            }
        }
        ball.mineTimer = (ball.mineTimer ?? 0) - dt
        guard (ball.mineTimer ?? 0) <= 0 else { return }
        ball.mineTimer = nil
        ball.stuckEnemyID = nil
        ball.mineSpent = true
        let damage = baseDamage * mods.damage * traits.aoeDamage
        for i in enemies.indices where isHittable(enemies[i]) {
            guard distance(enemies[i].position, ball.position) < traits.aoeRadius + enemies[i].radius else { continue }
            damageEnemy(at: i, amount: damage, type: ball.type)
            events.append(.hit(enemyID: enemies[i].id, position: enemies[i].position, damage: damage, critical: false, type: ball.type, combo: combo))
        }
        events.append(.explosion(position: ball.position, radius: traits.aoeRadius, type: ball.type))
        // Drop back to the hero to be caught.
        let speed = mods.ballSpeed * 0.8
        let angle = atan2(heroY - ball.position.y, heroX - ball.position.x)
        ball.velocity = CGVector(dx: cos(angle) * speed, dy: max(speed * 0.4, sin(angle) * speed))
    }

    /// Reflected and counter-strike balls bend toward the nearest enemy.
    private func steerHoming(_ ball: inout Ball, dt: Double) {
        // The nearest enemy it hasn't just hit (the first one on a tie, as `min(by:)` picked
        // it), found in one pass: this runs per homing ball per frame.
        var nearest: (index: Int, distance: CGFloat)?
        for i in enemies.indices where enemies[i].isAlive && enemies[i].position.y + enemies[i].radius > 0 {
            let id = enemies[i].id
            guard !ball.immunities.contains(where: { $0.id == id }) else { continue }
            let d = distance(enemies[i].position, ball.position)
            if nearest.map({ d < $0.distance }) ?? true { nearest = (i, d) }
        }
        guard let nearest else { return }
        let target = enemies[nearest.index]
        let speed = hypot(ball.velocity.dx, ball.velocity.dy)
        let current = atan2(ball.velocity.dy, ball.velocity.dx)
        let wanted = atan2(target.position.y - ball.position.y, target.position.x - ball.position.x)
        let turn = CGFloat(remainder(Double(wanted - current), 2 * .pi))
        let step = max(-1, min(1, turn)) * CGFloat(min(1, 6 * dt))
        let heading = current + step
        ball.velocity = CGVector(dx: cos(heading) * speed, dy: sin(heading) * speed)
    }

    /// Magnético pulls nearby enemy shots into its path; Campo Criogênico freezes them in the air.
    private func pullShots(toward ball: Ball, traits: BallTraits, dt: Double) {
        // Boss shots don't bend to the magnet: it would be a way to cancel them.
        for b in bullets.indices where bullets[b].frozenUntil == nil && !bullets[b].fromBoss && bullets[b].kind != .lethal && bullets[b].kind != .sword {
            let d = distance(bullets[b].position, ball.position)
            guard d < traits.magnetRadius, d > 1 else { continue }
            if traits.freezesShots {
                bullets[b].frozenUntil = time + 3
                bullets[b].velocity = .zero
                bullets[b].trick = .none
                events.append(.bulletFrozen(bullets[b].position))
                continue
            }
            let speed = max(120, hypot(bullets[b].velocity.dx, bullets[b].velocity.dy))
            let wanted = CGVector(dx: (ball.position.x - bullets[b].position.x) / d * speed,
                                  dy: (ball.position.y - bullets[b].position.y) / d * speed)
            let blend = CGFloat(min(1, 7 * dt))
            bullets[b].velocity.dx += (wanted.dx - bullets[b].velocity.dx) * blend
            bullets[b].velocity.dy += (wanted.dy - bullets[b].velocity.dy) * blend
        }
    }

    /// A ball touching a buried Seraph sword takes it: double damage and extra pierce for a while.
    private func stealSword(with ball: inout Ball) {
        guard let s = stuckSwords.firstIndex(where: { distance($0.position, ball.position) < Self.stuckSwordRadius + ball.radius }) else { return }
        let sword = stuckSwords.remove(at: s)
        ball.swordUntil = time + Self.swordBallDuration
        ball.pierceLeft += 3
        events.append(.swordStolen(sword.position))
    }

    private func updateStuckSwords(_ dt: Double) {
        guard !stuckSwords.isEmpty else { return }
        for i in stuckSwords.indices { stuckSwords[i].timeLeft -= dt }
        stuckSwords.removeAll { $0.timeLeft <= 0 }
    }

    /// Gravitacional/Supernova: a short-lived well where the ball struck. Nearby wells merge.
    private func openVortex(at point: CGPoint, traits: BallTraits, type: BallType) {
        if let i = vortices.firstIndex(where: { !$0.isUltimate && distance($0.position, point) < traits.vortexRadius * 0.5 }) {
            vortices[i].timeLeft = max(vortices[i].timeLeft, traits.vortexDuration * 0.6)
            return
        }
        guard vortices.count < 6 else { return }
        vortices.append(Vortex(
            id: makeID(), position: point, radius: traits.vortexRadius, timeLeft: traits.vortexDuration,
            duration: traits.vortexDuration, pull: 120, dps: baseDamage * mods.damage * 0.3,
            blastRadius: traits.vortexBlastRadius, blastDamage: baseDamage * mods.damage * traits.vortexBlastDamage,
            type: type
        ))
        events.append(.vortexOpened(point, radius: traits.vortexRadius, ultimate: false))
    }

    private func updateVortices(_ dt: Double) {
        guard !vortices.isEmpty else { return }
        var collapsed: [Vortex] = []
        for v in vortices.indices {
            vortices[v].timeLeft -= dt
            let vortex = vortices[v]
            for i in enemies.indices where enemies[i].isAlive {
                let d = distance(enemies[i].position, vortex.position)
                guard d < vortex.radius + enemies[i].radius else { continue }
                // Bosses are too heavy to drag, but they still take the damage.
                if enemies[i].kind != .boss, d > 4 {
                    let strength = vortex.pull * (1 - 0.5 * d / vortex.radius) * CGFloat(dt)
                    let step = min(d - 2, strength)
                    enemies[i].position.x += (vortex.position.x - enemies[i].position.x) / d * step
                    enemies[i].position.y += (vortex.position.y - enemies[i].position.y) / d * step
                }
                if vortex.dps > 0 { damageEnemy(at: i, amount: vortex.dps * dt, type: vortex.type) }
            }
            if vortex.eatsBullets {
                bullets.removeAll { bullet in
                    let d = distance(bullet.position, vortex.position)
                    return d < 26 || (d < vortex.radius && bullet.kind != .lethal && d < 60)
                }
                for b in bullets.indices {
                    let d = distance(bullets[b].position, vortex.position)
                    guard d < vortex.radius, d > 1 else { continue }
                    let speed = max(140, hypot(bullets[b].velocity.dx, bullets[b].velocity.dy))
                    bullets[b].velocity = CGVector(dx: (vortex.position.x - bullets[b].position.x) / d * speed,
                                                   dy: (vortex.position.y - bullets[b].position.y) / d * speed)
                }
            }
            if vortex.timeLeft <= 0 { collapsed.append(vortex) }
        }
        guard !collapsed.isEmpty else { return }
        vortices.removeAll { $0.timeLeft <= 0 }
        for vortex in collapsed {
            if vortex.blastDamage > 0 {
                for i in enemies.indices where isHittable(enemies[i]) {
                    guard distance(enemies[i].position, vortex.position) < vortex.blastRadius + enemies[i].radius else { continue }
                    damageEnemy(at: i, amount: vortex.blastDamage, type: vortex.type)
                    events.append(.hit(enemyID: enemies[i].id, position: enemies[i].position, damage: vortex.blastDamage, critical: vortex.isUltimate, type: vortex.type, combo: combo))
                }
            }
            events.append(.vortexCollapsed(vortex.position, radius: max(vortex.radius, vortex.blastRadius), ultimate: vortex.isUltimate))
        }
    }

    private func collideWithEnemies(_ ball: inout Ball) {
        for index in enemies.indices {
            // Broad phase on the stored fields before copying the whole enemy: this runs for
            // every ball against every enemy each step, and almost every pair is far apart. It is
            // the same box test the body check below starts with (the Hydra's heads sit away from
            // its body, so it always goes through).
            if enemies[index].hydra == nil {
                let reach = ball.radius + enemies[index].radius
                if abs(ball.position.x - enemies[index].position.x) >= reach
                    || abs(ball.position.y - enemies[index].position.y) >= reach { continue }
            }
            let enemy = enemies[index]
            // The entering boss is out of reach: balls fly through it.
            guard isHittable(enemy) else { continue }
            // A split Hydra is hit on its three heads instead of one body: the nest is gone until
            // they knot back up.
            let hydra = enemy.hydra.flatMap { $0.exposesHeads ? $0 : nil }
            let parts = hydra == nil ? 1 : 3
            for part in 0..<parts {
                let center: CGPoint
                let radius: CGFloat
                if let hydra {
                    center = hydra.heads[part]
                    radius = HydraState.headRadius
                } else {
                    center = enemy.position
                    radius = enemy.radius
                }
                let reach = ball.radius + radius
                let dx = ball.position.x - center.x
                let dy = ball.position.y - center.y
                guard abs(dx) < reach, abs(dy) < reach else { continue }
                let dist = sqrt(dx * dx + dy * dy)
                guard dist < reach else { continue }
                if ball.immunities.contains(where: { $0.id == enemy.id }) { break }

                ball.immunities.append((enemy.id, time + 0.2))

                // Elite affixes: the rotating shield and the one-time mirror bounce the ball unharmed.
                var deflected = false
                if enemy.affix == .shield {
                    let toBall = atan2(Double(dy), Double(dx))
                    let diff = abs(remainder(toBall - enemy.shieldAngle, 2 * .pi))
                    if diff < Self.shieldArc {
                        deflected = true
                        events.append(.affixBlock(ball.position))
                    }
                } else if enemy.affix == .reflect, enemy.reflectReady {
                    enemies[index].reflectReady = false
                    deflected = true
                    events.append(.affixReflect(ball.position))
                }

                if !deflected {
                    hit(enemyIndex: index, with: ball)
                    ball.sharpStacks = 0
                    let traits = ball.type.traits(level: ballLevels[ball.type] ?? 1)
                    // Mina: sticks to its first target and counts down.
                    if traits.mineFuse > 0, !ball.mineSpent {
                        ball.mineTimer = traits.mineFuse
                        ball.stuckEnemyID = enemy.id
                        ball.stuckOffset = CGVector(dx: dx, dy: dy)
                        ball.velocity = .zero
                        events.append(.mineStuck(ball.position))
                        return
                    }
                    if ball.pierceLeft > 0 {
                        ball.pierceLeft -= 1
                        // Elástico grows with every enemy it goes through.
                        if traits.growthPerPierce > 0 {
                            ball.growth += 1
                            ball.radius = min(16, 7 * (1 + 0.15 * CGFloat(ball.growth)))
                        }
                        break
                    }
                }
                let normal = dist > 0.001
                    ? CGVector(dx: dx / dist, dy: dy / dist)
                    : CGVector(dx: 0, dy: 1)
                let dot = ball.velocity.dx * normal.dx + ball.velocity.dy * normal.dy
                if dot < 0 {
                    ball.velocity.dx -= 2 * dot * normal.dx
                    ball.velocity.dy -= 2 * dot * normal.dy
                }
                ball.position = CGPoint(
                    x: center.x + normal.dx * (reach + 0.5),
                    y: center.y + normal.dy * (reach + 0.5)
                )
                return
            }
        }
    }

    // MARK: Damage

    private func hit(enemyIndex index: Int, with ball: Ball, bonus: Double = 1) {
        let traits = ball.type.traits(level: ballLevels[ball.type] ?? 1)
        var damage = baseDamage * mods.damage * traits.damage * bonus
        damage *= 1 + mods.bankShot * Double(min(Self.bankShotMaxWalls, ball.wallBounces))
        if lives == 1 { damage *= 1 + mods.lastStand }
        if ball.isTemporary { damage *= 0.6 }
        damage *= 1 + traits.growthPerPierce * Double(ball.growth)
        if ball.swordUntil > time { damage *= 2 }
        let critical = rng.chance(mods.critChance + mods.sharpCrit * Double(ball.sharpStacks))
        if critical { damage *= mods.critMultiplier }

        let enemy = enemies[index]
        // Shielded enemies block shots coming from below (ball travelling upward).
        let shieldBlocks = enemy.kind == .shielded && ball.velocity.dy < 0 && ball.position.y > enemy.position.y
        if shieldBlocks {
            #if DEBUG
            debugFlow.noteShieldLoss(damage * (1 - Self.shieldedBlock), wave: wave)
            #endif
            damage *= Self.shieldedBlock
            shieldBypassStreak = 0
            events.append(.shieldBlock(CGPoint(x: enemy.position.x, y: enemy.position.y + enemy.radius)))
        } else if enemy.kind == .shielded {
            // Open side (from above or the flanks): full damage. The event carries the ball's
            // impact point so the scene can reward the bank shot where it actually landed.
            shieldBypassStreak += 1
            events.append(.shieldBypassed(ball.position, streak: shieldBypassStreak))
        }
        #if DEBUG
        if enemy.kind == .shielded {
            if shieldBlocks { debugShieldHits.blocked += 1 } else { debugShieldHits.open += 1 }
        }
        #endif

        damageEnemy(at: index, amount: damage, type: ball.type)
        events.append(.hit(enemyID: enemy.id, position: ball.position, damage: damage, critical: critical, type: ball.type, combo: combo))
        applyStatus(traits, to: index, sourceDamage: baseDamage * mods.damage, type: ball.type)

        let origin = enemies[index].position
        let sourceDamage = baseDamage * mods.damage

        if traits.chains > 0 {
            var from = origin
            var visited: Set<Int> = [enemy.id]
            for _ in 0..<traits.chains {
                let candidate = enemies.indices
                    .filter { isHittable(enemies[$0]) && !visited.contains(enemies[$0].id) }
                    .map { ($0, distance(enemies[$0].position, from)) }
                    .filter { $0.1 < 150 }
                    .min { $0.1 < $1.1 }
                guard let (targetIndex, _) = candidate else { break }
                let target = enemies[targetIndex]
                visited.insert(target.id)
                let chainDamage = sourceDamage * traits.chainDamage
                damageEnemy(at: targetIndex, amount: chainDamage, type: ball.type)
                applyStatus(traits, to: targetIndex, sourceDamage: sourceDamage, type: ball.type)
                events.append(.chain(from: from, to: target.position, type: ball.type))
                events.append(.hit(enemyID: target.id, position: target.position, damage: chainDamage, critical: false, type: ball.type, combo: combo))
                from = target.position
            }
        }

        if traits.vortexRadius > 0 {
            openVortex(at: origin, traits: traits, type: ball.type)
        }

        // Mines save their blast for the end of the fuse.
        if traits.aoeRadius > 0, traits.mineFuse == 0 {
            let aoeDamage = sourceDamage * traits.aoeDamage * (critical ? 1.5 : 1)
            for other in enemies.indices where enemies[other].id != enemy.id && isHittable(enemies[other]) {
                let d = distance(enemies[other].position, origin)
                guard d < traits.aoeRadius + enemies[other].radius else { continue }
                damageEnemy(at: other, amount: aoeDamage, type: ball.type)
                if traits.aoeAppliesStatus {
                    applyStatus(traits, to: other, sourceDamage: sourceDamage, type: ball.type)
                }
                events.append(.hit(enemyID: enemies[other].id, position: enemies[other].position, damage: aoeDamage, critical: false, type: ball.type, combo: combo))
            }
            events.append(.explosion(position: origin, radius: traits.aoeRadius, type: ball.type))
        }
    }

    private func applyStatus(_ traits: BallTraits, to index: Int, sourceDamage: Double, type: BallType) {
        guard isHittable(enemies[index]) else { return }
        var enemy = enemies[index]
        if traits.burnFactor > 0 {
            enemy.status.burnDPS = max(enemy.status.isBurning ? enemy.status.burnDPS : 0, sourceDamage * traits.burnFactor)
            enemy.status.burnTime = max(enemy.status.burnTime, traits.burnDuration)
        }
        if traits.slow > 0 {
            enemy.status.slow = max(enemy.status.isSlowed ? enemy.status.slow : 0, min(0.85, traits.slow + mods.chill * 0.5))
            enemy.status.slowTime = max(enemy.status.slowTime, traits.slowDuration)
        }
        if traits.freezeChance > 0, enemy.kind != .boss, !enemy.status.isFrozen, rng.chance(traits.freezeChance) {
            enemy.status.freezeTime = traits.freezeDuration
            events.append(.freeze(enemy.position))
        }
        if traits.poisonStacks > 0 {
            enemy.status.poisonStacks = min(6, (enemy.status.isPoisoned ? enemy.status.poisonStacks : 0) + traits.poisonStacks)
            enemy.status.poisonDPS = max(enemy.status.poisonDPS, sourceDamage * traits.poisonFactor)
            enemy.status.poisonTime = 4
        }
        if traits.spreadsPoison {
            enemy.plagueCarrier = true
        }
        enemies[index] = enemy
    }

    private func damageEnemy(at index: Int, amount: Double, type: BallType) {
        guard isHittable(enemies[index]) else { return }
        #if DEBUG
        debugFlow.noteDamage(enemies[index], amount: amount, source: type.rawValue, wave: wave)
        #endif
        enemies[index].health -= amount
        enemies[index].lastHitType = type
        enemies[index].regenPause = Self.regenPauseAfterHit
        stats.damageDealt += amount
    }

    private func processDeaths() {
        guard enemies.contains(where: { !$0.isAlive }) else { return }
        let dead = enemies.filter { !$0.isAlive }
        enemies.removeAll { !$0.isAlive }

        for enemy in dead {
            #if DEBUG
            debugFlow.noteKill(enemy, wave: wave, time: time, depth: Double(enemy.position.y / max(1, heroY)))
            #endif
            stats.kills += 1
            combo += 1
            comboTimer = 2.2
            if combo > bestCombo {
                bestCombo = combo
                stats.bestCombo = combo
            }
            if [10, 25, 50, 100, 200, 300, 500].contains(combo) {
                events.append(.comboMilestone(combo))
                showBanner(title: "COMBO x\(combo)", subtitle: comboTitle(combo), style: .combo, duration: 1.1)
            }

            let reward = Double(enemy.kind.reward) * (enemy.isElite ? 2.5 : 1)
            score += Int(reward * comboMultiplier * (1 + mods.scoreBonus))
            let xp = Int((Double(enemy.kind.experience) * (enemy.isElite ? 2.5 : 1)).rounded())
            gainExperience(xp)
            gainPulseEnergy((enemy.isElite || enemy.kind == .boss) ? 0.09 : 0.04)

            events.append(.enemyKilled(position: enemy.position, kind: enemy.kind, elite: enemy.isElite, radius: enemy.radius, experience: xp, combo: combo))

            switch enemy.kind {
            case .splitter:
                for side: CGFloat in [-1, 1] {
                    let id = spawn(kind: .runner, elite: false, at: CGPoint(x: enemy.position.x + side * 14, y: enemy.position.y))
                    if let i = enemies.firstIndex(where: { $0.id == id }) {
                        enemies[i].health *= 0.6
                        enemies[i].splitBornAt = time
                        #if DEBUG
                        debugNoteHatch(id: id, gap: heroY - enemy.position.y)
                        #endif
                    }
                }
            case .bomber:
                fireRing(from: enemy.position, count: 6 + 2 * trickTier, speed: 150, offset: rng.range(0...1.0),
                         art: enemy.kind.shotArt, trick: enemy.kind.shotTrick)
            case .boss:
                stats.bossesDefeated += 1
                bossHealthRatio = nil
                bullets.removeAll()
                events.append(.bossDefeated(enemy.position))
                showBanner(title: "CHEFE DERROTADO", subtitle: "+\(Int(reward))", style: .clear, duration: 2)
            default:
                break
            }

            if enemy.plagueCarrier || enemy.lastHitType == .plague {
                for other in enemies.indices where distance(enemies[other].position, enemy.position) < 95 {
                    enemies[other].status.poisonStacks = min(6, enemies[other].status.poisonStacks + 2)
                    enemies[other].status.poisonDPS = max(enemies[other].status.poisonDPS, baseDamage * mods.damage * 0.4)
                    enemies[other].status.poisonTime = 4
                    enemies[other].plagueCarrier = true
                }
            }

            let lifesteal = enemy.lastHitType.traits(level: ballLevels[enemy.lastHitType] ?? 1).lifestealKills
            if lifesteal > 0 {
                vampireKills += 1
                if vampireKills >= lifesteal {
                    vampireKills = 0
                    heal()
                }
            }
            if mods.lifeStealEvery > 0 {
                killsSinceHeal += 1
                if killsSinceHeal >= mods.lifeStealEvery {
                    killsSinceHeal = 0
                    heal()
                }
            }
        }
        // Splitter children or plague may have been killed by nothing yet, but chained deaths
        // (e.g. a pulse killing a splitter) are already handled because children spawn alive.
    }

    /// `waveScaled`: kill-based charge shrinks with the wave (more kills per wave); time doesn't.
    private func gainPulseEnergy(_ base: Double, waveScaled: Bool = true) {
        // The evolved Mecha jams the reactor while it stands.
        guard !ultimateJammed, pulseCooldown <= 0, ultimateCharge < 1, bossEntranceElapsed == nil else { return }
        ultimateCharge = min(1, ultimateCharge + base * (waveScaled ? pulseChargeScale : 1) * mods.pulseGain)
        if ultimateCharge >= 1 {
            events.append(.pulseReady)
        }
    }

    private func updatePulseCooldown(_ dt: Double) {
        guard pulseCooldown > 0 else { return }
        pulseCooldown = max(0, pulseCooldown - dt)
        let seconds = Int(pulseCooldown.rounded(.up))
        if seconds != pulseCooldownSeconds { pulseCooldownSeconds = seconds }
    }

    private func heal() {
        let cap = 3 + config.labLevel(.vitality) + (passiveLevels[.fortify] ?? 0) + 2
        guard lives < cap else { return }
        lives += 1
        events.append(.heal)
    }

    private func comboTitle(_ value: Int) -> String {
        switch value {
        case ..<25: "Aquecendo!"
        case ..<50: "Imparável!"
        case ..<100: "Massacre!"
        case ..<200: "LENDÁRIO!"
        default: "DIVINO!"
        }
    }

    private func updateCombo(_ dt: Double) {
        guard combo > 0 else { return }
        comboTimer -= dt
        if comboTimer <= 0 {
            combo = 0
        }
    }

    private func gainExperience(_ amount: Int) {
        experience += Int((Double(amount) * mods.xpGain).rounded())
        while experience >= experienceNeeded {
            experience -= experienceNeeded
            level += 1
            stats.level = level
            pendingLevelUps += 1
            events.append(.levelUp(level))
            #if DEBUG
            DebugFrameProbe.shared.mark("nivel", for: Self.levelUpBeatDuration)
            #endif
        }
    }

    private func updateBossBar() {
        guard let boss = enemies.first(where: { $0.kind == .boss }) else {
            if bossHealthRatio != nil { bossHealthRatio = nil }
            return
        }
        let ratio = max(0, boss.health / boss.maxHealth)
        if bossHealthRatio == nil || abs((bossHealthRatio ?? 0) - ratio) > 0.004 {
            bossHealthRatio = ratio
        }
    }

    // MARK: Banner

    private func showBanner(title: String, subtitle: String?, style: BannerStyle, duration: Double) {
        banner = Banner(id: nextBannerID, title: title, subtitle: subtitle, style: style)
        nextBannerID += 1
        bannerTimer = duration
        #if DEBUG
        if title == "NOVO TIRO" || title == "TIROS EVOLUÍRAM" { DebugFrameProbe.shared.mark("tiro", for: 1) }
        #endif
    }

    private func updateBanner(_ dt: Double) {
        guard banner != nil else {
            introduceShieldedIfNeeded()
            return
        }
        bannerTimer -= dt
        if bannerTimer <= 0 { banner = nil }
    }

    /// The first shielded enemy of the run gets its own banner, as new shots do. It waits for a
    /// free banner slot, so it never cuts the "ONDA N" banner short.
    private func introduceShieldedIfNeeded() {
        guard !shieldedIntroduced, enemies.contains(where: { $0.kind == .shielded }) else { return }
        shieldedIntroduced = true
        showBanner(title: "NOVO INIMIGO", subtitle: "ESCUDO EMBAIXO: ACERTE POR CIMA!", style: .boss, duration: 2.6)
    }

    private func updateRunIntro(_ dt: Double) {
        guard let elapsed = runIntroElapsed else { return }
        runIntroElapsed = elapsed + dt < Self.runIntroDuration ? elapsed + dt : nil
    }

    private func updateBossIntro(_ dt: Double) {
        guard let elapsed = bossIntroElapsed else { return }
        bossIntroElapsed = elapsed + dt < Self.bossIntroDuration ? elapsed + dt : nil
    }

    /// Before the spawn the opening clock runs on its own (stopping at `bossSpawnLead`, where the
    /// spawn picks it up); after it, it is the entrance clock shifted by the lead.
    private func updateBossOpening(_ dt: Double) {
        guard let opening = bossOpeningElapsed else { return }
        if let entrance = bossEntranceElapsed {
            bossOpeningElapsed = Self.bossSpawnLead + entrance
        } else {
            bossOpeningElapsed = min(Self.bossSpawnLead, opening + dt)
        }
    }

    /// The boss just spawned above the arena: shots still flying vanish and hot balls cool down,
    /// so the entrance hurts no one. Balls in flight keep flying and come back as usual.
    private func beginBossEntrance() {
        bossEntranceElapsed = 0
        bossOpeningElapsed = Self.bossSpawnLead
        bullets.removeAll()
        for i in balls.indices where balls[i].isHot { balls[i].isHot = false }
        events.append(.bossSpawned(variant: bossVariant, entrance: Self.bossEntranceDuration))
    }

    /// Flies the boss from just above the arena down to its hold height on a smoothstep, in real
    /// time (Sobrecarga doesn't stretch it), then lets the fight start.
    private func updateBossEntrance(_ dt: Double) {
        guard let elapsed = bossEntranceElapsed else { return }
        guard let i = enemies.firstIndex(where: { $0.kind == .boss }) else {
            bossEntranceElapsed = nil
            bossOpeningElapsed = nil
            return
        }
        let next = elapsed + dt
        let top = -enemies[i].radius
        guard next >= Self.bossEntranceDuration else {
            bossEntranceElapsed = next
            let p = next / Self.bossEntranceDuration
            enemies[i].position.y = top + (enemies[i].holdY - top) * CGFloat(p * p * (3 - 2 * p))
            return
        }
        bossEntranceElapsed = nil
        bossOpeningElapsed = nil
        enemies[i].position.y = enemies[i].holdY
        events.append(.bossArrived(enemies[i].position))
    }

    /// Alive and open to damage: the boss can't be touched during its entrance.
    private func isHittable(_ enemy: Enemy) -> Bool {
        enemy.isAlive && !(enemy.kind == .boss && bossEntranceElapsed != nil)
    }

    // MARK: Upgrades

    /// A throwaway engine holding one card of every kind (common, rare, legendary, fusion,
    /// pact, refusal), for the menu to build an invisible `UpgradeView` once. The first upgrade
    /// sheet of a run otherwise paid SwiftUI's first-use costs (type lookups, layout, glyphs,
    /// the material) in the middle of play: one 80–370 ms frame.
    static func upgradeWarmUp() -> GameEngine {
        let engine = GameEngine()
        var choices: [UpgradeOption] = []
        for rarity in [UpgradeRarity.common, .rare, .legendary] {
            if let passive = Passive.allCases.first(where: { $0.rarity == rarity }) { choices.append(.passive(passive)) }
        }
        if let ball = BallType.allCases.first(where: { $0.recipe == nil }) { choices.append(.newBall(ball)) }
        if let fusion = BallType.allCases.first(where: { $0.recipe != nil }) { choices.append(.fuse(fusion)) }
        if let curse = PactCurse.allCases.first { choices.append(.pact(curse)) }
        choices.append(.refusePact)
        engine.upgradeChoices = choices
        engine.upgradeContext = .levelUp
        // The sheet looks different for the altar, the boss chest and the pact reward: step the
        // throwaway engine through them while the warm-up is on screen (it is up for 0.5 s), so
        // the run's first pact or chest doesn't pay those first-use costs either (51 ms measured
        // on the first altar of a run, 30–34 ms on the next ones).
        Task { @MainActor [weak engine] in
            for context in [UpgradeContext.pact, .bossChest, .pactReward] {
                try? await Task.sleep(for: .milliseconds(110))
                engine?.upgradeContext = context
            }
        }
        return engine
    }

    private func presentUpgrade(_ context: UpgradeContext) {
        if context == .levelUp { pendingLevelUps = max(0, pendingLevelUps - 1) }
        let choices = makeChoices(context)
        guard !choices.isEmpty else {
            if phase != .playing { phase = .playing }
            return
        }
        upgradeContext = context
        upgradeChoices = choices
        upgradeLockRemaining = 0.35
        phase = .choosingUpgrade
        dragAnchor = nil
        #if DEBUG
        DebugFrameProbe.shared.mark("modal \(upgradeContext)", for: 1)
        #endif
    }

    private func makeChoices(_ context: UpgradeContext) -> [UpgradeOption] {
        switch context {
        case .pact:
            // Blood is never offered at one life: it would end the run.
            let curses = PactCurse.allCases.filter { $0 != .brittle || lives > 1 }.shuffled(using: &rng)
            return curses.prefix(2).map { UpgradeOption.pact($0) } + [.refusePact]
        case .pactReward:
            let open = Passive.allCases.filter { (passiveLevels[$0] ?? 0) < $0.maxLevel }
            var picks = open.filter { $0.rarity == .legendary }.shuffled(using: &rng)
            if picks.count < 3 {
                picks += open.filter { $0.rarity == .rare }.shuffled(using: &rng).prefix(3 - picks.count)
            }
            return picks.prefix(3).map { UpgradeOption.passive($0) }
        case .levelUp, .bossChest:
            break
        }
        var result: [UpgradeOption] = []
        let chest = context == .bossChest

        // Fusions are always offered once both ingredients are maxed.
        let fusions = BallType.recipes.filter { a, b, fused in
            ballLevels[a] == BallType.maxLevel && ballLevels[b] == BallType.maxLevel && ballLevels[fused] == nil
        }
        if let fusion = fusions.randomElement(using: &rng) {
            result.append(.fuse(fusion.2))
        }

        var pool: [(UpgradeOption, Double)] = []
        for (type, lvl) in ballLevels where !type.isFusion && lvl < BallType.maxLevel {
            pool.append((.levelBall(type), chest ? 12 : 10))
        }
        if specialSlotsUsed < mods.maxSlots {
            for type in BallType.elemental where ballLevels[type] == nil {
                pool.append((.newBall(type), 5))
            }
        }

        // Early on, a new ball is the most exciting pick: always offer one.
        if specialSlotsUsed < min(2, mods.maxSlots), result.count < 3 {
            let newBalls = pool.indices.filter { if case .newBall = pool[$0].0 { true } else { false } }
            if let index = newBalls.randomElement(using: &rng) {
                result.append(pool.remove(at: index).0)
            }
        }
        for passive in Passive.allCases where (passiveLevels[passive] ?? 0) < passive.maxLevel {
            let weight: Double
            switch passive.rarity {
            case .common: weight = chest ? 3 : 8
            case .rare: weight = (wave >= 2 || chest) ? (chest ? 9 : 5) : 0
            case .legendary: weight = (wave >= 4 || chest) ? (chest ? 6 : 2) : 0
            case .fusion: weight = 0
            }
            if weight > 0 { pool.append((.passive(passive), weight)) }
        }

        while result.count < 3, !pool.isEmpty {
            let total = pool.reduce(0) { $0 + $1.1 }
            var roll = rng.range(0...total)
            var pickIndex = pool.count - 1
            for (i, entry) in pool.enumerated() {
                roll -= entry.1
                if roll <= 0 {
                    pickIndex = i
                    break
                }
            }
            result.append(pool.remove(at: pickIndex).0)
        }
        return result
    }

    private func apply(_ option: UpgradeOption) {
        switch option {
        case .passive(let passive):
            passiveLevels[passive, default: 0] += 1
            switch passive {
            case .fortify:
                lives += 1
                gainPulseEnergy(0.2, waveScaled: false)
                events.append(.heal)
            case .extraBall:
                basicBallCount += 1
            default:
                break
            }
            recomputeModifiers()
        case .newBall(let type):
            ballLevels[type] = 1
            stats.discoveredBalls.insert(type)
        case .levelBall(let type):
            ballLevels[type] = min(BallType.maxLevel, (ballLevels[type] ?? 1) + 1)
        case .fuse(let fused):
            guard let (a, b) = fused.recipe else { return }
            ballLevels[a] = nil
            ballLevels[b] = nil
            ballLevels[fused] = 1
            stats.fusions += 1
            stats.discoveredBalls.insert(fused)
            events.append(.fusion(fused))
            showBanner(title: "FUSÃO!", subtitle: fused.title, style: .fusion, duration: 2)
        case .pact(let curse):
            pactCurses.append(curse)
            if curse == .brittle {
                #if DEBUG
                if lives > 1 { debugTally(.pact, 1) }
                #endif
                lives = max(1, lives - 1)
                events.append(.heroHurt(damage: 1, lethal: false))
            }
            events.append(.pactSealed)
            recomputeModifiers()
        case .refusePact:
            break
        }
        syncRoster()
    }

    private func recomputeModifiers() {
        var m = Modifiers()
        func lvl(_ p: Passive) -> Double { Double(passiveLevels[p] ?? 0) }

        m.damage *= pow(1.25, lvl(.heavyCore)) * pow(0.92, lvl(.rapidVolley))
        m.damage *= 1 + 0.08 * Double(config.labLevel(.power))
        m.ballSpeed *= CGFloat(pow(0.92, lvl(.heavyCore)) * pow(1.2, lvl(.overdrive)))
        m.launchInterval *= pow(0.9, lvl(.overdrive)) * pow(0.75, lvl(.rapidVolley))
        m.critChance += 0.12 * lvl(.criticalMass)
        m.pierce = Int(lvl(.piercingRounds))
        m.pulseDamage = pow(1.4, lvl(.pulseReactor))
        m.pulseGain = pow(1.2, lvl(.pulseReactor))
        m.chill = 0.15 * lvl(.cryoCore)
        m.enemyHealth = pow(1.1, lvl(.cryoCore))
        m.scoreBonus = 0.5 * lvl(.bountyHunter)
        m.coreGain = (1 + 0.25 * lvl(.bountyHunter)) * (1 + 0.1 * Double(config.labLevel(.fortune)))
        m.eliteBonus = 6 * lvl(.bountyHunter)
        if let steal = passiveLevels[.lifeSteal], steal > 0 {
            m.lifeStealEvery = max(12, 25 - 6 * (steal - 1))
        }
        m.lastStand = 0.8 * lvl(.lastStand)
        m.bankShot = 0.12 * lvl(.bankShot)
        m.xpGain = 1 + 0.1 * Double(config.labLevel(.wisdom))
        m.maxSlots = 4 + config.labLevel(.arsenal)
        m.swatCharge = 0.012 * lvl(.counterStrike)
        m.swatReturns = lvl(.counterStrike) >= 3
        if let echo = passiveLevels[.echo], echo > 0 { m.echoEvery = 12 - 2 * echo }
        m.sharpCrit = 0.05 * lvl(.sharpRicochet)
        let curses = Dictionary(grouping: pactCurses, by: { $0 }).mapValues { Double($0.count) }
        m.enemySpeed = CGFloat(pow(1.2, curses[.swiftHorde] ?? 0))
        m.enemyHealth *= pow(1.25, curses[.thickHide] ?? 0)
        m.enemyFireRate = pow(1.25, curses[.trigger] ?? 0)

        switch config.character {
        case .vanguard, .pyra:
            break
        case .ricochet:
            m.bankShot += 0.12
            m.ballSpeed *= 1.15
            m.damage *= 0.9
        case .glacius:
            m.chill += 0.1
            m.pulseGain *= 1.15
        }
        if Self.bossTest != nil {
            m.damage *= Self.bossTestDamage
            m.critChance = max(m.critChance, 0.3)
        }
        mods = m
    }

    /// Reconciles the balls the player owns (ammo + in flight) with their inventory.
    private func syncRoster() {
        var desired: [BallType: Int] = [.basic: basicBallCount]
        for (type, lvl) in ballLevels {
            desired[type] = type.isFusion ? 3 : (lvl >= BallType.maxLevel ? 2 : 1)
        }
        var current: [BallType: Int] = [:]
        for type in ammo { current[type, default: 0] += 1 }
        for ball in balls where !ball.isTemporary { current[ball.type, default: 0] += 1 }

        var excessInFlight: [Int] = []
        var shortages: [BallType] = []
        for type in Set(desired.keys).union(current.keys) {
            var diff = (desired[type] ?? 0) - (current[type] ?? 0)
            while diff < 0 {
                if let i = ammo.firstIndex(of: type) {
                    ammo.remove(at: i)
                } else if let i = balls.firstIndex(where: { $0.type == type && !$0.isTemporary && !excessInFlight.contains($0.id) }) {
                    excessInFlight.append(balls[i].id)
                }
                diff += 1
            }
            if diff > 0 {
                shortages += Array(repeating: type, count: diff)
            }
        }
        // Balls already in the air morph into their new type (e.g. after a fusion).
        for type in shortages {
            if let id = excessInFlight.popLast(), let i = balls.firstIndex(where: { $0.id == id }) {
                balls[i].type = type
            } else {
                ammo.insert(type, at: min(ammo.count, Int(rng.range(0...Double(ammo.count)))))
            }
        }
        for id in excessInFlight {
            if let i = balls.firstIndex(where: { $0.id == id }) {
                balls[i].isTemporary = true
            }
        }
        ammoCount = ammo.count
    }

    // MARK: Hero gear

    /// The armor piece an upgrade grants. Its rarity is the upgrade's own, promoted to
    /// legendary when the pick maxes the passive or the ball.
    func gearPreview(for option: UpgradeOption) -> GearPreview {
        let slot = option.gearSlot
        var rarity = option.rarity
        let maxes: Bool = switch option {
        case .passive(let p): (passiveLevels[p] ?? 0) + 1 >= p.maxLevel
        case .levelBall(let b): (ballLevels[b] ?? 1) + 1 >= BallType.maxLevel
        case .newBall, .fuse, .pact, .refusePact: false
        }
        if maxes, rarity < .legendary {
            rarity = .legendary
        }
        let current = heroGear[slot]
        return GearPreview(slot: slot, rarity: rarity, isUpgrade: current.map { rarity > $0 } ?? true)
    }

    private func equipGear(_ slot: HeroGearSlot, rarity: UpgradeRarity) {
        heroGear[slot] = rarity
        events.append(.gearEquipped(slot: slot, rarity: rarity))
        guard heroGear.count == HeroGearSlot.allCases.count, let lowest = heroGear.values.min() else { return }
        if gearSetRarity.map({ lowest > $0 }) ?? true {
            gearSetRarity = lowest
            events.append(.gearSetCompleted(lowest))
            showBanner(title: "ARMADURA COMPLETA", subtitle: lowest.label, style: .fusion, duration: 2.2)
        }
    }

    // MARK: End of run

    private func finishRun() {
        stats.score = score
        stats.level = level
        stats.wave = wave
        stats.bestCombo = bestCombo
        let base = Double((wave - 1) * 6 + stats.kills / 3 + stats.bossesDefeated * 30 + bonusCores)
        stats.coresEarned = Int((base * mods.coreGain).rounded())
        finalStats = stats
        bossHealthRatio = nil
        banner = nil
        runIntroElapsed = nil
        bossIntroElapsed = nil
        bossEntranceElapsed = nil
        bossOpeningElapsed = nil
        upgradeChoices = []
        phase = .gameOver
        events.append(.gameOver)
        #if DEBUG
        DebugFrameProbe.shared.mark("fim de run", for: 1)
        debugLogRunEnd()
        #endif
    }

    // MARK: Helpers

    private func makeID() -> Int {
        nextID += 1
        return nextID
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    #if DEBUG
    func configureAppStoreShot(_ mode: String) {
        var cfg = RunConfig(
            character: mode == "boss_mecha" ? .vanguard : .glacius,
            ultimate: mode == "boss_seraph" ? .overclock : .singularity,
            lab: [.vitality: 1, .power: 3, .arsenal: 1],
            seed: 42,
            coachUltimate: false
        )
        if mode == "combat" { cfg.character = .vanguard; cfg.ultimate = .storm }
        start(config: cfg)
        events.removeAll()
        runIntroElapsed = nil
        bossIntroElapsed = nil
        bossEntranceElapsed = nil
        bossOpeningElapsed = nil
        spellCutInElapsed = nil
        banner = nil
        spawnRemaining = 0
        bossPending = false
        enemies.removeAll()
        balls.removeAll()
        bullets.removeAll()

        let w = max(390, arenaSize.width)
        let h = max(640, arenaSize.height)
        heroX = w * 0.52
        heroTargetX = heroX
        appstoreSlowMo = true
        launchTimer = 0.01

        switch mode {
        case "combat":
            wave = 9
            level = 9
            experience = Int(Double(experienceNeeded) * 0.68)
            score = 74_850
            combo = 34
            comboTimer = 99
            lives = 4
            ultimateCharge = 1.0
            basicBallCount = 3
            ballLevels = [.glacier: 1, .rainbowLaser: 1, .fire: 3, .gravity: 2, .poison: 2]
            passiveLevels = [.criticalMass: 2, .overdrive: 2, .bankShot: 2]
            for (slot, rar) in [
                (HeroGearSlot.ionCrown, UpgradeRarity.legendary),
                (.shoulderPods, .legendary),
                (.voidCape, .rare),
                (.plasmaOrbit, .rare),
                (.reactorHalo, .rare),
                (.starCore, .legendary)
            ] {
                heroGear[slot] = rar
            }
            recomputeModifiers()
            syncRoster()

            let roster: [(EnemyKind, Bool, CGFloat, CGFloat)] = [
                (.shooter, true,  w * 0.22, h * 0.16),
                (.shooter, false, w * 0.78, h * 0.18),
                (.tank,    true,  w * 0.50, h * 0.24),
                (.splitter,false, w * 0.30, h * 0.31),
                (.shielded,false, w * 0.70, h * 0.33),
                (.bomber,  false, w * 0.18, h * 0.40),
                (.grunt,   false, w * 0.46, h * 0.43),
                (.bomber,  true,  w * 0.82, h * 0.44),
                (.runner,  false, w * 0.35, h * 0.52),
                (.runner,  false, w * 0.63, h * 0.50)
            ]
            for (kind, elite, x, y) in roster {
                let id = spawn(kind: kind, elite: elite, at: CGPoint(x: x, y: y))
                if let idx = enemies.firstIndex(where: { $0.id == id }) {
                    enemies[idx].holdY = y
                    enemies[idx].health = enemies[idx].maxHealth * 0.72
                }
            }
            vortices.append(Vortex(
                id: makeID(),
                position: CGPoint(x: w * 0.48, y: h * 0.34),
                radius: 86,
                timeLeft: 4.0,
                duration: 4.5,
                pull: 40,
                dps: 5,
                type: .gravity
            ))
            let shotTypes: [(BallType, CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (.glacier,      w * 0.48, h * 0.68, -90, -460),
                (.rainbowLaser, w * 0.56, h * 0.58,  120, -450),
                (.fire,         w * 0.36, h * 0.48, -140, -430),
                (.gravity,      w * 0.66, h * 0.42,  80,  -440),
                (.glacier,      w * 0.25, h * 0.36,  160, -390),
                (.poison,       w * 0.74, h * 0.62, -110, -450)
            ]
            for (bType, bx, by, vx, vy) in shotTypes {
                balls.append(Ball(id: makeID(), type: bType, position: CGPoint(x: bx, y: by), velocity: CGVector(dx: vx, dy: vy), pierceLeft: 2))
            }

        case "fusion", "pact":
            wave = 11
            level = 12
            experience = Int(Double(experienceNeeded) * 0.25)
            score = 112_400
            combo = 27
            comboTimer = 99
            lives = 4
            ultimateCharge = 0.78
            ballLevels = [.ice: 3, .lightning: 3, .gravity: 3, .explosive: 3]
            for slot in HeroGearSlot.allCases { heroGear[slot] = .rare }
            heroGear[.ionCrown] = .legendary
            heroGear[.shoulderPods] = .legendary
            recomputeModifiers()
            syncRoster()
            for (kind, elite, x, y) in [
                (EnemyKind.tank, true, w * 0.30, h * 0.18),
                (.shooter, false, w * 0.72, h * 0.16),
                (.splitter, true, w * 0.52, h * 0.25),
                (.bomber, false, w * 0.22, h * 0.30),
                (.shielded, false, w * 0.78, h * 0.29)
            ] {
                _ = spawn(kind: kind, elite: elite, at: CGPoint(x: x, y: y))
            }
            for (bType, bx, by) in [(BallType.ice, w * 0.38, h * 0.24), (.lightning, w * 0.64, h * 0.22), (.explosive, w * 0.50, h * 0.33)] {
                balls.append(Ball(id: makeID(), type: bType, position: CGPoint(x: bx, y: by), velocity: CGVector(dx: 40, dy: -320), pierceLeft: 1))
            }
            if mode == "fusion" {
                upgradeContext = .levelUp
                upgradeChoices = [
                    .fuse(.supernova),
                    .fuse(.glacier),
                    .passive(.lifeSteal)
                ]
            } else {
                upgradeContext = .pact
                upgradeChoices = [
                    .pact(.swiftHorde),
                    .pact(.trigger),
                    .refusePact
                ]
            }
            upgradeLockRemaining = 0
            phase = .choosingUpgrade

        case "boss_seraph":
            wave = 20
            bossVariant = .seraph
            level = 16
            experience = Int(Double(experienceNeeded) * 0.74)
            score = 218_640
            combo = 48
            comboTimer = 99
            lives = 4
            ultimateCharge = 0.86
            basicBallCount = 3
            ballLevels = [.supernova: 1, .rainbowLaser: 1, .glacier: 1, .specter: 1]
            for slot in HeroGearSlot.allCases { heroGear[slot] = .fusion }
            gearSetRarity = .fusion
            recomputeModifiers()
            syncRoster()

            let id = spawn(kind: .boss, elite: false, at: CGPoint(x: w * 0.5, y: h * 0.20))
            if let idx = enemies.firstIndex(where: { $0.id == id }) {
                enemies[idx].holdY = h * 0.20
                enemies[idx].bossVariant = .seraph
                enemies[idx].bossPhase = 3
                enemies[idx].health = enemies[idx].maxHealth * 0.31
                var fin = BossFinale(action: .throwSword(1))
                fin.time = 0.22
                enemies[idx].finale = fin
            }
            updateBossBar()
            heroX = w * 0.44
            heroTargetX = heroX
            manualAimPoint = CGPoint(x: w * 0.50, y: h * 0.30)
            bullets.append(Bullet(id: makeID(), kind: .sword, position: CGPoint(x: w * 0.28, y: h * 0.44), velocity: CGVector(dx: 65, dy: 340), radius: BulletKind.sword.radius, health: 1, art: BulletKind.sword.art, cruise: 480))
            bullets.append(Bullet(id: makeID(), kind: .sword, position: CGPoint(x: w * 0.74, y: h * 0.52), velocity: CGVector(dx: -70, dy: 350), radius: BulletKind.sword.radius, health: 1, art: BulletKind.sword.art, cruise: 480))
            for i in 0..<6 {
                let ang = CGFloat(i) * (.pi / 3) + 0.3
                bullets.append(Bullet(id: makeID(), kind: i.isMultiple(of: 2) ? .standard : .armored, position: CGPoint(x: w * 0.5 + cos(ang) * 95, y: h * 0.24 + sin(ang) * 75), velocity: CGVector(dx: cos(ang) * 140, dy: abs(sin(ang)) * 160 + 60), radius: 8, health: 1, art: BossVariant.seraph.shotArt))
            }
            for (bType, bx, by, vx, vy) in [
                (BallType.supernova,    w * 0.45, h * 0.62,  35, -480),
                (.rainbowLaser,         w * 0.58, h * 0.50, -55, -490),
                (.glacier,              w * 0.36, h * 0.40,  95, -460),
                (.specter,              w * 0.64, h * 0.68, -40, -470)
            ] {
                balls.append(Ball(id: makeID(), type: bType, position: CGPoint(x: bx, y: by), velocity: CGVector(dx: vx, dy: vy), pierceLeft: 3))
            }

        case "boss_mecha":
            wave = 15
            bossVariant = .mecha
            level = 14
            experience = Int(Double(experienceNeeded) * 0.55)
            score = 156_920
            combo = 31
            comboTimer = 99
            lives = 4
            ultimateCharge = 0.92
            ultimateJammed = false
            basicBallCount = 3
            ballLevels = [.napalm: 1, .plasma: 1, .cryoField: 1, .prism: 3]
            for slot in HeroGearSlot.allCases { heroGear[slot] = .legendary }
            gearSetRarity = .legendary
            recomputeModifiers()
            syncRoster()

            let id = spawn(kind: .boss, elite: false, at: CGPoint(x: w * 0.5, y: h * 0.20))
            if let idx = enemies.firstIndex(where: { $0.id == id }) {
                enemies[idx].holdY = h * 0.20
                enemies[idx].bossVariant = .mecha
                enemies[idx].bossPhase = 3
                enemies[idx].health = enemies[idx].maxHealth * 0.28
                let armor = enemies[idx].maxHealth * 0.07
                enemies[idx].cannonHealth = [armor, armor * 0.65]
                var fin = BossFinale(action: .turretFire)
                fin.time = 0.8
                enemies[idx].finale = fin
            }
            updateBossBar()
            heroX = w * 0.46
            heroTargetX = heroX
            manualAimPoint = CGPoint(x: w * 0.50, y: h * 0.31)
            _ = spawn(kind: .runner, elite: false, at: CGPoint(x: w * 0.18, y: h * 0.36))
            _ = spawn(kind: .runner, elite: false, at: CGPoint(x: w * 0.82, y: h * 0.38))
            for (cx, cy, vx) in [(w * 0.36, h * 0.38, CGFloat(-25)), (w * 0.64, h * 0.44, CGFloat(20)), (w * 0.44, h * 0.54, CGFloat(15)), (w * 0.58, h * 0.61, CGFloat(-18))] {
                bullets.append(Bullet(id: makeID(), kind: .cannonball, position: CGPoint(x: cx, y: cy), velocity: CGVector(dx: vx, dy: 220), radius: BulletKind.cannonball.radius, health: 1, art: BulletKind.cannonball.art))
            }
            for (bType, bx, by, vx, vy) in [
                (BallType.napalm,    w * 0.48, h * 0.64,  20, -470),
                (.plasma,            w * 0.38, h * 0.48,  75, -460),
                (.cryoField,         w * 0.62, h * 0.52, -65, -450),
                (.prism,             w * 0.52, h * 0.36, -30, -480)
            ] {
                balls.append(Ball(id: makeID(), type: bType, position: CGPoint(x: bx, y: by), velocity: CGVector(dx: vx, dy: vy), pierceLeft: 2))
            }

        case "combat_storm":
            wave = 14
            level = 13
            experience = Int(Double(experienceNeeded) * 0.82)
            score = 184_920
            combo = 52
            comboTimer = 99
            lives = 4
            ultimateCharge = 1.0
            brokenGround = [1]
            heroX = w * 0.38
            heroTargetX = w * 0.62
            basicBallCount = 3
            ballLevels = [.supernova: 1, .glacier: 1, .rainbowLaser: 1, .plasma: 1, .napalm: 1]
            for slot in HeroGearSlot.allCases { heroGear[slot] = .fusion }
            gearSetRarity = .fusion
            recomputeModifiers()
            syncRoster()

            let stormRoster: [(EnemyKind, Bool, CGFloat, CGFloat)] = [
                (.tank,     true,  w * 0.25, h * 0.17),
                (.tank,     false, w * 0.75, h * 0.19),
                (.shooter,  true,  w * 0.50, h * 0.15),
                (.splitter, true,  w * 0.36, h * 0.28),
                (.shielded, false, w * 0.66, h * 0.27),
                (.bomber,   true,  w * 0.18, h * 0.36),
                (.bomber,   false, w * 0.82, h * 0.37),
                (.grunt,    false, w * 0.48, h * 0.38),
                (.runner,   true,  w * 0.30, h * 0.48),
                (.runner,   false, w * 0.68, h * 0.46),
                (.shooter,  false, w * 0.54, h * 0.53)
            ]
            for (kind, elite, x, y) in stormRoster {
                let eid = spawn(kind: kind, elite: elite, at: CGPoint(x: x, y: y))
                if let idx = enemies.firstIndex(where: { $0.id == eid }) {
                    enemies[idx].holdY = y
                    enemies[idx].health = enemies[idx].maxHealth * 0.62
                }
            }
            vortices.append(Vortex(
                id: makeID(),
                position: CGPoint(x: w * 0.50, y: h * 0.33),
                radius: 135,
                timeLeft: 2.8,
                duration: 3.0,
                pull: 140,
                dps: 12,
                type: .gravity,
                eatsBullets: true,
                isUltimate: true
            ))
            for (bType, bx, by, vx, vy) in [
                (BallType.supernova,    w * 0.46, h * 0.66, -30, -490),
                (.glacier,              w * 0.33, h * 0.56, -75, -460),
                (.rainbowLaser,         w * 0.60, h * 0.58,  80, -470),
                (.plasma,               w * 0.42, h * 0.44, -60, -460),
                (.napalm,               w * 0.58, h * 0.42,  65, -460),
                (.supernova,            w * 0.26, h * 0.31,  90, -430),
                (.glacier,              w * 0.72, h * 0.32, -85, -430)
            ] {
                balls.append(Ball(id: makeID(), type: bType, position: CGPoint(x: bx, y: by), velocity: CGVector(dx: vx, dy: vy), pierceLeft: 3))
            }
            for enemy in enemies.prefix(6) {
                events.append(.chain(from: CGPoint(x: enemy.position.x + 18, y: 10), to: enemy.position, type: .lightning))
                events.append(.hit(enemyID: enemy.id, position: enemy.position, damage: 420, critical: true, type: .supernova, combo: combo))
            }

        case "boss_hydra":
            wave = 10
            bossVariant = .hydra
            level = 11
            experience = Int(Double(experienceNeeded) * 0.64)
            score = 128_450
            combo = 39
            comboTimer = 99
            lives = 4
            ultimateCharge = 0.94
            basicBallCount = 3
            ballLevels = [.glacier: 1, .plasma: 1, .fire: 3, .lightning: 3]
            for slot in HeroGearSlot.allCases { heroGear[slot] = .rare }
            heroGear[.ionCrown] = .legendary
            heroGear[.shoulderPods] = .legendary
            recomputeModifiers()
            syncRoster()

            let hid = spawn(kind: .boss, elite: false, at: CGPoint(x: w * 0.5, y: h * 0.22))
            if let idx = enemies.firstIndex(where: { $0.id == hid }) {
                enemies[idx].holdY = h * 0.22
                enemies[idx].bossVariant = .hydra
                enemies[idx].bossPhase = 3
                enemies[idx].health = enemies[idx].maxHealth * 0.46
                var hy = HydraState()
                hy.form = .split
                hy.heads = [
                    CGPoint(x: w * 0.24, y: h * 0.26),
                    CGPoint(x: w * 0.52, y: h * 0.36),
                    CGPoint(x: w * 0.78, y: h * 0.28)
                ]
                hy.poses = [.strike, .strike, .coil]
                hy.headings = [-0.18, 0.05, 0.22]
                hy.ambush = [.striking, .striking, .warning]
                hy.edge = [
                    CGPoint(x: w * 0.16, y: 18),
                    CGPoint(x: w * 0.50, y: 18),
                    CGPoint(x: w * 0.84, y: 18)
                ]
                hy.ambushTime = [0.25, 0.35, 0.55]
                hy.warnDuration = [0.8, 0.8, 0.9]
                enemies[idx].hydra = hy
            }
            updateBossBar()
            heroX = w * 0.48
            heroTargetX = heroX
            manualAimPoint = CGPoint(x: w * 0.52, y: h * 0.36)
            for (bType, bx, by, vx, vy) in [
                (BallType.glacier,   w * 0.48, h * 0.62,  18, -480),
                (.plasma,            w * 0.34, h * 0.50, -55, -470),
                (.fire,              w * 0.64, h * 0.52,  65, -470),
                (.lightning,         w * 0.50, h * 0.44,  10, -490)
            ] {
                balls.append(Ball(id: makeID(), type: bType, position: CGPoint(x: bx, y: by), velocity: CGVector(dx: vx, dy: vy), pierceLeft: 2))
            }

        default:
            break
        }
    }
    #endif
}

#if DEBUG
// MARK: - Debug autopilot (validation runs only, never in release builds)

/// Where a lost life came from, for the `-autoPlay` report.
enum DebugDamageSource: String, CaseIterable {
    case hotBall = "bola quente"
    case bullet = "tiro"
    case lethalShot = "tiro letal"
    case escaped = "inimigo escapou"
    case hydra = "hidra"
    case bossCharge = "investida do chefe"
    case pact = "pacto"
}

/// Ultimates fired, for the `-autoPlay` report: per wave, by wave band, and how many enemies
/// were on screen (the ones it can hit) when each one went off.
struct DebugUlt {
    var waveFired = 0
    var waveTargets: [String] = []
    var fired: [String: Int] = [:]
    /// What set each one off (`UltimateTrigger`), over the whole run.
    var triggers: [String: Int] = [:]
    var waves: [String: Int] = [:]
    var targets: [String: Int] = [:]
    /// Fired with fewer than 3 enemies on screen: mostly wasted.
    var thin: [String: Int] = [:]

    static func band(_ wave: Int) -> String {
        switch wave {
        case ..<6: "1–5"
        case ..<11: "6–10"
        case ..<16: "11–15"
        case ..<21: "16–20"
        default: "21+"
        }
    }

    mutating func closeWave(_ wave: Int) {
        let key = Self.band(wave)
        waves[key, default: 0] += 1
        fired[key, default: 0] += waveFired
        waveFired = 0
        waveTargets = []
    }

    mutating func note(wave: Int, onScreen: Int, trigger: String) {
        let key = Self.band(wave)
        waveFired += 1
        waveTargets.append("\(onScreen) \(trigger)")
        triggers[trigger, default: 0] += 1
        targets[key, default: 0] += onScreen
        if onScreen < 3 { thin[key, default: 0] += 1 }
    }

    var summary: String {
        ["1–5", "6–10", "11–15", "16–20", "21+"].compactMap { key in
            guard let waves = waves[key], waves > 0 else { return nil }
            let count = fired[key] ?? 0
            let perWave = String(format: "%.2f", Double(count) / Double(waves))
            let mean = count > 0 ? String(format: "%.1f", Double(targets[key] ?? 0) / Double(count)) : "-"
            return "\(key): \(count) em \(waves) ondas (\(perWave)/onda, alvos \(mean), magras \(thin[key] ?? 0))"
        }.joined(separator: " · ")
            + " · motivos: " + triggers.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }
}

/// Enemy shots for the `-autoPlay` report: fired, swatted out of the air by a ball, and
/// touching the hero, this wave and over the run, with boss shots apart.
struct DebugShots {
    var fired = 0, swatted = 0, contact = 0
    /// Shatter shots broken by a ball: not cancelled, they burst into shards (counted as fired).
    var shattered = 0, runShattered = 0
    var bossFired = 0, bossSwatted = 0, bossContact = 0
    var runFired = 0, runSwatted = 0, runContact = 0
    var runBossFired = 0, runBossSwatted = 0, runBossContact = 0
    /// Ultimate: seconds it sat full (screen with enemies) without going off, longest wait and
    /// total this wave and over the run; waits are measured from full to fired.
    var fullSince: Double?
    var waveFull = 0.0, waveLongest = 0.0, runLongest = 0.0, runFull = 0.0
    var waveFullEmpty = 0.0

    mutating func noteFired(boss: Bool) {
        if boss { bossFired += 1; runBossFired += 1 } else { fired += 1; runFired += 1 }
    }
    mutating func noteSwatted(_ bullet: Bullet) {
        if bullet.trick == .shatter { shattered += 1; runShattered += 1; return }
        if bullet.fromBoss { bossSwatted += 1; runBossSwatted += 1 } else { swatted += 1; runSwatted += 1 }
    }
    mutating func noteHeroContact(_ bullet: Bullet) {
        if bullet.fromBoss { bossContact += 1; runBossContact += 1 } else { contact += 1; runContact += 1 }
    }
    private static func pct(_ a: Int, _ b: Int) -> String { b > 0 ? String(format: "%.0f%%", 100 * Double(a) / Double(b)) : "-" }
    var waveLine: String {
        "inimigos \(fired), anulados por bola \(swatted) (\(Self.pct(swatted, fired))), estilhaçados \(shattered), no herói \(contact) · chefe \(bossFired), anulados \(bossSwatted) (\(Self.pct(bossSwatted, bossFired))), no herói \(bossContact)"
            + String(format: " · ult cheia sem disparar %.1f s (com inimigos), %.1f s (tela vazia), maior espera %.1f s", waveFull, waveFullEmpty, waveLongest)
    }
    var runLine: String {
        "inimigos \(runFired), anulados por bola \(runSwatted) (\(Self.pct(runSwatted, runFired))), estilhaçados \(runShattered), no herói \(runContact) · chefe \(runBossFired), anulados \(runBossSwatted) (\(Self.pct(runBossSwatted, runBossFired))), no herói \(runBossContact)"
            + String(format: " · ult cheia sem disparar %.1f s, maior espera %.1f s", runFull, runLongest)
    }
    mutating func closeWave() {
        fired = 0; swatted = 0; contact = 0; shattered = 0; bossFired = 0; bossSwatted = 0; bossContact = 0
        waveFull = 0; waveLongest = 0; waveFullEmpty = 0
    }
}

/// The busiest moment of the current wave, for the `-autoPlay` report.
/// Boss entrance probe for the `-autoPlay` report (see `debugTrackBoss`).
struct DebugBoss {
    static let window = 3.0
    var bossID: Int?
    var variant = ""
    var spawnTime: Double?
    var arrivalTime: Double?
    var windowOpen = false
    var heroHurts = 0
    var healthAtSpawn = 0.0
    var maxHealth = 1.0
    var shotsAtSpawn = 0
    var maxShots = 0
    var ults = 0
    var chargeAtSpawn = 0.0
    var ballsAtSpawn = 0
    /// From arrival to defeat: lives the hero lost (god mode counts them anyway) and the hits.
    var fightLives = 0
    var fightHits = 0
    var fightUlts = 0
}

struct DebugPeak {
    var hotBalls = 0
    var enemies = 0
    var bullets = 0
}

extension GameEngine {
    /// `-autoPlay YES`: the engine plays itself. It aims at the enemy closest to escaping, steps
    /// out from under falling hot balls, shots and boss charges, fires the ultimate when the
    /// screen fills up and picks upgrades, then logs every wave and the run's end to stdout as
    /// `[AUTOPLAY] …`. Pairs with `-autoStart YES`; runs it plays aren't recorded.
    static let autoPlay = UserDefaults.standard.bool(forKey: "autoPlay")
    /// `-autoStill YES` (with `-autoPlay`): the autopilot never moves or dodges, like a player
    /// who holds still where the run starts; it still taps the enemy closest to getting through
    /// (straight shots, no banking) and picks upgrades. `-autoStillAim NO`: it doesn't tap
    /// either, and the auto-fire only covers the hero's lane.
    static let autoStill = UserDefaults.standard.bool(forKey: "autoStill")
    static let autoStillAim = UserDefaults.standard.object(forKey: "autoStillAim") == nil
        || UserDefaults.standard.bool(forKey: "autoStillAim")
    /// `-autoPact YES`: the autopilot accepts the first pact offered instead of refusing.
    static let autoPact = UserDefaults.standard.bool(forKey: "autoPact")
    /// `-furyTest S`: S playing seconds after a boss reaches its post, its health drops to 32%,
    /// straight into phase 3 (the spell card, then the Mecha's or Seraph's transformation), to
    /// measure the fury and the evolution without a long fight. Once per boss.
    static let debugFuryTest = max(0, UserDefaults.standard.double(forKey: "furyTest"))

    fileprivate func debugForceFury(_ boss: inout Enemy, dt: Double) {
        guard Self.debugFuryTest > 0 else { return }
        if debugFury.bossID != boss.id { debugFury = (boss.id, 0) }
        guard debugFury.clock < Self.debugFuryTest else { return }
        debugFury.clock += dt
        if debugFury.clock >= Self.debugFuryTest { boss.health = min(boss.health, boss.maxHealth * 0.32) }
    }
    /// `-waveTest N`: the run starts on wave N, with N−1 level-ups and one boss chest per boss
    /// skipped already taken, as a stand-in build.
    static let waveTest: Int? = {
        let number = UserDefaults.standard.integer(forKey: "waveTest")
        return number > 1 ? number : nil
    }()
    /// `-testLives N`: the run starts with N lives, so a measurement run can play late waves
    /// for long without dying in the first one (losses still count and still lower the edge).
    static let testLives: Int? = {
        let lives = UserDefaults.standard.integer(forKey: "testLives")
        return lives > 0 ? lives : nil
    }()
    /// `-pickDelay D`: `-autoPick`/`-autoPlay` leave each upgrade sheet up D real seconds before
    /// picking, so the sheet's opening and idle frames can be measured.
    static let debugPickDelay = max(0, UserDefaults.standard.double(forKey: "pickDelay"))
    /// `-ultHold YES`: a full ultimate never goes off by itself (it stays full and waiting).
    static let debugUltHold = UserDefaults.standard.bool(forKey: "ultHold")
    /// `-stressNoUlt YES`: `-levelUpStress` leaves the ultimate alone (level-ups only).
    static let debugStressNoUlt = UserDefaults.standard.bool(forKey: "stressNoUlt")
    /// `-stressUltLead S`: seconds the ultimate is full before each forced level-up (default 1.5).
    static let debugStressUltLead: Double = {
        let lead = UserDefaults.standard.double(forKey: "stressUltLead")
        return lead > 0 ? lead : 1.5
    }()
    /// `-levelUpStress S`: every S seconds of play the ultimate is topped up and the hero gets
    /// exactly one level-up, so "full ultimate + level-up + upgrade sheet" repeats on its own
    /// (player feedback 2026-12-21 #2 (a)). The ultimate fills `-stressUltLead` s before the level-up.
    static let debugLevelUpStress: Double? = {
        let seconds = UserDefaults.standard.double(forKey: "levelUpStress")
        return seconds > 0 ? seconds : nil
    }()
    /// `-simSpeed N` (1…8): engine steps per frame, to play a long run in a few minutes.
    static let simSpeed = min(8, max(1, UserDefaults.standard.integer(forKey: "simSpeed")))
    /// `-seed N`: a fixed run seed, to replay the same scenario before and after a change.
    /// `-forceModifier frenzy` (or standard, armored, swarm): every non-boss wave after the first
    /// gets that modifier, to compare one kind of wave against another on the same build.
    static let forcedModifier: WaveModifier? = {
        guard let name = UserDefaults.standard.string(forKey: "forceModifier")?.lowercased() else { return nil }
        return WaveModifier.allCases.first { "\($0)" == name }
    }()
    static let debugSeed: UInt64? = {
        let seed = UserDefaults.standard.integer(forKey: "seed")
        return seed > 0 ? UInt64(seed) : nil
    }()
    /// `-forceKind shielded` (or grunt, runner, tank, splitter, shooter, bomber): every regular
    /// spawn is that kind (elite rolls unchanged), to measure one kind with a big sample.
    static let forcedKind: EnemyKind? = {
        guard let name = UserDefaults.standard.string(forKey: "forceKind")?.lowercased() else { return nil }
        return EnemyKind.allCases.first { "\($0)" == name && $0 != .boss }
    }()
    /// `-autoBank NO`: the autopilot shoots shielded enemies straight from below, as it used to,
    /// instead of banking off the top wall onto their open side.
    static let autoBank = UserDefaults.standard.object(forKey: "autoBank") == nil
        || UserDefaults.standard.bool(forKey: "autoBank")
    /// `-ultKind storm` (or any `UltimateKind`) and `-character pyra` (any `HeroCharacter`):
    /// the run uses that ultimate or hero whatever the profile has picked.
    static let debugUltKind: UltimateKind? = UserDefaults.standard.string(forKey: "ultKind").flatMap(UltimateKind.init(rawValue:))
    static let debugCharacter: HeroCharacter? = UserDefaults.standard.string(forKey: "character").flatMap(HeroCharacter.init(rawValue:))
    /// `-autoRuns N`: after a game over the run goes back to the home screen on its own and a
    /// new run starts, N runs in all, to measure memory over menu → run → game over → menu.
    static let debugAutoRuns = max(0, UserDefaults.standard.integer(forKey: "autoRuns"))
    /// `-autoPause S`: every S real seconds of play the run pauses for 1 s and resumes.
    static let debugAutoPause = max(0, UserDefaults.standard.double(forKey: "autoPause"))
    /// Seconds each step of `-autoRuns` holds (game-over screen, home screen) and a forced pause lasts.
    static let debugLifecycleBeat = 2.5

    /// `-autoRuns` and `-autoPause`, stepped once per frame in real time.
    fileprivate func debugLifecycle(_ dt: Double) {
        switch phase {
        case .gameOver where Self.debugAutoRuns > 0:
            debugLifecycleClock += dt
            guard debugLifecycleClock >= Self.debugLifecycleBeat else { return }
            debugLifecycleClock = 0
            debugRunsDone += 1
            DebugFrameProbe.shared.mark("menu", for: 1)
            FileHandle.standardOutput.write(Data(String(format: "[CICLO] run %d/%d terminou → menu · mem %.1f MB\n",
                                                        debugRunsDone, Self.debugAutoRuns, DebugFrameProbe.footprintMB()).utf8))
            returnToMenu()
        case .menu where Self.debugAutoRuns > 0 && debugRunsDone > 0 && debugRunsDone < Self.debugAutoRuns:
            debugLifecycleClock += dt
            guard debugLifecycleClock >= Self.debugLifecycleBeat else { return }
            debugLifecycleClock = 0
            DebugFrameProbe.shared.mark("run", for: 1)
            FileHandle.standardOutput.write(Data(String(format: "[CICLO] menu → run %d · mem %.1f MB\n",
                                                        debugRunsDone + 1, DebugFrameProbe.footprintMB()).utf8))
            start(config: config)
        case .playing where Self.debugAutoPause > 0:
            debugPauseClock += dt
            guard debugPauseClock >= Self.debugAutoPause else { return }
            debugPauseClock = 0
            DebugFrameProbe.shared.mark("pausa", for: 1)
            pause()
        case .paused where Self.debugAutoPause > 0:
            debugLifecycleClock += dt
            guard debugLifecycleClock >= 1 else { return }
            debugLifecycleClock = 0
            DebugFrameProbe.shared.mark("retoma", for: 1)
            resume()
        default:
            debugLifecycleClock = 0
        }
    }

    fileprivate func debugLevelUpStress(_ dt: Double) {
        guard let period = Self.debugLevelUpStress, bossEntranceElapsed == nil else { return }
        let before = debugStressClock
        debugStressClock += dt
        let fillAt = period - Self.debugStressUltLead
        if !Self.debugStressNoUlt, before < fillAt, debugStressClock >= fillAt, ultimateCharge < 1 {
            ultimateCharge = 1
        }
        guard debugStressClock >= period else { return }
        debugStressClock = 0
        if !Self.debugStressNoUlt, ultimateCharge < 1 { ultimateCharge = 1 }
        experience = max(experience, experienceNeeded - 1)
        gainExperience(2)
    }

    fileprivate func debugLog(_ line: String) {
        FileHandle.standardOutput.write(Data("[AUTOPLAY] \(line)\n".utf8))
    }

    fileprivate func debugTally(_ source: DebugDamageSource, _ count: Int) {
        guard count > 0 else { return }
        debugDamage[source, default: 0] += count
        guard Self.autoPlay else { return }
        debugLog("vida perdida: \(source.rawValue) x\(count) · onda \(wave) · t \(debugFormat(debugRunClock))s · inimigos \(enemies.count) · vidas \(max(0, lives - count))")
    }

    /// Applies the stand-in build up front (the autopilot's picks, or the first choice), so the
    /// first wave isn't played half-built.
    fileprivate func debugStartAtWave(_ number: Int) {
        let picks = Array(repeating: UpgradeContext.levelUp, count: number - 1)
            + Array(repeating: .bossChest, count: (number - 1) / 5)
        for context in picks {
            if context == .levelUp { level += 1 }
            upgradeChoices = makeChoices(context)
            guard let option = autopilotPick() ?? upgradeChoices.first else { continue }
            let gear = gearPreview(for: option)
            apply(option)
            if gear.isUpgrade { equipGear(gear.slot, rarity: gear.rarity) }
        }
        upgradeChoices = []
        stats.level = level
        recomputeModifiers()
        syncRoster()
        startWave(number)
    }

    /// Counted before the shot: the nova knocks enemies back off the top of the screen.
    fileprivate func debugNoteUltimate(_ trigger: UltimateTrigger) {
        let onScreen = enemies.count { $0.kind != .boss && $0.position.y + $0.radius > 0 && $0.position.y < heroY }
            + (enemies.contains { $0.kind == .boss } ? 1 : 0)
        debugUlt.note(wave: wave, onScreen: onScreen, trigger: trigger.rawValue)
        if let since = debugShots.fullSince, let last = debugUlt.waveTargets.indices.last {
            debugUlt.waveTargets[last] += String(format: " %.1fs", time - since)
        }
        if debugBoss.windowOpen { debugBoss.ults += 1 }
    }

    /// Time the ultimate sits full: with enemies in view (it should be going off) or with the
    /// screen empty (stored on purpose), and each wait from full to fired. A full charge still
    /// waiting after 8 s with enemies in view is logged once, with what is on screen.
    fileprivate func debugNoteUltWait(_ dt: Double, visible: [Enemy]) {
        guard ultimateCharge >= 1 else {
            if let since = debugShots.fullSince {
                debugShots.waveLongest = max(debugShots.waveLongest, time - since)
                debugShots.runLongest = max(debugShots.runLongest, time - since)
                debugShots.fullSince = nil
            }
            return
        }
        let since = debugShots.fullSince ?? time
        if debugShots.fullSince == nil { debugShots.fullSince = time }
        if visible.isEmpty {
            debugShots.waveFullEmpty += dt
        } else {
            let before = debugShots.waveFull
            debugShots.waveFull += dt
            debugShots.runFull += dt
            if before < 8, debugShots.waveFull >= 8 {
                let low = visible.count { $0.position.y > heroY * 0.5 }
                debugLog(String(format: "ult cheia parada %.1f s (%.1f s com inimigos nesta onda): na tela %d (%d na metade de baixo, chefe %@) · hold %.1f · jam %@ · onda %d", time - since, debugShots.waveFull, visible.count, low, visible.contains { $0.kind == .boss } ? "sim" : "não", ultimateHold, ultimateJammed ? "sim" : "não", wave))
            }
        }
        debugShots.waveLongest = max(debugShots.waveLongest, time - since)
        debugShots.runLongest = max(debugShots.runLongest, time - since)
    }

    /// Player balls owned right now: in the rack, in flight or stuck (temporary copies apart).
    fileprivate var debugBallsOwned: Int {
        ammo.count + balls.count { !$0.isTemporary } + spawnedBalls.count { !$0.isTemporary }
    }

    /// Boss entrance probe: what happens in the first `DebugBoss.window` seconds after the boss
    /// spawns (hits on the hero, damage on the boss, shots, ultimates, charge, balls), when it
    /// settles at its hold height, and how long the fight takes. Logged as `chefe …` lines.
    /// Opens a frame-probe window (`-frameProbe`) on the run's big moments, so each one's cost
    /// reads apart from the rest of the run: boss opening, arrival, phases, fury card, transform,
    /// defeat, every ultimate and every fusion.
    fileprivate func debugMarkMoments(since mark: Int) {
        guard DebugFrameProbe.enabled else { return }
        if let opening = bossOpeningElapsed {
            debugOpening.maxStep = max(debugOpening.maxStep, opening - debugOpening.last)
            debugOpening.last = opening
        }
        guard mark < events.count else { return }
        let probe = DebugFrameProbe.shared
        let boss = "\(bossVariant)"
        for event in events[mark...] {
            switch event {
            case .waveStarted(_, true): probe.mark("abertura \(boss)", for: Self.bossSpawnLead + Self.bossEntranceDuration)
            case .bossArrived:
                probe.mark("chegada \(boss)", for: 1)
                print(String(format: "[FRAME] relógio da abertura %@: último valor %.3f s antes da chegada (fim %.1f s), maior passo %.1f ms",
                             boss, debugOpening.last, Self.bossSpawnLead + Self.bossEntranceDuration, debugOpening.maxStep * 1000))
                debugOpening = (0, 0)
            case let .bossPhase(phase): probe.mark("fase \(phase) \(boss)", for: 1)
            case .spellCutIn: probe.mark("fúria \(boss)", for: Self.spellCutInDuration + 0.5)
            case .bossTransform: probe.mark("transforma \(boss)", for: 1.5)
            case .bossEvolved: probe.mark("evolui \(boss)", for: 1)
            case .bossDefeated: probe.mark("queda \(boss)", for: 3)
            case let .ultimate(kind, _): probe.mark("ult \(kind.rawValue)", for: 1)
            case let .fusion(type): probe.mark("fusão \(type.rawValue)", for: 1)
            default: break
            }
        }
    }

    fileprivate func debugTrackBoss(since mark: Int) {
        guard Self.autoPlay else { return }
        let fresh = events[min(mark, events.count)...]
        let boss = enemies.first { $0.kind == .boss }
        if let boss, debugBoss.bossID != boss.id {
            debugBoss = DebugBoss()
            debugBoss.bossID = boss.id
            debugBoss.spawnTime = time
            debugBoss.variant = "\(boss.bossVariant)"
            debugBoss.healthAtSpawn = boss.health
            debugBoss.maxHealth = boss.maxHealth
            debugBoss.shotsAtSpawn = bullets.count
            debugBoss.chargeAtSpawn = ultimateCharge
            debugBoss.ballsAtSpawn = debugBallsOwned
            debugBoss.windowOpen = true
        }
        guard let spawn = debugBoss.spawnTime else { return }
        if debugBoss.windowOpen {
            for event in fresh { if case .heroHurt = event { debugBoss.heroHurts += 1 } }
            debugBoss.maxShots = max(debugBoss.maxShots, bullets.count)
            if time - spawn >= DebugBoss.window {
                debugBoss.windowOpen = false
                let lost = boss.map { debugBoss.healthAtSpawn - $0.health } ?? debugBoss.healthAtSpawn
                debugLog("chefe \(debugBoss.variant) · janela de \(debugFormat(DebugBoss.window)) s após o spawn: golpes no herói \(debugBoss.heroHurts) · dano no chefe \(debugFormat(100 * lost / max(1, debugBoss.maxHealth)))% · tiros no spawn \(debugBoss.shotsAtSpawn), pico \(debugBoss.maxShots) · ults \(debugBoss.ults) · carga \(debugFormat(debugBoss.chargeAtSpawn))→\(debugFormat(ultimateCharge)) · bolas \(debugBoss.ballsAtSpawn)→\(debugBallsOwned)")
            }
        }
        if debugBoss.arrivalTime == nil, let boss, boss.position.y >= boss.holdY {
            debugBoss.arrivalTime = time
            debugLog("chefe \(debugBoss.variant) chegou: \(debugFormat(time - spawn)) s após o spawn · onda \(wave) · t \(debugFormat(debugRunClock))s")
        }
        for event in fresh where debugBoss.arrivalTime != nil {
            if case let .heroHurt(damage, _) = event { debugBoss.fightLives += damage; debugBoss.fightHits += 1 }
            if case .ultimate = event { debugBoss.fightUlts += 1 }
        }
        for event in fresh {
            guard case .bossDefeated = event else { continue }
            let arrival = debugBoss.arrivalTime ?? time
            debugLog("chefe \(debugBoss.variant) derrotado: luta \(debugFormat(time - arrival)) s depois da chegada · total \(debugFormat(time - spawn)) s desde o spawn · golpes no herói na luta \(debugBoss.fightHits) (vidas \(debugBoss.fightLives)) · ults na luta \(debugBoss.fightUlts) · onda \(wave) · t \(debugFormat(debugRunClock))s")
            debugBoss.spawnTime = nil
        }
    }

    fileprivate func debugKindKey(_ enemy: Enemy) -> String {
        "\(enemy.kind)\(enemy.isElite ? "*" : "")"
    }

    /// One line per escape: what got through, how hurt it was, how far from the hero and how
    /// busy the screen and the ball rack were.
    fileprivate func debugNoteEscape(_ enemy: Enemy, costLife: Bool) {
        debugEscapes[debugKindKey(enemy), default: 0] += 1
        debugWaveEscapes.all += 1
        debugFlow.noteEscape(enemy, wave: wave)
        debugAmmo.noteEscape(wave: wave, dry: ammo.isEmpty, costLife: costLife)
        if costLife { debugWaveEscapes.costly += 1 }
        guard Self.autoPlay else { return }
        let hp = Int((100 * enemy.health / max(1, enemy.maxHealth)).rounded())
        let gap = Int(abs(enemy.position.x - heroX))
        var hatch = ""
        if let born = enemy.splitBornAt {
            let age = time - born
            debugHatch.escapes[DebugHatch.ageBand(age), default: 0] += 1
            if let band = debugHatch.bandByID[enemy.id] { debugHatch.escapesByGap[band, default: 0] += 1 }
            hatch = " · filhote idade \(debugFormat(age))s"
        }
        debugLog("escape: \(debugKindKey(enemy))\(hatch)\(enemy.affix.map { " \($0)" } ?? "") · \(costLife ? "custou" : "grátis") · vida \(hp)% · vel \(Int(enemy.speed)) · dx \(gap) · inimigos \(enemies.count) · bolas no ar \(balls.count(where: { !$0.isTemporary })) · munição \(ammo.count) · onda \(wave) \(waveModifier)")
    }

    private var debugEscapeSummary: String {
        let keys = Set(debugSpawns.keys).union(debugEscapes.keys).sorted()
        return keys.map { "\($0) \(debugEscapes[$0] ?? 0)/\(debugSpawns[$0] ?? 0)" }.joined(separator: ", ")
    }

    private var debugDamageSummary: String {
        let parts = DebugDamageSource.allCases.compactMap { source in
            debugDamage[source].map { "\(source.rawValue) \($0)" }
        }
        return parts.isEmpty ? "nenhuma" : parts.joined(separator: ", ")
    }

    private func debugFormat(_ value: Double) -> String { String(format: "%.1f", value) }

    /// Logs the wave that just ended (its peaks) and the one starting.
    /// Time with enemies on screen and the rack empty (every ball in the air), by wave band.
    fileprivate func debugNoteAmmo(_ dt: Double) {
        guard enemies.contains(where: { $0.position.y + $0.radius > 0 }) else { return }
        let owned = ammo.count + balls.count(where: { !$0.isTemporary })
        debugAmmo.noteTime(dt, wave: wave, dry: ammo.isEmpty, owned: owned)
    }

    /// Wave time and the HP still standing on screen, for the throughput tally.
    fileprivate func debugNoteFlowTime(_ dt: Double) {
        let standing = enemies.reduce(0.0) { $0 + ($1.kind == .boss ? 0 : max(0, $1.health)) }
        debugFlow.noteTime(dt, wave: wave, standing: standing, onScreen: enemies.count(where: { $0.kind != .boss }))
    }

    fileprivate func debugLogWave() {
        guard Self.autoPlay else { return }
        if wave > 1 {
            debugLog("  pico da onda anterior: bolas quentes \(debugPeak.hotBalls), inimigos \(debugPeak.enemies), tiros \(debugPeak.bullets) · escapes \(debugWaveEscapes.all) (custaram \(debugWaveEscapes.costly))")
            debugLog("  vazão da onda anterior: \(debugFlow.waveLine)")
            debugLog("  ultimates da onda anterior: \(debugUlt.waveFired) · inimigos na tela ao disparar \(debugUlt.waveTargets)")
            debugLog("  tiros da onda anterior: \(debugShots.waveLine)")
            debugUlt.closeWave(wave - 1)
        }
        debugShots.closeWave()
        debugFlow.resetWave()
        debugPeak = DebugPeak()
        debugWaveEscapes = (0, 0)
        debugLog("onda \(wave)\(isBossWave ? " CHEFE" : "") \(waveModifier) · threat \(debugFormat(threat)) (edge \(debugFormat(edge))) · vidas \(lives) · nível \(level) · t \(Int(debugRunClock))s · aquecer \(Int((ricochetHeatChance * 100).rounded()))% teto \(maxHotBalls) · vel. inimiga x\(String(format: "%.2f", Double(mods.enemySpeed))) · pactos [\(pactCurses.map { "\($0)" }.joined(separator: ","))] · perdas: \(debugDamageSummary)")
    }

    /// A splitter child hatched `gap` points above the hero line.
    fileprivate func debugNoteHatch(id: Int, gap: CGFloat) {
        let band = DebugHatch.gapBand(gap)
        debugHatch.born[band, default: 0] += 1
        debugHatch.bandByID[id] = band
    }

    fileprivate func debugLogRunEnd() {
        guard Self.autoPlay else { return }
        debugLog("  pico da última onda: bolas quentes \(debugPeak.hotBalls), inimigos \(debugPeak.enemies), tiros \(debugPeak.bullets) · escapes \(debugWaveEscapes.all) (custaram \(debugWaveEscapes.costly))")
        debugLog("escapes/spawns por tipo: \(debugEscapeSummary)")
        debugLog("filhotes do splitter: escapes/nascidos por distância da linha (pt) \(debugHatch.bornSummary) · escapes por idade \(debugHatch.escapeSummary)")
        debugLog("acertos no shielded: no escudo \(debugShieldHits.blocked), lado aberto \(debugShieldHits.open)")
        debugLog("munição por faixa de onda: \(debugAmmo.summary)")
        debugLog("  vazão da última onda: \(debugFlow.waveLine)")
        debugLog("vazão por faixa de onda: \(debugFlow.summary)")
        debugLog("  ultimates da última onda: \(debugUlt.waveFired) · inimigos na tela ao disparar \(debugUlt.waveTargets)")
        debugUlt.closeWave(wave)
        debugLog("ultimates por faixa de onda: \(debugUlt.summary)")
        debugLog("  tiros da última onda: \(debugShots.waveLine)")
        debugLog("tiros na run: \(debugShots.runLine)")
        debugLog("FIM · onda \(wave) · threat \(debugFormat(threat)) (edge \(debugFormat(edge))) · nível \(level) · t \(Int(debugRunClock))s · score \(score) · abates \(stats.kills) · chefes \(stats.bossesDefeated) · perdas: \(debugDamageSummary)")
    }

    // MARK: Autopilot

    fileprivate func runAutopilot() {
        debugPeak.hotBalls = max(debugPeak.hotBalls, balls.count(where: \.isHot))
        debugPeak.enemies = max(debugPeak.enemies, enemies.count)
        debugPeak.bullets = max(debugPeak.bullets, bullets.count)
        let visible = enemies.filter { $0.position.y + $0.radius > 0 && $0.position.y < heroY }
        let target = visible.filter { $0.kind != .boss }
            .min { autopilotTimeToLine($0) < autopilotTimeToLine($1) } ?? visible.first
        manualAimPoint = nil
        manualTargetID = target?.id
        if Self.autoStill {
            if !Self.autoStillAim { manualTargetID = nil }
            return
        }
        var standX = target?.position.x ?? arenaSize.width / 2
        // A shield faces down: bank off the top wall so the ball comes down on its open side.
        if Self.autoBank, let target, target.kind == .shielded, let bank = autopilotBankShot(on: target) {
            manualTargetID = nil
            manualAimPoint = bank.aim
            standX = bank.standX
        }
        // Stand under the target (straight shots), firmly so when it is about to get through.
        let pull: CGFloat = target.map { autopilotTimeToLine($0) < 2.5 ? 0.03 : 0.006 } ?? 0.006
        heroTargetX = autopilotSafestX(preferring: standX, pull: pull)
    }

    /// A top-wall bank onto a shielded enemy: where to tap (the spot on the top wall) and where
    /// to stand so the way up passes beside it. Aims at the enemy's mirror image above the wall,
    /// leading its descent. Nil when it's too high up for the way up to clear it.
    private func autopilotBankShot(on enemy: Enemy) -> (aim: CGPoint, standX: CGFloat)? {
        let ballRadius: CGFloat = 7
        let wall = ballRadius
        let speed = mods.ballSpeed * CGFloat((ammo.first ?? .basic).traits(level: ballLevels[ammo.first ?? .basic] ?? 1).speed)
        let origin = CGPoint(x: heroX, y: heroY - 18)
        var target = enemy.position
        for _ in 0..<2 {
            let unfolded = hypot(target.x - origin.x, origin.y + target.y - 2 * wall)
            let flight = Double(max(0, unfolded - enemy.radius - ballRadius) / max(speed, 1))
            target.y = enemy.position.y + enemy.speed * CGFloat(flight)
        }
        guard target.y > wall + 50, target.y < origin.y - 60 else { return nil }
        // The way up crosses the enemy's row (|hero − enemy| · 2(y − wall) / span) from its x.
        let clearance = enemy.radius + ballRadius + 16
        let need = clearance * (origin.y + target.y - 2 * wall) / (2 * (target.y - wall))
        let sides = [target.x - need, target.x + need].filter { $0 >= 24 && $0 <= arenaSize.width - 24 }
        guard let standX = sides.min(by: { abs($0 - heroX) < abs($1 - heroX) }) else { return nil }
        let reach = (origin.y - wall) / (origin.y + target.y - 2 * wall)
        let aim = CGPoint(x: origin.x + (target.x - origin.x) * reach, y: wall)
        return (aim, standX)
    }

    /// A plain player's taste: fusions, then new balls, then ball levels, then passives.
    fileprivate func autopilotPick() -> UpgradeOption? {
        func rank(_ option: UpgradeOption) -> Int {
            switch option {
            case .fuse: 0
            case .newBall: 1
            case .levelBall: 2
            case .passive: 3
            case .pact, .refusePact: 4
            }
        }
        // At the pact altar it walks away: a blind pick stacked Swift Horde up to x1.73 enemy
        // speed and muddied every escape count. `-autoPact YES` takes the first pact instead.
        if upgradeChoices.allSatisfy(\.isPact) {
            return Self.autoPact ? upgradeChoices.first : upgradeChoices.first { if case .refusePact = $0 { true } else { false } }
        }
        return upgradeChoices.filter { !$0.isPact }.min { rank($0) < rank($1) }
    }

    /// Seconds until the enemy reaches the hero's line. Shooters park and fire instead, so they
    /// rank as fairly urgent but never as about to escape.
    private func autopilotTimeToLine(_ enemy: Enemy) -> Double {
        if enemy.kind == .shooter { return 3 }
        let gap = max(0, heroY - enemy.position.y)
        return Double(gap / max(enemy.speed, 1))
    }

    /// Scans the hero's line for the spot that stays under the target while keeping clear of
    /// everything about to land on it (including on the way over).
    private func autopilotSafestX(preferring preferred: CGFloat, pull: CGFloat) -> CGFloat {
        // Shots and falling hot balls move in straight lines; a hot ball's line is its last leg,
        // after its final wall bounce, ending where it lands.
        var rays: [(p: CGPoint, v: CGVector, horizon: CGFloat, reach: CGFloat)] = []
        for ball in balls where ball.isHot && ball.velocity.dy > 0 && ball.mineTimer == nil {
            let t = max(0, (heroY - ball.position.y) / ball.velocity.dy)
            guard t < 2.5 else { continue }
            let (landing, flipped) = autopilotFold(ball.position.x + ball.velocity.dx * t, radius: ball.radius)
            let v = CGVector(dx: flipped ? -ball.velocity.dx : ball.velocity.dx, dy: ball.velocity.dy)
            let start = CGPoint(x: landing - v.dx * t, y: heroY - v.dy * t)
            rays.append((start, v, t + 0.3, Self.heroRadius + ball.radius + 18))
        }
        for shot in bullets where shot.frozenUntil == nil && distance(shot.position, heroPosition) < arenaSize.height * 0.6 {
            rays.append((shot.position, shot.velocity, 1.6, Self.heroRadius + shot.radius + 14))
        }
        var hazards: [(x: CGFloat, t: Double, reach: CGFloat)] = []
        for boss in enemies where boss.kind == .boss {
            if let charge = boss.charge, charge.stage == .windup || charge.stage == .dash {
                hazards.append((charge.target.x, 0.2, Self.heroRadius + boss.radius * 0.75 + 20))
            }
            // Hydra lunges: once the aim locks, the line through the hero's row is set.
            guard let hydra = boss.hydra else { continue }
            for head in 0..<3 {
                let state = hydra.ambush[head]
                let locked = hydra.warning(head)?.locked ?? false
                guard locked || state == .striking else { continue }
                let down = CGFloat(cos(hydra.headings[head]))
                guard down > 0.05 else { continue }
                let side = CGFloat(sin(hydra.headings[head]))
                let start = state == .striking ? hydra.heads[head] : hydra.edge[head]
                let crossing = start.x + side * (heroY - start.y) / down
                let left = state == .striking ? 0.1 : max(0, hydra.warnDuration[head] - hydra.ambushTime[head])
                let reach = (Self.heroRadius + HydraState.headRadius * 0.8 + 18) / max(0.3, down)
                hazards.append((crossing, left, reach))
            }
        }

        let low: CGFloat = 24
        let high = arenaSize.width - 24
        var bestX = heroTargetX
        var bestCost = CGFloat.infinity
        var x = low
        while x <= high {
            var cost = abs(x - preferred) * pull + abs(x - heroTargetX) * 0.0015
            if brokenGround.contains(groundSegment(forX: x)) { cost += 0.3 }
            let pathLow = min(heroX, x)
            let pathHigh = max(heroX, x)
            for hazard in hazards {
                let gap = abs(x - hazard.x)
                if gap < hazard.reach {
                    cost += CGFloat(40 / (hazard.t + 0.15)) * (1 - 0.5 * gap / hazard.reach)
                } else if hazard.t < 0.3, hazard.x > pathLow - hazard.reach, hazard.x < pathHigh + hazard.reach {
                    // Running through it on the way over hurts just the same.
                    cost += CGFloat(20 / (hazard.t + 0.15))
                }
            }
            for ray in rays {
                // Closest approach of the line to the hero standing at x.
                let rx = ray.p.x - x
                let ry = ray.p.y - heroY
                let speed2 = max(1, ray.v.dx * ray.v.dx + ray.v.dy * ray.v.dy)
                let t = min(ray.horizon, max(0, -(rx * ray.v.dx + ry * ray.v.dy) / speed2))
                let miss = hypot(rx + ray.v.dx * t, ry + ray.v.dy * t)
                if miss < ray.reach {
                    cost += 40 / (t + 0.15) * (1 - 0.5 * miss / ray.reach)
                }
                // Already on the hero's row: don't run through it on the way over.
                for soon in [CGFloat(0), 0.08, 0.16] {
                    let px = ray.p.x + ray.v.dx * soon
                    let py = ray.p.y + ray.v.dy * soon
                    if abs(py - heroY) < ray.reach, px > pathLow - ray.reach, px < pathHigh + ray.reach {
                        cost += 30
                    }
                }
            }
            if cost < bestCost {
                bestCost = cost
                bestX = x
            }
            x += 8
        }
        return bestX
    }

    /// Folds a straight-line x back into the arena, mirroring off the side walls like a ball.
    /// Also says whether it ends heading the other way (an odd number of bounces).
    private func autopilotFold(_ x: CGFloat, radius: CGFloat) -> (x: CGFloat, flipped: Bool) {
        let span = max(1, arenaSize.width - 2 * radius)
        var u = (x - radius).truncatingRemainder(dividingBy: 2 * span)
        if u < 0 { u += 2 * span }
        return u <= span ? (radius + u, false) : (radius + 2 * span - u, true)
    }
}
#endif

#if DEBUG
/// Pilot tally of the ball rack by wave band: how long it sat empty with enemies on screen, how
/// long balls stay up, how many time out (14 s) and how many escapes got through with it empty.
struct DebugAmmo {
    struct Band {
        var time = 0.0
        var dry = 0.0
        var ownedTime = 0.0
        var returns = 0
        var flight = 0.0
        var timeouts = 0
        var escapes = 0
        var dryEscapes = 0
        var costly = 0
        var dryCostly = 0
    }
    static let names = ["1-11", "12-16", "17+"]
    var bands = Array(repeating: Band(), count: 3)

    static func band(_ wave: Int) -> Int { wave < 12 ? 0 : wave < 17 ? 1 : 2 }

    mutating func noteTime(_ dt: Double, wave: Int, dry: Bool, owned: Int) {
        let b = Self.band(wave)
        bands[b].time += dt
        bands[b].ownedTime += dt * Double(owned)
        if dry { bands[b].dry += dt }
    }

    mutating func noteReturn(age: Double, wave: Int, timedOut: Bool) {
        let b = Self.band(wave)
        bands[b].returns += 1
        bands[b].flight += age
        if timedOut { bands[b].timeouts += 1 }
    }

    mutating func noteEscape(wave: Int, dry: Bool, costLife: Bool) {
        let b = Self.band(wave)
        bands[b].escapes += 1
        if dry { bands[b].dryEscapes += 1 }
        if costLife { bands[b].costly += 1 }
        if dry, costLife { bands[b].dryCostly += 1 }
    }

    var summary: String {
        zip(Self.names, bands).map { name, b in
            let t = max(b.time, 0.001)
            let n = max(b.returns, 1)
            return "[\(name)] t \(Int(b.time))s seca \(Int((100 * b.dry / t).rounded()))% bolas \(String(format: "%.1f", b.ownedTime / t)) voo \(String(format: "%.2f", b.flight / Double(n)))s timeout \(b.timeouts)/\(b.returns) escapes \(b.escapes) secos \(b.dryEscapes) custaram \(b.costly) secos \(b.dryCostly)"
        }.joined(separator: " ")
    }
}

/// Pilot tally of splitter children: where they hatch and how old they are when they escape.
struct DebugHatch {
    var born: [String: Int] = [:]
    var escapes: [String: Int] = [:]
    var escapesByGap: [String: Int] = [:]
    var bandByID: [Int: String] = [:]
    static let gapBands = ["<150", "150-300", "300-450", ">=450"]
    static let ageBands = ["<0.5", "0.5-1", "1-2", ">=2"]

    static func gapBand(_ gap: CGFloat) -> String {
        gap < 150 ? gapBands[0] : gap < 300 ? gapBands[1] : gap < 450 ? gapBands[2] : gapBands[3]
    }

    static func ageBand(_ age: Double) -> String {
        age < 0.5 ? ageBands[0] : age < 1 ? ageBands[1] : age < 2 ? ageBands[2] : ageBands[3]
    }

    var bornSummary: String { Self.gapBands.map { "\($0) \(escapesByGap[$0] ?? 0)/\(born[$0] ?? 0)" }.joined(separator: ", ") }
    var escapeSummary: String { Self.ageBands.map { "\($0)s \(escapes[$0] ?? 0)" }.joined(separator: ", ") }
}
#endif

#if DEBUG
/// Pilot tally of the HP that comes in against the damage that takes it out, by wave band.
/// Bosses are left out (their HP would swamp a band). `hpIn` = max HP spawned; `effective` =
/// damage that actually removed HP (overkill and hits on the dead don't count); `escapedHP` =
/// HP still on the enemies that got through; `healed` = regen; `shieldLoss` = damage the
/// shielded's shield ate. HP in = effective + escaped + healed-back + still on screen.
struct DebugFlow {
    struct Tally {
        var time = 0.0
        var hpIn = 0.0
        var spawns = 0
        var raw = 0.0
        var effective = 0.0
        var healed = 0.0
        var shieldLoss = 0.0
        var escapedHP = 0.0
        var escapes = 0
        var kills = 0
        var ttk = 0.0
        var depth = 0.0
        var deepKills = 0
        var standingTime = 0.0
        var onScreenTime = 0.0
        var bySource: [String: Double] = [:]
    }
    static let names = ["1-11", "12-16", "17+"]
    var bands = Array(repeating: Tally(), count: 3)
    var current = Tally()
    var bornAt: [Int: Double] = [:]

    private mutating func update(_ wave: Int, _ change: (inout Tally) -> Void) {
        change(&bands[DebugAmmo.band(wave)])
        change(&current)
    }

    mutating func resetWave() { current = Tally() }

    mutating func noteTime(_ dt: Double, wave: Int, standing: Double, onScreen: Int) {
        update(wave) { t in
            t.time += dt
            t.standingTime += standing * dt
            t.onScreenTime += Double(onScreen) * dt
        }
    }

    mutating func noteSpawn(_ enemy: Enemy, wave: Int, time: Double) {
        guard enemy.kind != .boss else { return }
        bornAt[enemy.id] = time
        update(wave) { t in
            t.hpIn += enemy.health
            t.spawns += 1
        }
    }

    mutating func noteDamage(_ enemy: Enemy, amount: Double, source: String, wave: Int) {
        guard enemy.kind != .boss, amount > 0 else { return }
        let effective = min(amount, max(0, enemy.health))
        update(wave) { t in
            t.raw += amount
            t.effective += effective
            t.bySource[source, default: 0] += effective
        }
    }

    mutating func noteHeal(_ enemy: Enemy, amount: Double, wave: Int) {
        guard amount > 0 else { return }
        update(wave) { $0.healed += amount }
    }

    mutating func noteShieldLoss(_ amount: Double, wave: Int) {
        update(wave) { $0.shieldLoss += amount }
    }

    mutating func noteKill(_ enemy: Enemy, wave: Int, time: Double, depth: Double) {
        guard enemy.kind != .boss else { return }
        let age = bornAt.removeValue(forKey: enemy.id).map { time - $0 } ?? 0
        update(wave) { t in
            t.kills += 1
            t.ttk += age
            t.depth += depth
            if depth >= 0.75 { t.deepKills += 1 }
        }
    }

    mutating func noteEscape(_ enemy: Enemy, wave: Int) {
        bornAt.removeValue(forKey: enemy.id)
        update(wave) { t in
            t.escapes += 1
            t.escapedHP += max(0, enemy.health)
        }
    }

    private static func f(_ value: Double, _ digits: Int = 0) -> String { String(format: "%.\(digits)f", value) }

    private static func line(_ t: Tally, sources: Bool) -> String {
        let time = max(t.time, 0.001)
        let hpIn = max(t.hpIn, 0.001)
        let kills = max(t.kills, 1)
        var text = "t \(f(t.time))s · entra \(f(t.hpIn / time))/s · dano \(f(t.effective / time))/s (bruto \(f(t.raw / time))) · razão \(f(t.effective / hpIn, 2)) · escapou \(f(100 * t.escapedHP / hpIn, 1))% da vida (\(t.escapes)/\(t.spawns)) · cura \(f(100 * t.healed / hpIn, 1))% · escudo comeu \(f(100 * t.shieldLoss / hpIn, 1))% · vida na tela \(f(t.standingTime / time)) em \(f(t.onScreenTime / time, 1)) inimigos · abate em \(f(t.ttk / Double(kills), 1))s a \(f(100 * t.depth / Double(kills)))% da descida (\(f(100 * Double(t.deepKills) / Double(kills)))% depois de 75%)"
        if sources {
            let total = max(t.effective, 0.001)
            let top = t.bySource.sorted { $0.value > $1.value }.prefix(5)
            text += " · fontes " + top.map { "\($0.key) \(f(100 * $0.value / total))%" }.joined(separator: " ")
        }
        return text
    }

    var waveLine: String { Self.line(current, sources: false) }

    var summary: String {
        zip(Self.names, bands).map { "[\($0)] \(Self.line($1, sources: true))" }.joined(separator: " ")
    }
}
#endif
