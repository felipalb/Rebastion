import AVFoundation
import QuartzCore

/// Procedural sound effects: every sound is synthesized at launch, so the game ships with no audio assets.
@MainActor
final class SoundEngine {
    enum Sound: CaseIterable {
        case launch, bounce, hit, crit, kill, eliteKill, gem, levelUp, pulse, hurt
        case explosion, zap, shield, freeze, enemyShot, waveStart, waveClear
        case bossAlarm, bossDown, fusion, combo, heal, select, gameOver
        /// A player ball catching fire on a ricochet: a short "fwump" of flame.
        case ignite
        /// Short boss warning for frequent boss moves (charge, turret, Hydra lunge): the alarm's
        /// own horn cut to two strikes (variant 0) or one (variant 1). The full `bossAlarm` is kept
        /// for the boss entrance and phase changes.
        case bossWarn
        /// An enemy slipping past inside the escape grace (no life lost): a light stone "thud"
        /// and a little grit on the deck, with no "ow". Says "one got through", not "you got hurt".
        case breach
        /// A queued text appearing over the hero: a soft wooden tick in C# that climbs one step of
        /// C# Phrygian per item in a row, B# leading into the top (variant = step, C#5 up to C#6).
        case heroTick
        /// The "+N ITENS" summary line: a quick riffle of cards gathered into a soft C#5–G#5 fifth.
        case heroMore
        /// A ball stopped by a `shielded` enemy's plate (hit from below): a dull, muffled metal
        /// "clank" (E4 or C#4 plate, drawn per play) with a low thud. Says "that did not work".
        case shieldBlock
        /// A ball hitting a `shielded` enemy on its open side: a bright, sharp C#6–G#6 snap with
        /// a C#7 glint. Says "this is the way", on top of the normal hit.
        case shieldBypass
        /// A splitter dying: two quick downward "fwip"s, one per fast runner it drops.
        case splitterSplit
        /// A ball banking off the ceiling: a brighter glassy "tonk" (C#6 or G#5) over a soft C#5
        /// body, a step over the side-wall `bounce`. Says "bank shot", the way past a `shielded`.
        case ceilingBounce
        /// Tiro de Tabela charging: a quiet glassy "ting" over the wall knock, one step up the
        /// mode per wall the ball has banked this flight (variant 0…3 = G#5 A5 B5 B#5).
        /// Thinned out when many balls bank at once (see `BankMix`).
        case bankCharge
        /// Tiro de Tabela full: a rolled G#5–C#6–G#6 at the 5th wall, where the bonus stops growing.
        /// Its own sound (and cooldown), so a stream of charge tings can never swallow it.
        case bankCap
        /// The player committing a level-up / chest / pact card: a card snapped onto the table
        /// and a short phrase in C# that grows with the card's rarity (variant = `UpgradeRarity`
        /// raw value: wooden G#5–C#6 tock, glassy C#5–G#5–C#6 roll, C#5 G#5 B#5 C#6 bells over a
        /// C#4 glow, and the bells with a detuned shimmer and a G#6 glint for fusions).
        case upgradePick
        /// Game-over score count, one tick per step of the C# minor pentatonic (variant = step,
        /// C#5 E5 F#5 G#5 B5 C#6), so the tally climbs inside the game-over chord still ringing.
        case tally
        /// The score count landing on the final number: a soft clack and a glassy G#5–C#6.
        case tallyLand
        /// A new-record chip stamped on the game-over card: a stamp thump like a war drum, then a
        /// brass fifth on C# and a bell (variant 0: B#4 pulling into C#5–G#5, C#6 and a G#6 glint,
        /// for the first chip; variant 1: a shorter G#4–C#5 answer and a G#5, for a second chip).
        case recordStamp
        /// The full ultimate's fuse burning: one dry tick per ring closing on the hero, a soft
        /// C#5 "tik" with a few sparks of the fuse (2 spark draws). `playFuseTick` climbs it up the
        /// mode to the fifth as the fuse runs out.
        case fuseTick

        var minInterval: CFTimeInterval {
            switch self {
            case .hit, .gem: 0.035
            case .bounce, .launch: 0.06
            case .explosion, .zap, .enemyShot, .shield: 0.07
            case .ignite: 0.08
            case .bossWarn: 0.1
            case .breach: 0.09
            case .heroTick: 0.08
            case .shieldBlock: 0.07
            case .shieldBypass: 0.1
            case .splitterSplit: 0.12
            case .ceilingBounce: 0.07
            case .bankCharge: 0.06
            case .bankCap: 0.12
            case .tally: 0.06
            case .fuseTick: 0.12
            default: 0.05
            }
        }

        /// Random pitch spread (± fraction) on every play, so a stream of the same event never
        /// sounds machine-gunned. Musical cues (arpeggios, combo stings) stay in tune.
        var pitchJitter: Float {
            switch self {
            case .launch, .enemyShot, .ignite, .breach: 0.04
            // Chain cues climb the mode: a smaller spread keeps each step on its note.
            case .kill, .hit: 0.02
            case .gem: 0.012
            // The side-wall knock already moves with the impact height (`playBounce`).
            case .bounce, .ceilingBounce: 0.02
            case .crit, .explosion, .zap, .shield, .freeze, .hurt, .eliteKill, .shieldBlock: 0.025
            case .shieldBypass: 0.015
            case .splitterSplit: 0.03
            case .bossWarn: 0.015
            default: 0
            }
        }

        /// Most voices this sound may hold at once. Past it the oldest copy is cut, so chains of
        /// hits stay crisp instead of stacking into a clipping wall.
        var maxVoices: Int {
            switch self {
            case .hit, .gem: 4
            case .bounce, .launch, .kill, .enemyShot, .zap, .explosion: 3
            default: 2
            }
        }

        /// Sounds built with several timbres, one picked at random on each play.
        var picksRandomVariant: Bool {
            switch self {
            case .kill, .bounce, .ceilingBounce, .hurt, .enemyShot, .crit, .zap, .shield, .explosion, .breach, .shieldBlock: true
            case .fuseTick: true
            default: false
            }
        }

        /// Frequent combat sounds that dip a little while a big cue (`ducksOthers`) plays.
        var isDuckable: Bool {
            switch self {
            case .hit, .kill, .bounce, .ceilingBounce, .bankCharge, .bankCap, .enemyShot, .zap, .explosion, .breach, .shieldBlock: true
            default: false
            }
        }

        /// The core impacts the player is aiming for. They sit `CombatMix.impactTrimDB` over their
        /// old level, and a stream of them lets the music make room (`CombatMix`).
        var isImpact: Bool {
            switch self {
            case .hit, .crit, .kill: true
            default: false
            }
        }

        /// Big moments that briefly lower the frequent combat sounds, so they read clearly.
        var ducksOthers: Bool {
            switch self {
            case .bossAlarm, .bossDown, .gameOver: true
            default: false
            }
        }

        /// Sounds whose `variant` picks a tier made of several timbres; one timbre of that tier
        /// is drawn at random on each play (buffers laid out tier by tier).
        var timbresPerVariant: Int {
            switch self {
            case .hit: HitMix.timbres.count
            case .gem: 2
            case .launch: LaunchMix.timbresPerFamily
            default: 1
            }
        }
    }

    /// One partial of a synthesized note: frequency ratio, amplitude, decay time (0 = none).
    fileprivate typealias Partial = (ratio: Double, amp: Double, decay: Double)

    /// Musical frame shared by the chain sounds, in the music's key: C# Phrygian (C# D E F# G#
    /// A B). Every chain cue climbs the mode, not a major scale: the hit, the crit and the kill
    /// pop rise one degree of the mode per `combosPerStep` in the chain, up to `maxSteps` (a
    /// fifth from any of their notes), and the combo stings are power fifths on C#.
    fileprivate enum ChainMusic {
        /// C#5: where phone speakers ring clearly, the tonic of the music.
        static let home = 554.37
        /// C# Phrygian, semitones over C#.
        static let mode: [Double] = [0, 1, 3, 5, 7, 8, 10]
        static let combosPerStep = 6
        static let maxSteps = 4

        /// Semitones from mode degree `degree` (0 = C#) up `steps` degrees of the mode.
        static func semitones(fromDegree degree: Int, steps: Int) -> Double {
            func absolute(_ k: Int) -> Double { Double(12 * (k / 7)) + mode[k % 7] }
            return absolute(degree + max(0, steps)) - absolute(degree)
        }

        /// Playback rate for a chain cue whose note sits on mode degree `degree`, with this chain.
        static func rate(degree: Int, combo: Int) -> Float {
            let steps = min(maxSteps, max(0, combo) / combosPerStep)
            return Float(pow(2, semitones(fromDegree: degree, steps: steps) / 12))
        }

        /// Power-fifth stings on C# (no third: neither bright major nor a plain minor), growing
        /// by a note per tier instead of getting shriller.
        static let stingIntervals: [[Double]] = [
            [0, 7, 12], [0, 7, 12, 19], [-5, 0, 7, 12, 19], [-5, 0, 7, 12, 19, 24], [-12, -5, 0, 7, 12, 19, 24],
        ]
        /// Per-tier peaks matched to the old square stings (speaker-weighted, max 50 ms RMS).
        static let stingPeaks: [Float] = [0.2347, 0.2322, 0.2415, 0.248, 0.2442]
        /// Soft bell: a sine with a quick octave and twelfth that fade, so notes speak and then glow.
        static let chime: [Partial] = [(1, 1, 0), (2, 0.22, 0.05), (3, 0.08, 0.025)]
        /// Warmer bell for low chords (game over): stronger, slower overtones so E4-range notes
        /// still read on a phone speaker.
        static let lowBell: [Partial] = [(1, 1, 0), (2, 0.35, 0.25), (3, 0.15, 0.12), (4.2, 0.05, 0.05)]
        /// Soft "horn" for the boss alarm: harmonic sines that fade top-down, brassy but never buzzy.
        static let horn: [Partial] = [(1, 1, 0), (2, 0.45, 0.2), (3, 0.25, 0.1), (4, 0.12, 0.05), (5, 0.06, 0.03)]
        /// Low glow under a cue: a sine with a short octave.
        static let glow: [Partial] = [(1, 1, 0), (2, 0.3, 0.1)]
    }

    /// Note frequencies (Hz) for the cues. The effects speak the music's language, C# Phrygian
    /// (C# D E F# G# A B, with the harmonic minor's B# as a leading tone and no major third):
    /// the `cs`/`gs`/`bs` names below. The older E names stay for the cues that are not tonal
    /// (wall knocks, launch bodies, the boss alarm's tritones).
    fileprivate enum Note {
        static let cs1 = 34.65, gs2 = 103.83, cs3 = 138.59, gs3 = 207.65, a3 = 220.0, bs3 = 261.63, cs4 = 277.18
        static let d4 = 293.66, bs4 = 523.25, cs5 = 554.37, d5 = 587.33, bs5 = 1046.5, cs6 = 1108.73
        static let fs6 = 1479.98, a6 = 1760.0, bs6 = 2093.0, cs7 = 2217.46
        static let e1 = 41.2, b2 = 123.47, e3 = 164.81, b3 = 246.94, ds4 = 311.13, e4 = 329.63, f4 = 349.23, fs4 = 369.99, g4 = 392.0
        static let gs4 = 415.3, a4 = 440.0, as4 = 466.16, b4 = 493.88, c5 = 523.25, ds5 = 622.25, e5 = 659.26
        static let fs5 = 739.99, g5 = 783.99, gs5 = 830.61, a5 = 880.0, b5 = 987.77, d6 = 1174.66, ds6 = 1244.51, e6 = 1318.51
        static let gs6 = 1661.22, b6 = 1975.53, ds7 = 2489.02
    }

    /// Peaks that put each run cue at its old version's speaker-weighted loudness
    /// (HP 400 Hz + high shelf +4 dB @ 2 kHz, max RMS over 50 ms), measured in Python.
    fileprivate enum CueMix {
        /// Hero text tick, one per scale step (C#5 D5 E5 F#5 G#5 A5 B#5 C#6): −34.7 dB each,
        /// 4 dB under the UI `select` tick, so a stack of texts murmurs instead of clicking.
        static let heroTickPeaks: [Float] = [0.0709, 0.0702, 0.0644, 0.0668, 0.065, 0.0653, 0.0582, 0.0617]
        /// "+N ITENS" riffle and fifth: −31.8 dB, 1 dB under `select`.
        static let heroMorePeak: Float = 0.0603
        /// Chain-lightning crackle, one per timbre ("snap", "buzz", "fizz"): −16.8 dB each.
        static let zapPeaks: [Float] = [0.496, 0.605, 0.354]
        static let waveStartPeak: Float = 0.2355 // −19.7 dB
        static let waveClearPeak: Float = 0.6452 // −17.7 dB
        static let bossAlarmPeak: Float = 0.434 // −20.7 dB
        /// Short boss warning (two strikes, one strike), at the full alarm's level: −20.7 dB.
        static let bossWarnPeaks: [Float] = [0.444, 0.427]
        static let eliteKillPeak: Float = 0.8594 // −15.3 dB
        static let bossDownPeak: Float = 0.939 // −11.7 dB
        static let fusionPeak: Float = 0.2924 // −19.5 dB
        static let healPeak: Float = 0.3303 // −18.4 dB
        /// Deflect "tink" (C#6, B5): −21.6 dB each.
        static let shieldPeaks: [Float] = [0.3684, 0.4174]
        /// `shielded` block clank (E4, C#4 plate): −22.5 dB each, under the tink it replaces, since
        /// a ball fired from below can hit the plate several times a second.
        static let shieldBlockPeaks: [Float] = [0.738, 0.8313]
        /// Open-side snap: −21.0 dB, a hair over the tink, so the reward reads over the hit.
        static let shieldBypassPeak: Float = 0.421
        /// Splitter jets: two soft triangle "fwip"s, under the kill pop that plays with them.
        static let splitterSplitPeak: Float = 0.2784
        static let freezePeak: Float = 0.1689 // −24.6 dB
        static let gameOverPeak: Float = 0.4726 // −19.3 dB
        /// Blast, one per timbre ("boom", "crunch", "whump"): −16.7 dB each, the old blast's
        /// level (which clipped at 1.0 inside `mix`; the new mixes never do).
        static let explosionPeaks: [Float] = [0.6198, 0.7495, 0.6737]
        /// Per tail (`UltimateTail` order). With the war blast (soft-clipped drums, gong and
        /// brass, 2026-12-22) the same peaks give −15.3…−14.4 dB weighted (−19.1 dB before):
        /// ~4 dB over the old blast, ~1.5 dB over the explosion, under `bossDown` (−11.8 dB).
        static let pulsePeaks: [Float] = [0.7033, 0.7615, 0.7033, 0.6873, 0.6961, 0.7156]
        /// Grace-escape thud, one per timbre ("thud", "crumble"): −23.1 dB each, so at the
        /// scene's 0.8 it sits ~5 dB under `hurt` (−19.8 dB) and a little over the hit stream.
        static let breachPeaks: [Float] = [0.465, 0.441]
        /// Card pick, one per rarity (common, rare, legendary, fusion): 3, 4, 5.5 and 6 dB over
        /// the `select` tick it replaces (−27.8, −26.8, −25.3, −24.8 dB), all well under
        /// `levelUp` (−17.9 dB) and the gear cue that can follow it.
        static let upgradePickPeaks: [Float] = [0.1631, 0.1404, 0.1739, 0.1692]
        /// Score count ticks, one per pentatonic step: −35.8 dB each, 5 dB under `select` and
        /// 1 dB under the hero tick, so a dozen in a second patter under the game-over chord.
        static let tallyPeaks: [Float] = [0.0698, 0.0709, 0.0655, 0.0683, 0.066, 0.0644]
        /// Count landing: −29.8 dB, 1 dB over `select`.
        static let tallyLandPeak: Float = 0.1081
        /// Record stamps (first chip, second chip): −24.3 and −25.3 dB, level with the legendary
        /// card pick and 5 dB under the game-over cadence they answer.
        static let recordStampPeaks: [Float] = [0.2018, 0.2619]
        /// Tiro de Tabela charge, walls 1–4: −38.0, −37.5, −37.0, −36.5 dB, 2–4 dB under the side
        /// knock it rides on (−34.4 dB, same scene volume), so it colours the knock instead of
        /// doubling it and climbs a hair with each wall. 5th wall (the cap): −33.5 dB, the one
        /// that should be noticed.
        static let bankChargePeaks: [Float] = [0.042, 0.0457, 0.045, 0.0526, 0.0559]
        /// Fuse tick, per spark draw: −30 dB weighted, level with the `select` tick and well under
        /// the hits, so it reads through the combat music without nagging.
        static let fuseTickPeaks: [Float] = [0.2043, 0.2027]
    }

    /// Crit "clank": a low body thump under a metallic ring (free-bar modes 1, 2.76, 5.4 plus a
    /// detuned twin that beats). (body Hz, ring Hz, seed, peak) per timbre; peaks match the old
    /// square crit's speaker-weighted loudness, so it is fuller, not louder.
    /// Rings on E5, C#5 and F#5 (mode degrees `critDegrees`), so the chain climbs the mode.
    fileprivate static let critTimbres: [(body: Double, ring: Double, seed: UInt32, peak: Float)] = [
        (247, 659.26, 0xC417, 0.683), (220, 554.37, 0x3E9B, 0.8931), (277.18, 739.99, 0x8A21, 0.7339),
    ]
    fileprivate static let critDegrees = [2, 0, 3]

    /// Tuning for the ball-hits-enemy sound, the most frequent sound in the game. The streak
    /// brightens it (a tier per `comboPerTier`) and lifts it up the mode (`ChainMusic.rate`, capped
    /// like the kill pop). Peaks are matched to the old hit's speaker-weighted loudness
    /// (≈ −24 dB over 40 ms), so a long streak gets brighter, not louder.
    fileprivate enum HitMix {
        /// (body pitch Hz, peak, noise seed) per timbre: round "thock", tight "knock", dusty "snap",
        /// on E4, F#4 and C#4 (mode degrees `degrees`).
        static let timbres: [(f: Double, peak: Float, seed: UInt32)] = [
            (329.63, 0.44, 0x2D1A), (369.99, 0.4, 0x7C33), (277.18, 0.3767, 0xB0E5),
        ]
        static let degrees = [2, 3, 0]
        static let tiers = 4
        static let comboPerTier = 6
        /// Brighter tiers sit a hair lower so the added glint does not read as a volume jump.
        static let peakTrimPerTier: Float = 0.015
        /// The C#4 "snap" (timbre 2) per tier, so every tier keeps the old snap's loudness.
        static let snapTierTrims: [Float] = [0.946, 0.9495, 1.016, 1.0556]
    }

    /// Kill pop bodies on C#5, B4 and E5 (mode degrees `degrees`), peak per timbre.
    fileprivate enum KillMix {
        static let timbres: [(f: Double, cutoff: Double, peak: Float)] = [
            (554.37, 0.25, 0.4254), (493.88, 0.2, 0.42), (659.26, 0.3, 0.4166),
        ]
        static let degrees = [0, 6, 2]
    }

    /// Tuning for the launch, the most frequent sound in the game (one per ball fired, up to
    /// ~7 a second, more with Sobrecarga). It used to be a bare 900→1400 Hz sine "beep" for
    /// every ball. Now every launch shares one soft pneumatic "thup" (a low-passed air puff and
    /// a falling body thump), and each ball family adds its own quiet colour on top, so a mixed
    /// volley tells the balls apart by ear. Families follow the hero gear slot each ball powers.
    /// Two timbres per family, one drawn per play. Peaks put every buffer at the old beep's
    /// speaker-weighted loudness (−27.5 dB, HP 400 Hz + shelf +4 dB @ 2 kHz, max RMS over
    /// 50 ms), measured in Python: same level in the mix, rounder and less piercing.
    fileprivate enum LaunchMix {
        static let timbresPerFamily = 2
        /// Variant order of the buffers (family by family).
        static let families: [HeroGearSlot] = [.starCore, .shoulderPods, .ionCrown, .reactorHalo, .voidCape, .plasmaOrbit]
        /// Body thump start pitch (Hz) per family (in `families` order), per timbre: E4 and a
        /// lighter ~D4; fire drops to B3 and ~A3, the void family sits a little lower.
        static let bodies: [[Double]] = [
            [Note.e4, Note.b3 * 1.2], [Note.b3, Note.e3 * 1.33], [Note.e4, Note.b3 * 1.2],
            [Note.e4, Note.b3 * 1.2], [Note.e4 * 0.9, Note.b3], [Note.e4, Note.b3 * 1.2],
        ]
        /// Peaks per family (in `families` order), per timbre.
        static let peaks: [[Float]] = [
            [0.3796, 0.3538], [0.458, 0.435], [0.312, 0.386], [0.3546, 0.3834], [0.3194, 0.3323], [0.347, 0.4897],
        ]

        static func variant(for slot: HeroGearSlot) -> Int { families.firstIndex(of: slot) ?? 0 }

        /// Rapid-fire trim. `burst` is a leaky count of recent launches (each adds 1, it leaks
        /// with `burstTau`), so a steady stream settles at 1 / (1 − e^(−interval / tau)):
        /// ≈ 2.7 at the normal 7 a second, ≈ 5 at 14 a second (Sobrecarga, Eco). From `burstCalm`
        /// to `burstFull` the launch eases down to `burstTrimDB`, so a fast volley sits a little
        /// back instead of stacking up over the hits. A normal stream is never touched.
        static let burstTau = 0.3
        static let burstCalm = 2.8
        static let burstFull = 5.0
        static let burstTrimDB: Float = -2

        static func burstGain(_ burst: Double) -> Float {
            let depth = Float(max(0, min(1, (burst - burstCalm) / (burstFull - burstCalm))))
            return pow(10, burstTrimDB * depth / 20)
        }
    }

    /// Wall knocks. Side walls sound a woody "tok" (E5, F#5) whose pitch follows the impact
    /// height, so a ball zig-zagging up the field climbs (−1 st at the hero, +2 st at the top).
    /// The ceiling has its own brighter "tonk" (`ceilingBounce`), 1 dB over the side knock,
    /// because a bank off the top is the shot that beats the `shielded` plate. Peaks put the
    /// side knock at the old "tok"'s speaker-weighted loudness (−34.4 dB, HP 400 Hz + shelf
    /// +4 dB @ 2 kHz, max RMS over 50 ms), measured in Python; the old one was brighter
    /// (power centroid ~2.6 kHz, 15% over 4 kHz), the new ones sit at 1.2–1.6 kHz and ≤ 6%.
    fileprivate enum BounceMix {
        static let sidePeaks: [Float] = [0.122, 0.111]
        static let ceilingPeaks: [Float] = [0.1362, 0.1037]
        static let lowSemitones: Float = -1
        static let highSemitones: Float = 2
    }

    /// Tiro de Tabela tings in a crowd. With the Ricochete (bonus always on) a real wave 14–15
    /// run asked for 9–24 tings a second (12–29 balls), which the 0.06 s cooldown turned into a
    /// near-constant glassy shimmer. A leaky count of recent charge events (`burstTau`) ≈ rate ×
    /// 0.5: at ≤ 4 a second (`burstCalm`) nothing changes; toward 12 a second (`burstFull`) the
    /// charge tings ease down to `trimDB`, and past halfway walls 1–2 (the least news) knock
    /// without a ting. The 5th-wall roll (`bankCap`) dips only `capTrimDB`: it is the payoff.
    fileprivate enum BankMix {
        static let burstTau = 0.5
        static let burstCalm = 2.0
        static let burstFull = 6.0
        static let trimDB: Float = -6
        static let capTrimDB: Float = -2
        static let quietBelowWall = 3

        static func depth(_ burst: Double) -> Float {
            Float(max(0, min(1, (burst - burstCalm) / (burstFull - burstCalm))))
        }

        static func gain(dB: Float) -> Float { pow(10, dB / 20) }
    }

    /// Tails of the ultimate blast (`buffers[.pulse]` index), one per reason it fired. They
    /// enter 0.12–0.28 s in, under the blast's decay, and leave its loudness where it was
    /// (−19.1 dB weighted, every variant within 0.1 dB of the plain blast).
    fileprivate enum UltimateTail: Int {
        /// Unknown reason: the blast alone.
        case plain
        /// The fuse ran out (`.hold`): its last tick at the top of its fifth, then sparks dying.
        case fuse
        /// A boss in view: a low E minor bell answer, the boss cue's own key.
        case boss
        /// A crowd (`.crowd`): a sparkle swept up across the field.
        case crowd
        /// An enemy low or about to get through (`.low`, `.urgent`): a quick glassy "saved" fourth.
        case danger
        /// Espelho's volley or Muralha's broken floor (`.shots`, `.floor`): a glassy ring held on.
        case ward

        init(_ trigger: UltimateTrigger?) {
            switch trigger {
            case .hold: self = .fuse
            case .boss: self = .boss
            case .crowd: self = .crowd
            case .low, .urgent: self = .danger
            case .shots, .floor: self = .ward
            case nil: self = .plain
            }
        }
    }

    /// Effects against the music, measured offline on the exact buffers and loops through the
    /// app's own chain (bus → Apple PeakLimiter → 0.8 master): the louder music of the 140 BPM
    /// cut had the hits level with the combat music and ~5 dB under the boss fury (the hit's
    /// first 50 ms over the music: median +3.6 dB in combat, −0.5 dB on a phase-3 boss). The
    /// limiter itself never engaged (bus peak ≤ 0.5), so nothing was pumping.
    /// Two moves, neither touching the music's own targets: the core impacts (`isImpact`) sit
    /// `impactTrimDB` higher, and only when they pour in (over ~10 a second: a swarm melting, a
    /// chain clear) the music glides down by up to `roomDB`, slowly enough (in 0.3 s, back in
    /// 1.2 s) to breathe, never to pump. A normal fight leaves the music where it was.
    /// On a phase-3 boss the room is carved instead of only dipped: the fury's braams and
    /// tremolo sit right where the hits, crits and kill pops speak (500 Hz–2 kHz in the band
    /// split of the offline harness, where a hit was 7 dB under the cue). In a burst the fury
    /// alone loses up to `furyCarveDB` around `furyCarveHz` and the whole cue dips `furyRoomDB`
    /// instead of `roomDB`. Measured at full room: phase-3 mean −30.03 → −30.24 dB (steady
    /// −27.53, untouched), and the hit over the cue gains in every band (250–500 Hz +2.4 →
    /// +2.9, 500 Hz–1 kHz −4.8 → −3.8, 1–2 kHz −3.8 → −2.1, 2–4 kHz +4.9 → +5.8 dB).
    fileprivate enum CombatMix {
        static let impactTrimDB: Float = 2.5
        static let impactGain = pow(10, impactTrimDB / 20)
        /// Impact count decay (s); a steady rate r settles near r × `burstTau`.
        static let burstTau = 0.6
        /// Burst where the music starts making room (~10 impacts/s) and where it is all the way
        /// down (~20/s).
        static let burstCalm = 6.0
        static let burstFull = 12.0
        static let roomDB: Double = 2.5
        static let roomAttack = 0.3
        static let roomRelease = 1.2
        /// Phase-3 boss: the cue dips this much at full room while the fury is carved.
        static let furyRoomDB: Double = 1.5
        /// The fury's carve at full room: a parametric cut, `furyCarveOctaves` wide.
        static let furyCarveDB: Float = -10
        static let furyCarveHz: Float = 800
        static let furyCarveOctaves: Float = 2.5
        /// How fast the carve mode follows the boss into (and out of) phase 3, so the room's
        /// depth never jumps.
        static let furyModeTau = 0.5

        static func decayed(_ burst: Double, over seconds: Double) -> Double {
            burst * exp(-max(0, seconds) / burstTau)
        }

        /// How far the music should make room (0…1) for `burst`.
        static func roomTarget(_ burst: Double) -> Double {
            min(1, max(0, (burst - burstCalm) / (burstFull - burstCalm)))
        }

        /// One smoothing step of the room toward `target` over `dt`.
        static func glide(_ room: Double, to target: Double, dt: Double) -> Double {
            let tau = target > room ? roomAttack : roomRelease
            return room + (target - room) * (1 - exp(-dt / tau))
        }

        /// The whole music's gain at `room`; `fury` 0…1 = how far into the phase-3 carve mode.
        static func musicGain(_ room: Double, fury: Double) -> Float {
            Float(pow(10, -(roomDB + (furyRoomDB - roomDB) * fury) * room / 20))
        }

        /// The fury's carve (dB) at `room` in carve mode `fury`.
        static func furyCarve(_ room: Double, fury: Double) -> Float { furyCarveDB * Float(room * fury) }
    }

    /// XP motes landing on the hero ring the climbing `gem`. A mass clear lands them for
    /// seconds on end, and at the old fixed 0.09 s gap that was ~11 glints a second sitting on
    /// the top of the scale. A leaky count of landings (`burstTau`; a steady d a second settles
    /// near 0.6 d) stretches the gap from `gapCalm` to `gapFull` (~11 → ~6 a second) and eases
    /// the glint down to `trimDB` between ~5 and ~15 landings a second. A few kills ring as before.
    fileprivate enum GemMix {
        static let burstTau = 0.6
        static let burstCalm = 3.0
        static let burstFull = 9.0
        static let gapCalm = 0.09
        static let gapFull = 0.16
        static let trimDB: Float = -6
        /// The scale: semitones over C#5 (E5 F#5 G#5 A5 B5 C#6 E6 F#6 G#6 A6 B6 C#7).
        static let steps: [Double] = [3, 5, 7, 8, 10, 12, 15, 17, 19, 20, 22, 24]
        /// Gain per step (glint, sparkle) that puts it at the old chromatic glint's loudness.
        static let stepTrims: [(Double, Double)] = [
            (1.0977, 1.1117), (1.0802, 1.0990), (1.0728, 1.1015), (1.0789, 1.1041),
            (1.0789, 1.0990), (1.0740, 1.0952), (1.0544, 1.0629), (1.0435, 1.0447),
            (1.0245, 1.0363), (1.0257, 1.0233), (1.0000, 1.0000), (0.9739, 0.9795),
        ]

        static func depth(_ burst: Double) -> Double {
            max(0, min(1, (burst - burstCalm) / (burstFull - burstCalm)))
        }
    }

    /// XP motes landing (`landed` this frame) with the scale `step` the streak has reached.
    /// Returns whether it rang, so the scene only climbs the scale on a glint that was heard.
    @discardableResult
    func playGem(step: Int, landed: Int, volume: Float) -> Bool {
        let now = CACurrentMediaTime()
        gemBurst = gemBurst * exp(-max(0, now - lastGemLanding) / GemMix.burstTau) + Double(landed)
        lastGemLanding = now
        let depth = GemMix.depth(gemBurst)
        guard now - lastGem >= GemMix.gapCalm + (GemMix.gapFull - GemMix.gapCalm) * depth else { return false }
        lastGem = now
        play(.gem, variant: step, volume: volume * pow(10, GemMix.trimDB * Float(depth) / 20))
        return true
    }

    /// A ball leaving the hero: the shared "thup" coloured by the ball's family, eased down a
    /// little when launches pile up (see `LaunchMix.burstGain`).
    func playLaunch(_ slot: HeroGearSlot, volume: Float) {
        let now = CACurrentMediaTime()
        launchBurst = launchBurst * exp(-max(0, now - lastLaunch) / LaunchMix.burstTau) + 1
        lastLaunch = now
        play(.launch, variant: LaunchMix.variant(for: slot), volume: volume * LaunchMix.burstGain(launchBurst))
    }

    /// A ball knocking a wall. `height` 0…1 = how far up the field the side-wall impact is
    /// (0 = hero line, 1 = top); ignored on the ceiling.
    func playBounce(ceiling: Bool, height: Double, volume: Float) {
        if ceiling {
            play(.ceilingBounce, volume: volume)
        } else {
            let h = Float(max(0, min(1, height)))
            let semitones = BounceMix.lowSemitones + (BounceMix.highSemitones - BounceMix.lowSemitones) * h
            play(.bounce, volume: volume, pitch: pow(2, semitones / 12))
        }
    }

    /// Tiro de Tabela charging on a wall knock. `walls` = walls banked this flight (1…5).
    func playBankCharge(walls: Int, volume: Float) {
        guard walls > 0 else { return }
        let now = CACurrentMediaTime()
        bankBurst = bankBurst * exp(-max(0, now - lastBank) / BankMix.burstTau) + 1
        lastBank = now
        let depth = BankMix.depth(bankBurst)
        if walls >= CueMix.bankChargePeaks.count {
            play(.bankCap, volume: volume * BankMix.gain(dB: BankMix.capTrimDB * depth))
            return
        }
        if depth > 0.5 && walls < BankMix.quietBelowWall { return }
        play(.bankCharge, variant: walls - 1, volume: volume * BankMix.gain(dB: BankMix.trimDB * depth))
    }

    /// Ball hitting an enemy. `combo` = kill streak running when the hit landed (0 = none).
    /// The timbre is drawn here, so the chain lifts its own note up the mode (`ChainMusic`).
    func playHit(combo: Int, volume: Float) {
        let tier = min(HitMix.tiers - 1, max(0, combo) / HitMix.comboPerTier)
        let timbre = Int.random(in: 0..<HitMix.timbres.count)
        play(.hit, variant: tier, timbre: timbre, volume: volume,
             pitch: ChainMusic.rate(degree: HitMix.degrees[timbre], combo: combo))
    }

    /// Critical hit: a random "clank" timbre that climbs with the chain exactly like `playHit`.
    func playCrit(combo: Int, volume: Float) {
        let timbre = Int.random(in: 0..<Self.critTimbres.count)
        play(.crit, timbre: timbre, volume: volume, pitch: ChainMusic.rate(degree: Self.critDegrees[timbre], combo: combo))
    }

    /// Kill pop. `combo` = chain length with this kill (1 = first): the pop climbs the mode
    /// like the hit, one degree per `ChainMusic.combosPerStep`, up to a fifth.
    func playKill(combo: Int, volume: Float) {
        let timbre = Int.random(in: 0..<KillMix.timbres.count)
        play(.kill, timbre: timbre, volume: volume, pitch: ChainMusic.rate(degree: KillMix.degrees[timbre], combo: combo))
    }

    /// The ultimate fuse: `ratio` 0…1 = how far the full charge has burned toward its forced shot
    /// (`GameEngine.ultimateHoldRatio`). The tick climbs the mode a step at a time from C#5 to
    /// the fifth (C# D E F# G#) and leans in from −2.5 dB to full as the fuse runs out; its
    /// 0.12 s cooldown caps it under the rings' fastest beat (0.15 s).
    func playFuseTick(ratio: Double) {
        let r = max(0, min(1, ratio))
        play(.fuseTick, volume: 0.75 + 0.25 * Float(r), pitch: Self.fuseRate(r))
    }

    /// The fuse tick's rate at `ratio`: five equal spans, one mode degree each.
    fileprivate nonisolated static func fuseRate(_ ratio: Double) -> Float {
        let steps = min(ChainMusic.maxSteps, Int(max(0, min(1, ratio)) * Double(ChainMusic.maxSteps + 1)))
        return Float(pow(2, ChainMusic.semitones(fromDegree: 0, steps: steps) / 12))
    }

    /// The ultimate going off. Every trigger shares the blast; the quiet tail after it tells
    /// why it fired (`UltimateTail`), so the reason is heard without a new loud cue.
    func playUltimate(_ trigger: UltimateTrigger?) {
        play(.pulse, variant: UltimateTail(trigger).rawValue)
    }

    /// Cuts every copy of `sound` still ringing (the fuse when the ultimate goes off).
    func stop(_ sound: Sound) {
        let now = CACurrentMediaTime()
        for voice in players.indices where voiceSound[voice] == sound && voiceEnds[voice] > now {
            // Muted rather than `stop()`ped (that blocks the main thread ≈ 11 ms); the duck
            // refresh reads `voiceBaseVolume`, so it stays silent until the voice is reused.
            voiceBaseVolume[voice] = 0
            players[voice].volume = 0
            voiceEnds[voice] = now
        }
    }

    /// The player committing an upgrade card: the pick phrase for the card's rarity.
    func playUpgradePick(_ rarity: UpgradeRarity) {
        play(.upgradePick, variant: rarity.rawValue)
    }

    /// Sound effects (and the hot-ball sizzle). The music has its own switch below.
    var isEnabled = true
    /// Background music. Fades out (or back in) through `updateMusic`'s glide, never a cut.
    var isMusicEnabled = true

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    /// One varispeed per voice: shifts pitch per play (jitter, combo steps) at no synthesis cost.
    private var pitchUnits: [AVAudioUnitVarispeed] = []
    /// Which sound each voice is playing and when it ends, for voice caps and voice stealing.
    private var voiceSound: [Sound?] = []
    private var voiceEnds: [CFTimeInterval] = []
    /// Each voice's level before ducking (play volume × wobble), so a duck can be undone exactly.
    private var voiceBaseVolume: [Float] = []
    /// When the current duck began (`-infinity` = none) and the duck gain last written to voices.
    private var duckStart: CFTimeInterval = -.infinity
    private var appliedDuck: Float = 1
    /// Every effect sums into this bus, then through a peak limiter, so stacked hits never clip.
    private let sfxBus = AVAudioMixerNode()
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))
    private var buffers: [Sound: [AVAudioPCMBuffer]] = [:]
    private var lastPlayed: [Sound: CFTimeInterval] = [:]
    /// Leaky count of recent launches and when the last one came (see `LaunchMix.burstGain`).
    private var launchBurst = 0.0
    private var lastLaunch: CFTimeInterval = 0
    /// Leaky count of recent Tiro de Tabela charges and when the last one came (see `BankMix`).
    private var bankBurst = 0.0
    private var lastBank: CFTimeInterval = 0
    /// Leaky count of recent impacts, and how far the music has made room for them (0…1).
    private var impactBurst = 0.0
    private var lastImpact: CFTimeInterval = 0
    private var musicRoom = 0.0
    /// Phase-3 carve mode (0…1, glides) and the cut last written to the fury's EQ.
    private var furyMode = 0.0
    private var appliedFuryCarve: Float = 0
    /// The boss fury's own parametric cut (`CombatMix.furyCarve*`), flat outside a burst.
    private let furyEQ: AVAudioUnitEQ = {
        let eq = AVAudioUnitEQ(numberOfBands: 1)
        let band = eq.bands[0]
        band.filterType = .parametric
        band.frequency = CombatMix.furyCarveHz
        band.bandwidth = CombatMix.furyCarveOctaves
        band.gain = 0
        band.bypass = false
        return eq
    }()
    /// Leaky count of XP mote landings and when the last landing and glint came (`GemMix`).
    private var gemBurst = 0.0
    private var lastGemLanding: CFTimeInterval = 0
    private var lastGem: CFTimeInterval = -.infinity
    private let sampleRate = 44_100.0
    private let format: AVAudioFormat
    private var configurationObserver: NSObjectProtocol?

    /// Hot-ball sizzle: two seamless loops (a calm hiss and a brighter, crackling one) whose
    /// levels follow the scene every frame. Fed in short chunks, so it fades out by itself
    /// within a fraction of a second if the scene ever stops asking for it.
    private var sizzleCalm: LoopVoice!
    private var sizzleNear: LoopVoice!
    private var sizzleLevel: Float = 0
    private var sizzleNearness: Float = 0
    private var sizzleLastUpdate: CFTimeInterval = 0

    /// Background music: ten loops built off the main thread at launch (empty until ready) and
    /// fed like the sizzle, so if the scene ever stops asking, the music runs dry and stops.
    /// Indexed by `MusicPart`; all are fed together so they stay on the same beat.
    private var musicVoices: [LoopVoice] = []
    private var musicLevels = [Float](repeating: 0, count: MusicPart.allCases.count)
    private var musicLastUpdate: CFTimeInterval = 0
    /// The boss entrance's one-shots (riser, impact, phase hit), on their own player so they
    /// never steal an effect voice. Built with the loops; nil until ready.
    private let stingerPlayer = AVAudioPlayerNode()
    private var stingers: MusicStingers?
    /// The mood of the previous frame (to catch the entrance starting and the boss landing) and
    /// the furthest boss phase heard, for the phase hit.
    private var lastMood: MusicMood = .silent
    private var lastBossPhase = 0
    /// After the impact the boss cue snaps in (`MusicMix.snapRise`) instead of swelling.
    private var musicSnapUntil: CFTimeInterval = -.infinity
    /// Another app playing audio (the player's own music or a podcast): ours stays silent.
    private var otherAudioPlaying = false
    private var otherAudioChecked: CFTimeInterval = -.infinity

    init() {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)

        engine.attach(sfxBus)
        engine.attach(limiter)
        engine.connect(sfxBus, to: limiter, format: format)
        engine.connect(limiter, to: engine.mainMixerNode, format: format)
        for _ in 0..<Self.voiceCount {
            let player = AVAudioPlayerNode()
            let pitch = AVAudioUnitVarispeed()
            engine.attach(player)
            engine.attach(pitch)
            engine.connect(player, to: pitch, format: format)
            engine.connect(pitch, to: sfxBus, format: format)
            players.append(player)
            pitchUnits.append(pitch)
        }
        voiceSound = Array(repeating: nil, count: Self.voiceCount)
        voiceEnds = Array(repeating: 0, count: Self.voiceCount)
        voiceBaseVolume = Array(repeating: 1, count: Self.voiceCount)
        engine.mainMixerNode.outputVolume = 0.8
        buildBuffers()
        for sound in Sound.allCases where sound.isImpact {
            buffers[sound] = buffers[sound]?.map { scaled($0, by: CombatMix.impactGain) }
        }
        sizzleCalm = LoopVoice(chunks: chunked(sizzle(seed: 0x51A7, crackleRate: 34, brightness: 0.55, peak: Mix.sizzleCalmPeak)))
        sizzleNear = LoopVoice(chunks: chunked(sizzle(seed: 0xF1E2, crackleRate: 95, brightness: 0.85, peak: Mix.sizzleNearPeak)))
        for loop in [sizzleCalm!, sizzleNear!] {
            engine.attach(loop.player)
            engine.connect(loop.player, to: sfxBus, format: format)
            loop.player.volume = 0
        }
        engine.attach(stingerPlayer)
        engine.connect(stingerPlayer, to: sfxBus, format: format)
        // The music's ten players are wired now, silent and empty, before the engine starts:
        // attaching and connecting nodes to a running engine reconfigures the graph on the main
        // thread, mid-game.
        wireMusicVoices()
        startEngine()
        let peaks = MusicMix.peaks, rate = sampleRate
        let audio = MusicBuffers.Format(format: format, chunk: Self.sizzleChunk)
        Task.detached(priority: .utility) { [weak self] in
            // The run music and the entrance stingers first (the menu needs the music now, and
            // the stingers are quick), then the boss cue, which no one hears before the first
            // boss wave. Each set builds in parallel and installs together; the boss entrance
            // rewinds every loop, so both sets are in step. Synthesis AND the cut into buffers
            // happen here; the main actor only swaps the ready buffers in.
            let (run, stingers) = await MusicSynth.buildRun(sampleRate: rate, peaks: peaks)
            let runBuffers = MusicBuffers(loops: run, stingers: stingers, audio: audio)
            await self?.installMusic(runBuffers, first: .drone)
            let cue = await MusicSynth.buildBoss(sampleRate: rate, peaks: peaks)
            let cueBuffers = MusicBuffers(loops: cue, stingers: nil, audio: audio)
            await self?.installMusic(cueBuffers, first: .bossChoir)
        }

        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.startEngine() }
        }
    }

    private static let voiceCount = 12

    /// - Parameter timbre: picks the timbre instead of drawing it (for cues whose pitch depends on it).
    /// - Parameter pitch: playback rate on top of the sound's own jitter (2 = an octave up).
    func play(_ sound: Sound, variant: Int = 0, timbre: Int? = nil, volume: Float = 1, pitch: Float = 1) {
        guard isEnabled, let variants = buffers[sound], !variants.isEmpty else { return }
        let now = CACurrentMediaTime()
        if let last = lastPlayed[sound], now - last < sound.minInterval { return }
        lastPlayed[sound] = now
        if !engine.isRunning { startEngine() }
        guard engine.isRunning else { return }

        let index: Int
        if sound.picksRandomVariant {
            index = min(max(timbre ?? Int.random(in: 0..<variants.count), 0), variants.count - 1)
        } else {
            let timbres = max(1, sound.timbresPerVariant)
            let tier = min(max(variant, 0), variants.count / timbres - 1)
            index = tier * timbres + min(max(timbre ?? Int.random(in: 0..<timbres), 0), timbres - 1)
        }
        let buffer = variants[index]
        let jitter = sound.pitchJitter
        let rate = max(0.25, min(4, pitch * (1 + Float.random(in: -jitter...jitter))))
        if sound.ducksOthers { startDuck(at: now) }
        if sound.isImpact {
            impactBurst = CombatMix.decayed(impactBurst, over: now - lastImpact) + 1
            lastImpact = now
        }
        let voice = pickVoice(for: sound, now: now)
        let player = players[voice]
        pitchUnits[voice].rate = rate
        // Frequent sounds also wobble a little in level; the ear reads that as "alive".
        voiceBaseVolume[voice] = volume * (jitter > 0 ? Float.random(in: 0.9...1) : 1)
        player.volume = voiceBaseVolume[voice] * (sound.isDuckable ? duckGain(at: now) : 1)
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
        voiceSound[voice] = sound
        voiceEnds[voice] = now + Double(buffer.frameLength) / sampleRate / Double(rate)
    }

    /// At its voice cap a sound replaces its own oldest copy; otherwise it takes a free voice,
    /// or steals the one closest to finishing so long cues (boss, game over) are never cut short.
    private func pickVoice(for sound: Sound, now: CFTimeInterval) -> Int {
        let active = voiceEnds.indices.filter { voiceEnds[$0] > now }
        let same = active.filter { voiceSound[$0] == sound }
        if same.count >= sound.maxVoices, let oldest = same.min(by: { voiceEnds[$0] < voiceEnds[$1] }) {
            return oldest
        }
        if let free = voiceEnds.indices.first(where: { voiceEnds[$0] <= now }) { return free }
        return voiceEnds.indices.min(by: { voiceEnds[$0] < voiceEnds[$1] }) ?? 0
    }

    /// Mixing constants for the sizzle loop, kept in one place for tuning.
    private enum Mix {
        static let sizzleCalmPeak: Float = 0.08
        static let sizzleNearPeak: Float = 0.1
        /// Seconds to swell in and to die away; release is longer so the hiss trails off.
        static let sizzleAttack: Double = 0.08
        static let sizzleRelease: Double = 0.18
        /// Audio kept queued ahead of the playhead (frames at 44.1 kHz ≈ 0.19 s).
        static let sizzleLead: AVAudioFramePosition = 8_192
        /// Ducking under a big cue: −3.5 dB, faded in over `duckAttack`, held until `duckHold`
        /// (from the cue's start), then faded back over `duckRelease`. Fades are linear in dB
        /// and stepped every frame (≤ 0.75 dB per step at 60 fps), so they never click.
        static let duckFloor: Float = 0.668
        static let duckAttack: Double = 0.08
        static let duckHold: Double = 0.6
        static let duckRelease: Double = 0.3
    }

    /// How far down the duck is `now`: 0 = untouched, 1 = at `duckFloor`.
    private func duckDepth(at now: CFTimeInterval) -> Double {
        let t = now - duckStart
        if t < 0 { return 0 }
        if t < Mix.duckAttack { return t / Mix.duckAttack }
        if t < Mix.duckHold { return 1 }
        return max(0, 1 - (t - Mix.duckHold) / Mix.duckRelease)
    }

    private func duckGain(at now: CFTimeInterval) -> Float {
        pow(Mix.duckFloor, Float(duckDepth(at: now)))
    }

    /// A new big cue restarts the hold from the depth already reached, so back-to-back cues
    /// (phase change right after the alarm) keep the mix down without a jump up and back.
    private func startDuck(at now: CFTimeInterval) {
        duckStart = now - Mix.duckAttack * duckDepth(at: now)
    }

    /// Re-levels the duckable voices still sounding. Time-based and driven by the per-frame
    /// `updateSizzle`, so there is no timer to outlive anything: once the duck is over the gain
    /// is back at 1 and this does nothing, and every new play sets its own level anyway.
    private func applyDuck(at now: CFTimeInterval) {
        let gain = duckGain(at: now)
        guard gain != appliedDuck else { return }
        appliedDuck = gain
        for voice in players.indices where voiceEnds[voice] > now && voiceSound[voice]?.isDuckable == true {
            players[voice].volume = voiceBaseVolume[voice] * gain
        }
    }

    /// Call every frame. `hotBalls` = heated balls falling toward the hero (0 silences it);
    /// `nearness` 0…1 = how close the closest one is to landing. Closer reads hotter: the
    /// crackling layer takes over and the hiss grows.
    func updateSizzle(hotBalls: Int, nearness: Float) {
        let now = CACurrentMediaTime()
        applyDuck(at: now)
        let dt = min(0.05, max(0, now - sizzleLastUpdate))
        sizzleLastUpdate = now
        let active = isEnabled && hotBalls > 0
        let targetLevel: Float = active ? min(1, 0.7 + 0.15 * Float(hotBalls - 1)) : 0
        let tau = targetLevel > sizzleLevel ? Mix.sizzleAttack : Mix.sizzleRelease
        let k = Float(1 - exp(-dt / tau))
        sizzleLevel += (targetLevel - sizzleLevel) * k
        if active { sizzleNearness += (max(0, min(1, nearness)) - sizzleNearness) * k }

        guard sizzleLevel > 0.002 else {
            sizzleLevel = 0
            sizzleCalm.stop()
            sizzleNear.stop()
            return
        }
        if !engine.isRunning { startEngine() }
        guard engine.isRunning else { return }
        let n = sizzleNearness
        sizzleCalm.setVolume(sizzleLevel * (1 - 0.65 * n))
        sizzleNear.setVolume(sizzleLevel * n)
        sizzleCalm.feed(lead: Mix.sizzleLead)
        sizzleNear.feed(lead: Mix.sizzleLead)
    }

    /// What the music should be doing; the scene picks one every frame.
    enum MusicMood: Equatable {
        /// Home screen: tense and held back. The drone, the heartbeat and a war drum far away.
        case menu
        /// In a run with nothing to shoot (between waves, pause, card pick): drone and heartbeat.
        case calm
        /// Enemies on the field: the war comes in (taikos, string ostinato, then the field snare
        /// and the low brass). `intensity` 0…1 (danger, crowd, run progress) brings the layers in
        /// one by one (`MusicMix.combatLayers`), not only louder.
        case combat(intensity: Float)
        /// A boss wave's entrance, before the boss lands: the music drops to silence at once and
        /// a riser climbs toward the moment the boss should land, `remaining` seconds from now.
        /// The next `.boss` is the impact: a huge hit, then the boss cue from its first bar.
        case bossEntrance(remaining: Double)
        /// A boss on the field: the boss cue (choir, unison brass riff, doubled drums). `phase`
        /// 1…3 (the boss's own phase: enraged at 2, fury at 3) adds the shrieking strings, the
        /// braams and the riser, and every new phase lands on a hit.
        case boss(phase: Int)
        /// Game over (its cadence plays alone) or nothing at all.
        case silent

        fileprivate var isEntrance: Bool {
            if case .bossEntrance = self { return true }
            return false
        }

        fileprivate var bossPhase: Int? {
            if case let .boss(phase) = self { return max(1, min(3, phase)) }
            return nil
        }
    }

    /// The music loops, all 8 bars at 120 BPM (16 s) on one grid, in C# Phrygian (C# D E F# G#
    /// A B, with the harmonic minor's B# and the G tritone as colours; never a major chord).
    /// The first six are the run's war music, the last four the boss cue: same tempo and bar
    /// lines, so the cross-fades between them never stumble.
    fileprivate enum MusicPart: Int, CaseIterable {
        case drone, heart, strings, taiko, march, brass, bossChoir, bossBrass, bossDrums, bossFury
    }

    /// Music levels. Every loop is normalized so its loudest 50 ms sits at −24 dB (the speaker
    /// weighting used for the effects: HP 400 Hz + shelf +4 dB @ 2 kHz; measured offline on the
    /// exact Swift output), so the levels below are the whole mix. They keep the loudness of the
    /// 140 BPM cut per state (mean through the 0.8 master, same weighting: menu −43, calm −45,
    /// combat −34 → −31, boss −31 / −29.5 / −27.5), so the effects still sit over it.
    fileprivate enum MusicMix {
        /// Normalization peaks per `MusicPart` (each gives −24 dB weighted at its loudest).
        static let peaks: [Float] = [0.437, 0.597, 0.226, 0.726, 0.239, 0.279, 0.278, 0.308, 0.418, 0.294]
        /// Menu and calm: (drone, heart, taiko far away).
        static let menu: [Float] = [0.32, 0.22, 0.1]
        static let calm: [Float] = [0.21, 0.23, 0]
        /// Combat layers: (part, level at intensity 0, level at 1, intensity where it starts to
        /// come in). A layer past its start eases in over the rest of the range, so a quiet wave
        /// is drums and strings and a heavy one adds the snare and then the brass.
        static let combatLayers: [(part: MusicPart, low: Float, high: Float, from: Float)] = [
            (.drone, 0.52, 0.38, 0),
            (.heart, 0.33, 0, 0),
            (.taiko, 0.57, 0.72, 0),
            (.strings, 0.43, 0.6, 0),
            (.march, 0, 0.55, 0.25),
            (.brass, 0, 0.64, 0.45),
        ]
        /// Boss cue per phase 1, 2, 3: (choir, brass riff, drums, fury).
        static let boss: [[Float]] = [
            [0.6, 0.7, 0.75, 0], [0.6, 0.74, 0.79, 0.47], [0.69, 0.85, 0.9, 0.78],
        ]
        /// The entrance and phase one-shots, through the same 0.8 master. The impact sits lower
        /// than the riser so the bus stays under the limiter with the boss cue snapping in.
        static let stingerLevel: Float = 0.9
        static let impactLevel: Float = 0.72
        static let phaseHitLevel: Float = 0.7
        /// Fade times (seconds to ~63%): swell in, quicker fade out, very quick into game over,
        /// a cut into the entrance's silence and a snap into the boss cue on the impact.
        static let rise: Double = 1.2
        static let fall: Double = 0.9
        static let toSilence: Double = 0.35
        static let toEntrance: Double = 0.05
        static let snapRise: Double = 0.08
        static let snapFor: Double = 0.5
        static let otherAudioCheckEvery: Double = 1
        /// Longer than the queued audio (`Mix.sizzleLead`, ≈ 0.19 s): the loops have run dry.
        static let resumeGap: Double = 0.25

        /// Level targets per `MusicPart` for `mood`.
        static func targets(_ mood: MusicMood) -> [Float] {
            var target = [Float](repeating: 0, count: MusicPart.allCases.count)
            switch mood {
            case .menu:
                for (k, part) in [MusicPart.drone, .heart, .taiko].enumerated() { target[part.rawValue] = menu[k] }
            case .calm:
                for (k, part) in [MusicPart.drone, .heart, .taiko].enumerated() { target[part.rawValue] = calm[k] }
            case let .combat(intensity):
                let i = max(0, min(1, intensity))
                for layer in combatLayers {
                    // Linear for the layers that are always in; a late layer eases in (smoothstep)
                    // from its start, so it arrives without a step.
                    let x = max(0, min(1, (i - layer.from) / (1 - layer.from)))
                    let k = layer.from > 0 ? x * x * (3 - 2 * x) : x
                    target[layer.part.rawValue] = layer.low + (layer.high - layer.low) * k
                }
            case let .boss(phase):
                let cue = boss[max(1, min(3, phase)) - 1]
                for (k, part) in [MusicPart.bossChoir, .bossBrass, .bossDrums, .bossFury].enumerated() {
                    target[part.rawValue] = cue[k]
                }
            case .bossEntrance, .silent:
                break
            }
            return target
        }

        /// The glide's time constant for one part moving from `level` toward `goal`.
        static func tau(_ mood: MusicMood, goal: Float, level: Float, snapping: Bool) -> Double {
            if goal > level { return snapping ? snapRise : rise }
            if mood.isEntrance { return toEntrance }
            return mood == .silent ? toSilence : fall
        }
    }

    /// Loads ready buffers into the voices from `first` on (in `MusicPart` order). The voices
    /// are wired in `init`; the ones still building stay silent until loaded. Nothing heavy
    /// runs here: the buffers were cut off the main thread (`MusicBuffers`).
    private func installMusic(_ built: MusicBuffers, first: MusicPart) {
        for (k, chunks) in built.loops.enumerated() {
            musicVoices[first.rawValue + k].load(chunks)
            // Loaded while its mood may already want it: it fades in instead of popping in.
            musicLevels[first.rawValue + k] = 0
        }
        if let ready = built.stingers {
            stingers = MusicStingers(riser: ready.riser, impact: ready.impact, phaseHit: ready.phaseHit)
        }
    }

    private func wireMusicVoices() {
        musicVoices = MusicPart.allCases.map { _ in LoopVoice(chunks: []) }
        for (part, loop) in zip(MusicPart.allCases, musicVoices) {
            engine.attach(loop.player)
            loop.player.volume = 0
            if part != .bossFury { engine.connect(loop.player, to: sfxBus, format: format) }
        }
        // The fury goes through its own EQ, so a burst can carve it (`CombatMix.furyCarve`).
        // Wired source first, then onto an explicit free bus: an EQ hooked to the bus with no
        // source yet lost its bus to the next loop connected (player then "disconnected").
        let fury = musicVoices[MusicPart.bossFury.rawValue].player
        engine.attach(furyEQ)
        engine.connect(fury, to: furyEQ, format: format)
        engine.connect(furyEQ, to: sfxBus, fromBus: 0, toBus: sfxBus.nextAvailableInputBus, format: format)
    }

    /// Call every frame (menu included). Levels glide toward the mood's targets; all loops are
    /// always fed together, so every layer comes back in step with the others.
    /// Silent while the music setting is off or another app is playing audio, and ducked
    /// under the big cues. The boss entrance is caught here: the first `.bossEntrance` frame
    /// cuts to silence and starts the riser, the `.boss` after it plays the impact and restarts
    /// every loop from bar 1, so the boss cue's first downbeat lands with the hit.
    func updateMusic(_ mood: MusicMood) {
        guard musicVoices.count == MusicPart.allCases.count else { return }
        startNextIdlePlayer()
        let now = CACurrentMediaTime()
        // Not fed for a while (app in the background): the loops ran dry, so come back with a
        // fresh fade-in instead of popping in at the old level.
        if now - musicLastUpdate > MusicMix.resumeGap {
            for i in musicLevels.indices { musicLevels[i] = 0 }
        }
        let dt = min(0.05, max(0, now - musicLastUpdate))
        musicLastUpdate = now
        if now - otherAudioChecked >= MusicMix.otherAudioCheckEvery {
            otherAudioChecked = now
            otherAudioPlaying = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        }
        let allowed = isMusicEnabled && !otherAudioPlaying
        updateStingers(mood, allowed: allowed, now: now)
        var target = MusicMix.targets(mood)
        if !allowed { target = target.map { _ in 0 } }
        let snapping = now < musicSnapUntil
        var audible = false
        for i in musicLevels.indices {
            let goal = target[i], level = musicLevels[i]
            let tau = MusicMix.tau(mood, goal: goal, level: level, snapping: snapping)
            musicLevels[i] += (goal - level) * Float(1 - exp(-dt / tau))
            if musicLevels[i] > 0.002 { audible = true }
        }

        guard audible else {
            for i in musicLevels.indices { musicLevels[i] = 0 }
            musicVoices.forEach { $0.stop() }
            return
        }
        if !engine.isRunning { startEngine() }
        guard engine.isRunning else { return }
        musicRoom = CombatMix.glide(
            musicRoom, to: CombatMix.roomTarget(CombatMix.decayed(impactBurst, over: now - lastImpact)), dt: dt)
        let furyPhase = (mood.bossPhase ?? 0) >= 3
        furyMode += ((furyPhase ? 1 : 0) - furyMode) * (1 - exp(-dt / CombatMix.furyModeTau))
        let carve = CombatMix.furyCarve(musicRoom, fury: furyMode)
        // Written only when it moves a twentieth of a dB: flat (and untouched) outside a burst.
        if abs(carve - appliedFuryCarve) > 0.05 || (carve == 0 && appliedFuryCarve != 0) {
            appliedFuryCarve = abs(carve) < 0.05 ? 0 : carve
            furyEQ.bands[0].gain = appliedFuryCarve
        }
        let duck = duckGain(at: now) * CombatMix.musicGain(musicRoom, fury: furyMode)
        for (voice, level) in zip(musicVoices, musicLevels) {
            voice.setVolume(level * duck)
            voice.feed(lead: Mix.sizzleLead)
        }
    }

    /// The entrance riser on the first entrance frame (lined up so its cut lands just before the
    /// boss should), the impact and a restart from bar 1 when the boss lands, a shorter hit on
    /// every new boss phase, and the stinger cut if the entrance ends any other way.
    private func updateStingers(_ mood: MusicMood, allowed: Bool, now: CFTimeInterval) {
        defer { lastMood = mood }
        guard let stingers else { return }
        let wasEntrance = lastMood.isEntrance
        if case let .bossEntrance(remaining) = mood, !wasEntrance {
            lastBossPhase = 0
            guard allowed, let riser = stingers.riser(landingIn: remaining, format: format) else { return }
            playStinger(riser, volume: MusicMix.stingerLevel)
            return
        }
        if let phase = mood.bossPhase {
            if wasEntrance {
                lastBossPhase = phase
                // The boss cue restarts on its first bar, under the impact.
                musicVoices.forEach { $0.rewind() }
                musicSnapUntil = now + MusicMix.snapFor
                if allowed { playStinger(stingers.impact, volume: MusicMix.impactLevel) } else { cutStinger() }
            } else if phase > lastBossPhase {
                // The first phase of a boss that came in without an entrance sets no hit.
                if lastBossPhase > 0, allowed { playStinger(stingers.phaseHit, volume: MusicMix.phaseHitLevel) }
                lastBossPhase = phase
            }
            return
        }
        if wasEntrance && !mood.isEntrance { cutStinger() }
        if mood != lastMood, lastMood.bossPhase != nil { lastBossPhase = 0 }
    }

    /// `AVAudioPlayerNode.play()` on a stopped player blocks the main thread for one I/O cycle
    /// (≈ 11 ms, measured), so ten loops started in the same frame (the boss cue landing, the
    /// music's first audible frame) froze the game for ~115 ms. Every loop and the stinger are
    /// started once, one per frame, as soon as the engine runs, and then never stopped (see
    /// `LoopVoice.stop`): feeding them is only scheduling, which costs nothing, and the loops
    /// fed in the same frame start in step.
    private func startNextIdlePlayer() {
        guard engine.isRunning else { return }
        if let loop = musicVoices.first(where: { !$0.player.isPlaying })
            ?? [sizzleCalm, sizzleNear].first(where: { !$0.player.isPlaying }) {
            loop.startMuted()
        } else if !stingerPlayer.isPlaying {
            stingerPlayer.volume = 0
            stingerPlayer.play()
        }
    }

    private func playStinger(_ buffer: AVAudioPCMBuffer, volume: Float) {
        if !engine.isRunning { startEngine() }
        guard engine.isRunning else { return }
        // `.interrupts` instead of `stop()` + schedule: stop() blocks the main thread ≈ 11 ms.
        stingerPlayer.volume = volume
        stingerPlayer.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        if !stingerPlayer.isPlaying { stingerPlayer.play() }
    }

    /// Cuts the stinger without `stop()` (which blocks): muted, it plays out silently.
    private func cutStinger() {
        stingerPlayer.volume = 0
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
            players.forEach { $0.play() }
            // A restarted engine may have reset the mixer inputs: the next level is written.
            for loop in musicVoices { loop.forgetVolume() }
            sizzleCalm?.forgetVolume()
            sizzleNear?.forgetVolume()
        } catch {
            // Audio is optional; the game keeps running silently.
        }
    }

    // MARK: Synthesis

    private func buildBuffers() {
        buffers[.launch] = launchBuffers()
        // Side-wall knock: a woody "tok" in E (E5, F#5): a short soft click, a body that drops
        // ~2.5 semitones, and two damped wood-block modes (2.57×, 4.1×) that die in a few ms.
        buffers[.bounce] = zip([(Note.e5, UInt32(0xB0C1)), (Note.fs5, UInt32(0xB0C2))], BounceMix.sidePeaks).map { spec, peak in
            let (f, seed) = spec
            return normalized(mix([
                noise(0.006, gain: 0.45, cutoff: 0.55, seed: seed, attack: 0.001),
                tone(0.045, from: f, to: f * 0.86, wave: .sine, gain: 0.5, attack: 0.0015),
                partialTone(0.035, f: f, partials: [(2.57, 0.35, 0.008), (4.1, 0.12, 0.004)], gain: 0.5, attack: 0.0015),
            ]), peak: peak)
        }
        // Ceiling knock: a brighter glassy "tonk" (C#6, G#5: free-bar modes that ring ~0.1 s)
        // over a soft C#5 body, so a bank off the top reads apart from the side walls.
        buffers[.ceilingBounce] = zip([(Note.cs6, UInt32(0xCE01)), (Note.gs5, UInt32(0xCE02))], BounceMix.ceilingPeaks).map { spec, peak in
            let (f, seed) = spec
            return normalized(mix([
                noise(0.005, gain: 0.4, cutoff: 0.7, seed: seed, attack: 0.001),
                partialTone(0.11, f: f, partials: [(1, 1, 0.035), (2.76, 0.28, 0.012), (5.4, 0.08, 0.005)], gain: 0.32, attack: 0.0015),
                tone(0.05, from: Note.cs5, to: Note.cs5 * 0.9, wave: .sine, gain: 0.25, attack: 0.0015),
            ]), peak: peak)
        }
        // Tiro de Tabela charge: a short glassy ting (sine, a quick inharmonic 2.76× and an
        // octave) climbing G#5 A5 B5 B#5 per wall banked, so the 4th wall hangs on the leading
        // tone; the cap resolves it, a rolled G#5–C#6–G#6 fifth.
        let bankGlass: [Partial] = [(1, 1, 0), (2.76, 0.16, 0.01), (2, 0.1, 0.03)]
        buffers[.bankCharge] = [Note.gs5, Note.a5, Note.b5, Note.bs5].enumerated().map { step, f in
            normalized(mix([
                noise(0.003, gain: 0.12, cutoff: 0.8, seed: 0xBA01 + UInt32(step), attack: 0.001),
                partialTone(0.1, f: f, partials: bankGlass, gain: 0.3, attack: 0.0015),
            ]), peak: CueMix.bankChargePeaks[step])
        }
        buffers[.bankCap] = [normalized(mix([
            noise(0.004, gain: 0.16, cutoff: 0.85, seed: 0xBA05, attack: 0.001),
            strikes([(0, Note.gs5, 0.22, 0.14), (0.035, Note.cs6, 0.2, 0.16), (0.07, Note.gs6, 0.18, 0.32)],
                    partials: bankGlass, attack: 0.0015),
        ]), peak: CueMix.bankChargePeaks[4])]
        // Fuse tick: a 3 ms click, a dry C#5 "tik" (sine and a glassy 2.76× that die in ~20 ms)
        // and a pinch of sparks off the burning fuse, all gone in 60 ms.
        buffers[.fuseTick] = zip([UInt32(0xF05E), 0xF05F], CueMix.fuseTickPeaks).map { seed, peak in
            normalized(mix([
                noise(0.003, gain: 0.3, cutoff: 0.8, seed: seed, attack: 0.001),
                partialTone(0.05, f: Note.cs5, partials: [(1, 1, 0.02), (2.76, 0.22, 0.007), (2, 0.15, 0.012)],
                            gain: 0.4, attack: 0.001),
                crackles(0.06, rate: 260, seed: seed ^ 0x5A5A, gain: 0.35),
            ]), peak: peak)
        }
        // Ball hit: three short impact timbres (no square wave). Each streak tier opens the
        // click's filter and adds a "glint" overtone; from tier 2 a faint inharmonic ping rings.
        // Pitch rises at play time (`playHit`), so the buffers stay level-matched.
        buffers[.hit] = (0..<HitMix.tiers).flatMap { tier in
            HitMix.timbres.enumerated().map { timbre, spec in
                let f = spec.f
                let t = Double(tier)
                var parts: [AVAudioPCMBuffer] = [timbre == 2
                    ? noise(0.018, gain: 0.35, cutoff: 0.6 + 0.12 * t, seed: spec.seed)
                    : noise(0.004, gain: 0.5, cutoff: 0.6 + 0.12 * t, seed: spec.seed)]
                switch timbre {
                case 0:
                    parts += [tone(0.06, from: f, to: f * 0.62, wave: .sine, gain: 0.5),
                              tone(0.035, from: f * 2, to: f * 1.6, wave: .triangle, gain: 0.12)]
                case 1:
                    parts += [tone(0.05, from: f, to: f * 0.7, wave: .sine, gain: 0.5),
                              noise(0.03, gain: 0.22, cutoff: 0.3, seed: spec.seed ^ 0x5555)]
                default:
                    parts += [tone(0.065, from: f, to: f * 0.55, wave: .sine, gain: 0.45),
                              tone(0.04, from: f * 1.5, to: f * 1.2, wave: .triangle, gain: 0.1)]
                }
                parts.append(tone(0.03, from: f * 3, to: f * 2.7, wave: .sine, gain: 0.04 + 0.05 * t))
                if tier >= 2 {
                    parts.append(tone(0.05, from: f * 4.3, to: f * 4.2, wave: .sine, gain: 0.03 * (t - 1)))
                }
                let snapTrim = timbre == 2 ? HitMix.snapTierTrims[tier] : 1
                return normalized(mix(parts), peak: spec.peak * (1 - HitMix.peakTrimPerTier * Float(tier)) * snapTrim)
            }
        }
        // Crit "clank": lower and fuller than the hit, with a short metallic ring (≈ 0.15 s).
        buffers[.crit] = Self.critTimbres.map { spec in
            normalized(mix([
                noise(0.005, gain: 0.26, cutoff: 0.85, seed: spec.seed),
                tone(0.09, from: spec.body, to: spec.body * 0.6, wave: .sine, gain: 0.33),
                partialTone(0.15, f: spec.ring, partials: [(1, 1, 0.09), (1.012, 0.6, 0.12), (2.76, 0.5, 0.045), (5.4, 0.28, 0.022)], gain: 0.13),
                noise(0.03, gain: 0.11, cutoff: 0.35, seed: spec.seed ^ 0x5A5A),
            ]), peak: spec.peak)
        }
        // Kill "pop": bright transient, a falling body thump and a dusty tail. Three timbres,
        // plus per-play jitter and combo pitch steps, so a cleared wave never repeats one sample.
        buffers[.kill] = KillMix.timbres.map { f, cutoff, peak in
            normalized(mix([
                noise(0.008, gain: 0.7, cutoff: 0.95),
                tone(0.17, from: f, to: f * 0.3, wave: .sine, gain: 0.45),
                tone(0.09, from: f * 1.5, to: f * 0.6, wave: .triangle, gain: 0.16),
                noise(0.14, gain: 0.3, cutoff: cutoff),
            ]), peak: peak)
        }
        // Elite kill: the kill pop's big brother. A sharp crack, a deep C#3 thump that drops away,
        // a dusty tail and a short low-bell C# power chord ringing out of the blast.
        buffers[.eliteKill] = [normalized(mix([
            noise(0.008, gain: 0.5, cutoff: 0.95, seed: 0xE117),
            tone(0.34, from: Note.cs3, to: 52, wave: .sine, gain: 0.55),
            tone(0.14, from: Note.cs4, to: Note.cs4 * 0.45, wave: .triangle, gain: 0.2),
            noise(0.26, gain: 0.32, cutoff: 0.18, seed: 0xE118),
            strikes([(0.012, Note.cs4, 0.17, 0.32), (0.012, Note.gs4, 0.13, 0.32), (0.02, Note.cs5, 0.09, 0.26)],
                    partials: ChainMusic.lowBell),
        ]), peak: CueMix.eliteKillPeak)]
        // Gem: 12 steps up the mode from E5 to C#7 (C# minor pentatonic over two octaves, the
        // D left out so a streak never rubs the drone), two timbres each, one drawn per play: a
        // single soft glint, or a quick note-and-fifth sparkle (a fourth on G#, so it stays in
        // the mode). `GemMix.stepTrims` keep each step at the old glints' loudness.
        buffers[.gem] = GemMix.steps.enumerated().flatMap { i, step -> [AVAudioPCMBuffer] in
            let f = Note.cs5 * pow(2, step / 12)
            let upper = step.truncatingRemainder(dividingBy: 12) == 7 ? 4.0 / 3 : 1.5
            let (glint, sparkle) = GemMix.stepTrims[i]
            return [
                mix([noise(0.003, gain: 0.034 * glint, cutoff: 0.9, seed: 0x6E31),
                     partialTone(0.13, f: f, partials: [(1, 1, 0), (2, 0.18, 0.03), (4.01, 0.12, 0.015)], gain: 0.1136 * glint, attack: 0.003)]),
                chimes([(f, 0.103 * sparkle), (f * upper, 0.0708 * sparkle)], step: 0.035, tail: 0.11, partials: [(1, 1, 0), (2, 0.15, 0.03)], attack: 0.003),
            ]
        }
        // Level up: the home key in soft bells, rising in fifths with the minor third on top
        // (C#5 G#5 C#6 E6 G#6), over a low C#4 glow. The last bell rings longer.
        let levelNotes = [0.0, 7, 12, 15, 19].map { s in
            (f: ChainMusic.home * pow(2, s / 12), gain: 0.28 * (s >= 12 ? 0.65 : 1))
        }
        buffers[.levelUp] = [normalized(mix([
            chimes(levelNotes, step: 0.07, tail: 0.3, partials: ChainMusic.chime, lastRing: 1.7),
            partialTone(0.6, f: ChainMusic.home / 2, partials: [(1, 1, 0), (2, 0.3, 0.1)], gain: 0.16, attack: 0.02),
        ]), peak: 0.3853)]
        // Ultimate pulse: the blast's crack and E3 thump, then an E power-fifth sweeping up three
        // octaves (E3 → E6 with B on top) over a rising whoosh as the ring flies out, and an E
        // chord in soft bells struck inside the blast. The blast's big, tuned sibling.
        // One per `UltimateTail`: the same blast, then a quiet tail that says why it went off.
        // The tails come in after the blast's peak, so every variant keeps its level.
        // (In C#: the thump on C#3, the fifth sweeping C#3 → C#6 with G# on top, C# bells.)
        // War weight (player 2026-12-22 #3 (d): the ultimate "muito pouco presente"): the bright
        // sweep and bells gave way to a war blast. The crack, then two war drums, the blast and
        // the answer as time comes back (0.12 s in, the end of the scene's freeze), a sub that
        // sags from C#2 into the floor, a war gong on C#4 and a low brass stab on C# (C#3 G#3
        // C#4) swelling out of the blast, the shockwave's whoosh and a rumble rolling away.
        let pulseBlast: [AVAudioPCMBuffer] = [
            noise(0.006, gain: 0.25, cutoff: 0.95, seed: 0x9E15),
            warDrum(at: 0, size: 0.5, seed: 0x9E21),
            warDrum(at: 0.12, size: 0.42, seed: 0x9E22),
            tone(0.9, from: 69.3, to: 31, wave: .sine, gain: 0.09, attack: 0.006),
            strikes([(0.004, Note.cs4, 0.11, 1.1)], partials: ChainMusic.lowBell, attack: 0.002),
            strikes([(0.02, Note.cs3, 0.2, 0.8), (0.028, Note.gs3, 0.15, 0.75), (0.034, Note.cs4, 0.11, 0.7)],
                    partials: Self.warBrass, attack: 0.014),
            sweptNoise(0.45, from: 0.05, to: 0.5, gain: 0.1),
            delayed(noise(1.1, gain: 0.14, cutoff: 0.025, seed: 0x9E31, attack: 0.08), by: 0.06),
        ]
        let pulseTails: [[AVAudioPCMBuffer]] = [
            // plain: the blast alone.
            [],
            // fuse: the fuse's last tick at the top of its fifth (G#5) and its sparks dying out.
            [partialTone(0.05, f: Note.gs5, partials: [(1, 1, 0.02), (2.76, 0.22, 0.007)], gain: 0.05, attack: 0.001),
             delayed(crackles(0.45, rate: 140, seed: 0xF0F1, gain: 0.05), by: 0.12)],
            // boss: the boss cue answered low, C# minor (E4 G#4 C#5 in warm bells).
            [strikes([(0.2, Note.e4, 0.05, 0.75), (0.24, Note.gs4, 0.04, 0.75), (0.28, Note.cs5, 0.032, 0.8)],
                     partials: ChainMusic.lowBell)],
            // crowd: a sparkle swept up over the field (C#6 G#6 C#7).
            [strikes([(0.16, Note.cs6, 0.022, 0.3), (0.2, Note.gs6, 0.02, 0.3), (0.24, Note.cs7, 0.018, 0.4)],
                     partials: ChainMusic.chime, attack: 0.003)],
            // danger: a quick glassy "saved" fourth (G#5 → C#6).
            [strikes([(0.13, Note.gs5, 0.03, 0.22), (0.18, Note.cs6, 0.03, 0.45)], partials: bankGlass, attack: 0.002)],
            // ward (Espelho, Muralha): a glassy C#6–G#6 ring that hangs on like a shield.
            [strikes([(0.15, Note.cs6, 0.024, 0.7), (0.15, Note.gs6, 0.012, 0.7)], partials: bankGlass, attack: 0.004)],
        ]
        // The blast is pushed into a soft clip (war drums and brass "in the red"), the tails ride
        // clean on top: about 4 dB more weight than the old bright blast at the same peaks.
        let warBlast = driven(mix(pulseBlast), drive: 3)
        buffers[.pulse] = zip(pulseTails, CueMix.pulsePeaks).map { tail, peak in normalized(mix([warBlast] + tail), peak: peak) }
        // Hero hit: a dull body thump, a crunchy burst and a short falling "ow" in the mid
        // range (where phone speakers live). No square wave, so it hurts without grating.
        buffers[.hurt] = [1.0, 0.89].map { m in
            normalized(mix([
                noise(0.006, gain: 0.6, cutoff: 0.9),
                tone(0.22, from: 170 * m, to: 60 * m, wave: .sine, gain: 0.6),
                tone(0.2, from: 400 * m, to: 175 * m, wave: .triangle, gain: 0.32),
                noise(0.13, gain: 0.42, cutoff: 0.32),
            ]), peak: 0.5)
        }
        // Grace escape (no life lost): the same family as `hurt` minus its "ow". A short low
        // thump on the deck (B2/A2 falling, under E3 so it sits apart from the kill pop), a dusty
        // crunch whose filter closes and a few pebbles. Two timbres drawn per play.
        buffers[.breach] = zip([
            mix([noise(0.005, gain: 0.3, cutoff: 0.7, seed: 0xBA01),
                 tone(0.16, from: Note.b2, to: 52, wave: .sine, gain: 0.5),
                 blast(0.18, from: 0.4, to: 0.05, gain: 0.26, seed: 0xBA02),
                 crackles(0.16, rate: 70, seed: 0xBA03, gain: 0.2)]),
            mix([noise(0.006, gain: 0.25, cutoff: 0.55, seed: 0xBA11),
                 tone(0.19, from: 110, to: 46, wave: .sine, gain: 0.5),
                 blast(0.22, from: 0.3, to: 0.04, gain: 0.3, seed: 0xBA12),
                 crackles(0.2, rate: 110, seed: 0xBA13, gain: 0.22)]),
        ], CueMix.breachPeaks).map { normalized($0, peak: $1) }
        // Blast (Supernova, Mine, bombs): frequent, so three timbres drawn per play, each a crack,
        // a body thump tuned to the home key falling away, a mid "punch" a phone speaker can
        // carry, debris noise whose filter closes (bright → dark rumble) and a few embers.
        // "boom" (C#3 thump), "crunch" (G#3, shorter, gritty), "whump" (C#3 → C#1, darker, airy).
        buffers[.explosion] = zip([
            mix([noise(0.006, gain: 0.25, cutoff: 0.95, seed: 0xB10A),
                 tone(0.32, from: Note.cs3, to: 52, wave: .sine, gain: 0.22),
                 tone(0.12, from: Note.cs4, to: Note.cs4 / 2, wave: .triangle, gain: 0.056),
                 blast(0.42, from: 0.35, to: 0.03, gain: 0.2, seed: 0xB10B),
                 crackles(0.3, rate: 90, seed: 0xB10C, gain: 0.12)]),
            mix([noise(0.008, gain: 0.3, cutoff: 0.95, seed: 0xB20A),
                 tone(0.24, from: Note.gs3, to: Note.gs2 / 2, wave: .sine, gain: 0.2),
                 tone(0.09, from: Note.gs4, to: Note.gs4 / 2, wave: .triangle, gain: 0.056),
                 blast(0.34, from: 0.55, to: 0.05, gain: 0.18, seed: 0xB20B),
                 crackles(0.26, rate: 240, seed: 0xB20C, gain: 0.16)]),
            mix([noise(0.005, gain: 0.15, cutoff: 0.6, seed: 0xB30A),
                 tone(0.4, from: Note.cs3, to: Note.cs1, wave: .sine, gain: 0.24),
                 tone(0.14, from: Note.gs3, to: Note.cs3, wave: .triangle, gain: 0.056),
                 blast(0.46, from: 0.22, to: 0.02, gain: 0.22, seed: 0xB30B),
                 crackles(0.36, rate: 45, seed: 0xB30C, gain: 0.12)]),
        ], CueMix.explosionPeaks).map { normalized($0, peak: $1) }
        // Chain lightning: three soft electric crackles (no square wave), one drawn per play.
        // A sine arc leaping between pitches with a flickering level, over sparse spark clicks:
        // "snap" (short, bright), "buzz" (lower, with a thin upper arc), "fizz" (high, with hiss).
        buffers[.zap] = zip([
            mix([noise(0.004, gain: 0.45, cutoff: 0.9, seed: 0x2A11),
                 arc(0.09, low: 1300, high: 2600, hop: 0.006, seed: 0x2A11, gain: 0.5, edge: 0.3),
                 crackles(0.11, rate: 320, seed: 0x2A12, gain: 0.6)]),
            mix([arc(0.14, low: 750, high: 1500, hop: 0.009, seed: 0x7B05, gain: 0.5, edge: 0.4),
                 arc(0.12, low: 1500, high: 3000, hop: 0.005, seed: 0x7B06, gain: 0.2),
                 crackles(0.14, rate: 180, seed: 0x7B07, gain: 0.5)]),
            mix([arc(0.12, low: 1800, high: 3200, hop: 0.004, seed: 0xC3E9, gain: 0.45, edge: 0.15),
                 noise(0.1, gain: 0.25, cutoff: 0.7, seed: 0xC3EA),
                 crackles(0.12, rate: 260, seed: 0xC3EB, gain: 0.5)]),
        ], CueMix.zapPeaks).map { normalized($0, peak: $1) }
        // Shield / deflect: a bright metal "tink" (C#6 or B5, drawn per play) with a detuned twin
        // that shimmers and a free-bar overtone, over a tiny click and a short low knock.
        buffers[.shield] = zip([(Note.cs6, UInt32(0x5D10)), (Note.b5, UInt32(0x5D11))], CueMix.shieldPeaks).map { spec, peak in
            normalized(mix([
                noise(0.004, gain: 0.4, cutoff: 0.9, seed: spec.1),
                partialTone(0.14, f: spec.0, partials: [(1, 1, 0.07), (1.008, 0.5, 0.09), (2.76, 0.35, 0.03)], gain: 0.3, attack: 0.002),
                tone(0.04, from: spec.0 / 4, to: spec.0 / 5, wave: .sine, gain: 0.15),
            ]), peak: peak)
        }
        // Shielded block: a muffled metal plate. Inharmonic partials (1, 1.47, 2.09, 2.76) that
        // die in 12–40 ms (a dampened plate, not a ringing bell), a low thud falling an octave
        // and a half under the plate, a dark click and a little dull grit. Two plates per play.
        buffers[.shieldBlock] = zip([(Note.e4, UInt32(0x5B10)), (Note.cs4, UInt32(0x5B11))], CueMix.shieldBlockPeaks).map { spec, peak in
            normalized(mix([
                noise(0.005, gain: 0.3, cutoff: 0.35, seed: spec.1),
                tone(0.09, from: spec.0 * 0.5, to: spec.0 * 0.35, wave: .sine, gain: 0.45),
                partialTone(0.12, f: spec.0, partials: [(1, 1, 0.04), (1.47, 0.6, 0.03), (2.09, 0.45, 0.02), (2.76, 0.25, 0.012)],
                            gain: 0.22, attack: 0.002),
                noise(0.05, gain: 0.15, cutoff: 0.12, seed: spec.1 ^ 0x5A5A),
            ]), peak: peak)
        }
        // Open-side snap: a bright click, then C#6 flicked up to G#6 18 ms later and a C#7 glint
        // at 34 ms, all with 1 ms attacks and fast decays. Sharp and short, in the home key.
        buffers[.shieldBypass] = [normalized(mix([
            noise(0.003, gain: 0.5, cutoff: 0.95, seed: 0xB7E1),
            partialTone(0.11, f: Note.cs6, partials: [(1, 1, 0.05), (2, 0.3, 0.02), (3, 0.15, 0.01)], gain: 0.3, attack: 0.001),
            delayed(partialTone(0.12, f: Note.gs6, partials: [(1, 1, 0.04), (2, 0.2, 0.015)], gain: 0.18, attack: 0.001), by: 0.018),
            delayed(partialTone(0.06, f: Note.cs7, partials: [(1, 1, 0.02)], gain: 0.06, attack: 0.001), by: 0.034),
        ]), peak: CueMix.shieldBypassPeak)]
        // Splitter: two downward triangle flicks (G#5 → C#5, then E5 → C#5 35 ms later) with a
        // breath of air, like two small things shooting off. Short, light, in the home key.
        buffers[.splitterSplit] = [normalized(mix([
            noise(0.03, gain: 0.08, cutoff: 0.5, seed: 0x5711),
            tone(0.055, from: Note.gs5, to: Note.cs5, wave: .triangle, gain: 0.3),
            delayed(tone(0.055, from: Note.e5, to: Note.cs5, wave: .triangle, gain: 0.26), by: 0.035),
        ]), peak: CueMix.splitterSplitPeak)]
        // Freeze: glassy bells on C#6 G#6 and the leading tone B#6 a major seventh up (the cold
        // rub is on purpose, like the old E–B–D#), struck a hair apart with ice crackle, under a
        // fast shiver (the old freeze's tremolo).
        buffers[.freeze] = [normalized(tremolo(mix([
            strikes([(0, Note.cs6, 0.2, 0.28), (0.025, Note.gs6, 0.14, 0.26), (0.05, Note.bs6, 0.1, 0.24)],
                    partials: [(1, 1, 0), (2.32, 0.3, 0.04), (4.25, 0.12, 0.02)], attack: 0.003),
            crackles(0.22, rate: 150, seed: 0x1CE5, gain: 0.25),
        ]), rate: 24), peak: CueMix.freezePeak)]
        // Enemy shot: a round "pew" (sine body + a thin triangle edge) instead of a buzzy
        // square. Three timbres plus jitter; same loudness as the old square.
        buffers[.enemyShot] = [820.0, 740.0, 900.0].map { f in
            normalized(mix([
                noise(0.008, gain: 0.25, cutoff: 0.6),
                tone(0.085, from: f, to: f * 0.5, wave: .sine, gain: 0.5),
                tone(0.05, from: f * 1.5, to: f * 0.75, wave: .triangle, gain: 0.12),
            ]), peak: 0.11)
        }
        // Ignite: an airy swell whose brightness rises, over a soft low "fwump" and a few crackles.
        buffers[.ignite] = [normalized(mix([
            sweptNoise(0.2, from: 0.05, to: 0.7, gain: 0.6),
            tone(0.16, from: 190, to: 80, wave: .sine, gain: 0.45),
            crackles(0.22, rate: 70, seed: 0x1617, gain: 0.5),
        ]), peak: 0.3)]
        // Wave start: a rising fifth in bells, C#5 → G#5, over a soft C#4 glow ("go").
        buffers[.waveStart] = [normalized(mix([
            chimes([(Note.cs5, 0.3), (Note.gs5, 0.26)], step: 0.11, tail: 0.25, partials: ChainMusic.chime, lastRing: 1.4),
            partialTone(0.35, f: Note.cs4, partials: ChainMusic.glow, gain: 0.12, attack: 0.02),
        ]), peak: CueMix.waveStartPeak)]
        // Wave clear: a war triumph, not a happy cadence. A small war-drum hit under a short
        // brass stab on the Phrygian D (D–A, the music's own rub, on purpose), then a big drum
        // hit and the brass landing on the C# fifth (C#4 G#4 C#5, a detuned twin for width) over
        // a low C#3 glow. No third: dark and heavy, but it lands.
        buffers[.waveClear] = [normalized(mix([
            warDrum(at: 0, size: 0.55, seed: 0xC1E0),
            warDrum(at: 0.14, size: 1, seed: 0xC1E1),
            strikes([(0, Note.d4, 0.14, 0.15), (0.008, Note.a4, 0.1, 0.15),
                     (0.14, Note.cs4, 0.2, 0.55), (0.148, Note.gs4, 0.16, 0.55), (0.156, Note.cs5, 0.11, 0.6),
                     (0.156, Note.cs5 * 1.004, 0.06, 0.6)], partials: Self.warBrass, attack: 0.012),
            delayed(partialTone(0.45, f: Note.cs3, partials: ChainMusic.glow, gain: 0.12, attack: 0.02), by: 0.14),
        ]), peak: CueMix.waveClearPeak)]
        // Boss alarm: four soft-horn tritones sliding a semitone, F–B / E–A# (tense, rooted on E,
        // never resolved), with a low thump on each pair. Round sines, not a square buzzer, so it
        // stays clear at every volume the scene uses (0.3 … 1).
        let alarmNotes = (0..<4).flatMap { k -> [(at: Double, f: Double, gain: Double, ring: Double)] in
            let (low, high) = k.isMultiple(of: 2) ? (Note.f4, Note.b4) : (Note.e4, Note.as4)
            let ring = k == 3 ? 0.45 : 0.3
            return [(Double(k) * 0.17, low, 0.3, ring), (Double(k) * 0.17 + 0.008, high, 0.2, ring)]
        }
        let alarmThump = mix([tone(0.2, from: 165, to: 110, wave: .sine, gain: 0.3),
                              noise(0.004, gain: 0.3, cutoff: 0.6, seed: 0xA1A1)])
        buffers[.bossAlarm] = [normalized(mix([
            strikes(alarmNotes, partials: ChainMusic.horn, attack: 0.015),
            alarmThump,
            delayed(alarmThump, by: 0.34),
        ]), peak: CueMix.bossAlarmPeak)]
        // Boss warning: the alarm's first strikes alone, same horn, same tritones, same thump.
        // Variant 0 = two strikes (F–B, E–A#), variant 1 = one strike (F–B).
        let hornPair = { (at: Double, low: Double, high: Double, ring: Double) -> [(at: Double, f: Double, gain: Double, ring: Double)] in
            [(at, low, 0.3, ring), (at + 0.008, high, 0.2, ring)]
        }
        buffers[.bossWarn] = zip([
            hornPair(0, Note.f4, Note.b4, 0.3) + hornPair(0.17, Note.e4, Note.as4, 0.38),
            hornPair(0, Note.f4, Note.b4, 0.38),
        ], CueMix.bossWarnPeaks).map { notes, peak in
            normalized(mix([strikes(notes, partials: ChainMusic.horn, attack: 0.015), alarmThump]), peak: peak)
        }
        // Boss down: a deep falling boom (to C#1) with a long rumble, then a war triumph: a drum
        // hit and a brass stab on D–A, then two drum hits and the brass power chord on C#
        // (C#4 G#4 C#5, a G#5 on top, a detuned twin for width) ringing out, C#3 glow underneath.
        // Heavy and dark, never a major chord.
        buffers[.bossDown] = [normalized(mix([
            noise(0.01, gain: 0.3, cutoff: 0.95, seed: 0xB055),
            tone(1.2, from: Note.gs4, to: Note.cs1, wave: .sine, gain: 0.5),
            noise(1.2, gain: 0.5, cutoff: 0.06, seed: 0xB056),
            warDrum(at: 0.22, size: 0.6, seed: 0xB0D0),
            warDrum(at: 0.34, size: 1, seed: 0xB0D1),
            warDrum(at: 0.46, size: 0.8, seed: 0xB0D2),
            strikes([(0.22, Note.d4, 0.12, 0.16), (0.228, Note.a4, 0.09, 0.16),
                     (0.34, Note.cs4, 0.2, 1.0), (0.348, Note.gs4, 0.17, 1.0), (0.356, Note.cs5, 0.13, 1.0),
                     (0.356, Note.cs5 * 1.004, 0.07, 1.0), (0.4, Note.gs5, 0.06, 0.9)], partials: Self.warBrass, attack: 0.012),
            delayed(partialTone(0.9, f: Note.cs3, partials: ChainMusic.glow, gain: 0.16, attack: 0.03), by: 0.34),
        ]), peak: CueMix.bossDownPeak)]
        // Fusion: a C# fifth (C#4 G#4 C#5) gliding up an octave over a rising whoosh, landing on
        // the same fifth in bells an octave up with the minor third E6 on top: two becoming one.
        buffers[.fusion] = [normalized(mix([Note.cs4, Note.gs4, Note.cs5].map { f in
            tone(0.6, from: f, to: f * 2, wave: .sine, gain: 0.18)
        } + [
            sweptNoise(0.5, from: 0.05, to: 0.6, gain: 0.2),
            strikes([(0.45, Note.cs5, 0.22, 0.6), (0.462, Note.gs5, 0.18, 0.6), (0.474, Note.cs6, 0.16, 0.6),
                     (0.51, Note.e6, 0.12, 0.7)], partials: ChainMusic.chime),
            delayed(partialTone(0.6, f: Note.cs4, partials: ChainMusic.glow, gain: 0.12, attack: 0.02), by: 0.45),
        ]), peak: CueMix.fusionPeak)]
        // Combo sting: bell power fifths on C#5 (the tonic), growing by notes per tier rather
        // than by shrillness.
        buffers[.combo] = ChainMusic.stingIntervals.enumerated().map { tier, intervals -> AVAudioPCMBuffer in
            let root = ChainMusic.home
            let notes = intervals.map { s in (f: root * pow(2, s / 12), gain: 0.3 * (s >= 12 ? 0.6 : 1)) }
            return normalized(chimes(notes, step: tier < 2 ? 0.05 : 0.045, tail: 0.2, partials: ChainMusic.chime, lastRing: 1.6),
                              peak: ChainMusic.stingPeaks[tier])
        }
        // Heal: a warm swell of C# minor (C#5 E5 G#5, soft attack, not struck) with a C#6 sparkle
        // on top. A glow rather than a bell phrase, so it never reads as a level-up or a wave cue.
        buffers[.heal] = [normalized(mix([Note.cs5, Note.e5, Note.gs5].map { f in
            partialTone(0.32, f: f, partials: ChainMusic.glow, gain: 0.12, attack: 0.04)
        } + [
            delayed(partialTone(0.24, f: Note.cs6, partials: ChainMusic.chime, gain: 0.1, attack: 0.004), by: 0.05),
        ]), peak: CueMix.healPeak)]
        // UI tick: a soft G#5 (the home key's fifth) with a tiny click, instead of a square blip.
        buffers[.select] = [normalized(mix([
            noise(0.003, gain: 0.15, cutoff: 0.9, seed: 0x5E1C),
            partialTone(0.045, f: Note.gs5, partials: [(1, 1, 0), (2, 0.2, 0.015)], gain: 0.3, attack: 0.002),
        ]), peak: 0.1451)]
        // Hero text tick: C# Phrygian steps from C#5 to C#6 with the B# leading tone under the
        // top (C# D E F# G# A B# C#), a soft wooden "tock" (sine with a quick 2nd and 4th that
        // die in ~10 ms) and a tiny click. Short (75 ms) and quiet.
        let tickPartials: [Partial] = [(1, 1, 0), (2, 0.14, 0.012), (4, 0.07, 0.006)]
        buffers[.heroTick] = zip([0.0, 1, 3, 5, 7, 8, 11, 12].enumerated(), CueMix.heroTickPeaks).map { step, peak in
            normalized(mix([
                noise(0.0025, gain: 0.06, cutoff: 0.7, seed: 0x71C0 + UInt32(step.offset)),
                partialTone(0.075, f: Note.cs5 * pow(2, step.element / 12), partials: tickPartials, gain: 0.3, attack: 0.002),
            ]), peak: peak)
        }
        // "+N ITENS": four soft clicks getting darker (cards riffled together), then the tick's
        // timbre on a C#5–G#5 fifth that rings a little longer. Says "and more", not "level up".
        // Card pick: every tier opens with the card snapped down (a bright click and a short
        // papery slap), then a phrase in C# that grows with rarity instead of getting louder.
        let cardSnap = { (seed: UInt32) -> [AVAudioPCMBuffer] in
            [self.noise(0.004, gain: 0.22, cutoff: 0.85, seed: seed),
             self.noise(0.03, gain: 0.22, cutoff: 0.22, seed: seed ^ 0x55)]
        }
        let glass: [Partial] = [(1, 1, 0), (2.76, 0.22, 0.012), (2, 0.1, 0.03)]
        let pickBells: [(at: Double, f: Double, gain: Double, ring: Double)] = [
            (0.01, Note.cs5, 0.22, 0.16), (0.04, Note.gs5, 0.19, 0.16), (0.07, Note.bs5, 0.17, 0.18),
        ]
        buffers[.upgradePick] = zip([
            // Common: a wooden tock on the fifth, G#5, resolving up to C#6.
            cardSnap(0x9C01) + [delayed(chimes([(Note.gs5, 0.26), (Note.cs6, 0.2)], step: 0.045, tail: 0.09,
                                               partials: tickPartials, lastRing: 1.6, attack: 0.002), by: 0.004)],
            // Rare: a glassy C#5–G#5–C#6 roll.
            cardSnap(0x9C02) + [delayed(chimes([(Note.cs5, 0.24), (Note.gs5, 0.2), (Note.cs6, 0.16)], step: 0.035, tail: 0.12,
                                               partials: glass, lastRing: 1.8, attack: 0.003), by: 0.004)],
            // Legendary: a C#4 glow and a quick swell under a bell roll C#5 G#5, the B#5 leading
            // tone resolving up to C#6.
            cardSnap(0x9C03) + [
                partialTone(0.22, f: Note.cs4, partials: ChainMusic.glow, gain: 0.16, attack: 0.006),
                sweptNoise(0.14, from: 0.05, to: 0.5, gain: 0.12),
                strikes(pickBells + [(0.1, Note.cs6, 0.13, 0.3)], partials: ChainMusic.chime, attack: 0.004),
            ],
            // Fusion: the legendary roll with a detuned C#6 twin that shimmers and a G#6 glint.
            cardSnap(0x9C04) + [
                partialTone(0.24, f: Note.cs4, partials: ChainMusic.glow, gain: 0.16, attack: 0.006),
                sweptNoise(0.16, from: 0.05, to: 0.6, gain: 0.14),
                strikes(pickBells + [(0.1, Note.cs6, 0.13, 0.32), (0.1, Note.cs6 * 1.006, 0.09, 0.32), (0.13, Note.gs6, 0.06, 0.2)],
                        partials: ChainMusic.chime, attack: 0.004),
            ],
        ], CueMix.upgradePickPeaks).map { parts, peak in normalized(mix(parts), peak: peak) }
        buffers[.heroMore] = [normalized(mix([0.9, 0.75, 0.6, 0.45].enumerated().map { k, cutoff in
            delayed(noise(0.004, gain: 0.12, cutoff: cutoff, seed: 0x3A00 + UInt32(k)), by: Double(k) * 0.022)
        } + [
            delayed(chimes([(Note.cs5, 0.24), (Note.gs5, 0.17)], step: 0.04, tail: 0.16, partials: tickPartials,
                           lastRing: 1.4, attack: 0.003), by: 0.075),
        ]), peak: CueMix.heroMorePeak)]
        // Game over: a Phrygian cadence into C# minor in warm low bells, iv – bII5 – i:
        // (F#4 A4 C#5) → (D4 A4 D5, the dark half step down) → (C#4 E4 G#4), with a C#3 glow
        // and a faint C#5 on the last chord.
        buffers[.gameOver] = [normalized(mix([
            strikes([(0, Note.fs4, 0.2, 0.45), (0.03, Note.a4, 0.2, 0.45), (0.06, Note.cs5, 0.22, 0.45),
                     (0.32, Note.d4, 0.2, 0.45), (0.35, Note.a4, 0.2, 0.45), (0.38, Note.d5, 0.22, 0.45),
                     (0.7, Note.cs4, 0.22, 1.1), (0.73, Note.e4, 0.2, 1.1), (0.76, Note.gs4, 0.2, 1.1),
                     (0.8, Note.cs5, 0.08, 1.0)], partials: ChainMusic.lowBell, attack: 0.01),
            delayed(partialTone(1.1, f: Note.cs3, partials: [(1, 1, 0), (2, 0.4, 0.3)], gain: 0.2, attack: 0.03), by: 0.7),
        ]), peak: CueMix.gameOverPeak)]
        // Game-over tally: the hero tick's wooden "tock", shorter, climbing C# minor pentatonic.
        buffers[.tally] = zip([Note.cs5, Note.e5, Note.fs5, Note.gs5, Note.b5, Note.cs6].enumerated(), CueMix.tallyPeaks).map { step, peak in
            normalized(mix([
                noise(0.002, gain: 0.05, cutoff: 0.75, seed: 0x7A11 + UInt32(step.offset)),
                partialTone(0.05, f: step.element, partials: tickPartials, gain: 0.3, attack: 0.0015),
            ]), peak: peak)
        }
        buffers[.tallyLand] = [normalized(mix([
            noise(0.004, gain: 0.18, cutoff: 0.8, seed: 0x7A40),
            noise(0.02, gain: 0.14, cutoff: 0.25, seed: 0x7A41),
            delayed(chimes([(Note.gs5, 0.22), (Note.cs6, 0.2)], step: 0.03, tail: 0.14, partials: glass,
                           lastRing: 1.7, attack: 0.002), by: 0.003),
        ]), peak: CueMix.tallyLandPeak)]
        // Record stamp: a rubber-stamp thump (falling 190→85 Hz body, a click and a short slap)
        // that lands like a war drum, then a brass fifth on C# (the B#4 leading tone pulling
        // into it on the first chip) and a high bell: a dark triumph over the game-over cadence.
        let stamp = { (seed: UInt32) -> [AVAudioPCMBuffer] in
            [self.tone(0.09, from: 190, to: 85, wave: .sine, gain: 0.35, attack: 0.002),
             self.noise(0.004, gain: 0.25, cutoff: 0.85, seed: seed),
             self.noise(0.035, gain: 0.22, cutoff: 0.3, seed: seed ^ 0x55)]
        }
        buffers[.recordStamp] = zip([
            stamp(0x5C01) + [
                partialTone(0.3, f: Note.cs4, partials: ChainMusic.glow, gain: 0.12, attack: 0.01),
                strikes([(0, Note.bs4, 0.1, 0.06),
                         (0.05, Note.cs5, 0.2, 0.32), (0.058, Note.gs5, 0.15, 0.32), (0.058, Note.cs5 * 1.004, 0.08, 0.32)],
                        partials: Self.warBrass, attack: 0.01),
                strikes([(0.1, Note.cs6, 0.12, 0.42), (0.13, Note.gs6, 0.04, 0.25)], partials: ChainMusic.chime, attack: 0.004),
            ],
            stamp(0x5C02) + [
                strikes([(0.03, Note.gs4, 0.16, 0.22), (0.038, Note.cs5, 0.13, 0.24)], partials: Self.warBrass, attack: 0.01),
                strikes([(0.08, Note.gs5, 0.09, 0.34)], partials: ChainMusic.chime, attack: 0.004),
            ],
        ], CueMix.recordStampPeaks).map { parts, peak in normalized(mix(parts), peak: peak) }
        #if DEBUG
        debugDumpCues()
        #endif
    }

    /// Brass for the war-triumph cues: harmonic partials with a strong 2nd and 3rd that fade
    /// top-down, so the stab speaks brassy on a phone and then rings as a round fifth.
    fileprivate static let warBrass: [Partial] = [(1, 1, 0), (2, 0.6, 0.16), (3, 0.38, 0.09), (4, 0.2, 0.05), (5, 0.1, 0.03)]

    /// A war-drum (taiko) hit `at` seconds in: a low skin thump falling from ~150 Hz, the
    /// 2nd-harmonic knock a phone speaker can carry, and a dark slap of the stick. `size` 0…1.
    private func warDrum(at: Double, size: Double, seed: UInt32) -> AVAudioPCMBuffer {
        delayed(mix([
            tone(0.3 + 0.1 * size, from: 150, to: 58, wave: .sine, gain: 0.5 * size, attack: 0.002),
            tone(0.12, from: 300, to: 140, wave: .triangle, gain: 0.16 * size, attack: 0.002),
            noise(0.005, gain: 0.3 * size, cutoff: 0.5, seed: seed),
            noise(0.07, gain: 0.22 * size, cutoff: 0.08, seed: seed ^ 0x5A5A),
        ]), by: at)
    }

    /// Launch "thup" per ball family (see `LaunchMix`), laid out family by family.
    private func launchBuffers() -> [AVAudioPCMBuffer] {
        LaunchMix.families.enumerated().flatMap { family, slot in
            (0..<LaunchMix.timbresPerFamily).map { timbre -> AVAudioPCMBuffer in
                let body = LaunchMix.bodies[family][timbre]
                let first = timbre == 0
                let seed = UInt32(0x1A01 + 0x1100 * family + timbre)
                // Shared pneumatic "thup": a low-passed puff of air and a body thump falling ~7 semitones.
                // Fire is darker and longer (a "fwump"); the void family breathes in a little slower.
                let attack = slot == .voidCape ? 0.006 : 0.002
                let fire = slot == .shoulderPods
                var parts = [
                    noise(fire ? 0.055 : 0.035, gain: 0.45, cutoff: fire ? 0.07 : 0.12, seed: seed, attack: attack),
                    tone(0.045, from: body, to: body * 0.66, wave: .sine, gain: 0.5, attack: attack),
                ]
                switch slot {
                case .starCore:
                    // Clean kinetic tap with a faint C#5→G#5 lift (the old chirp, far under the thump).
                    parts += [noise(0.003, gain: 0.2, cutoff: 0.6, seed: seed ^ 0x77),
                              tone(0.03, from: Note.cs5, to: Note.gs5, wave: .sine, gain: 0.05)]
                case .shoulderPods:
                    // A few embers popping off the muzzle.
                    parts.append(crackles(0.05, rate: 260, seed: seed ^ 0x33, gain: 0.12))
                case .ionCrown:
                    // A tiny electric arc.
                    parts.append(arc(0.03, low: 1400, high: 2800, hop: 0.004, seed: seed ^ 0x99, gain: 0.07, edge: 0.3))
                case .reactorHalo:
                    // A short glassy ping (C#6, or G#5 on the second timbre).
                    parts.append(partialTone(0.06, f: first ? Note.cs6 : Note.gs5,
                                             partials: [(1, 1, 0.02), (2.76, 0.3, 0.008)], gain: 0.09, attack: 0.002))
                case .voidCape:
                    // A hollow G#4→C#4 "whoo" with a slow beat between two detuned sines.
                    parts += [tone(0.07, from: Note.gs4, to: Note.cs4, wave: .sine, gain: 0.14, attack: 0.012),
                              tone(0.07, from: Note.gs4 * 1.007, to: Note.cs4 * 1.007, wave: .sine, gain: 0.1, attack: 0.012)]
                case .plasmaOrbit:
                    // An upward octave "bloop" (C#4→C#5, or G#3→G#4 on the second timbre).
                    let f = first ? Note.cs4 : Note.gs3
                    parts.append(tone(0.04, from: f, to: f * 2, wave: .sine, gain: 0.16, attack: 0.003))
                }
                return normalized(mix(parts), peak: LaunchMix.peaks[family][timbre])
            }
        }
    }

    /// No square wave on purpose: every cue is built from sines and soft triangles.
    private enum Wave { case sine, triangle }

    #if DEBUG
    /// `-dumpCues YES`: writes the ultimate's blasts and the explosion (the loudness reference,
    /// −16.7 dB weighted in `CueMix`) as 16-bit WAVs to the app's tmp folder, to measure offline.
    private func debugDumpCues() {
        guard UserDefaults.standard.bool(forKey: "dumpCues") else { return }
        let dir = FileManager.default.temporaryDirectory
        let pick: [(String, Sound)] = [("pulse", .pulse), ("explosion", .explosion), ("bossDown", .bossDown)]
        for (name, sound) in pick {
            for (i, buffer) in (buffers[sound] ?? []).enumerated() {
                let pcm = samples(buffer).map { Int16(max(-1, min(1, $0)) * 32767) }
                var data = Data()
                func put<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
                data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + pcm.count * 2).littleEndian)
                data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16).littleEndian)
                put(UInt16(1).littleEndian); put(UInt16(1).littleEndian); put(UInt32(sampleRate).littleEndian)
                put(UInt32(sampleRate * 2).littleEndian); put(UInt16(2).littleEndian); put(UInt16(16).littleEndian)
                data.append(contentsOf: Array("data".utf8)); put(UInt32(pcm.count * 2).littleEndian)
                pcm.forEach { put($0.littleEndian) }
                try? data.write(to: dir.appendingPathComponent("cue-\(name)-\(i).wav"))
            }
        }
        print("[CUES] dumped to \(dir.path)")
    }
    #endif

    /// Soft clip: `tanh(drive · x)` with the input first scaled to a unit peak, so the drive
    /// means the same whatever the mix's level. Thickens a blast without a hard edge.
    private func driven(_ buffer: AVAudioPCMBuffer, drive: Float) -> AVAudioPCMBuffer {
        let raw = samples(buffer)
        let peak = raw.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 0 else { return buffer }
        let k = drive / peak
        return makeBuffer(raw.map { tanh(k * $0) })
    }

    private func makeBuffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, samples.count)))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let channel = buffer.floatChannelData![0]
        for (i, s) in samples.enumerated() { channel[i] = s }
        return buffer
    }

    private func samples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let channel = buffer.floatChannelData![0]
        return (0..<Int(buffer.frameLength)).map { channel[$0] }
    }

    /// Percussive envelope: a short linear attack (4 ms by default) then exponential decay.
    private func envelope(_ t: Double, _ duration: Double, attack: Double = 0.004) -> Double {
        if t < attack { return t / attack }
        return exp(-4.5 * (t - attack) / duration)
    }

    private func oscillator(_ wave: Wave, _ phase: Double) -> Double {
        switch wave {
        case .sine: return sin(phase)
        case .triangle: return 2 / .pi * asin(sin(phase))
        }
    }

    private func toneSamples(_ duration: Double, from f0: Double, to f1: Double, wave: Wave, gain: Double, attack: Double = 0.004) -> [Float] {
        let count = Int(duration * sampleRate)
        var phase = 0.0
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let progress = t / duration
            let f = f0 * pow(f1 / f0, progress)
            phase += 2 * .pi * f / sampleRate
            out[i] = Float(oscillator(wave, phase) * envelope(t, duration, attack: attack) * gain)
        }
        return out
    }

    private func tone(_ duration: Double, from f0: Double, to f1: Double, wave: Wave, gain: Double, attack: Double = 0.004) -> AVAudioPCMBuffer {
        makeBuffer(toneSamples(duration, from: f0, to: f1, wave: wave, gain: gain, attack: attack))
    }

    /// A note made of sine partials, each fading on its own (`decay` seconds, 0 = only the
    /// overall envelope). Bells, chimes and metal rings come from the choice of ratios.
    private func partialSamples(_ duration: Double, f: Double, partials: [Partial], gain: Double, attack: Double) -> [Float] {
        let count = Int(duration * sampleRate)
        var phases = [Double](repeating: 0, count: partials.count)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            var value = 0.0
            for (k, p) in partials.enumerated() {
                phases[k] += 2 * .pi * f * p.ratio / sampleRate
                value += sin(phases[k]) * p.amp * (p.decay > 0 ? exp(-t / p.decay) : 1)
            }
            out[i] = Float(value * envelope(t, duration, attack: attack) * gain)
        }
        return out
    }

    private func partialTone(_ duration: Double, f: Double, partials: [Partial], gain: Double, attack: Double = 0.004) -> AVAudioPCMBuffer {
        makeBuffer(partialSamples(duration, f: f, partials: partials, gain: gain, attack: attack))
    }

    /// Notes struck one after another (`step` apart), each a `partials` bell ringing for `tail`;
    /// the last one rings `lastRing` times longer so the phrase resolves instead of stopping.
    private func chimes(_ notes: [(f: Double, gain: Double)], step: Double, tail: Double, partials: [Partial],
                        lastRing: Double = 1, attack: Double = 0.006) -> AVAudioPCMBuffer {
        let total = step * Double(notes.count - 1) + tail * lastRing
        var out = [Float](repeating: 0, count: Int(total * sampleRate))
        for (index, note) in notes.enumerated() {
            let offset = Int(Double(index) * step * sampleRate)
            let ring = index == notes.count - 1 ? tail * lastRing : tail
            let part = partialSamples(ring, f: note.f, partials: partials, gain: note.gain, attack: attack)
            for (i, s) in part.enumerated() where offset + i < out.count {
                out[offset + i] += s
            }
        }
        return makeBuffer(out)
    }

    private func noise(_ duration: Double, gain: Double, cutoff: Double, seed start: UInt32 = 0x1234_5678, attack: Double = 0.004) -> AVAudioPCMBuffer {
        let count = Int(duration * sampleRate)
        var out = [Float](repeating: 0, count: count)
        var last = 0.0
        var seed = start
        for i in 0..<count {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let white = Double(seed) / Double(UInt32.max) * 2 - 1
            last += cutoff * (white - last)
            let t = Double(i) / sampleRate
            out[i] = Float(last * envelope(t, duration, attack: attack) * gain * (1 / max(0.3, sqrt(cutoff))))
        }
        return makeBuffer(out)
    }

    /// Electric arc: a sine that leaps to a random pitch in `low...high` every `hop` seconds,
    /// gliding there in ~1 ms (no clicks), with a level that flickers on each leap. `edge` adds
    /// a 2nd and 3rd harmonic for a thin electric bite without a square wave's buzz.
    private func arc(_ duration: Double, low: Double, high: Double, hop: Double, seed: UInt32, gain: Double,
                     edge: Double = 0, attack: Double = 0.002) -> AVAudioPCMBuffer {
        let count = Int(duration * sampleRate)
        let hopFrames = max(1, Int(hop * sampleRate))
        let glide = 1 - exp(-1 / (0.0012 * sampleRate))
        var out = [Float](repeating: 0, count: count)
        var s = seed
        func random() -> Double {
            s = s &* 1_664_525 &+ 1_013_904_223
            return Double(s) / Double(UInt32.max)
        }
        var phase = 0.0, f = low, target = low, level = 1.0, targetLevel = 1.0
        for i in 0..<count {
            if i % hopFrames == 0 {
                target = low + (high - low) * random()
                targetLevel = 0.45 + 0.55 * random()
            }
            f += (target - f) * glide
            level += (targetLevel - level) * glide
            phase += 2 * .pi * f / sampleRate
            let wave = sin(phase) + edge * sin(2 * phase) + 0.5 * edge * sin(3 * phase)
            out[i] = Float(wave * level * envelope(Double(i) / sampleRate, duration, attack: attack) * gain)
        }
        return makeBuffer(out)
    }

    /// Bell notes struck at given times, each ringing for its own length: rolled chords and
    /// cadences that `chimes` (evenly spaced, one note at a time) cannot voice.
    private func strikes(_ notes: [(at: Double, f: Double, gain: Double, ring: Double)], partials: [Partial],
                         attack: Double = 0.006) -> AVAudioPCMBuffer {
        let total = notes.map { $0.at + $0.ring }.max() ?? 0
        var out = [Float](repeating: 0, count: Int(total * sampleRate))
        for note in notes {
            let offset = Int(note.at * sampleRate)
            let part = partialSamples(note.ring, f: note.f, partials: partials, gain: note.gain, attack: attack)
            for (i, s) in part.enumerated() where offset + i < out.count {
                out[offset + i] += s
            }
        }
        return makeBuffer(out)
    }

    /// The same buffer, starting `seconds` later (for layering parts inside one cue).
    private func delayed(_ buffer: AVAudioPCMBuffer, by seconds: Double) -> AVAudioPCMBuffer {
        makeBuffer([Float](repeating: 0, count: Int(seconds * sampleRate)) + samples(buffer))
    }

    private func mix(_ parts: [AVAudioPCMBuffer]) -> AVAudioPCMBuffer {
        let all = parts.map(samples)
        let length = all.map(\.count).max() ?? 0
        var out = [Float](repeating: 0, count: length)
        for part in all {
            for (i, s) in part.enumerated() { out[i] += s }
        }
        return makeBuffer(out.map { max(-1, min(1, $0)) })
    }

    /// Scales a buffer so its loudest sample sits at `peak`, keeping new layers level-matched.
    private func scaled(_ buffer: AVAudioPCMBuffer, by gain: Float) -> AVAudioPCMBuffer {
        makeBuffer(samples(buffer).map { $0 * gain })
    }

    private func normalized(_ buffer: AVAudioPCMBuffer, peak: Float) -> AVAudioPCMBuffer {
        let input = samples(buffer)
        let loudest = input.map(abs).max() ?? 0
        guard loudest > 0 else { return buffer }
        return makeBuffer(input.map { $0 * peak / loudest })
    }

    /// Blast debris: noise whose low-pass closes from `c0` to `c1` (exponential glide) under a
    /// percussive envelope, so a blast starts bright and rolls off into a dark rumble.
    private func blast(_ duration: Double, from c0: Double, to c1: Double, gain: Double, seed start: UInt32) -> AVAudioPCMBuffer {
        let count = Int(duration * sampleRate)
        var out = [Float](repeating: 0, count: count)
        var last = 0.0
        var seed = start
        for i in 0..<count {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let white = Double(seed) / Double(UInt32.max) * 2 - 1
            let t = Double(i) / sampleRate
            let cutoff = c0 * pow(c1 / c0, t / duration)
            last += cutoff * (white - last)
            out[i] = Float(last * envelope(t, duration, attack: 0.002) * gain / max(0.3, sqrt(cutoff)))
        }
        return makeBuffer(out)
    }

    /// Noise whose low-pass opens up over time (a "whoosh" of flame catching).
    private func sweptNoise(_ duration: Double, from c0: Double, to c1: Double, gain: Double) -> AVAudioPCMBuffer {
        let count = Int(duration * sampleRate)
        var out = [Float](repeating: 0, count: count)
        var last = 0.0
        var seed: UInt32 = 0x0F1A_3E55
        for i in 0..<count {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let white = Double(seed) / Double(UInt32.max) * 2 - 1
            let t = Double(i) / sampleRate
            let progress = t / duration
            let cutoff = c0 + (c1 - c0) * progress
            last += cutoff * (white - last)
            // Swells in over the first third, then dies away.
            let shape = min(1, progress * 3) * exp(-3 * max(0, progress - 0.33))
            out[i] = Float(last * shape * gain / max(0.3, sqrt(cutoff)))
        }
        return makeBuffer(out)
    }

    /// Sparse random clicks, each a 1–4 ms decaying spark: the "pop" of embers.
    private func crackles(_ duration: Double, rate: Double, seed: UInt32, gain: Double, fade: Bool = true) -> AVAudioPCMBuffer {
        let count = Int(duration * sampleRate)
        var out = [Float](repeating: 0, count: count)
        var s = seed
        func random() -> Double {
            s = s &* 1_664_525 &+ 1_013_904_223
            return Double(s) / Double(UInt32.max)
        }
        let chance = rate / sampleRate
        var i = 0
        while i < count {
            if random() < chance {
                let length = Int((0.001 + 0.003 * random()) * sampleRate)
                let amp = 0.3 + 0.7 * random()
                for j in 0..<length where i + j < count {
                    let decay = exp(-5 * Double(j) / Double(length))
                    out[i + j] += Float((random() * 2 - 1) * amp * decay * gain)
                }
            }
            i += 1
        }
        if fade {
            for i in 0..<count { out[i] *= Float(envelope(Double(i) / sampleRate, duration)) }
        }
        return makeBuffer(out)
    }

    /// Frames per sizzle chunk; the loop length is a whole number of chunks.
    private static let sizzleChunk = 2_048

    /// A seamless sizzle loop: high-passed hiss with a slow, loop-periodic flutter plus crackles.
    /// The tail is cross-faded into the head so the wrap point is inaudible.
    private func sizzle(seed: UInt32, crackleRate: Double, brightness: Double, peak: Float) -> [Float] {
        let length = Self.sizzleChunk * 26 // ≈ 1.21 s
        let fadeLength = 1_024
        let total = length + fadeLength
        var hiss = [Float](repeating: 0, count: total)
        var s = seed
        var low = 0.0
        var smooth = 0.0
        for i in 0..<total {
            s = s &* 1_664_525 &+ 1_013_904_223
            let white = Double(s) / Double(UInt32.max) * 2 - 1
            low += 0.08 * (white - low) // rumble to remove → high-pass
            smooth += brightness * (white - smooth) // soften the very top
            let t = Double(i) / sampleRate
            // Flutter rates complete whole cycles over the loop (≈ 7.4 Hz and 12.4 Hz).
            let loopSeconds = Double(length) / sampleRate
            let flutter = 0.7 + 0.18 * sin(2 * .pi * 9 / loopSeconds * t) + 0.12 * sin(2 * .pi * 15 / loopSeconds * t + 1.3)
            hiss[i] = Float((smooth - low) * flutter)
        }
        let pops = samples(crackles(Double(total) / sampleRate, rate: crackleRate, seed: seed ^ 0xA5A5, gain: 1.0, fade: false))
        for i in 0..<min(total, pops.count) { hiss[i] += pops[i] }
        // Cross-fade the overhang into the start, then trim to one loop.
        for i in 0..<fadeLength {
            let w = Float(i) / Float(fadeLength)
            hiss[i] = hiss[i] * w + hiss[length + i] * (1 - w)
        }
        var loop = Array(hiss[0..<length])
        let loudest = loop.map(abs).max() ?? 1
        if loudest > 0 { loop = loop.map { $0 * peak / loudest } }
        return loop
    }

    /// Splits a loop into feeding chunks. With `lap`, each lap is chunked on its own, so a loop of
    /// several laps has exactly the chunk boundaries of a one-lap loop repeated, and loops of
    /// different lengths fed together always schedule the same frames (they never drift apart).
    private func chunked(_ loop: [Float], lap: Int? = nil) -> [AVAudioPCMBuffer] {
        Self.chunked(loop, lap: lap, chunk: Self.sizzleChunk, format: format)
    }

    /// `chunked(_:lap:)` for any thread: the music's loops are cut into buffers next to the
    /// synthesis, off the main thread (≈ 27 s of audio per loop: copying them on the main actor
    /// froze the game for ~0.3–0.5 s twice per launch).
    nonisolated fileprivate static func chunked(_ loop: [Float], lap: Int?, chunk: Int, format: AVAudioFormat) -> [AVAudioPCMBuffer] {
        let period = lap ?? loop.count
        return loop.withUnsafeBufferPointer { all in
            stride(from: 0, to: loop.count, by: period).flatMap { lapStart in
                let lapEnd = min(loop.count, lapStart + period)
                return stride(from: lapStart, to: lapEnd, by: chunk).map { start in
                    pcmBuffer(UnsafeBufferPointer(rebasing: all[start..<min(lapEnd, start + chunk)]), format: format)
                }
            }
        }
    }

    /// A mono buffer holding a copy of `samples` (one `memcpy`).
    nonisolated fileprivate static func pcmBuffer(_ samples: UnsafeBufferPointer<Float>, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, samples.count)))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let base = samples.baseAddress, samples.count > 0 {
            buffer.floatChannelData![0].update(from: base, count: samples.count)
        }
        return buffer
    }

    private func tremolo(_ buffer: AVAudioPCMBuffer, rate: Double) -> AVAudioPCMBuffer {
        let input = samples(buffer)
        let out = input.enumerated().map { i, s in
            s * Float(0.6 + 0.4 * sin(2 * .pi * rate * Double(i) / sampleRate))
        }
        return makeBuffer(out)
    }
}

/// A looping sound fed in short chunks, a little ahead of the playhead. If nobody keeps
/// feeding it, it runs dry and goes quiet on its own: no orphaned loop can ever drone on.
@MainActor
private final class LoopVoice {
    let player = AVAudioPlayerNode()
    private var chunks: [AVAudioPCMBuffer]
    private var next = 0
    private var scheduledFrames: AVAudioFramePosition = 0
    private var running = false

    init(chunks: [AVAudioPCMBuffer]) {
        self.chunks = chunks
    }

    func feed(lead: AVAudioFramePosition) {
        guard !chunks.isEmpty else { return }
        if !running || !player.isPlaying { restart() }
        let played = playhead
        // Starved (e.g. after a frame hitch): restart the count from the playhead.
        if scheduledFrames < played { scheduledFrames = played }
        while scheduledFrames - played < lead {
            let chunk = chunks[next]
            next = (next + 1) % chunks.count
            player.scheduleBuffer(chunk, completionHandler: nil)
            scheduledFrames += AVAudioFramePosition(chunk.frameLength)
        }
    }

    /// Silent at once; what is still queued (at most the feed's lead) plays out muted and the
    /// player idles until the next `feed`. Never `player.stop()` here: it blocks the main thread
    /// until the render thread lets go of the node, about one I/O cycle (≈ 11 ms) per player, so
    /// the ten music loops stopped together froze the game for ~120 ms (the boss entrance's
    /// silence, and again on the landing's rewind).
    func stop() {
        guard running else { return }
        mute()
        running = false
    }

    /// The level the player was last given (-1 until the first write). Every frame the music
    /// and the sizzle hand each voice its level; writing `volume` on an `AVAudioNode` is a
    /// mixer parameter call (~3 µs each, ~0.036 ms a frame for the twelve loops), so a level
    /// that moved less than 0.05 dB is skipped, and anything under -80 dB is written as 0.
    private var appliedVolume: Float = -1

    func setVolume(_ level: Float) {
        let target: Float = level < 1e-4 ? 0 : level
        guard target != appliedVolume else { return }
        if target > 0, appliedVolume > 0, abs(target - appliedVolume) < 0.0058 * appliedVolume { return }
        player.volume = target
        appliedVolume = target
    }

    private func mute() {
        player.volume = 0
        appliedVolume = 0
    }

    /// Plays the idle player at volume 0 (`SoundEngine.startNextIdlePlayer`).
    func startMuted() {
        mute()
        player.play()
    }

    func forgetVolume() { appliedVolume = -1 }

    /// New audio for this voice (stopped, from its first frame).
    func load(_ newChunks: [AVAudioPCMBuffer]) {
        stop()
        chunks = newChunks
        next = 0
    }

    /// Back to the loop's first frame (muted; the next `feed` starts it there). Rewinding
    /// every loop in the same call keeps them in step.
    func rewind() {
        mute()
        running = false
        next = 0
    }

    /// (Re)starts the loop at chunk `next` without stopping the player (see `stop`):
    /// `.interrupts` drops whatever is still queued, on the render thread. The callers set the
    /// voice's level every frame, so the muted volume of `stop`/`rewind` is restored there.
    /// The player is normally already playing (`SoundEngine.startNextIdlePlayer`); `play()`
    /// here is only the fallback, and it blocks ≈ 11 ms.
    private func restart() {
        let chunk = chunks[next]
        next = (next + 1) % chunks.count
        player.scheduleBuffer(chunk, at: nil, options: .interrupts, completionHandler: nil)
        if !player.isPlaying { player.play() }
        running = true
        scheduledFrames = playhead + AVAudioFramePosition(chunk.frameLength)
    }

    private var playhead: AVAudioFramePosition {
        player.lastRenderTime.flatMap { player.playerTime(forNodeTime: $0) }?.sampleTime ?? 0
    }
}

/// Plain samples of the boss entrance's one-shots, built off the main thread with the loops.
nonisolated private struct StingerSamples: Sendable {
    var riser: [Float]
    var impact: [Float]
    var phaseHit: [Float]
}

/// A set of music loops already cut into feeding buffers (and the stingers as buffers), built
/// on the synthesis task and handed to the main actor whole. Unchecked: the buffers are
/// written once here and only read (scheduled) afterwards, on the main actor.
nonisolated private struct MusicBuffers: @unchecked Sendable {
    /// What the cut needs from the engine, carried into the detached task.
    struct Format: @unchecked Sendable {
        let format: AVAudioFormat
        let chunk: Int
    }

    let loops: [[AVAudioPCMBuffer]]
    let stingers: (riser: AVAudioPCMBuffer, impact: AVAudioPCMBuffer, phaseHit: AVAudioPCMBuffer)?

    init(loops: [[Float]], stingers built: StingerSamples?, audio: Format) {
        let lap = MusicSynth.frameCount(audio.format.sampleRate)
        self.loops = loops.map { SoundEngine.chunked($0, lap: lap, chunk: audio.chunk, format: audio.format) }
        func whole(_ x: [Float]) -> AVAudioPCMBuffer {
            x.withUnsafeBufferPointer { SoundEngine.pcmBuffer($0, format: audio.format) }
        }
        stingers = built.map { (whole($0.riser), whole($0.impact), whole($0.phaseHit)) }
    }
}

/// The boss entrance's one-shots as buffers: the riser that climbs out of the sudden silence,
/// the impact the boss lands on, and the shorter hit on each new boss phase.
@MainActor
private struct MusicStingers {
    let riser: AVAudioPCMBuffer
    let impact: AVAudioPCMBuffer
    let phaseHit: AVAudioPCMBuffer

    /// The riser lined up so its landing point (`MusicSynth.riserLanding`) falls `remaining`
    /// seconds from now: padded with silence if there is time to spare (at most
    /// `maxPad`), entered part-way if the entrance is already under way. Nil when too little of
    /// it is left to be worth playing.
    func riser(landingIn remaining: Double, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        let landing = MusicSynth.riserLanding
        let skip = Int((max(0, landing - remaining) * sr).rounded())
        let pad = Int((min(Self.maxPad, max(0, remaining - landing)) * sr).rounded())
        let total = Int(riser.frameLength)
        guard skip < total - Int(0.25 * sr) else { return nil }
        let length = pad + total - skip
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)),
              let dst = out.floatChannelData?[0], let src = riser.floatChannelData?[0] else { return nil }
        out.frameLength = AVAudioFrameCount(length)
        // Block copies: this runs on the main thread on the boss wave's first frame, and the
        // per-sample loops took ~30 ms there (Debug).
        dst.update(repeating: 0, count: pad)
        (dst + pad).update(from: src + skip, count: total - skip)
        // Entered part-way: a 10 ms fade-in, so it never clicks on.
        if skip > 0 {
            let fade = min(Int(0.01 * sr), total - skip)
            for i in 0..<fade { dst[pad + i] *= Float(i) / Float(fade) }
        }
        return out
    }

    static let maxPad = 3.0
}

/// Background music, synthesized off the main thread: war music in C# Phrygian at 120 BPM.
/// Seamless loops of 8 bars (16 s, exactly 705 600 frames at 44.1 kHz), all on one grid so
/// they always line up. No major chord anywhere: power fifths, a C# pedal, the Phrygian D
/// (minor second) and the G tritone, and the harmonic minor's B# as a leading tone that never
/// quite resolves.
/// Run: `drone` (saturated C# pedal, a bowed fifth breathing, an upper voice moving G# → A →
/// G → G# under a D, low wind), `heart` (a heartbeat a phone can hear: a low thump with a
/// clipped "knock"), `strings` (staccato ostinato in sixteenths, 3-3-2 accents, cellos on the
/// accents, violins climbing over the last two bars), `taiko` (o-daiko and taikos in a 3-3-2
/// war groove, rolls every four bars; lap B adds shime ghosts and a unison "DUM DUM DUM DUM"),
/// `march` (military field snare with flams and buzz rolls, an anvil clang every two bars) and
/// `brass` (saturated low brass stabs on the fifths and a tritone braam at the turnaround).
/// Boss: `bossChoir` (low "ah" choir in fifths and the tritone, a high "oh" line rubbing a
/// minor ninth, over a growling pedal), `bossBrass` (the unison war riff in sixteenths, brass in
/// two octaves, and braams), `bossDrums` (doubled: o-daiko on every beat, two interlocking taiko
/// players, shime, field snare, anvils on 2 and 4, a gong, ensemble rolls) and `bossFury`
/// (shrieking minor-second string clusters in a 32nd tremolo, a braam on every bar and a
/// riser into each lap).
/// Pure math on plain arrays, so it can run on any thread.
nonisolated private enum MusicSynth {
    static let bpm = 120.0
    static let beat = 60 / bpm
    static let bar = 4 * beat
    static let sixteenth = beat / 4
    static let bars = 8
    static let loopSeconds = Double(bars) * bar

    static func frameCount(_ sampleRate: Double) -> Int { Int((loopSeconds * sampleRate).rounded()) }

    /// Laps in the varied loops (`taiko`, `bossDrums`): two 8-bar laps (32 s) over the one-lap
    /// loops, so the drums turn differently every other lap. Chunked lap by lap
    /// (`chunked(_:lap:)`), so every loop keeps the same chunk boundaries and stays in step.
    static let variedLaps = 2

    /// The entrance stinger lines up with the engine's boss wave: the wave starts (sudden
    /// silence, the boss's card), the boss appears `riseBegin` s later and flies down for 3 s,
    /// and lands on `riserLanding` (`.bossArrived`). The riser climbs over the descent and cuts
    /// dead on `riserCut`: a 60 ms hole of silence right before the impact.
    static let riseBegin = 2.2
    static let riserCut = 5.14
    static let riserLanding = 5.2

    /// Bass root per bar (MIDI, C#2 = 37). Run: C# for four bars, the Phrygian D for two, C#,
    /// then the G tritone at the turnaround. Boss: C# C# D D C# C#, G, then B# (C) pulling back.
    static let runRoots = [37, 37, 37, 37, 38, 38, 37, 43]
    static let bossRoots = [37, 37, 38, 38, 37, 37, 43, 36]

    /// The ostinato's four notes over `root`: the root, the half step above it, a colour note and
    /// the half step below (C#: D, E, B#; D: Eb, G, C#; G: G#, C#, F#; C: C#, G, B).
    private static func cell(_ root: Int) -> [Int] {
        switch root % 12 {
        case 1: [root, root + 1, root + 3, root - 1]
        case 2: [root, root + 1, root + 5, root - 1]
        case 7: [root, root + 1, root + 6, root - 1]
        default: [root, root + 1, root + 7, root - 1]
        }
    }

    /// The power chord over `root`: root, fifth and octave, or root, tritone and octave on G.
    private static func power(_ root: Int) -> [Int] {
        root % 12 == 7 ? [root, root + 6, root + 12] : [root, root + 7, root + 12]
    }

    /// Sixteenths of the ostinato (indices into `cell`), accented 3-3-2-3-3-2.
    private static let ostinato = [0, 0, 0, 1, 0, 0, 2, 0, 0, 0, 0, 1, 0, 0, 3, 0]
    private static let accents: Set<Int> = [0, 3, 6, 8, 11, 14]

    private static func hz(_ midi: Int) -> Double { 440 * pow(2, (Double(midi) - 69) / 12) }

    private static func zeros(_ n: Int) -> [Float] { [Float](repeating: 0, count: n) }

    /// Builds the six run loops and the entrance stingers in parallel (`peaks` in `MusicPart`
    /// order).
    static func buildRun(sampleRate sr: Double, peaks: [Float]) async -> ([[Float]], StingerSamples) {
        async let l0 = drone(sampleRate: sr, peak: peaks[0])
        async let l1 = heart(sampleRate: sr, peak: peaks[1])
        async let l2 = strings(sampleRate: sr, peak: peaks[2])
        async let l3 = taiko(sampleRate: sr, peak: peaks[3])
        async let l4 = march(sampleRate: sr, peak: peaks[4])
        async let l5 = brass(sampleRate: sr, peak: peaks[5])
        async let riser = entranceRiser(sampleRate: sr)
        async let impact = entranceImpact(sampleRate: sr)
        async let phase = phaseHit(sampleRate: sr)
        let loops = await [l0, l1, l2, l3, l4, l5]
        return (loops, StingerSamples(riser: await riser, impact: await impact, phaseHit: await phase))
    }

    /// Builds the four boss loops in parallel.
    static func buildBoss(sampleRate sr: Double, peaks: [Float]) async -> [[Float]] {
        async let l6 = bossChoir(sampleRate: sr, peak: peaks[6])
        async let l7 = bossBrass(sampleRate: sr, peak: peaks[7])
        async let l8 = bossDrums(sampleRate: sr, peak: peaks[8])
        async let l9 = bossFury(sampleRate: sr, peak: peaks[9])
        return await [l6, l7, l8, l9]
    }

    // MARK: DSP

    /// Deterministic white noise in −1…1 (an LCG with a fixed seed), so every launch builds
    /// the same loop.
    private struct Noise {
        var seed: UInt32
        mutating func next() -> Double {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Double(Int32(bitPattern: seed)) / Double(Int32.max)
        }
    }

    /// Zero-delay-feedback state-variable filter (Simper): stable at any cutoff and cheap to
    /// sweep. `band` peaks at `q`, `low` at 1.
    private struct SVF {
        var ic1 = 0.0, ic2 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0
        mutating func set(_ cutoff: Double, q: Double, sr: Double) {
            let g = tan(Double.pi * min(max(cutoff, 10), sr * 0.45) / sr)
            let k = 1 / q
            a1 = 1 / (1 + g * (g + k))
            a2 = g * a1
            a3 = g * a2
        }
        mutating func run(_ v0: Double) -> (low: Double, band: Double) {
            let v3 = v0 - ic2
            let v1 = a1 * ic1 + a2 * v3
            let v2 = ic2 + a2 * ic1 + a3 * v3
            ic1 = 2 * v1 - ic1
            ic2 = 2 * v2 - ic2
            return (v2, v1)
        }
    }

    /// Band-limited sawtooth (PolyBLEP): bright like a bow or a brass reed, without aliasing.
    private struct Saw {
        var phase: Double
        mutating func next(_ dt: Double) -> Double {
            var y = 2 * phase - 1
            if phase < dt {
                let t = phase / dt
                y -= t + t - t * t - 1
            } else if phase > 1 - dt {
                let t = (phase - 1) / dt
                y -= t * t + t + t + 1
            }
            phase += dt
            if phase >= 1 { phase -= 1 }
            return y
        }
    }

    /// Adds `length` seconds of `sample(t)` from `start`. `wrap` = into a circular loop (the
    /// tail past the end wraps to the start, so the loop has no seam); otherwise it is cut at
    /// the end of `out` (one-shots, and the long buffers `fold` turns into loops).
    private static func render(
        into out: inout [Float], sampleRate: Double, start: Double, length: Double, wrap: Bool = true,
        _ sample: (Double) -> Double
    ) {
        let n = out.count
        let first = Int((start * sampleRate).rounded())
        let wanted = Int(length * sampleRate)
        let total = wrap ? wanted : max(0, min(wanted, n - first))
        out.withUnsafeMutableBufferPointer { dst in
            for i in 0..<total {
                let v = Float(sample(Double(i) / sampleRate))
                dst[wrap ? (first + i) % n : first + i] += v
            }
        }
    }

    /// One synth note: detuned PolyBLEP saws through a swept low-pass (`cutoff(t)` read every 32
    /// samples, resonance `q`), a raised-cosine attack, a hold, then an exponential release
    /// (−40 dB at `release`). `glide` multiplies the pitch over the note; `drive` > 0 pushes the
    /// filtered voice into a tanh (odd harmonics a phone speaker can play, level kept);
    /// `vibrato` is a 5.3 Hz pitch wobble (fraction), for voices.
    private static func synth(
        into out: inout [Float], sampleRate sr: Double, start: Double, hold: Double, release: Double,
        attack: Double, freq: Double, detune: [Double] = [0], glide: Double = 1, gain: Double,
        q: Double = 0.7071, drive: Double = 0, vibrato: Double = 0, wrap: Bool = true,
        cutoff: (Double) -> Double
    ) {
        let n = out.count
        let first = Int((start * sr).rounded())
        let total = Int((hold + release) * sr)
        let attackN = max(1, Int(attack * sr)), holdN = Int(hold * sr)
        let releaseK = exp(-1 / (max(0.001, release) / 4.6 * sr))
        var saws = detune.indices.map { Saw(phase: (0.37 * Double($0) + 0.11).truncatingRemainder(dividingBy: 1)) }
        let steps = detune.map { freq * pow(2, $0 / 1200) / sr }
        let glideK = glide == 1 ? 1 : pow(glide, 1 / Double(max(1, total)))
        let norm = 1 / Double(detune.count).squareRoot()
        let driveNorm = drive > 0 ? 1 / tanh(drive) : 1
        let vibratoW = 2 * Double.pi * 5.3 / sr
        var filter = SVF()
        var bend = 1.0, level = 1.0, wobble = 1.0
        out.withUnsafeMutableBufferPointer { dst in
            for i in 0..<total {
                let idx = first + i
                if !wrap && idx >= n { break }
                if i & 31 == 0 {
                    filter.set(cutoff(Double(i) / sr), q: q, sr: sr)
                    if vibrato > 0 { wobble = 1 + vibrato * sin(vibratoW * Double(i) + freq) }
                }
                let m = bend * wobble
                var s = 0.0
                for k in saws.indices { s += saws[k].next(min(0.45, steps[k] * m)) }
                bend *= glideK
                var y = filter.run(s * norm).low
                if drive > 0 { y = tanh(y * drive) * driveNorm }
                let a = i < attackN ? 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(attackN)) : 1
                if i >= holdN { level *= releaseK }
                dst[wrap ? idx % n : idx] += Float(y * a * level * gain)
            }
        }
    }

    /// Turns a buffer one crossfade longer than the loop into a seamless loop: its first
    /// `crossfade` frames fade from the continuation past the end into the head (equal power).
    /// For the continuous layers (pedals, wind) that no note grid can wrap without a seam.
    private static func fold(_ x: [Float], period n: Int, crossfade xf: Int) -> [Float] {
        var out = Array(x[0..<n])
        for i in 0..<min(xf, x.count - n) {
            let w = Double.pi / 2 * Double(i) / Double(xf)
            out[i] = Float(Double(x[i]) * sin(w) + Double(x[n + i]) * cos(w))
        }
        return out
    }

    /// Voices through vowel formants (three band-passes, unit peak each, warmed on the loop's
    /// tail so the loop stays seamless): the synth choir.
    private static func formants(_ x: [Float], vowel: [(f: Double, q: Double, gain: Double)], sampleRate sr: Double) -> [Float] {
        var out = zeros(x.count)
        let warm = min(x.count, Int(0.3 * sr))
        for v in vowel {
            var filter = SVF()
            filter.set(v.f, q: v.q, sr: sr)
            for i in (x.count - warm)..<x.count { _ = filter.run(Double(x[i])) }
            let g = v.gain / v.q
            for i in x.indices { out[i] += Float(filter.run(Double(x[i])).band * g) }
        }
        return out
    }

    private static let vowelAh: [(f: Double, q: Double, gain: Double)] = [(700, 5, 1), (1150, 6, 0.55), (2600, 9, 0.22)]
    private static let vowelOh: [(f: Double, q: Double, gain: Double)] = [(450, 5, 1), (800, 6, 0.5), (2830, 10, 0.12)]
    /// A section of five voices, spread ±15 cents.
    private static let ensemble: [Double] = [-15, -6, 0, 7, 14]

    private static func normalize(_ x: inout [Float], peak: Float) {
        let m = x.reduce(0) { max($0, abs($1)) }
        guard m > 0 else { return }
        let k = peak / m
        for i in x.indices { x[i] *= k }
    }

    /// One-pole low-pass run twice around the loop (the second lap starts from a warm state),
    /// so the filtered loop is still seamless.
    private static func lowPass(_ x: inout [Float], cutoff: Double, sampleRate: Double) {
        let a = Float(1 - exp(-2 * Double.pi * cutoff / sampleRate))
        var y: Float = 0
        for _ in 0..<2 { for i in x.indices { y += a * (x[i] - y) } }
        for i in x.indices { y += a * (x[i] - y); x[i] = y }
    }

    /// Bus saturation: the loop pushed into a tanh at `drive` (level put back to unit peak).
    /// On the drums it flattens the hits' peaks (less headroom spent on sub the phone cannot
    /// play) and thickens their knock harmonics, the way trailer drums are mixed.
    private static func saturate(_ x: inout [Float], drive: Float) {
        normalize(&x, peak: 1)
        let k = 1 / tanh(drive)
        for i in x.indices { x[i] = tanh(x[i] * drive) * k }
    }

    /// Low shelf (one pole, seamless like `lowPass`): everything under `cutoff` moved by
    /// `gainDB`. Run after the saturation, so the knock harmonics it made stay and the sub
    /// (which a phone cannot play) spends less headroom.
    private static func lowShelf(_ x: inout [Float], cutoff: Double, gainDB: Float, sampleRate: Double) {
        var low = x
        lowPass(&low, cutoff: cutoff, sampleRate: sampleRate)
        let k = pow(10, gainDB / 20) - 1
        for i in x.indices { x[i] += k * low[i] }
    }

    /// The sub trim used on every pedal and drum loop.
    private static let subShelfHz = 110.0
    private static let subShelfDB: Float = -6

    private static func add(_ x: inout [Float], _ y: [Float], gain: Float = 1) {
        for i in x.indices where i < y.count { x[i] += y[i] * gain }
    }

    // MARK: Percussion voices

    /// A war drum: a membrane at `f` that sags from 1.7× in ~20 ms, three inharmonic overtones
    /// (the highest, ~3.9×, is the head's "knock"), the stick's crack and a little dark room.
    /// The skin goes through a hard tanh, which gives a low drum the 2–5× harmonics a phone
    /// speaker plays (it reproduces almost nothing under ~200 Hz). Tuned to the key: o-daiko G#1
    /// (52 Hz), taikos C#2 / D2 / E2, shime E4.
    private static func drum(
        into out: inout [Float], sampleRate sr: Double, at start: Double, f: Double, gain: Double,
        decay: Double, stick: Double, seed: UInt32, wrap: Bool = true
    ) {
        var noise = Noise(seed: seed)
        var phase = 0.0, previous = 0.0, crack = 0.0, room = 0.0
        let k1 = exp(-1 / (decay * sr)), k2 = exp(-1 / (decay * 0.4 * sr)), k3 = exp(-1 / (decay * 0.25 * sr))
        let k4 = exp(-1 / (decay * 0.12 * sr))
        var e4 = 1.0
        let kPitch = exp(-1 / (0.018 * sr)), kStick = exp(-1 / (0.007 * sr)), kRoom = exp(-1 / (decay * 0.9 * sr))
        var e1 = 1.0, e2 = 1.0, e3 = 1.0, ePitch = 1.0, eStick = 1.0, eRoom = 1.0
        let skinNorm = 1 / tanh(4.0)
        render(into: &out, sampleRate: sr, start: start, length: decay * 3.5, wrap: wrap) { t in
            phase += 2 * Double.pi * f * (1 + 0.7 * ePitch) / sr
            let body = 0.75 * sin(phase) * e1 + 0.32 * sin(1.59 * phase) * e2 + 0.18 * sin(2.14 * phase) * e3
                + 0.4 * sin(3.9 * phase) * e4
            let white = noise.next()
            crack += 0.3 * (white - previous - crack)
            previous = white
            room += 0.02 * (white - room)
            let skin = tanh(4.0 * body) * skinNorm
            let v = 0.85 * skin + crack * eStick * stick * 1.4 + room * eRoom * 0.5 * min(1, t / 0.01)
            e1 *= k1; e2 *= k2; e3 *= k3; e4 *= k4; ePitch *= kPitch; eStick *= kStick; eRoom *= kRoom
            return gain * min(1, t / 0.0015) * v
        }
    }

    /// Military field snare: a tight, bright head (stick crack), the snare wires buzzing longer,
    /// and a high shell ring.
    private static func fieldSnare(into out: inout [Float], sampleRate sr: Double, at start: Double, gain: Double, seed: UInt32) {
        var noise = Noise(seed: seed)
        var previous = 0.0, lp = 0.0
        let kCrack = exp(-1 / (0.018 * sr)), kWire = exp(-1 / (0.1 * sr)), kShell = exp(-1 / (0.025 * sr))
        var eCrack = 1.0, eWire = 1.0, eShell = 1.0
        let w1 = 2 * Double.pi * 330 / sr, w2 = 2 * Double.pi * 520 / sr
        var i = 0.0
        render(into: &out, sampleRate: sr, start: start, length: 0.3) { t in
            let white = noise.next()
            lp += 0.55 * (white - previous - lp)
            previous = white
            let shell = (sin(w1 * i) + 0.6 * sin(w2 * i)) * eShell
            i += 1
            let v = 0.9 * lp * eCrack + 0.55 * lp * eWire + 0.4 * shell
            eCrack *= kCrack; eWire *= kWire; eShell *= kShell
            return gain * min(1, t / 0.0007) * v
        }
    }

    /// Struck metal (anvil, gong): inharmonic modes at `f` × ratio, each with its own decay
    /// (× `ring`), sines by complex rotation. `bloom` > 0 makes the upper modes swell in
    /// (a gong); `strike` is the click of the hammer.
    private static func metal(
        into out: inout [Float], sampleRate sr: Double, at start: Double, f: Double, gain: Double, ring: Double,
        modes: [(r: Double, a: Double, d: Double)], bloom: Double = 0, strike: Double = 0.5, seed: UInt32, wrap: Bool = true
    ) {
        var noise = Noise(seed: seed)
        var osc = modes.compactMap { m -> (c: Double, s: Double, dc: Double, ds: Double, a: Double, e: Double, k: Double)? in
            let w = 2 * Double.pi * f * m.r / sr
            guard w < Double.pi * 0.9 else { return nil }
            return (1, 0, cos(w), sin(w), m.a, 1, exp(-1 / (m.d * ring * sr)))
        }
        let longest = modes.map(\.d).max() ?? 1
        let kStrike = exp(-1 / (0.002 * sr)), kBloom = bloom > 0 ? exp(-1 / (bloom * sr)) : 0
        var eStrike = 1.0, eBloom = 1.0
        render(into: &out, sampleRate: sr, start: start, length: longest * ring * 4, wrap: wrap) { _ in
            var s = 0.0
            for k in osc.indices {
                let swell = k > 0 && bloom > 0 ? 1 - eBloom : 1
                s += osc[k].s * osc[k].a * osc[k].e * swell
                let c = osc[k].c * osc[k].dc - osc[k].s * osc[k].ds
                osc[k].s = osc[k].s * osc[k].dc + osc[k].c * osc[k].ds
                osc[k].c = c
                osc[k].e *= osc[k].k
            }
            let v = 0.5 * s + strike * noise.next() * eStrike
            eStrike *= kStrike
            eBloom *= kBloom
            return gain * v
        }
    }

    private static let anvilModes: [(r: Double, a: Double, d: Double)] = [
        (1, 1, 0.6), (2.76, 0.55, 0.32), (5.4, 0.32, 0.18), (8.93, 0.18, 0.1), (13.3, 0.08, 0.06),
    ]
    private static let gongModes: [(r: Double, a: Double, d: Double)] = [
        (1, 1, 2.2), (1.47, 0.6, 1.8), (2.09, 0.5, 1.4), (2.56, 0.35, 1.1), (3.32, 0.25, 0.8), (4.1, 0.15, 0.55),
    ]

    /// Pre-rendered hits, round-robin: each drum, snare and metal voice is synthesized once per
    /// (voice, pitch, variant) and then stamped into the loop. A loop holds hundreds of hits,
    /// and rendering each one sample by sample made the build take seconds in an unoptimized
    /// (Debug) build; stamping copies is a plain add. `variants` takes turns by the hit's seed,
    /// so a roll never repeats the same stroke twice in a row.
    nonisolated private final class Kit {
        static let variants: UInt32 = 3
        let sampleRate: Double
        private var hits: [String: [Float]] = [:]

        init(sampleRate: Double) { self.sampleRate = sampleRate }

        func hit(_ key: String, length: Double, _ make: (inout [Float]) -> Void) -> [Float] {
            if let cached = hits[key] { return cached }
            var buffer = [Float](repeating: 0, count: Int(length * sampleRate) + 1)
            make(&buffer)
            hits[key] = buffer
            return buffer
        }
    }

    /// Adds `hit` × `gain` at `start` (wrapping round a loop, or cut at the end of a one-shot).
    private static func stamp(_ hit: [Float], into out: inout [Float], at start: Double, gain: Double,
                              sampleRate sr: Double, wrap: Bool = true) {
        let n = out.count, first = Int((start * sr).rounded()), g = Float(gain)
        hit.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for i in 0..<src.count {
                    let idx = first + i
                    if wrap {
                        dst[idx % n] += src[i] * g
                    } else if idx < n {
                        dst[idx] += src[i] * g
                    } else {
                        break
                    }
                }
            }
        }
    }

    private static func anvilHit(_ out: inout [Float], _ kit: Kit, at start: Double, f: Double = 415, gain: Double,
                                 ring: Double = 1, seed: UInt32, wrap: Bool = true) {
        let v = seed % Kit.variants
        let hit = kit.hit("anvil \(f) \(ring) \(v)", length: 0.6 * ring * 4) {
            metal(into: &$0, sampleRate: kit.sampleRate, at: 0, f: f, gain: 1, ring: ring, modes: anvilModes,
                  seed: 0xA417 &+ v &* 0x9E37, wrap: false)
        }
        stamp(hit, into: &out, at: start, gain: gain, sampleRate: kit.sampleRate, wrap: wrap)
    }

    private static func gong(into out: inout [Float], sampleRate sr: Double, at start: Double, f: Double = 69.3,
                             gain: Double, seed: UInt32, wrap: Bool = true) {
        metal(into: &out, sampleRate: sr, at: start, f: f, gain: gain, ring: 1, modes: gongModes, bloom: 0.25,
              strike: 0.15, seed: seed, wrap: wrap)
    }

    private static func odaiko(_ out: inout [Float], _ kit: Kit, _ at: Double, _ gain: Double, _ seed: UInt32, wrap: Bool = true) {
        let v = seed % Kit.variants
        let hit = kit.hit("odaiko \(v)", length: 0.55 * 3.5) {
            drum(into: &$0, sampleRate: kit.sampleRate, at: 0, f: 51.9, gain: 1, decay: 0.55, stick: 0.45,
                 seed: 0x0DA1 &+ v &* 0x9E37, wrap: false)
        }
        stamp(hit, into: &out, at: at, gain: gain, sampleRate: kit.sampleRate, wrap: wrap)
    }

    private static func taikoHit(_ out: inout [Float], _ kit: Kit, _ at: Double, _ gain: Double, _ seed: UInt32,
                                 f: Double = 69.3, wrap: Bool = true) {
        let v = seed % Kit.variants
        let hit = kit.hit("taiko \(f) \(v)", length: 0.3 * 3.5) {
            drum(into: &$0, sampleRate: kit.sampleRate, at: 0, f: f, gain: 1, decay: 0.3, stick: 0.7,
                 seed: 0x7A1C &+ v &* 0x9E37, wrap: false)
        }
        stamp(hit, into: &out, at: at, gain: gain, sampleRate: kit.sampleRate, wrap: wrap)
    }

    private static func shime(_ out: inout [Float], _ kit: Kit, _ at: Double, _ gain: Double, _ seed: UInt32) {
        let v = seed % Kit.variants
        let hit = kit.hit("shime \(v)", length: 0.045 * 3.5) {
            drum(into: &$0, sampleRate: kit.sampleRate, at: 0, f: 329.6, gain: 1, decay: 0.045, stick: 1,
                 seed: 0x5111 &+ v &* 0x9E37, wrap: false)
        }
        stamp(hit, into: &out, at: at, gain: gain, sampleRate: kit.sampleRate)
    }

    private static func snare(_ out: inout [Float], _ kit: Kit, at start: Double, gain: Double, seed: UInt32) {
        let v = seed % Kit.variants
        let hit = kit.hit("snare \(v)", length: 0.3) {
            fieldSnare(into: &$0, sampleRate: kit.sampleRate, at: 0, gain: 1, seed: 0x5A2E &+ v &* 0x9E37)
        }
        stamp(hit, into: &out, at: start, gain: gain, sampleRate: kit.sampleRate)
    }

    /// Heartbeat thump: a low sine that sags in 25 ms, and the same body clipped hard and
    /// filtered to ~450 Hz (the "knock" that carries it on a phone).
    private static func thump(into out: inout [Float], sampleRate sr: Double, at start: Double, f: Double, gain: Double) {
        var phase = 0.0, knock = 0.0
        let kBody = exp(-1 / (0.11 * sr)), kPitch = exp(-1 / (0.025 * sr))
        var eBody = 1.0, ePitch = 1.0
        render(into: &out, sampleRate: sr, start: start, length: 0.45) { t in
            phase += 2 * Double.pi * f * (1 + 0.9 * ePitch) / sr
            let body = sin(phase) * eBody * min(1, t / 0.004)
            knock += 0.062 * (tanh(5 * body) - knock)
            eBody *= kBody
            ePitch *= kPitch
            return gain * (0.45 * body + 0.9 * knock)
        }
    }

    // MARK: Brass

    /// Low brass stab on `notes`: saturated saws whose filter blats open in 35 ms and settles.
    private static func stab(_ out: inout [Float], _ sr: Double, at: Double, notes: [Int], length: Double, gain: Double,
                             bite: Double = 2300, wrap: Bool = true) {
        for (k, midi) in notes.enumerated() {
            synth(into: &out, sampleRate: sr, start: at, hold: length, release: 0.12, attack: 0.012, freq: hz(midi),
                  detune: [-10, 0, 10], gain: gain * (k == 0 ? 1 : 0.7), q: 1.5, drive: 2.2, wrap: wrap) { t in
                300 + bite * (t < 0.035 ? t / 0.035 : exp(-(t - 0.035) / 0.22))
            }
        }
    }

    /// Braam: the brass swelling open over most of `length`, pushed hard into the clip.
    private static func braam(_ out: inout [Float], _ sr: Double, at: Double, notes: [Int], length: Double, gain: Double,
                              attack: Double = 0.22, wrap: Bool = true) {
        for (k, midi) in notes.enumerated() {
            synth(into: &out, sampleRate: sr, start: at, hold: length, release: 0.15, attack: attack, freq: hz(midi),
                  detune: [-12, 0, 12], gain: gain * (k == 0 ? 1 : 0.7), q: 1.3, drive: 3, wrap: wrap) { t in
                250 + 1700 * min(1, t / (length * 0.8))
            }
        }
    }

    // MARK: Run music

    static func drone(sampleRate sr: Double, peak: Float) -> [Float] {
        let n = frameCount(sr), xf = Int(sr)
        var long = zeros(n + xf)
        let span = loopSeconds + 1
        // Pedal C#2: a saw closed down to its first harmonics and pushed into a tanh, so a phone
        // hears its 3rd and 5th harmonics growl even where the 69 Hz fundamental is lost.
        synth(into: &long, sampleRate: sr, start: 0, hold: span, release: 0.01, attack: 0.01, freq: hz(37),
              detune: [-4, 4], gain: 0.55, q: 0.9, drive: 2.2, wrap: false) { t in
            300 + 90 * sin(2 * Double.pi * t / (loopSeconds / 2))
        }
        // The bowed fifth (G#2), breathing open and closed twice a loop.
        synth(into: &long, sampleRate: sr, start: 0, hold: span, release: 0.01, attack: 0.01, freq: hz(44),
              detune: [-9, 0, 9], gain: 0.45, q: 0.8, wrap: false) { t in
            520 + 300 * sin(2 * Double.pi * t / (loopSeconds / 2))
        }
        // Wind: low noise through a band-pass wandering 250–650 Hz, in four breaths a loop.
        var noise = Noise(seed: 0x51D3)
        var wind = SVF()
        for i in long.indices {
            let t = Double(i) / sr
            if i & 31 == 0 { wind.set(450 + 200 * sin(2 * Double.pi * t / (loopSeconds / 2) + 1), q: 1.4, sr: sr) }
            let breath = 0.6 + 0.4 * sin(2 * Double.pi * t / (loopSeconds / 4))
            long[i] += Float(wind.run(noise.next()).band * 0.12 * breath)
        }
        var out = fold(long, period: n, crossfade: xf)
        // Upper voice, two bars a note: G#3, A3, G3 (the tritone), then G#3 under a D4 that rubs
        // a minor ninth on the C#. Slow bows that overlap, so the line never rests.
        let line: [[Int]] = [[56], [57], [55], [56, 62]]
        for (k, notes) in line.enumerated() {
            for midi in notes {
                synth(into: &out, sampleRate: sr, start: Double(k) * 2 * bar, hold: 2 * bar, release: 1.6, attack: 1.1,
                      freq: hz(midi), detune: [-6, 6], gain: midi == 62 ? 0.18 : 0.3, q: 1.1) { t in 900 + 500 * min(1, t / 3) }
            }
        }
        lowPass(&out, cutoff: 2500, sampleRate: sr)
        lowShelf(&out, cutoff: subShelfHz, gainDB: subShelfDB, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// A heartbeat on every second beat (60 a minute): lub, then a softer dub 0.19 s later.
    static func heart(sampleRate sr: Double, peak: Float) -> [Float] {
        var out = zeros(frameCount(sr))
        for k in 0..<(bars * 2) {
            let t = Double(k) * 2 * beat
            thump(into: &out, sampleRate: sr, at: t, f: 52, gain: 1)
            thump(into: &out, sampleRate: sr, at: t + 0.19, f: 47, gain: 0.6)
        }
        saturate(&out, drive: 2)
        lowShelf(&out, cutoff: subShelfHz, gainDB: subShelfDB, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// Staccato strings in sixteenths over each bar's root (C#3 register), accented 3-3-2; odd
    /// bars swap in the fifth and the tritone. Cellos double the accents an octave down, and the
    /// violins climb C#4 → B4 over the last two bars.
    static func strings(sampleRate sr: Double, peak: Float) -> [Float] {
        var out = zeros(frameCount(sr))
        for b in 0..<bars {
            let notes = cell(runRoots[b] + 12)
            let t0 = Double(b) * bar
            for s in 0..<16 {
                var midi = notes[ostinato[s]]
                if b % 2 == 1 && s == 6 { midi = notes[0] + 7 }
                if b % 2 == 1 && s == 14 { midi = notes[0] + 6 }
                let accent = accents.contains(s)
                let v = s == 0 ? 1.0 : (accent ? 0.85 : 0.5)
                let bite = accent ? 2600.0 : 1500
                synth(into: &out, sampleRate: sr, start: t0 + Double(s) * sixteenth, hold: sixteenth * 0.5, release: 0.06,
                      attack: 0.004, freq: hz(midi), detune: [-8, 0, 8], gain: 0.3 * v, q: 0.9) { t in
                    700 + bite * exp(-t / 0.035)
                }
                if accent {
                    synth(into: &out, sampleRate: sr, start: t0 + Double(s) * sixteenth, hold: sixteenth * 0.6, release: 0.08,
                          attack: 0.005, freq: hz(midi - 12), detune: [-6, 6], gain: 0.24 * v, q: 0.8) { t in
                        500 + 1200 * exp(-t / 0.04)
                    }
                }
            }
        }
        for (k, midi) in [61, 62, 64, 66, 67, 68, 69, 71].enumerated() {
            for e in 0..<2 {
                synth(into: &out, sampleRate: sr, start: 6 * bar + Double(k) * beat + Double(e) * beat / 2, hold: beat / 2 * 0.55,
                      release: 0.08, attack: 0.006, freq: hz(midi), detune: [-7, 7], gain: 0.16 + 0.02 * Double(k), q: 0.9) { t in
                    1400 + 1800 * exp(-t / 0.04)
                }
            }
        }
        lowPass(&out, cutoff: 4500, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// War drums over two laps: o-daiko on 1 and 3, taikos on the 3-3-2, a rising roll at the end
    /// of every four bars. Lap B adds shime ghosts in its second half and ends on a unison
    /// "DUM DUM DUM DUM" with a pickup instead of the roll.
    static func taiko(sampleRate sr: Double, peak: Float) -> [Float] {
        let kit = Kit(sampleRate: sr)
        var out = zeros(variedLaps * frameCount(sr))
        var seed: UInt32 = 0x7A1C
        func next() -> UInt32 { seed &+= 0x9E37; return seed }
        let groove: [(s: Int, big: Bool, gain: Double)] = [(0, true, 1), (3, false, 0.6), (6, false, 0.7),
                                                            (8, true, 0.85), (11, false, 0.6), (14, false, 0.75)]
        for lap in 0..<variedLaps {
            let turned = lap == 1
            for b in 0..<bars {
                let t0 = Double(lap) * loopSeconds + Double(b) * bar
                if turned && b == 7 {
                    for s in [0, 4, 8, 12] {
                        odaiko(&out, kit, t0 + Double(s) * sixteenth, 1, next())
                        taikoHit(&out, kit, t0 + Double(s) * sixteenth + 0.004, 0.7, next())
                    }
                    taikoHit(&out, kit, t0 + 14 * sixteenth, 0.55, next())
                    taikoHit(&out, kit, t0 + 15 * sixteenth, 0.75, next(), f: 73.4)
                    continue
                }
                let roll = b == 3 || b == 7
                for hit in groove where !(roll && hit.s >= 12) {
                    let at = t0 + Double(hit.s) * sixteenth
                    if hit.big { odaiko(&out, kit, at, hit.gain, next()) } else { taikoHit(&out, kit, at, hit.gain, next()) }
                }
                if roll {
                    for (k, s) in (12...15).enumerated() {
                        taikoHit(&out, kit, t0 + Double(s) * sixteenth, 0.45 + 0.15 * Double(k), next(), f: k % 2 == 0 ? 69.3 : 73.4)
                    }
                }
                if turned && b >= 4 {
                    for s in 0..<16 { shime(&out, kit, t0 + Double(s) * sixteenth, s % 4 == 2 ? 0.22 : 0.1, next()) }
                }
            }
        }
        saturate(&out, drive: 2.5)
        lowShelf(&out, cutoff: subShelfHz, gainDB: subShelfDB, sampleRate: sr)
        lowPass(&out, cutoff: 9000, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// Field snare ostinato: sixteenth taps, flammed accents on 2 and 4, a buzz roll into every
    /// second bar, and an anvil clang on the "and" of 3 in those bars.
    static func march(sampleRate sr: Double, peak: Float) -> [Float] {
        let kit = Kit(sampleRate: sr)
        var out = zeros(frameCount(sr))
        var seed: UInt32 = 0x3A2C
        func next() -> UInt32 { seed &+= 0x9E37; return seed }
        for b in 0..<bars {
            let t0 = Double(b) * bar
            let rolls = b % 2 == 1
            for s in 0..<16 {
                if rolls && s >= 13 { break }
                let t = t0 + Double(s) * sixteenth
                let accent = s == 4 || s == 12
                let gain = accent ? 0.9 : (s % 4 == 0 ? 0.42 : (s % 2 == 0 ? 0.3 : 0.18))
                if accent { snare(&out, kit, at: t - 0.024, gain: 0.28, seed: next()) }
                snare(&out, kit, at: t, gain: gain, seed: next())
            }
            if rolls {
                for k in 0..<6 {
                    snare(&out, kit, at: t0 + 13 * sixteenth + Double(k) * sixteenth / 2,
                               gain: 0.3 + 0.1 * Double(k), seed: next())
                }
                anvilHit(&out, kit, at: t0 + 10 * sixteenth, gain: 0.55, seed: next())
            }
        }
        lowPass(&out, cutoff: 7000, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// Low brass: a stab on each bar's power chord (C#2 register), the 3-3-2 stabs in bar 4, a
    /// pushed stab in odd bars, and a tritone braam (G2 C#3 G3) over the turnaround.
    static func brass(sampleRate sr: Double, peak: Float) -> [Float] {
        var out = zeros(frameCount(sr))
        for b in 0..<bars {
            let t0 = Double(b) * bar, root = runRoots[b]
            switch b {
            case 7:
                braam(&out, sr, at: t0, notes: [43, 49, 55], length: 1.75, gain: 0.9)
            case 3:
                for s in [0, 3, 6] { stab(&out, sr, at: t0 + Double(s) * sixteenth, notes: power(root), length: 0.16, gain: 0.85) }
                stab(&out, sr, at: t0 + 8 * sixteenth, notes: power(root), length: 0.5, gain: 1)
            default:
                stab(&out, sr, at: t0, notes: power(root), length: 0.42, gain: 1)
                if b % 2 == 1 { stab(&out, sr, at: t0 + 10 * sixteenth, notes: power(root), length: 0.18, gain: 0.7) }
            }
        }
        lowPass(&out, cutoff: 3000, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    // MARK: Boss cue

    /// Bars grouped into runs of the same root: (first bar, length in bars, root).
    private static func segments(_ roots: [Int]) -> [(bar: Int, length: Int, root: Int)] {
        var out: [(bar: Int, length: Int, root: Int)] = []
        for (b, r) in roots.enumerated() {
            if let last = out.last, last.root == r { out[out.count - 1].length += 1 } else { out.append((b, 1, r)) }
        }
        return out
    }

    /// The choir: low voices on "ah" in fifths (the tritone on G), a high "oh" line (C#4, D4,
    /// C#4, then G#4 over G and B4 over B#), over a growling C# pedal.
    static func bossChoir(sampleRate sr: Double, peak: Float) -> [Float] {
        let n = frameCount(sr)
        var low = zeros(n), high = zeros(n)
        for seg in segments(bossRoots) {
            for (k, midi) in power(seg.root + 12).enumerated() {
                synth(into: &low, sampleRate: sr, start: Double(seg.bar) * bar, hold: Double(seg.length) * bar, release: 0.5,
                      attack: 0.18, freq: hz(midi), detune: ensemble, gain: k == 0 ? 1 : 0.75, vibrato: 0.0045) { _ in 4200 }
            }
        }
        for (b, length, midi) in [(0, 2, 61), (2, 2, 62), (4, 2, 61), (6, 1, 68), (7, 1, 71)] {
            synth(into: &high, sampleRate: sr, start: Double(b) * bar, hold: Double(length) * bar, release: 0.6, attack: 0.35,
                  freq: hz(midi), detune: [-9, 0, 8], gain: 1, vibrato: 0.006) { _ in 4500 }
        }
        var out = formants(low, vowel: vowelAh, sampleRate: sr)
        var top = formants(high, vowel: vowelOh, sampleRate: sr)
        normalize(&out, peak: 1)
        normalize(&top, peak: 0.6)
        add(&out, top)
        let xf = Int(sr)
        var long = zeros(n + xf)
        synth(into: &long, sampleRate: sr, start: 0, hold: loopSeconds + 1, release: 0.01, attack: 0.01, freq: hz(37),
              detune: [-5, 5], gain: 1, q: 0.9, drive: 2.5, wrap: false) { t in
            260 + 80 * sin(2 * Double.pi * t / (loopSeconds / 4))
        }
        var pedal = fold(long, period: n, crossfade: xf)
        normalize(&pedal, peak: 0.7)
        add(&out, pedal)
        lowPass(&out, cutoff: 3800, sampleRate: sr)
        lowShelf(&out, cutoff: subShelfHz, gainDB: subShelfDB, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// The war riff in unison: brass in two octaves (C#2 and C#3) on sixteenths over each
    /// bar's cell, accented 3-3-2, the last beat climbing B# C# D B# back into the loop, with
    /// braams on bars 1 and 5 and a tritone braam on bar 7.
    static func bossBrass(sampleRate sr: Double, peak: Float) -> [Float] {
        var out = zeros(frameCount(sr))
        let riff = [0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 2, 1]
        for b in 0..<bars {
            let notes = cell(bossRoots[b])
            let t0 = Double(b) * bar
            for s in 0..<16 {
                var midi = notes[riff[s]]
                if b == 7 && s >= 12 { midi = [36, 37, 38, 36][s - 12] }
                let accent = accents.contains(s)
                let v = s == 0 ? 1.0 : (accent ? 0.85 : 0.55)
                let bite = accent ? 2400.0 : 1500
                for (octave, og) in [(0, 1.0), (12, 0.7)] {
                    synth(into: &out, sampleRate: sr, start: t0 + Double(s) * sixteenth, hold: sixteenth * 0.55, release: 0.05,
                          attack: 0.005, freq: hz(midi + octave), detune: [-9, 9], gain: 0.3 * v * og, q: 1.4, drive: 2) { t in
                        280 + bite * exp(-t / 0.05)
                    }
                }
            }
        }
        for (b, notes) in [(0, [37, 44, 49]), (4, [37, 44, 49]), (6, [43, 49, 55])] {
            braam(&out, sr, at: Double(b) * bar, notes: notes, length: 1.5, gain: 0.55)
        }
        lowPass(&out, cutoff: 3200, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// Doubled war drums over two laps: o-daiko on every beat, two taiko players interlocking,
    /// shime ghosts, the field snare, anvils on 2 and 4, a gong once a lap. Lap A ends on an
    /// ensemble roll in 32nds; lap B on a unison "DON . DON . DON DON DON DON" over a snare roll.
    static func bossDrums(sampleRate sr: Double, peak: Float) -> [Float] {
        let kit = Kit(sampleRate: sr)
        var out = zeros(variedLaps * frameCount(sr))
        var seed: UInt32 = 0xB0D5
        func next() -> UInt32 { seed &+= 0x9E37; return seed }
        for lap in 0..<variedLaps {
            let turned = lap == 1
            for b in 0..<bars {
                let t0 = Double(lap) * loopSeconds + Double(b) * bar
                func at(_ s: Int) -> Double { t0 + Double(s) * sixteenth }
                let finale = b == 7
                if finale && turned {
                    for s in [0, 4, 8, 10, 12, 14] {
                        odaiko(&out, kit, at(s), 1, next())
                        taikoHit(&out, kit, at(s) + 0.005, 0.7, next())
                    }
                    for s in 0..<16 { snare(&out, kit, at: at(s), gain: 0.2 + 0.04 * Double(s), seed: next()) }
                    continue
                }
                let end = finale ? 8 : 16
                for (k, s) in [0, 4, 8, 12].enumerated() where s < end { odaiko(&out, kit, at(s), k % 2 == 0 ? 1 : 0.7, next()) }
                for s in [0, 3, 6, 8, 11, 14] where s < end { taikoHit(&out, kit, at(s), 0.7, next()) }
                for s in [2, 7, 10, 15] where s < end { taikoHit(&out, kit, at(s) + 0.006, 0.42, next(), f: 82.4) }
                for s in 0..<end { shime(&out, kit, at(s), s % 4 == 2 ? 0.25 : 0.1, next()) }
                for s in 0..<end {
                    let accent = s == 4 || s == 12
                    snare(&out, kit, at: at(s), gain: accent ? 0.8 : (s % 2 == 0 ? 0.24 : 0.14), seed: next())
                }
                anvilHit(&out, kit, at: at(4), gain: 0.45, ring: 0.8, seed: next())
                if !finale { anvilHit(&out, kit, at: at(12), f: 370, gain: 0.4, ring: 0.8, seed: next()) }
                if finale {
                    for k in 0..<16 {
                        let t = at(8) + Double(k) * sixteenth / 2
                        taikoHit(&out, kit, t, 0.3 + 0.045 * Double(k), next(), f: k % 2 == 0 ? 69.3 : 82.4)
                        snare(&out, kit, at: t, gain: 0.2 + 0.04 * Double(k), seed: next())
                    }
                }
            }
            gong(into: &out, sampleRate: sr, at: Double(lap) * loopSeconds + Double(turned ? 4 : 0) * bar, gain: 0.55, seed: next())
        }
        saturate(&out, drive: 2.5)
        lowShelf(&out, cutoff: subShelfHz, gainDB: subShelfDB, sampleRate: sr)
        lowPass(&out, cutoff: 9000, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// Fury (phases 2 and 3): strings shrieking in minor-second clusters (C#5+D5, then D5+Eb5,
    /// then G5+G#5) in a 32nd tremolo, a braam on every bar, and a riser over the last two bars
    /// (noise opening, strings gliding two octaves up, a taiko roll speeding up), cut dead on
    /// the downbeat.
    static func bossFury(sampleRate sr: Double, peak: Float) -> [Float] {
        let kit = Kit(sampleRate: sr)
        let n = frameCount(sr)
        var shriek = zeros(n)
        for (b, length, notes) in [(0, 4, [73, 74]), (4, 2, [74, 75]), (6, 2, [79, 80])] {
            for midi in notes {
                synth(into: &shriek, sampleRate: sr, start: Double(b) * bar, hold: Double(length) * bar, release: 0.3,
                      attack: 0.08, freq: hz(midi), detune: [-7, 7], gain: 0.5, q: 0.8) { _ in 3600 }
            }
        }
        // 32nd tremolo: 16 swells a second (whole cycles per loop).
        for i in shriek.indices {
            let swell = 0.5 + 0.5 * cos(2 * Double.pi * 16 * Double(i) / sr)
            shriek[i] *= Float(0.3 + 0.7 * swell * swell)
        }
        var braams = zeros(n)
        for b in 0..<bars {
            braam(&braams, sr, at: Double(b) * bar, notes: power(bossRoots[b]), length: 0.75, gain: 1, attack: 0.05)
        }
        lowPass(&braams, cutoff: 2000, sampleRate: sr)

        var riser = zeros(n)
        let riseStart = loopSeconds - 2 * bar, riseLength = 2 * bar
        var noise = Noise(seed: 0x815E)
        var sweep = SVF()
        var i = 0
        render(into: &riser, sampleRate: sr, start: riseStart, length: riseLength) { t in
            let x = t / riseLength
            if i & 31 == 0 { sweep.set(300 * pow(20, x), q: 0.9, sr: sr) }
            i += 1
            return sweep.run(noise.next()).low * x * x * min(1, (riseLength - t) / 0.004) * 1.4
        }
        for midi in [61, 62] {
            synth(into: &riser, sampleRate: sr, start: riseStart, hold: riseLength - 0.01, release: 0.008, attack: riseLength * 0.9,
                  freq: hz(midi), detune: [-8, 8], glide: 4, gain: 0.25, q: 0.9) { t in 800 + 2500 * t / riseLength }
        }
        var roll = zeros(n)
        var t = riseStart + 0.1, gap = 0.25, k: UInt32 = 0
        while t < loopSeconds - 0.06 {
            let x = (t - riseStart) / riseLength
            taikoHit(&roll, kit, t, 0.25 + 0.65 * x, 0xF0 &+ k, f: k % 2 == 0 ? 69.3 : 73.4)
            t += gap
            gap = max(0.05, gap * 0.9)
            k += 1
        }
        // The riser and its roll stop dead on the downbeat, where the next lap's braam lands.
        let cut = n - Int(0.004 * sr)
        for j in cut..<n { roll[j] *= Float(n - j) / Float(n - cut) }
        for j in 0..<Int(0.35 * sr) { roll[j] = 0 }
        normalize(&shriek, peak: 0.5)
        normalize(&braams, peak: 1)
        normalize(&riser, peak: 0.45)
        normalize(&roll, peak: 0.5)
        var out = shriek
        add(&out, braams)
        add(&out, riser)
        add(&out, roll)
        normalize(&out, peak: peak)
        return out
    }

    // MARK: Boss entrance

    /// The entrance stinger. While the boss's card is up: silence, then a heartbeat in the dark
    /// under a thin, high C#6–D6 minor second. Over the boss's descent (`riseBegin` →
    /// `riserCut`): noise opening up, a C# D G string cluster gliding two octaves up, low brass
    /// swelling on C# and G#, and a taiko roll speeding up, all cut dead 60 ms before it lands.
    static func entranceRiser(sampleRate sr: Double) -> [Float] {
        let kit = Kit(sampleRate: sr)
        var out = zeros(Int((riserLanding + 0.05) * sr))
        for t in [0.5, 1.5] {
            thump(into: &out, sampleRate: sr, at: t, f: 50, gain: 0.8)
            thump(into: &out, sampleRate: sr, at: t + 0.19, f: 46, gain: 0.5)
        }
        for midi in [85, 86] {
            synth(into: &out, sampleRate: sr, start: 0.4, hold: riserCut - 0.4, release: 0.01, attack: 1.6, freq: hz(midi),
                  detune: [-5, 5], gain: 0.08, q: 0.8, wrap: false) { _ in 6000 }
        }
        let begin = riseBegin, span = riserCut - begin
        var noise = Noise(seed: 0xE17E)
        var sweep = SVF()
        var i = 0
        render(into: &out, sampleRate: sr, start: begin, length: span, wrap: false) { t in
            let x = t / span
            if i & 31 == 0 { sweep.set(150 * pow(40, x), q: 0.9, sr: sr) }
            i += 1
            return sweep.run(noise.next()).low * pow(x, 2.2) * 0.9
        }
        for midi in [49, 50, 55] {
            synth(into: &out, sampleRate: sr, start: begin, hold: span, release: 0.01, attack: span * 0.85, freq: hz(midi),
                  detune: [-8, 8], glide: 4, gain: 0.3, q: 0.9, wrap: false) { t in 600 + 3000 * t / span }
        }
        let swell = span - 0.4
        for midi in [37, 44] {
            synth(into: &out, sampleRate: sr, start: begin + 0.4, hold: swell, release: 0.01, attack: swell, freq: hz(midi),
                  detune: [-12, 0, 12], gain: 0.5, q: 1.2, drive: 3, wrap: false) { t in 200 + 1800 * t / swell }
        }
        let rollFrom = begin + 0.15
        var t = rollFrom, gap = 0.34, k: UInt32 = 0
        while t < riserCut - 0.03 {
            let x = (t - rollFrom) / (riserCut - rollFrom)
            taikoHit(&out, kit, t, 0.25 + 0.75 * x, k, f: k % 2 == 0 ? 69.3 : 73.4, wrap: false)
            t += gap
            gap = max(0.045, gap * 0.88)
            k += 1
        }
        let cut = Int(riserCut * sr), fade = Int(0.006 * sr)
        for j in cut..<out.count { out[j] *= j < cut + fade ? Float(cut + fade - j) / Float(fade) : 0 }
        normalize(&out, peak: 0.5)
        return out
    }

    /// The boss landing: a sub drop (70 → 30 Hz, saturated), three o-daikos at once, an anvil
    /// and a gong, a unison braam on C#1 C#2 G#2 C#3, a choir "HA!" in fifths, a crack of bright
    /// noise and a dark room ringing out.
    static func entranceImpact(sampleRate sr: Double) -> [Float] {
        let kit = Kit(sampleRate: sr)
        var out = zeros(Int(3.5 * sr))
        var phase = 0.0
        render(into: &out, sampleRate: sr, start: 0, length: 3, wrap: false) { t in
            phase += 2 * Double.pi * (30 + 40 * exp(-t / 0.25)) / sr
            return tanh(2.5 * sin(phase) * exp(-t / 0.9)) / tanh(2.5) * 0.9 * min(1, t / 0.002)
        }
        for (k, f) in [51.9, 55, 69.3].enumerated() {
            drum(into: &out, sampleRate: sr, at: 0.004 * Double(k), f: f, gain: 1, decay: 0.7, stick: 0.8,
                 seed: 0xA0 &+ UInt32(k), wrap: false)
        }
        anvilHit(&out, kit, at: 0, f: 277, gain: 0.7, ring: 1.6, seed: 0xA7, wrap: false)
        gong(into: &out, sampleRate: sr, at: 0.02, gain: 0.6, seed: 0xA8, wrap: false)
        for midi in [25, 37, 44, 49] {
            synth(into: &out, sampleRate: sr, start: 0, hold: 1.2, release: 1, attack: 0.015, freq: hz(midi),
                  detune: [-12, 0, 12], gain: midi == 25 ? 0.6 : 0.7, q: 1.3, drive: 3, wrap: false) { t in 400 + 2200 * exp(-t / 0.6) }
        }
        var voices = zeros(out.count)
        for midi in [49, 56, 61] {
            synth(into: &voices, sampleRate: sr, start: 0, hold: 0.5, release: 0.6, attack: 0.03, freq: hz(midi),
                  detune: ensemble, gain: 1, vibrato: 0.004, wrap: false) { _ in 4200 }
        }
        var choir = formants(voices, vowel: vowelAh, sampleRate: sr)
        normalize(&choir, peak: 0.5)
        add(&out, choir)
        var noise = Noise(seed: 0xC0C0)
        var previous = 0.0, room = 0.0
        render(into: &out, sampleRate: sr, start: 0, length: 0.08, wrap: false) { t in
            let white = noise.next()
            defer { previous = white }
            return (white - previous) * exp(-t / 0.012) * 0.6
        }
        render(into: &out, sampleRate: sr, start: 0.01, length: 3.3, wrap: false) { t in
            room += 0.03 * (noise.next() - room)
            return room * 1.5 * exp(-t / 0.8)
        }
        normalize(&out, peak: 0.95)
        return out
    }

    /// A new boss phase: two o-daikos, an anvil, a tritone braam (C#2 G2 C#3) and a crack.
    static func phaseHit(sampleRate sr: Double) -> [Float] {
        let kit = Kit(sampleRate: sr)
        var out = zeros(Int(2 * sr))
        odaiko(&out, kit, 0, 1, 0xD1, wrap: false)
        odaiko(&out, kit, 0.005, 0.8, 0xD2, wrap: false)
        anvilHit(&out, kit, at: 0, f: 370, gain: 0.6, ring: 1.2, seed: 0xD3, wrap: false)
        braam(&out, sr, at: 0, notes: [37, 43, 49], length: 0.6, gain: 0.8, attack: 0.02, wrap: false)
        var noise = Noise(seed: 0xD4)
        var previous = 0.0
        render(into: &out, sampleRate: sr, start: 0, length: 0.06, wrap: false) { t in
            let white = noise.next()
            defer { previous = white }
            return (white - previous) * exp(-t / 0.01) * 0.5
        }
        normalize(&out, peak: 0.8)
        return out
    }
}
