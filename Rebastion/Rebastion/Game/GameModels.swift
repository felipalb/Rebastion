import SwiftUI
import UIKit

enum GamePhase: Equatable {
    case menu
    case playing
    case paused
    case choosingUpgrade
    case gameOver
}

// MARK: - Enemies

enum EnemyKind: CaseIterable, Equatable {
    case grunt
    case runner
    case tank
    case splitter
    case shooter
    case shielded
    case bomber
    case boss

    var baseHealth: Double {
        switch self {
        case .grunt: 20
        case .runner: 12
        case .tank: 55
        case .splitter: 32
        case .shooter: 26
        case .shielded: 45
        case .bomber: 18
        case .boss: 760
        }
    }

    var speedScale: Double {
        switch self {
        case .grunt: 1
        case .runner: 1.8
        case .tank: 0.6
        case .splitter: 0.9
        case .shooter: 0.85
        case .shielded: 0.7
        case .bomber: 1.5
        case .boss: 0.5
        }
    }

    /// How a flyer travels down the arena. `surge` is how much each wingbeat speeds up and
    /// slows down the descent (the average speed stays the same), `beat` its rate in radians
    /// per second; `glide` is the peak sideways speed of a lazy weave and `weave` its rate.
    /// Shooters and bosses hold a post and move on their own.
    var flight: (surge: Double, beat: Double, glide: CGFloat, weave: Double) {
        switch self {
        case .grunt: (0.35, 5, 16, 1.3)
        case .runner: (0.2, 4, 46, 1.6)
        case .tank, .shielded: (0.12, 2, 10, 0.8)
        case .splitter: (0.5, 3.2, 12, 1)
        case .bomber: (0.25, 6, 34, 2.1)
        case .shooter, .boss: (0, 0, 0, 0)
        }
    }

    var radius: CGFloat {
        switch self {
        case .grunt: 18
        case .runner: 13
        case .tank: 24
        case .splitter: 19
        case .shooter: 17
        case .shielded: 22
        case .bomber: 15
        case .boss: 40
        }
    }

    var reward: Int {
        switch self {
        case .grunt: 25
        case .runner: 22
        case .tank: 48
        case .splitter: 42
        case .shooter: 45
        case .shielded: 55
        case .bomber: 35
        case .boss: 400
        }
    }

    var experience: Int {
        switch self {
        case .grunt: 4
        case .runner: 3
        case .tank: 8
        case .splitter: 6
        case .shooter: 6
        case .shielded: 8
        case .bomber: 5
        case .boss: 60
        }
    }

    /// Prefix of the animation frames (`<base>_<Action>_0N`). Bosses use `BossVariant.animationBase`.
    var animationBase: String {
        switch self {
        case .grunt: "SpriteGrunt"
        case .runner: "SpriteRunner"
        case .tank, .shielded: "SpriteTank"
        case .splitter: "SpriteSplitter"
        case .shooter: "SpriteShooter"
        case .bomber: "SpriteBomber"
        case .boss: "SpriteBoss"
        }
    }

    /// Tint applied over the shared sprite so variants read differently.
    var tint: UIColor? {
        switch self {
        case .shielded: UIColor(red: 0.35, green: 0.55, blue: 1, alpha: 1)
        default: nil
        }
    }

    var particleColor: UIColor {
        switch self {
        case .grunt: Neon.violet
        case .runner: Neon.coral
        case .tank: UIColor.orange
        case .splitter: Neon.lime
        case .shooter: Neon.cyan
        case .shielded: UIColor(red: 0.35, green: 0.55, blue: 1, alpha: 1)
        case .bomber: UIColor.orange
        case .boss: Neon.coral
        }
    }

    /// Art for this enemy's own shots (`Projectiles/Enemies`, frames `<art>_01…04`).
    var shotArt: String {
        switch self {
        case .grunt: "SpriteShot_Grunt"
        case .runner: "SpriteShot_Runner"
        case .tank, .shielded: "SpriteShot_Tank"
        case .splitter: "SpriteShot_Splitter"
        case .shooter: "SpriteShot_Shooter"
        case .bomber: "SpriteShot_Bomber"
        case .boss: "SpriteShot_BossVoid"
        }
    }

    /// Signature behavior of this enemy's standard shots.
    var shotTrick: ShotTrick {
        switch self {
        case .grunt: .shatter
        case .tank: .fuse
        case .splitter: .fork
        case .shielded: .homing
        case .shooter: .surge
        case .bomber: .lunge
        case .runner, .boss: .none
        }
    }

    /// Enemies that stop at a given height and attack instead of marching down.
    var holdsPosition: Bool { self == .shooter || self == .boss }
}

/// Bosses rotate every boss wave; each has its own art and opening attack.
enum BossVariant: CaseIterable, Equatable {
    case void
    case hydra
    case mecha
    case seraph

    static func forWave(_ wave: Int) -> BossVariant {
        allCases[max(0, wave / 5 - 1) % allCases.count]
    }

    var title: String {
        switch self {
        case .void: "SOBERANO DO VAZIO"
        case .hydra: "HIDRA NEON"
        case .mecha: "COLOSSO MECHA"
        case .seraph: "SERAFIM DE LÂMINAS"
        }
    }

    var animationBase: String {
        switch self {
        case .void: "SpriteBoss"
        case .hydra: "SpriteBossHydra"
        case .mecha: "SpriteBossMecha"
        case .seraph: "SpriteBossSeraph"
        }
    }

    var shotArt: String {
        switch self {
        case .void: "SpriteShot_BossVoid"
        case .hydra: "SpriteShot_BossHydra"
        case .mecha: "SpriteShot_BossMecha"
        case .seraph: "SpriteShot_BossSeraph"
        }
    }

    /// The Mecha and the Seraph transform at full fury and switch to a special attack.
    var hasFinale: Bool { self == .mecha || self == .seraph }

    /// Per-boss health tweak on top of the wave scaling.
    var healthScale: Double {
        switch self {
        case .seraph: 0.75
        case .void, .hydra, .mecha: 1
        }
    }

    /// Spells out the evolved form's rules on the "FÚRIA TOTAL" banner.
    var finaleSubtitle: String? {
        switch self {
        case .mecha: "CANHÕES ATIVOS · ULT BLOQUEADA"
        case .seraph: "ESPADAS −2 ♥ · CONTROLES INVERTIDOS"
        case .void, .hydra: nil
        }
    }

    var color: UIColor {
        switch self {
        case .void: Neon.magenta
        case .hydra: Neon.lime
        case .mecha: UIColor.orange
        case .seraph: Neon.cyan
        }
    }
}

enum WaveModifier: CaseIterable, Equatable {
    case standard
    case frenzy
    case armored
    case swarm

    var title: String {
        switch self {
        case .standard: "INVASÃO"
        case .frenzy: "FRENESI"
        case .armored: "BLINDADOS"
        case .swarm: "ENXAME"
        }
    }
}

// MARK: - Enemy shots

/// What an enemy's own standard shot does besides flying straight. Every trick grows a tier as
/// the threat climbs (see `GameEngine.trickTier`), so the same enemy keeps getting nastier.
enum ShotTrick: Equatable {
    case none
    /// Grunt. Bursts into 3/4/5 shards when a ball breaks it.
    case shatter
    /// Tank. Slow mortar that blows into a ring of 6/8/10 shards unless broken first.
    case fuse
    /// Splitter. Forks into 2/3/4 shots mid-flight.
    case fork
    /// Shielded. Steers toward the hero for a while, harder each tier.
    case homing
    /// Shooter. Leaves slow, then accelerates well past normal speed.
    case surge
    /// Bomber's death ring. Drifts out, stops, then darts at the hero.
    case lunge

    /// Seconds before a mortar blows.
    static let fuseTime = 1.3

    /// Banner shown the first time a run meets this trick.
    var introSubtitle: String? {
        switch self {
        case .none: nil
        case .shatter: "SE ESTILHAÇA AO SER ATINGIDO"
        case .fuse: "EXPLODE EM ANEL: ACERTE ANTES!"
        case .fork: "SE BIFURCA NO AR"
        case .homing: "TELEGUIADO: PERSEGUE VOCÊ"
        case .surge: "ACELERA NO CAMINHO"
        case .lunge: "PARA E DISPARA EM VOCÊ"
        }
    }
}

/// Enemy projectile types. Tougher kinds unlock as the run goes deeper.
enum BulletKind: CaseIterable, Equatable {
    /// Red star (the shooter's own art). Flies through the balls: dodge it. Only a Magnético
    /// ball breaks it (and a shatter-trick one, which bursts into shards). See `Bullet.swattable`.
    case standard
    /// Violet, blunt star. Flies through the balls too: dodge it or clear it with the Pulse.
    case armored
    /// Big orange star. The one regular shot meant to be shot down: two ball hits break it.
    /// Costs two lives.
    case heavy
    /// Black star seen only past `GameEngine.lethalScoreThreshold`. Unbreakable and ends the run.
    case lethal
    /// The evolved Seraph's thrown swords. Unbreakable and cost two lives.
    case sword
    /// The evolved Mecha's arm-cannon rounds. Iron balls: they fly through the player's balls,
    /// like every boss shot.
    case cannonball

    /// Kinds that only bosses fire; never rolled into regular volleys.
    var isBossOnly: Bool { self == .sword || self == .cannonball }

    /// Threat level (see `GameEngine.threat`) where each kind starts creeping into volleys; its
    /// share then grows a little with every level. Lethal is gated by score instead.
    static let armoredDebut = 5.0
    static let heavyDebut = 11.0

    /// Banner shown the first time a run meets this kind.
    var introSubtitle: String? {
        switch self {
        case .standard: nil
        case .armored: "ROXOS: SÓ O MAGNÉTICO QUEBRA"
        case .heavy: "LARANJA: QUEBRE COM 2 GOLPES · −2 ♥"
        case .lethal, .sword, .cannonball: nil
        }
    }

    /// Art for the tougher kinds (`Projectiles/Bullets`). Standard shots use the shooter's own
    /// art instead; the others keep a shared look so their rules read at a glance.
    var art: String {
        switch self {
        case .standard: "SpriteBullet_Standard"
        case .armored: "SpriteBullet_Armored"
        case .heavy: "SpriteBullet_Heavy"
        case .lethal: "SpriteBullet_Lethal"
        case .sword: "SpriteBossSeraphSword_Attack"
        // Drawn procedurally by the scene (no asset frames).
        case .cannonball: "Procedural_Cannonball"
        }
    }

    var damage: Int {
        switch self {
        case .standard, .armored, .cannonball: 1
        case .heavy, .sword: 2
        case .lethal: 0
        }
    }

    var health: Int { self == .heavy ? 2 : 1 }

    var radius: CGFloat {
        switch self {
        case .standard: 7
        case .armored: 8
        case .heavy: 10
        case .lethal: 11
        case .sword: 13
        case .cannonball: 9
        }
    }

    var speedScale: CGFloat {
        switch self {
        case .standard: 1
        case .armored: 0.9
        case .heavy: 0.75
        case .lethal: 0.6
        case .sword, .cannonball: 1
        }
    }
}

// MARK: - Balls

struct BallTraits {
    var damage = 1.0
    var speed = 1.0
    var pierce = 0
    var burnFactor = 0.0
    var burnDuration = 0.0
    var slow = 0.0
    var slowDuration = 0.0
    var freezeChance = 0.0
    var freezeDuration = 0.0
    var chains = 0
    var chainDamage = 0.0
    var poisonStacks = 0
    var poisonFactor = 0.0
    var aoeRadius: CGFloat = 0
    var aoeDamage = 0.0
    var aoeAppliesStatus = false
    var lifestealKills = 0
    var spreadsPoison = false
    /// Magnético: pulls enemy shots within this radius and breaks even armored ones.
    var magnetRadius: CGFloat = 0
    /// Campo Criogênico: pulled shots freeze in the air into a shield instead of breaking.
    var freezesShots = false
    /// Prisma: extra copies thrown off on a wall ricochet, and how many generations may split.
    var splitCount = 0
    var splitGenerations = 0
    /// Gravitacional: mini-vortex left on impact.
    var vortexRadius: CGFloat = 0
    var vortexDuration = 0.0
    /// Supernova: the vortex collapses into a blast of this radius (damage × baseDamage).
    var vortexBlastRadius: CGFloat = 0
    var vortexBlastDamage = 0.0
    /// Elástico: per pierced enemy, +damage and +size; a wall bounce resets it.
    var growthPerPierce = 0.0
    /// Mina: sticks on first contact and blows up after `mineFuse` seconds.
    var mineFuse = 0.0
}

enum BallType: String, CaseIterable, Codable, Identifiable {
    case basic
    case fire
    case ice
    case lightning
    case poison
    case explosive
    case ghost
    case vampire
    case steam
    case plasma
    case glacier
    case toxicBomb
    case specter
    case napalm
    case plague
    case magnetic
    case prism
    case gravity
    case elastic
    case mine
    case supernova
    case rainbowLaser
    case cryoField

    var id: String { rawValue }

    static let elemental: [BallType] = [.fire, .ice, .lightning, .poison, .explosive, .ghost, .vampire,
                                        .magnetic, .prism, .gravity, .elastic, .mine]
    static let maxLevel = 3

    var gearSlot: HeroGearSlot {
        switch self {
        case .lightning, .glacier, .prism, .rainbowLaser: .ionCrown
        case .fire, .explosive, .napalm, .mine, .supernova: .shoulderPods
        case .basic, .steam, .elastic: .starCore
        case .ghost, .vampire, .specter, .gravity: .voidCape
        case .ice, .plasma, .magnetic, .cryoField: .reactorHalo
        case .poison, .toxicBomb, .plague: .plasmaOrbit
        }
    }

    /// (ingredient A, ingredient B, result). Both ingredients must be at max level.
    static let recipes: [(BallType, BallType, BallType)] = [
        (.fire, .ice, .steam),
        (.fire, .lightning, .plasma),
        (.ice, .lightning, .glacier),
        (.poison, .explosive, .toxicBomb),
        (.ghost, .vampire, .specter),
        (.fire, .explosive, .napalm),
        (.poison, .ghost, .plague),
        (.gravity, .explosive, .supernova),
        (.prism, .lightning, .rainbowLaser),
        (.magnetic, .ice, .cryoField),
    ]

    var isFusion: Bool { BallType.recipes.contains { $0.2 == self } }

    var recipe: (BallType, BallType)? {
        BallType.recipes.first { $0.2 == self }.map { ($0.0, $0.1) }
    }

    var title: String {
        switch self {
        case .basic: "Tiro Básico"
        case .fire: "Tiro Ígneo"
        case .ice: "Tiro Glacial"
        case .lightning: "Tiro Voltaico"
        case .poison: "Tiro Tóxico"
        case .explosive: "Tiro Detonador"
        case .ghost: "Tiro Fantasma"
        case .vampire: "Tiro Vampírico"
        case .steam: "Névoa Escaldante"
        case .plasma: "Núcleo de Plasma"
        case .glacier: "Tempestade Glacial"
        case .toxicBomb: "Bomba Tóxica"
        case .specter: "Espectro Faminto"
        case .napalm: "Napalm Neon"
        case .plague: "Praga Errante"
        case .magnetic: "Tiro Magnético"
        case .prism: "Tiro Prisma"
        case .gravity: "Tiro Gravitacional"
        case .elastic: "Tiro Elástico"
        case .mine: "Tiro Mina"
        case .supernova: "Supernova"
        case .rainbowLaser: "Laser Arco-íris"
        case .cryoField: "Campo Criogênico"
        }
    }

    var detail: String {
        switch self {
        case .basic: "Ricocheteia e volta. Simples e confiável."
        case .fire: "Incendeia o alvo: dano contínuo por 3s."
        case .ice: "Desacelera inimigos e pode congelá-los."
        case .lightning: "Raios saltam para inimigos próximos."
        case .poison: "Acumula veneno que corrói com o tempo."
        case .explosive: "Explode no impacto, atingindo a área."
        case .ghost: "Atravessa vários inimigos antes de quicar."
        case .vampire: "Abates com ele restauram vida."
        case .steam: "Explosões de vapor que queimam e desaceleram."
        case .plasma: "Raios em cadeia que incendeiam e explodem."
        case .glacier: "Raios congelantes que saltam entre alvos."
        case .toxicBomb: "Explosões que espalham veneno pesado."
        case .specter: "Atravessa quase tudo e drena vida."
        case .napalm: "Explosões enormes que deixam tudo em chamas."
        case .plague: "Veneno que contagia ao matar o hospedeiro."
        case .magnetic: "Atrai tiros inimigos próximos e rebate até os blindados."
        case .prism: "Divide-se em 3 no primeiro ricochete na parede."
        case .gravity: "No impacto, um mini-vórtice agrupa os inimigos por 1s."
        case .elastic: "Cresce em tamanho e dano a cada inimigo atravessado."
        case .mine: "Gruda no inimigo ou na parede e explode após 1,5s."
        case .supernova: "Vórtice enorme que suga a horda e colapsa numa explosão."
        case .rainbowLaser: "Divide-se a cada ricochete e dispara raios em cadeia."
        case .cryoField: "Congela tiros inimigos no ar, formando um escudo."
        }
    }

    var symbol: String {
        switch self {
        case .basic: "circle.fill"
        case .fire: "flame.fill"
        case .ice: "snowflake"
        case .lightning: "bolt.fill"
        case .poison: "drop.fill"
        case .explosive: "burst.fill"
        case .ghost: "circle.dashed"
        case .vampire: "heart.fill"
        case .steam: "cloud.fill"
        case .plasma: "atom"
        case .glacier: "tornado"
        case .toxicBomb: "aqi.high"
        case .specter: "sparkles"
        case .napalm: "flame.circle.fill"
        case .plague: "allergens"
        case .magnetic: "dot.radiowaves.left.and.right"
        case .prism: "triangle.fill"
        case .gravity: "circle.circle.fill"
        case .elastic: "arrow.up.left.and.arrow.down.right"
        case .mine: "smallcircle.filled.circle"
        case .supernova: "sun.max.fill"
        case .rainbowLaser: "rays"
        case .cryoField: "snowflake.circle.fill"
        }
    }

    /// Asset catalog prefix for this ball's 4-frame animated projectile (`Projectiles/Hero/<Type>`).
    var shotArt: String {
        switch self {
        case .basic: "SpriteShot_Hero_Basic"
        case .fire: "SpriteShot_Hero_Fire"
        case .ice: "SpriteShot_Hero_Ice"
        case .lightning: "SpriteShot_Hero_Lightning"
        case .poison: "SpriteShot_Hero_Poison"
        case .explosive: "SpriteShot_Hero_Explosive"
        case .ghost: "SpriteShot_Hero_Ghost"
        case .vampire: "SpriteShot_Hero_Vampire"
        case .steam: "SpriteShot_Hero_Steam"
        case .plasma: "SpriteShot_Hero_Plasma"
        case .glacier: "SpriteShot_Hero_Glacier"
        case .toxicBomb: "SpriteShot_Hero_ToxicBomb"
        case .specter: "SpriteShot_Hero_Specter"
        case .napalm: "SpriteShot_Hero_Napalm"
        case .plague: "SpriteShot_Hero_Plague"
        // No dedicated art yet: these borrow a close shape and are tinted in their own color.
        case .magnetic: "SpriteShot_Hero_Lightning"
        case .prism: "SpriteShot_Hero_Plasma"
        case .gravity: "SpriteShot_Hero_Specter"
        case .elastic: "SpriteShot_Hero_Basic"
        case .mine: "SpriteShot_Hero_Explosive"
        case .supernova: "SpriteShot_Hero_Napalm"
        case .rainbowLaser: "SpriteShot_Hero_Plasma"
        case .cryoField: "SpriteShot_Hero_Glacier"
        }
    }

    /// Shots drawn with another ball's art get washed in their own color so they read apart.
    var tintsArt: Bool {
        switch self {
        case .magnetic, .prism, .gravity, .elastic, .mine, .supernova, .rainbowLaser, .cryoField: true
        default: false
        }
    }

    /// Non-red elemental & fusion palette (pure red is reserved exclusively for enemy shots and heated danger ricochets).
    var uiColor: UIColor {
        switch self {
        case .basic: Neon.cyan
        case .fire: UIColor(red: 1, green: 0.62, blue: 0.08, alpha: 1)
        case .ice: UIColor(red: 0.45, green: 0.88, blue: 1, alpha: 1)
        case .lightning: UIColor(red: 1, green: 0.94, blue: 0.22, alpha: 1)
        case .poison: UIColor(red: 0.42, green: 0.98, blue: 0.28, alpha: 1)
        case .explosive: UIColor(red: 1, green: 0.76, blue: 0.18, alpha: 1)
        case .ghost: UIColor(red: 0.78, green: 0.86, blue: 1, alpha: 1)
        case .vampire: UIColor(red: 0.78, green: 0.28, blue: 0.98, alpha: 1)
        case .steam: UIColor(red: 0.68, green: 0.96, blue: 0.94, alpha: 1)
        case .plasma: UIColor(red: 0.92, green: 0.42, blue: 1, alpha: 1)
        case .glacier: UIColor(red: 0.28, green: 0.78, blue: 1, alpha: 1)
        case .toxicBomb: UIColor(red: 0.72, green: 1, blue: 0.14, alpha: 1)
        case .specter: UIColor(red: 0.64, green: 0.48, blue: 1, alpha: 1)
        case .napalm: UIColor(red: 1, green: 0.68, blue: 0.05, alpha: 1)
        case .plague: UIColor(red: 0.18, green: 0.94, blue: 0.64, alpha: 1)
        case .magnetic: UIColor(red: 0.55, green: 0.7, blue: 1, alpha: 1)
        case .prism: UIColor(red: 0.95, green: 0.95, blue: 1, alpha: 1)
        case .gravity: UIColor(red: 0.5, green: 0.3, blue: 0.95, alpha: 1)
        case .elastic: UIColor(red: 0.3, green: 1, blue: 0.75, alpha: 1)
        case .mine: UIColor(red: 0.95, green: 0.85, blue: 0.3, alpha: 1)
        case .supernova: UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 1)
        case .rainbowLaser: UIColor(red: 1, green: 0.55, blue: 0.95, alpha: 1)
        case .cryoField: UIColor(red: 0.62, green: 0.95, blue: 1, alpha: 1)
        }
    }

    var color: Color { Color(uiColor: uiColor) }

    /// Trail left behind the shot. Always a cool hue (cyan, blue, violet, green): the warm reds,
    /// oranges and yellows stay reserved for enemy fire and heated ricochets, so a glance at the
    /// sky tells friend from foe even when fire, lightning or napalm shots are flying.
    var trailColor: UIColor {
        switch self {
        case .basic: Neon.cyan
        case .fire: UIColor(red: 0.42, green: 0.52, blue: 1, alpha: 1)
        case .ice: UIColor(red: 0.6, green: 0.92, blue: 1, alpha: 1)
        case .lightning: UIColor(red: 0.62, green: 0.86, blue: 1, alpha: 1)
        case .poison: UIColor(red: 0.42, green: 0.98, blue: 0.28, alpha: 1)
        case .explosive: UIColor(red: 0.16, green: 0.98, blue: 0.82, alpha: 1)
        case .ghost: UIColor(red: 0.8, green: 0.84, blue: 1, alpha: 1)
        case .vampire: UIColor(red: 0.6, green: 0.3, blue: 1, alpha: 1)
        case .steam: UIColor(red: 0.62, green: 1, blue: 0.92, alpha: 1)
        case .plasma: UIColor(red: 0.72, green: 0.42, blue: 1, alpha: 1)
        case .glacier: UIColor(red: 0.28, green: 0.7, blue: 1, alpha: 1)
        case .toxicBomb: UIColor(red: 0.6, green: 1, blue: 0.2, alpha: 1)
        case .specter: UIColor(red: 0.54, green: 0.58, blue: 1, alpha: 1)
        case .napalm: UIColor(red: 0.22, green: 0.92, blue: 0.62, alpha: 1)
        case .plague: UIColor(red: 0.16, green: 0.82, blue: 0.42, alpha: 1)
        case .magnetic: UIColor(red: 0.45, green: 0.6, blue: 1, alpha: 1)
        case .prism: UIColor(red: 0.85, green: 0.9, blue: 1, alpha: 1)
        case .gravity: UIColor(red: 0.45, green: 0.32, blue: 1, alpha: 1)
        case .elastic: UIColor(red: 0.25, green: 0.95, blue: 0.7, alpha: 1)
        case .mine: UIColor(red: 0.4, green: 0.85, blue: 0.9, alpha: 1)
        case .supernova: UIColor(red: 0.55, green: 0.45, blue: 1, alpha: 1)
        case .rainbowLaser: UIColor(red: 0.8, green: 0.5, blue: 1, alpha: 1)
        case .cryoField: UIColor(red: 0.55, green: 0.92, blue: 1, alpha: 1)
        }
    }

    func traits(level: Int) -> BallTraits {
        let lvl = max(1, level)
        let scale = 1 + 0.35 * Double(lvl - 1)
        var t = BallTraits()
        switch self {
        case .basic:
            t.damage = 1
        case .fire:
            t.damage = 0.9 * scale
            t.burnFactor = 0.45 * scale
            t.burnDuration = 3
        case .ice:
            t.damage = 0.85 * scale
            t.slow = 0.35 + 0.08 * Double(lvl - 1)
            t.slowDuration = 2
            t.freezeChance = 0.08 + 0.06 * Double(lvl - 1)
            t.freezeDuration = 1
        case .lightning:
            t.damage = 0.8 * scale
            t.chains = 1 + lvl
            t.chainDamage = 0.55 * scale
        case .poison:
            t.damage = 0.7 * scale
            t.poisonStacks = lvl >= 3 ? 2 : 1
            t.poisonFactor = 0.28 * scale
        case .explosive:
            t.damage = 0.9 * scale
            t.aoeRadius = 52 + 8 * CGFloat(lvl)
            t.aoeDamage = 0.55 * scale
        case .ghost:
            t.damage = 0.85 * scale
            t.pierce = 2 + lvl
        case .vampire:
            t.damage = 0.95 * scale
            t.lifestealKills = max(6, 14 - 3 * (lvl - 1))
        case .steam:
            t.damage = 1.3
            t.burnFactor = 0.6
            t.burnDuration = 3
            t.slow = 0.45
            t.slowDuration = 2.5
            t.aoeRadius = 60
            t.aoeDamage = 0.5
            t.aoeAppliesStatus = true
        case .plasma:
            t.damage = 1.4
            t.chains = 4
            t.chainDamage = 0.8
            t.burnFactor = 0.5
            t.burnDuration = 2.5
            t.aoeRadius = 40
            t.aoeDamage = 0.6
        case .glacier:
            t.damage = 1.2
            t.chains = 4
            t.chainDamage = 0.7
            t.slow = 0.5
            t.slowDuration = 2.5
            t.freezeChance = 0.35
            t.freezeDuration = 1.4
        case .toxicBomb:
            t.damage = 1.1
            t.aoeRadius = 80
            t.aoeDamage = 0.6
            t.poisonStacks = 2
            t.poisonFactor = 0.4
            t.aoeAppliesStatus = true
        case .specter:
            t.damage = 1.5
            t.pierce = 8
            t.lifestealKills = 5
        case .napalm:
            t.damage = 1.3
            t.aoeRadius = 85
            t.aoeDamage = 0.7
            t.burnFactor = 0.8
            t.burnDuration = 4
            t.aoeAppliesStatus = true
        case .plague:
            t.damage = 1.1
            t.pierce = 4
            t.poisonStacks = 2
            t.poisonFactor = 0.4
            t.spreadsPoison = true
        case .magnetic:
            t.damage = 0.85 * scale
            t.magnetRadius = 55 + 15 * CGFloat(lvl)
        case .prism:
            t.damage = 0.8 * scale
            t.splitCount = lvl >= 3 ? 4 : 2
            t.splitGenerations = 1
        case .gravity:
            t.damage = 0.85 * scale
            t.vortexRadius = 70 + 12 * CGFloat(lvl)
            t.vortexDuration = 1
        case .elastic:
            t.damage = 0.8 * scale
            t.pierce = 2 + lvl
            t.growthPerPierce = 0.25 + 0.05 * Double(lvl - 1)
        case .mine:
            t.damage = 0.7 * scale
            t.mineFuse = 1.5
            t.aoeRadius = 62 + 10 * CGFloat(lvl)
            t.aoeDamage = 1.1 * scale
        case .supernova:
            t.damage = 1.4
            t.vortexRadius = 115
            t.vortexDuration = 1.2
            t.vortexBlastRadius = 120
            t.vortexBlastDamage = 1.8
        case .rainbowLaser:
            t.damage = 1.3
            t.pierce = 2
            t.chains = 3
            t.chainDamage = 0.75
            t.splitCount = 2
            t.splitGenerations = 2
        case .cryoField:
            t.damage = 1.2
            t.magnetRadius = 115
            t.freezesShots = true
            t.slow = 0.5
            t.slowDuration = 2.5
            t.freezeChance = 0.3
            t.freezeDuration = 1.2
        }
        return t
    }
}

// MARK: - Passive upgrades

enum UpgradeRarity: Int, Comparable {
    case common
    case rare
    case legendary
    case fusion

    static func < (lhs: UpgradeRarity, rhs: UpgradeRarity) -> Bool { lhs.rawValue < rhs.rawValue }

    var label: String {
        switch self {
        case .common: "COMUM"
        case .rare: "RARO"
        case .legendary: "LENDÁRIO"
        case .fusion: "FUSÃO"
        }
    }

    var color: Color {
        switch self {
        case .common: .secondary
        case .rare: GamePalette.cyan
        case .legendary: .orange
        case .fusion: GamePalette.magenta
        }
    }

    var assetSuffix: String {
        switch self {
        case .common: "Common"
        case .rare: "Rare"
        case .legendary: "Legendary"
        case .fusion: "Fusion"
        }
    }
}

enum Passive: String, CaseIterable, Identifiable {
    case extraBall
    case heavyCore
    case overdrive
    case fortify
    case criticalMass
    case piercingRounds
    case rapidVolley
    case bankShot
    case lifeSteal
    case pulseReactor
    case cryoCore
    case bountyHunter
    case lastStand
    case counterStrike
    case engineer
    case echo
    case sharpRicochet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .extraBall: "Tiro Gêmeo"
        case .heavyCore: "Núcleo Pesado"
        case .overdrive: "Sobrecarga"
        case .fortify: "Escudo de Pulso"
        case .criticalMass: "Massa Crítica"
        case .piercingRounds: "Perfuração Quântica"
        case .rapidVolley: "Gatilho Neural"
        case .bankShot: "Tabela Perfeita"
        case .lifeSteal: "Sifão Vital"
        case .pulseReactor: "Reator de Pulso"
        case .cryoCore: "Núcleo Criogênico"
        case .bountyHunter: "Caçador de Recompensa"
        case .lastStand: "Última Resistência"
        case .counterStrike: "Contra-golpe"
        case .engineer: "Engenheiro"
        case .echo: "Eco"
        case .sharpRicochet: "Ricochete Afiado"
        }
    }

    var detail: String {
        switch self {
        case .extraBall: "+1 tiro básico no arsenal"
        case .heavyCore: "+25% de dano · tiros 8% mais lentos"
        case .overdrive: "+20% velocidade dos tiros · lançamento 10% mais rápido"
        case .fortify: "+1 vida e recarrega 20% da Ultimate"
        case .criticalMass: "+12% de chance de crítico (dano x2,5)"
        case .piercingRounds: "Todos os tiros atravessam +1 inimigo"
        case .rapidVolley: "Lançamento 25% mais rápido · −8% de dano"
        case .bankShot: "+12% de dano por ricochete na parede (até 5)"
        case .lifeSteal: "Cure 1 vida a cada 25 abates"
        case .pulseReactor: "+40% de dano e +20% de recarga da Ultimate"
        case .cryoCore: "Inimigos 15% mais lentos · mas ganham 10% de vida"
        case .bountyHunter: "+50% pontos, +25% núcleos · mais elites"
        case .lastStand: "+80% de dano quando resta apenas 1 vida"
        case .counterStrike: "Rebater tiro inimigo carrega a Ultimate · Nv 3: o tiro volta como bola"
        case .engineer: "Conserta 1 placa quebrada do chão a cada onda"
        case .echo: "A cada 10 lançamentos, dispara um tiro duplo"
        case .sharpRicochet: "+5% de crítico por ricochete na parede até o próximo acerto"
        }
    }

    var symbol: String {
        switch self {
        case .extraBall: "circle.grid.2x2.fill"
        case .heavyCore: "scope"
        case .overdrive: "bolt.fill"
        case .fortify: "shield.lefthalf.filled"
        case .criticalMass: "burst.fill"
        case .piercingRounds: "arrow.up.and.down.and.arrow.left.and.right"
        case .rapidVolley: "timer"
        case .bankShot: "arrow.triangle.swap"
        case .lifeSteal: "heart.text.clipboard.fill"
        case .pulseReactor: "bolt.circle.fill"
        case .cryoCore: "thermometer.snowflake"
        case .bountyHunter: "target"
        case .lastStand: "flame.fill"
        case .counterStrike: "arrow.uturn.up"
        case .engineer: "wrench.and.screwdriver.fill"
        case .echo: "waveform"
        case .sharpRicochet: "arrow.up.right.and.arrow.down.left"
        }
    }

    var rarity: UpgradeRarity {
        switch self {
        case .lastStand, .lifeSteal: .legendary
        case .criticalMass, .pulseReactor, .cryoCore, .bountyHunter, .bankShot,
             .counterStrike, .engineer, .sharpRicochet: .rare
        default: .common
        }
    }

    var maxLevel: Int {
        switch self {
        case .extraBall: 6
        case .criticalMass, .piercingRounds: 4
        case .rapidVolley, .heavyCore, .overdrive: 5
        case .cryoCore, .lifeSteal, .bankShot, .pulseReactor, .bountyHunter,
             .counterStrike, .echo, .sharpRicochet: 3
        case .lastStand, .engineer: 2
        case .fortify: 99
        }
    }

    var gearSlot: HeroGearSlot {
        switch self {
        case .criticalMass, .rapidVolley, .bountyHunter: .ionCrown
        case .heavyCore, .piercingRounds: .shoulderPods
        case .overdrive, .bankShot: .starCore
        case .lifeSteal, .lastStand: .voidCape
        case .fortify, .pulseReactor, .cryoCore: .reactorHalo
        case .extraBall, .echo: .plasmaOrbit
        case .counterStrike: .ionCrown
        case .engineer: .reactorHalo
        case .sharpRicochet: .starCore
        }
    }

    var color: Color {
        switch self {
        case .extraBall, .piercingRounds: GamePalette.cyan
        case .heavyCore, .lifeSteal: GamePalette.coral
        case .overdrive, .rapidVolley: GamePalette.lime
        case .fortify, .pulseReactor: GamePalette.violet
        case .criticalMass: .orange
        case .bankShot: GamePalette.magenta
        case .cryoCore: .blue
        case .bountyHunter: .yellow
        case .lastStand: .red
        case .counterStrike: GamePalette.coral
        case .engineer: GamePalette.cyan
        case .echo: GamePalette.violet
        case .sharpRicochet: .orange
        }
    }
}

/// One card offered on level-up or by a boss chest.
enum UpgradeOption: Hashable, Identifiable {
    case passive(Passive)
    case newBall(BallType)
    case levelBall(BallType)
    case fuse(BallType)
    /// Pact altar: take a curse for the rest of the run, get a legendary right away.
    case pact(PactCurse)
    case refusePact

    var id: String {
        switch self {
        case .passive(let p): "p-\(p.rawValue)"
        case .newBall(let b): "n-\(b.rawValue)"
        case .levelBall(let b): "l-\(b.rawValue)"
        case .fuse(let b): "f-\(b.rawValue)"
        case .pact(let c): "c-\(c.rawValue)"
        case .refusePact: "c-refuse"
        }
    }

    var title: String {
        switch self {
        case .passive(let p): p.title
        case .newBall(let b), .levelBall(let b), .fuse(let b): b.title
        case .pact(let c): c.title
        case .refusePact: "Recusar o pacto"
        }
    }

    var symbol: String {
        switch self {
        case .passive(let p): p.symbol
        case .newBall(let b), .levelBall(let b), .fuse(let b): b.symbol
        case .pact(let c): c.symbol
        case .refusePact: "xmark.circle"
        }
    }

    var color: Color {
        switch self {
        case .passive(let p): p.color
        case .newBall(let b), .levelBall(let b), .fuse(let b): b.color
        case .pact: GamePalette.coral
        case .refusePact: .secondary
        }
    }

    var rarity: UpgradeRarity {
        switch self {
        case .passive(let p): p.rarity
        case .newBall: .rare
        case .levelBall: .common
        case .fuse: .fusion
        case .pact: .legendary
        case .refusePact: .common
        }
    }

    var tag: String {
        switch self {
        case .passive: "PASSIVA"
        case .newBall: "NOVO TIRO"
        case .levelBall: "EVOLUIR TIRO"
        case .fuse: "FUSÃO"
        case .pact: "MALDIÇÃO"
        case .refusePact: "SEGUIR EM FRENTE"
        }
    }

    var isPact: Bool {
        switch self {
        case .pact, .refusePact: true
        default: false
        }
    }

    var gearSlot: HeroGearSlot {
        switch self {
        case .passive(let p): p.gearSlot
        case .newBall(let b), .levelBall(let b), .fuse(let b): b.gearSlot
        case .pact, .refusePact: .starCore
        }
    }
}

/// Curses offered at the pact altar. Each one stacks for the rest of the run.
enum PactCurse: String, CaseIterable, Hashable {
    case swiftHorde
    case thickHide
    case trigger
    case brittle

    var title: String {
        switch self {
        case .swiftHorde: "Pacto da Pressa"
        case .thickHide: "Pacto da Couraça"
        case .trigger: "Pacto do Gatilho"
        case .brittle: "Pacto do Sangue"
        }
    }

    var detail: String {
        switch self {
        case .swiftHorde: "Inimigos 20% mais rápidos · ganhe 1 melhoria LENDÁRIA"
        case .thickHide: "Inimigos com +25% de vida · ganhe 1 melhoria LENDÁRIA"
        case .trigger: "Inimigos atiram 25% mais · ganhe 1 melhoria LENDÁRIA"
        case .brittle: "Perca 1 vida agora · ganhe 1 melhoria LENDÁRIA"
        }
    }

    var symbol: String {
        switch self {
        case .swiftHorde: "hare.fill"
        case .thickHide: "shield.slash.fill"
        case .trigger: "scope"
        case .brittle: "drop.triangle.fill"
        }
    }
}

enum UpgradeContext: Equatable {
    case levelUp
    case bossChest
    /// Between waves: the altar offers curses; accepting one opens a legendary-only pick.
    case pact
    case pactReward
}

// MARK: - Hero gear

/// Armor pieces drawn on the hero. Every upgrade belongs to one slot; picking it equips that
/// slot's piece at the upgrade's rarity (art: `HeroGear_<asset>_<Rarity>`).
enum HeroGearSlot: String, CaseIterable, Identifiable, Hashable {
    case ionCrown
    case voidCape
    case shoulderPods
    case plasmaOrbit
    case reactorHalo
    case starCore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ionCrown: "Coroa de Íons"
        case .voidCape: "Capa do Vazio"
        case .shoulderPods: "Pods de Combate"
        case .plasmaOrbit: "Satélites de Plasma"
        case .reactorHalo: "Halo de Reator"
        case .starCore: "Núcleo Estelar"
        }
    }

    var symbol: String {
        switch self {
        case .ionCrown: "crown.fill"
        case .voidCape: "wind"
        case .shoulderPods: "capsule.fill"
        case .plasmaOrbit: "atom"
        case .reactorHalo: "circle.hexagongrid.fill"
        case .starCore: "star.fill"
        }
    }

    var assetName: String {
        switch self {
        case .ionCrown: "IonCrown"
        case .voidCape: "VoidCape"
        case .shoulderPods: "ShoulderPods"
        case .plasmaOrbit: "PlasmaOrbit"
        case .reactorHalo: "ReactorHalo"
        case .starCore: "StarCore"
        }
    }
}

/// What picking an upgrade would do to the hero's armor.
struct GearPreview: Equatable {
    let slot: HeroGearSlot
    let rarity: UpgradeRarity
    /// False when the slot already holds a piece of this rarity or better.
    let isUpgrade: Bool
}

// MARK: - Banners

enum BannerStyle: Equatable {
    case wave
    case boss
    case combo
    case fusion
    case clear
}

struct Banner: Equatable, Identifiable {
    let id: Int
    let title: String
    let subtitle: String?
    let style: BannerStyle
}

// MARK: - Run summary

struct RunStats: Equatable {
    var score = 0
    var wave = 1
    var level = 1
    var bestCombo = 0
    var kills = 0
    var bossesDefeated = 0
    var fusions = 0
    var damageDealt = 0.0
    var discoveredBalls: Set<BallType> = []
    var coresEarned = 0
}
