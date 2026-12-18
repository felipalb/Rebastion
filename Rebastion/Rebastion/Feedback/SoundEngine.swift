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
        /// A queued text appearing over the hero: a soft wooden tick in E that climbs one step of
        /// the E major scale per item in a row (variant = step, E5 up to E6).
        case heroTick
        /// The "+N ITENS" summary line: a quick riffle of cards gathered into a soft E5–B5 fifth.
        case heroMore
        /// A ball stopped by a `shielded` enemy's plate (hit from below): a dull, muffled metal
        /// "clank" (E4 or B3 plate, drawn per play) with a low thud. Says "that did not work".
        case shieldBlock
        /// A ball hitting a `shielded` enemy on its open side: a bright, sharp E6–B6 snap with
        /// an E7 glint. Says "this is the way", on top of the normal hit.
        case shieldBypass
        /// A splitter dying: two quick downward "fwip"s, one per fast runner it drops.
        case splitterSplit
        /// A ball banking off the ceiling: a brighter glassy "tonk" (B5 or G#5) over a soft E5
        /// body, a step over the side-wall `bounce`. Says "bank shot", the way past a `shielded`.
        case ceilingBounce
        /// Tiro de Tabela charging: a quiet glassy "ting" over the wall knock, one step of the E
        /// major pentatonic per wall the ball has banked this flight (variant 0…3 = G#5 B5 C#6 E6).
        /// Thinned out when many balls bank at once (see `BankMix`).
        case bankCharge
        /// Tiro de Tabela full: a rolled B5–E6–G#6 at the 5th wall, where the bonus stops growing.
        /// Its own sound (and cooldown), so a stream of charge tings can never swallow it.
        case bankCap
        /// The player committing a level-up / chest / pact card: a card snapped onto the table
        /// and a short phrase in E that grows with the card's rarity (variant = `UpgradeRarity`
        /// raw value: wooden B5–E6 tock, glassy E5–B5–E6 roll, E major bells over an E4 glow,
        /// and the bells with a detuned shimmer and a B6 glint for fusions).
        case upgradePick
        /// Game-over score count, one tick per step of the E minor pentatonic (variant = step,
        /// E5 G5 A5 B5 D6 E6), so the tally climbs inside the game-over chord still ringing.
        case tally
        /// The score count landing on the final number: a soft clack and a glassy B5–E6.
        case tallyLand
        /// A new-record chip stamped on the game-over card: a stamp thump, then the home key turns
        /// back to major (variant 0: E major bell roll to E6 with a B6 glint, for the first chip;
        /// variant 1: a shorter B5–E6–G#6 answer, for a second chip right after).
        case recordStamp
        /// The full ultimate's fuse burning: one dry tick per ring closing on the hero, a soft
        /// E5 "tik" with a few sparks of the fuse (2 spark draws). `playFuseTick` raises it up to
        /// a fifth as the fuse runs out.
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
            case .launch, .kill, .hit, .gem, .enemyShot, .ignite, .breach: 0.04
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

    /// Musical frame shared by the chain sounds. Home key is E major: the hit's body sits on
    /// E4 (330 Hz), so the level-up arpeggio is in E and every chain cue climbs from there.
    /// The hit and the kill pop both rise with the chain (up to +6 semitones), so a combo
    /// sting is built on the very note the chain has reached when it fires.
    fileprivate enum ChainMusic {
        /// E5: one octave over the hit's body, where phone speakers ring clearly.
        static let home = 659.255
        /// Combo milestones the scene maps to tiers (`.comboMilestone`: 10, 25, 50, 100, 200+).
        static let milestones = [10, 25, 50, 100, 200]
        /// Semitones the kill pop has climbed at each milestone (scene: `min(6, combo / 4)`).
        static func lift(atCombo combo: Int) -> Double { Double(min(Int(HitMix.maxSemitones), combo / 4)) }
        /// Major-triad stings that grow a note or two per tier instead of getting shriller.
        static let stingIntervals: [[Double]] = [
            [0, 4, 7], [0, 4, 7, 12], [-5, 0, 4, 7, 12], [-5, 0, 4, 7, 12, 16], [-12, -5, 0, 4, 7, 12, 16],
        ]
        /// Per-tier peaks matched to the old square stings (speaker-weighted, max 50 ms RMS).
        static let stingPeaks: [Float] = [0.195, 0.206, 0.222, 0.228, 0.242]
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

    /// Note frequencies (Hz) for the run cues, all in the home key (E major; game over in E minor).
    fileprivate enum Note {
        static let e1 = 41.2, b2 = 123.47, e3 = 164.81, b3 = 246.94, ds4 = 311.13, e4 = 329.63, f4 = 349.23, fs4 = 369.99, g4 = 392.0
        static let gs4 = 415.3, a4 = 440.0, as4 = 466.16, b4 = 493.88, c5 = 523.25, ds5 = 622.25, e5 = 659.26
        static let fs5 = 739.99, g5 = 783.99, gs5 = 830.61, a5 = 880.0, b5 = 987.77, d6 = 1174.66, ds6 = 1244.51, e6 = 1318.51
        static let gs6 = 1661.22, b6 = 1975.53, ds7 = 2489.02
    }

    /// Peaks that put each run cue at its old version's speaker-weighted loudness
    /// (HP 400 Hz + high shelf +4 dB @ 2 kHz, max RMS over 50 ms), measured in Python.
    fileprivate enum CueMix {
        /// Hero text tick, one per scale step (E5 F#5 G#5 A5 B5 C#6 D#6 E6): −34.7 dB each,
        /// 4 dB under the UI `select` tick, so a stack of texts murmurs instead of clicking.
        static let heroTickPeaks: [Float] = [0.066, 0.067, 0.060, 0.063, 0.065, 0.060, 0.059, 0.058]
        /// "+N ITENS" riffle and fifth: −31.8 dB, 1 dB under `select`.
        static let heroMorePeak: Float = 0.057
        /// Chain-lightning crackle, one per timbre ("snap", "buzz", "fizz"): −16.8 dB each.
        static let zapPeaks: [Float] = [0.496, 0.605, 0.354]
        static let waveStartPeak: Float = 0.220 // −19.7 dB
        static let waveClearPeak: Float = 0.373 // −17.7 dB
        static let bossAlarmPeak: Float = 0.434 // −20.7 dB
        /// Short boss warning (two strikes, one strike), at the full alarm's level: −20.7 dB.
        static let bossWarnPeaks: [Float] = [0.444, 0.427]
        static let eliteKillPeak: Float = 0.924 // −15.3 dB
        static let bossDownPeak: Float = 0.791 // −11.7 dB
        static let fusionPeak: Float = 0.313 // −19.5 dB
        static let healPeak: Float = 0.333 // −18.4 dB
        /// Deflect "tink" (E6, D#6): −21.6 dB each.
        static let shieldPeaks: [Float] = [0.459, 0.348]
        /// `shielded` block clank (E4, B3 plate): −22.5 dB each, under the tink it replaces, since
        /// a ball fired from below can hit the plate several times a second.
        static let shieldBlockPeaks: [Float] = [0.738, 0.899]
        /// Open-side snap: −21.0 dB, a hair over the tink, so the reward reads over the hit.
        static let shieldBypassPeak: Float = 0.397
        /// Splitter jets: two soft triangle "fwip"s, under the kill pop that plays with them.
        static let splitterSplitPeak: Float = 0.3
        static let freezePeak: Float = 0.162 // −24.6 dB
        static let gameOverPeak: Float = 0.438 // −19.3 dB
        /// Blast, one per timbre ("boom", "crunch", "whump"): −16.7 dB each, the old blast's
        /// level (which clipped at 1.0 inside `mix`; the new mixes never do).
        static let explosionPeaks: [Float] = [0.693, 0.635, 0.695]
        static let pulsePeak: Float = 0.834 // −19.1 dB
        /// Grace-escape thud, one per timbre ("thud", "crumble"): −23.1 dB each, so at the
        /// scene's 0.8 it sits ~5 dB under `hurt` (−19.8 dB) and a little over the hit stream.
        static let breachPeaks: [Float] = [0.465, 0.441]
        /// Card pick, one per rarity (common, rare, legendary, fusion): 3, 4, 5.5 and 6 dB over
        /// the `select` tick it replaces (−27.8, −26.8, −25.3, −24.8 dB), all well under
        /// `levelUp` (−17.9 dB) and the gear cue that can follow it.
        static let upgradePickPeaks: [Float] = [0.164, 0.143, 0.184, 0.179]
        /// Score count ticks, one per pentatonic step: −35.8 dB each, 5 dB under `select` and
        /// 1 dB under the hero tick, so a dozen in a second patter under the game-over chord.
        static let tallyPeaks: [Float] = [0.070, 0.068, 0.066, 0.065, 0.062, 0.063]
        /// Count landing: −29.8 dB, 1 dB over `select`.
        static let tallyLandPeak: Float = 0.098
        /// Record stamps (first chip, second chip): −24.3 and −25.3 dB, level with the legendary
        /// card pick and 5 dB under the game-over cadence they answer.
        static let recordStampPeaks: [Float] = [0.266, 0.240]
        /// Tiro de Tabela charge, walls 1–4: −38.0, −37.5, −37.0, −36.5 dB, 2–4 dB under the side
        /// knock it rides on (−34.4 dB, same scene volume), so it colours the knock instead of
        /// doubling it and climbs a hair with each wall. 5th wall (the cap): −33.5 dB, the one
        /// that should be noticed.
        static let bankChargePeaks: [Float] = [0.042, 0.043, 0.050, 0.047, 0.053]
        /// Fuse tick, per spark draw: −30 dB weighted, level with the `select` tick and well under
        /// the hits, so it reads through the combat music without nagging.
        static let fuseTickPeaks: [Float] = [0.21, 0.244]
    }

    /// Crit "clank": a low body thump under a metallic ring (free-bar modes 1, 2.76, 5.4 plus a
    /// detuned twin that beats). (body Hz, ring Hz, seed, peak) per timbre; peaks match the old
    /// square crit's speaker-weighted loudness, so it is fuller, not louder.
    fileprivate static let critTimbres: [(body: Double, ring: Double, seed: UInt32, peak: Float)] = [
        (247, 659, 0xC417, 0.683), (220, 622, 0x3E9B, 0.656), (262, 740, 0x8A21, 0.681),
    ]

    /// Tuning for the ball-hits-enemy sound, the most frequent sound in the game. The streak
    /// brightens it (a tier per `comboPerTier`) and lifts it slowly (`semitonesPerCombo`, capped
    /// like the kill pop). Peaks are matched to the old hit's speaker-weighted loudness
    /// (≈ −24 dB over 40 ms), so a long streak gets brighter, not louder.
    fileprivate enum HitMix {
        /// (body pitch Hz, peak, noise seed) per timbre: round "thock", tight "knock", dusty "snap".
        static let timbres: [(f: Double, peak: Float, seed: UInt32)] = [
            (330, 0.44, 0x2D1A), (370, 0.4, 0x7C33), (300, 0.37, 0xB0E5),
        ]
        static let tiers = 4
        static let comboPerTier = 6
        static let semitonesPerCombo: Float = 0.25
        static let maxSemitones: Float = 6
        /// Brighter tiers sit a hair lower so the added glint does not read as a volume jump.
        static let peakTrimPerTier: Float = 0.015

        /// Playback rate for a hit (or crit) landing with this chain running.
        static func pitch(combo: Int) -> Float {
            pow(2, min(maxSemitones, Float(max(0, combo)) * semitonesPerCombo) / 12)
        }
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
            [0.388, 0.362], [0.458, 0.435], [0.312, 0.386], [0.365, 0.391], [0.285, 0.324], [0.403, 0.466],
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
        static let ceilingPeaks: [Float] = [0.106, 0.115]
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
    func playHit(combo: Int, volume: Float) {
        let tier = min(HitMix.tiers - 1, max(0, combo) / HitMix.comboPerTier)
        play(.hit, variant: tier, volume: volume, pitch: HitMix.pitch(combo: combo))
    }

    /// Critical hit: a random "clank" timbre that climbs with the chain exactly like `playHit`.
    func playCrit(combo: Int, volume: Float) {
        play(.crit, volume: volume, pitch: HitMix.pitch(combo: combo))
    }

    /// The ultimate fuse: `ratio` 0…1 = how far the full charge has burned toward its forced shot
    /// (`GameEngine.ultimateHoldRatio`). The tick climbs a fifth (E5 → B5) and leans in from
    /// −2.5 dB to full as the fuse runs out; its 0.12 s cooldown caps it under the rings' fastest
    /// beat (0.15 s).
    func playFuseTick(ratio: Double) {
        let r = Float(max(0, min(1, ratio)))
        play(.fuseTick, volume: 0.75 + 0.25 * r, pitch: pow(2, 7 * r / 12))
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
            players[voice].stop()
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

    /// Background music: eight loops built off the main thread at launch (empty until ready) and
    /// fed like the sizzle, so if the scene ever stops asking, the music runs dry and stops.
    /// Indexed by `MusicPart`; all are fed together so they stay on the same beat.
    private var musicVoices: [LoopVoice] = []
    private var musicLevels = [Float](repeating: 0, count: MusicPart.allCases.count)
    private var musicLastUpdate: CFTimeInterval = 0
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
        startEngine()
        // Peaks in `MusicPart` order.
        let peaks = MusicMix.peaks, rate = sampleRate
        Task.detached(priority: .utility) { [weak self] in
            // The loops build in parallel and install together, so they start on one beat.
            async let pad = MusicSynth.pad(sampleRate: rate, peak: peaks[0])
            async let pulse = MusicSynth.pulse(sampleRate: rate, peak: peaks[1])
            async let drums = MusicSynth.drums(sampleRate: rate, peak: peaks[2])
            async let bass = MusicSynth.bass(sampleRate: rate, peak: peaks[3])
            async let bossPad = MusicSynth.bossPad(sampleRate: rate, peak: peaks[4])
            async let bossDrive = MusicSynth.bossDrive(sampleRate: rate, peak: peaks[5])
            async let bossDrums = MusicSynth.bossDrums(sampleRate: rate, peak: peaks[6])
            async let bossFury = MusicSynth.bossFury(sampleRate: rate, peak: peaks[7])
            let loops = await [pad, pulse, drums, bass, bossPad, bossDrive, bossDrums, bossFury]
            await self?.installMusic(loops)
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

    /// - Parameter pitch: playback rate on top of the sound's own jitter (2 = an octave up).
    func play(_ sound: Sound, variant: Int = 0, volume: Float = 1, pitch: Float = 1) {
        guard isEnabled, let variants = buffers[sound], !variants.isEmpty else { return }
        let now = CACurrentMediaTime()
        if let last = lastPlayed[sound], now - last < sound.minInterval { return }
        lastPlayed[sound] = now
        if !engine.isRunning { startEngine() }
        guard engine.isRunning else { return }

        let index: Int
        if sound.picksRandomVariant {
            index = Int.random(in: 0..<variants.count)
        } else {
            let timbres = max(1, sound.timbresPerVariant)
            let tier = min(max(variant, 0), variants.count / timbres - 1)
            index = tier * timbres + Int.random(in: 0..<timbres)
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
        sizzleCalm.player.volume = sizzleLevel * (1 - 0.65 * n)
        sizzleNear.player.volume = sizzleLevel * n
        sizzleCalm.feed(lead: Mix.sizzleLead)
        sizzleNear.feed(lead: Mix.sizzleLead)
    }

    /// What the music should be doing; the scene picks one every frame.
    enum MusicMood: Equatable {
        /// Home screen: the chord bed alone, a little forward.
        case menu
        /// In a run with nothing to shoot (between waves, pause, card pick): the bed, softer.
        case calm
        /// Enemies on the field: the full band (bed, pluck, drums, bass). `intensity` 0…1
        /// (danger, crowd, run progress) pushes the drums, bass and pluck forward.
        case combat(intensity: Float)
        /// A boss on the field: the E minor cue with its own drums and growling bass. `phase`
        /// 1…3 (the boss's own phase: enraged at 2, fury at 3) adds the braams, tremolo and
        /// riser and pushes everything forward.
        case boss(phase: Int)
        /// Game over (its cadence plays alone) or nothing at all.
        case silent
    }

    /// The music loops, all 8 bars at 140 BPM (13.7 s) on one grid. The first four are the
    /// E major run music; the last four are the boss cue in E minor (same tempo and bar
    /// lines, so the cross-fade between them never stumbles).
    fileprivate enum MusicPart: Int, CaseIterable {
        case pad, pulse, drums, bass, bossPad, bossDrive, bossDrums, bossFury
    }

    /// Music levels. Every loop is normalized so its loudest 50 ms sits at −24 dB (the speaker
    /// weighting used for the effects: HP 400 Hz + shelf +4 dB @ 2 kHz; measured offline on
    /// the exact Swift output), so the levels below are the whole mix. Mean loudness through
    /// the 0.8 master (same weighting): menu −43, calm −45, combat −34 → −31 with intensity,
    /// boss −31 / −29.5 / −27.5 by phase (was −44 / −47 / −47…−45.6 / −47.3…−43.8 at 120 BPM
    /// without drums or bass, ~20 dB under the hits). The big cues still duck it.
    private enum MusicMix {
        /// Normalization peaks per `MusicPart` (each gives −24 dB weighted at its loudest). The
        /// two-lap drums (fill and hats vary on lap B) keep the one-lap drums' mean loudness
        /// instead, so the moods below did not move (±0.05 dB).
        static let peaks: [Float] = [0.297, 0.185, 0.384, 0.645, 0.353, 0.231, 0.550, 0.259]
        static let menuPad: Float = 0.27
        static let calmPad: Float = 0.22
        /// Combat layers at intensity 0 and 1: (pad, pulse, drums, bass).
        static let combatLow: [Float] = [0.35, 0.53, 0.53, 0.44]
        static let combatHigh: [Float] = [0.32, 0.71, 0.79, 0.71]
        /// Boss cue per phase 1, 2, 3: (minor bed, drive + growl, drums, fury).
        static let boss: [[Float]] = [
            [0.5, 0.74, 0.74, 0], [0.45, 0.82, 0.82, 0.55], [0.44, 0.98, 0.98, 0.88],
        ]
        /// Fade times (seconds to ~63%): swell in, quicker fade out, very quick into game over.
        static let rise: Double = 1.2
        static let fall: Double = 0.9
        static let toSilence: Double = 0.35
        static let otherAudioCheckEvery: Double = 1
        /// Longer than the queued audio (`Mix.sizzleLead`, ≈ 0.19 s): the loops have run dry.
        static let resumeGap: Double = 0.25
    }

    private func installMusic(_ loops: [[Float]]) {
        let lap = MusicSynth.frameCount(sampleRate)
        musicVoices = loops.map { LoopVoice(chunks: chunked($0, lap: lap)) }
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
    /// always fed together, so the pulse and the boss cue come back in step with the chords.
    /// Silent while the music setting is off or another app is playing audio, and ducked
    /// under the big cues.
    func updateMusic(_ mood: MusicMood) {
        guard musicVoices.count == MusicPart.allCases.count else { return }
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
        var target = [Float](repeating: 0, count: MusicPart.allCases.count)
        switch mood {
        case .menu:
            target[MusicPart.pad.rawValue] = MusicMix.menuPad
        case .calm:
            target[MusicPart.pad.rawValue] = MusicMix.calmPad
        case let .combat(intensity):
            let i = max(0, min(1, intensity))
            for (k, part) in [MusicPart.pad, .pulse, .drums, .bass].enumerated() {
                target[part.rawValue] = MusicMix.combatLow[k] + (MusicMix.combatHigh[k] - MusicMix.combatLow[k]) * i
            }
        case let .boss(phase):
            let cue = MusicMix.boss[max(1, min(3, phase)) - 1]
            for (k, part) in [MusicPart.bossPad, .bossDrive, .bossDrums, .bossFury].enumerated() {
                target[part.rawValue] = cue[k]
            }
        case .silent:
            break
        }
        if !isMusicEnabled || otherAudioPlaying { target = target.map { _ in 0 } }
        var audible = false
        for i in musicLevels.indices {
            let goal = target[i], level = musicLevels[i]
            let tau = goal > level ? MusicMix.rise : (mood == .silent ? MusicMix.toSilence : MusicMix.fall)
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
        var furyPhase = false
        if case let .boss(phase) = mood, phase >= 3 { furyPhase = true }
        furyMode += ((furyPhase ? 1 : 0) - furyMode) * (1 - exp(-dt / CombatMix.furyModeTau))
        let carve = CombatMix.furyCarve(musicRoom, fury: furyMode)
        // Written only when it moves a twentieth of a dB: flat (and untouched) outside a burst.
        if abs(carve - appliedFuryCarve) > 0.05 || (carve == 0 && appliedFuryCarve != 0) {
            appliedFuryCarve = abs(carve) < 0.05 ? 0 : carve
            furyEQ.bands[0].gain = appliedFuryCarve
        }
        let duck = duckGain(at: now) * CombatMix.musicGain(musicRoom, fury: furyMode)
        for (voice, level) in zip(musicVoices, musicLevels) {
            voice.player.volume = level * duck
            voice.feed(lead: Mix.sizzleLead)
        }
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
            players.forEach { $0.play() }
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
        // Ceiling knock: a brighter glassy "tonk" (B5, G#5: free-bar modes that ring ~0.1 s)
        // over a soft E5 body, so a bank off the top reads apart from the side walls.
        buffers[.ceilingBounce] = zip([(Note.b5, UInt32(0xCE01)), (Note.gs5, UInt32(0xCE02))], BounceMix.ceilingPeaks).map { spec, peak in
            let (f, seed) = spec
            return normalized(mix([
                noise(0.005, gain: 0.4, cutoff: 0.7, seed: seed, attack: 0.001),
                partialTone(0.11, f: f, partials: [(1, 1, 0.035), (2.76, 0.28, 0.012), (5.4, 0.08, 0.005)], gain: 0.32, attack: 0.0015),
                tone(0.05, from: Note.e5, to: Note.e5 * 0.9, wave: .sine, gain: 0.25, attack: 0.0015),
            ]), peak: peak)
        }
        // Tiro de Tabela charge: a short glassy ting (sine, a quick inharmonic 2.76× and an
        // octave) climbing the E major pentatonic per wall banked; the cap is a rolled E major.
        let bankGlass: [Partial] = [(1, 1, 0), (2.76, 0.16, 0.01), (2, 0.1, 0.03)]
        buffers[.bankCharge] = [4.0, 7, 9, 12].enumerated().map { step, semitones in
            normalized(mix([
                noise(0.003, gain: 0.12, cutoff: 0.8, seed: 0xBA01 + UInt32(step), attack: 0.001),
                partialTone(0.1, f: Note.e5 * pow(2, semitones / 12), partials: bankGlass, gain: 0.3, attack: 0.0015),
            ]), peak: CueMix.bankChargePeaks[step])
        }
        buffers[.bankCap] = [normalized(mix([
            noise(0.004, gain: 0.16, cutoff: 0.85, seed: 0xBA05, attack: 0.001),
            strikes([(0, Note.b5, 0.22, 0.14), (0.035, Note.e6, 0.2, 0.16), (0.07, Note.gs6, 0.18, 0.32)],
                    partials: bankGlass, attack: 0.0015),
        ]), peak: CueMix.bankChargePeaks[4])]
        // Fuse tick: a 3 ms click, a dry E5 "tik" (sine and a glassy 2.76× that die in ~20 ms)
        // and a pinch of sparks off the burning fuse, all gone in 60 ms.
        buffers[.fuseTick] = zip([UInt32(0xF05E), 0xF05F], CueMix.fuseTickPeaks).map { seed, peak in
            normalized(mix([
                noise(0.003, gain: 0.3, cutoff: 0.8, seed: seed, attack: 0.001),
                partialTone(0.05, f: Note.e5, partials: [(1, 1, 0.02), (2.76, 0.22, 0.007), (2, 0.15, 0.012)],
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
                return normalized(mix(parts), peak: spec.peak * (1 - HitMix.peakTrimPerTier * Float(tier)))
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
        buffers[.kill] = [(560.0, 0.25), (500.0, 0.2), (640.0, 0.3)].map { f, cutoff in
            normalized(mix([
                noise(0.008, gain: 0.7, cutoff: 0.95),
                tone(0.17, from: f, to: f * 0.3, wave: .sine, gain: 0.45),
                tone(0.09, from: f * 1.5, to: f * 0.6, wave: .triangle, gain: 0.16),
                noise(0.14, gain: 0.3, cutoff: cutoff),
            ]), peak: 0.42)
        }
        // Elite kill: the kill pop's big brother. A sharp crack, a deep E3 thump that drops away,
        // a dusty tail and a short low-bell E power chord ringing out of the blast.
        buffers[.eliteKill] = [normalized(mix([
            noise(0.008, gain: 0.5, cutoff: 0.95, seed: 0xE117),
            tone(0.34, from: Note.e3, to: 55, wave: .sine, gain: 0.55),
            tone(0.14, from: Note.e4, to: Note.e4 * 0.45, wave: .triangle, gain: 0.2),
            noise(0.26, gain: 0.32, cutoff: 0.18, seed: 0xE118),
            strikes([(0.012, Note.e4, 0.17, 0.32), (0.012, Note.b4, 0.13, 0.32), (0.02, Note.e5, 0.09, 0.26)],
                    partials: ChainMusic.lowBell),
        ]), peak: CueMix.eliteKillPeak)]
        // Gem: 12 semitone steps from C#6 (in E major), two timbres each, one drawn per play:
        // a single soft glint, or a quick note-and-fifth sparkle. Fixed gains keep each step at
        // the old sine's speaker-weighted loudness (within 0.2 dB).
        buffers[.gem] = (0..<12).flatMap { i -> [AVAudioPCMBuffer] in
            let f = 1108.73 * pow(2, Double(i) / 12)
            return [
                mix([noise(0.003, gain: 0.034, cutoff: 0.9, seed: 0x6E31),
                     partialTone(0.13, f: f, partials: [(1, 1, 0), (2, 0.18, 0.03), (4.01, 0.12, 0.015)], gain: 0.1136, attack: 0.003)]),
                chimes([(f, 0.103), (f * 1.5, 0.0708)], step: 0.035, tail: 0.11, partials: [(1, 1, 0), (2, 0.15, 0.03)], attack: 0.003),
            ]
        }
        // Level up: the home key's arpeggio (E5 G#5 B5 E6 G#6) in soft bells over a low E4 glow,
        // the hit's own note. The last bell rings longer.
        let levelNotes = [0.0, 4, 7, 12, 16].map { s in
            (f: ChainMusic.home * pow(2, s / 12), gain: 0.28 * (s >= 12 ? 0.65 : 1))
        }
        buffers[.levelUp] = [normalized(mix([
            chimes(levelNotes, step: 0.07, tail: 0.3, partials: ChainMusic.chime, lastRing: 1.7),
            partialTone(0.6, f: ChainMusic.home / 2, partials: [(1, 1, 0), (2, 0.3, 0.1)], gain: 0.16, attack: 0.02),
        ]), peak: 0.368)]
        // Ultimate pulse: the blast's crack and E3 thump, then an E power-fifth sweeping up three
        // octaves (E3 → E6 with B on top) over a rising whoosh as the ring flies out, and an E
        // chord in soft bells struck inside the blast. The blast's big, tuned sibling.
        // One per `UltimateTail`: the same blast, then a quiet tail that says why it went off.
        // The tails come in after the blast's peak, so every variant keeps its level.
        let pulseBlast: [AVAudioPCMBuffer] = [
            noise(0.006, gain: 0.25, cutoff: 0.95, seed: 0x9E15),
            tone(0.4, from: Note.e3, to: 55, wave: .sine, gain: 0.2),
            tone(0.6, from: Note.e3, to: Note.e6, wave: .sine, gain: 0.12),
            tone(0.6, from: Note.b3, to: Note.b6, wave: .sine, gain: 0.048),
            sweptNoise(0.5, from: 0.05, to: 0.6, gain: 0.12),
            strikes([(0.03, Note.e4, 0.08, 0.5), (0.04, Note.b4, 0.065, 0.5), (0.05, Note.e5, 0.05, 0.55)],
                    partials: ChainMusic.chime),
        ]
        let pulseTails: [[AVAudioPCMBuffer]] = [
            // plain: the blast alone.
            [],
            // fuse: the fuse's last tick at the top of its fifth (B5) and its sparks dying out.
            [partialTone(0.05, f: Note.b5, partials: [(1, 1, 0.02), (2.76, 0.22, 0.007)], gain: 0.05, attack: 0.001),
             delayed(crackles(0.45, rate: 140, seed: 0xF0F1, gain: 0.05), by: 0.12)],
            // boss: the boss cue's E minor answered low (G4 B4 E5 in warm bells).
            [strikes([(0.2, Note.g4, 0.05, 0.75), (0.24, Note.b4, 0.04, 0.75), (0.28, Note.e5, 0.032, 0.8)],
                     partials: ChainMusic.lowBell)],
            // crowd: a sparkle swept up over the field (E6 G#6 B6).
            [strikes([(0.16, Note.e6, 0.022, 0.3), (0.2, Note.gs6, 0.02, 0.3), (0.24, Note.b6, 0.018, 0.4)],
                     partials: ChainMusic.chime, attack: 0.003)],
            // danger: a quick glassy "saved" fourth (B5 → E6).
            [strikes([(0.13, Note.b5, 0.03, 0.22), (0.18, Note.e6, 0.03, 0.45)], partials: bankGlass, attack: 0.002)],
            // ward (Espelho, Muralha): a glassy E6–B6 ring that hangs on like a shield.
            [strikes([(0.15, Note.e6, 0.024, 0.7), (0.15, Note.b6, 0.012, 0.7)], partials: bankGlass, attack: 0.004)],
        ]
        buffers[.pulse] = pulseTails.map { tail in normalized(mix(pulseBlast + tail), peak: CueMix.pulsePeak) }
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
        // "boom" (E3 thump), "crunch" (B3, shorter, gritty), "whump" (E3 → E1, darker, airy).
        buffers[.explosion] = zip([
            mix([noise(0.006, gain: 0.25, cutoff: 0.95, seed: 0xB10A),
                 tone(0.32, from: Note.e3, to: 55, wave: .sine, gain: 0.22),
                 tone(0.12, from: Note.e4, to: Note.e4 / 2, wave: .triangle, gain: 0.056),
                 blast(0.42, from: 0.35, to: 0.03, gain: 0.2, seed: 0xB10B),
                 crackles(0.3, rate: 90, seed: 0xB10C, gain: 0.12)]),
            mix([noise(0.008, gain: 0.3, cutoff: 0.95, seed: 0xB20A),
                 tone(0.24, from: Note.b3, to: Note.b2 / 2, wave: .sine, gain: 0.2),
                 tone(0.09, from: Note.b4, to: Note.b4 / 2, wave: .triangle, gain: 0.056),
                 blast(0.34, from: 0.55, to: 0.05, gain: 0.18, seed: 0xB20B),
                 crackles(0.26, rate: 240, seed: 0xB20C, gain: 0.16)]),
            mix([noise(0.005, gain: 0.15, cutoff: 0.6, seed: 0xB30A),
                 tone(0.4, from: Note.e3, to: Note.e1, wave: .sine, gain: 0.24),
                 tone(0.14, from: Note.b3, to: Note.e3, wave: .triangle, gain: 0.056),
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
        // Shield / deflect: a bright metal "tink" (E6 or D#6, drawn per play) with a detuned twin
        // that shimmers and a free-bar overtone, over a tiny click and a short low knock.
        buffers[.shield] = zip([(Note.e6, UInt32(0x5D10)), (Note.ds6, UInt32(0x5D11))], CueMix.shieldPeaks).map { spec, peak in
            normalized(mix([
                noise(0.004, gain: 0.4, cutoff: 0.9, seed: spec.1),
                partialTone(0.14, f: spec.0, partials: [(1, 1, 0.07), (1.008, 0.5, 0.09), (2.76, 0.35, 0.03)], gain: 0.3, attack: 0.002),
                tone(0.04, from: spec.0 / 4, to: spec.0 / 5, wave: .sine, gain: 0.15),
            ]), peak: peak)
        }
        // Shielded block: a muffled metal plate. Inharmonic partials (1, 1.47, 2.09, 2.76) that
        // die in 12–40 ms (a dampened plate, not a ringing bell), a low thud falling an octave
        // and a half under the plate, a dark click and a little dull grit. Two plates per play.
        buffers[.shieldBlock] = zip([(Note.e4, UInt32(0x5B10)), (Note.b3, UInt32(0x5B11))], CueMix.shieldBlockPeaks).map { spec, peak in
            normalized(mix([
                noise(0.005, gain: 0.3, cutoff: 0.35, seed: spec.1),
                tone(0.09, from: spec.0 * 0.5, to: spec.0 * 0.35, wave: .sine, gain: 0.45),
                partialTone(0.12, f: spec.0, partials: [(1, 1, 0.04), (1.47, 0.6, 0.03), (2.09, 0.45, 0.02), (2.76, 0.25, 0.012)],
                            gain: 0.22, attack: 0.002),
                noise(0.05, gain: 0.15, cutoff: 0.12, seed: spec.1 ^ 0x5A5A),
            ]), peak: peak)
        }
        // Open-side snap: a bright click, then E6 flicked up to B6 18 ms later and an E7 glint at
        // 34 ms, all with 1 ms attacks and fast decays. Sharp and short, in the home key.
        buffers[.shieldBypass] = [normalized(mix([
            noise(0.003, gain: 0.5, cutoff: 0.95, seed: 0xB7E1),
            partialTone(0.11, f: Note.e6, partials: [(1, 1, 0.05), (2, 0.3, 0.02), (3, 0.15, 0.01)], gain: 0.3, attack: 0.001),
            delayed(partialTone(0.12, f: Note.b6, partials: [(1, 1, 0.04), (2, 0.2, 0.015)], gain: 0.18, attack: 0.001), by: 0.018),
            delayed(partialTone(0.06, f: Note.e6 * 2, partials: [(1, 1, 0.02)], gain: 0.06, attack: 0.001), by: 0.034),
        ]), peak: CueMix.shieldBypassPeak)]
        // Splitter: two downward triangle flicks (B5 → E5, then G#5 → E5 35 ms later) with a
        // breath of air, like two small things shooting off. Short, light, in the home key.
        buffers[.splitterSplit] = [normalized(mix([
            noise(0.03, gain: 0.08, cutoff: 0.5, seed: 0x5711),
            tone(0.055, from: Note.b5, to: Note.e5, wave: .triangle, gain: 0.3),
            delayed(tone(0.055, from: Note.gs5, to: Note.e5, wave: .triangle, gain: 0.26), by: 0.035),
        ]), peak: CueMix.splitterSplitPeak)]
        // Freeze: glassy E-major-seventh bells (E6 B6 D#7) struck a hair apart with ice crackle,
        // under a fast shiver (the old freeze's tremolo).
        buffers[.freeze] = [normalized(tremolo(mix([
            strikes([(0, Note.e6, 0.2, 0.28), (0.025, Note.b6, 0.14, 0.26), (0.05, Note.ds7, 0.1, 0.24)],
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
        // Wave start: a rising fifth in bells, E5 → B5, over a soft E4 glow ("go").
        buffers[.waveStart] = [normalized(mix([
            chimes([(Note.e5, 0.3), (Note.b5, 0.26)], step: 0.11, tail: 0.25, partials: ChainMusic.chime, lastRing: 1.4),
            partialTone(0.35, f: Note.e4, partials: ChainMusic.glow, gain: 0.12, attack: 0.02),
        ]), peak: CueMix.waveStartPeak)]
        // Wave clear: a V → I cadence in bells (B major rolled, then E major) and a high E6 sparkle.
        // Struck chords, so it never sounds like the level-up arpeggio.
        buffers[.waveClear] = [normalized(mix([
            strikes([(0, Note.b4, 0.2, 0.22), (0.015, Note.ds5, 0.18, 0.22), (0.03, Note.fs5, 0.16, 0.22),
                     (0.13, Note.e5, 0.24, 0.45), (0.145, Note.gs5, 0.2, 0.45), (0.16, Note.b5, 0.18, 0.45),
                     (0.22, Note.e6, 0.14, 0.5)], partials: ChainMusic.chime),
            delayed(partialTone(0.45, f: Note.e4, partials: ChainMusic.glow, gain: 0.12, attack: 0.02), by: 0.13),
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
        // Boss down: a deep falling boom (to E1) with a long rumble, then the alarm's tension
        // resolves: an E major chord in low bells rings out of the blast, E3 glow underneath.
        buffers[.bossDown] = [normalized(mix([
            noise(0.01, gain: 0.3, cutoff: 0.95, seed: 0xB055),
            tone(1.2, from: Note.b4, to: Note.e1, wave: .sine, gain: 0.5),
            noise(1.2, gain: 0.5, cutoff: 0.06, seed: 0xB056),
            strikes([(0.3, Note.e4, 0.2, 1.0), (0.32, Note.gs4, 0.17, 1.0), (0.34, Note.b4, 0.17, 1.0),
                     (0.38, Note.e5, 0.13, 1.0)], partials: ChainMusic.lowBell, attack: 0.01),
            delayed(partialTone(0.9, f: Note.e3, partials: ChainMusic.glow, gain: 0.16, attack: 0.03), by: 0.3),
        ]), peak: CueMix.bossDownPeak)]
        // Fusion: an E major triad (E4 G#4 B4) gliding up an octave over a rising whoosh, landing
        // on the same chord in bells an octave up with an E6 on top: two things becoming one.
        buffers[.fusion] = [normalized(mix([Note.e4, Note.gs4, Note.b4].map { f in
            tone(0.6, from: f, to: f * 2, wave: .sine, gain: 0.18)
        } + [
            sweptNoise(0.5, from: 0.05, to: 0.6, gain: 0.2),
            strikes([(0.45, Note.e5, 0.22, 0.6), (0.462, Note.gs5, 0.18, 0.6), (0.474, Note.b5, 0.16, 0.6),
                     (0.51, Note.e6, 0.12, 0.7)], partials: ChainMusic.chime),
            delayed(partialTone(0.6, f: Note.e4, partials: ChainMusic.glow, gain: 0.12, attack: 0.02), by: 0.45),
        ]), peak: CueMix.fusionPeak)]
        // Combo sting: a bell triad rooted on the note the chain has climbed to at that milestone
        // (home + the kill pop's lift), growing by notes per tier rather than by shrillness.
        buffers[.combo] = ChainMusic.stingIntervals.enumerated().map { tier, intervals -> AVAudioPCMBuffer in
            let root = ChainMusic.home * pow(2, ChainMusic.lift(atCombo: ChainMusic.milestones[tier]) / 12)
            let notes = intervals.map { s in (f: root * pow(2, s / 12), gain: 0.3 * (s >= 12 ? 0.6 : 1)) }
            return normalized(chimes(notes, step: tier < 2 ? 0.05 : 0.045, tail: 0.2, partials: ChainMusic.chime, lastRing: 1.6),
                              peak: ChainMusic.stingPeaks[tier])
        }
        // Heal: a warm swell of E major (E5 G#5 B5, soft attack, not struck) with an E6 sparkle
        // on top. A glow rather than a bell phrase, so it never reads as a level-up or a wave cue.
        buffers[.heal] = [normalized(mix([Note.e5, Note.gs5, Note.b5].map { f in
            partialTone(0.32, f: f, partials: ChainMusic.glow, gain: 0.12, attack: 0.04)
        } + [
            delayed(partialTone(0.24, f: Note.e6, partials: ChainMusic.chime, gain: 0.1, attack: 0.004), by: 0.05),
        ]), peak: CueMix.healPeak)]
        // UI tick: a soft B5 (the home key's fifth) with a tiny click, instead of a square blip.
        buffers[.select] = [normalized(mix([
            noise(0.003, gain: 0.15, cutoff: 0.9, seed: 0x5E1C),
            partialTone(0.045, f: 987.77, partials: [(1, 1, 0), (2, 0.2, 0.015)], gain: 0.3, attack: 0.002),
        ]), peak: 0.149)]
        // Hero text tick: E major scale steps from E5 to E6, a soft wooden "tock" (sine with a
        // quick 2nd and 4th that die in ~10 ms) and a tiny click. Short (75 ms) and quiet.
        let tickPartials: [Partial] = [(1, 1, 0), (2, 0.14, 0.012), (4, 0.07, 0.006)]
        buffers[.heroTick] = zip([0.0, 2, 4, 5, 7, 9, 11, 12].enumerated(), CueMix.heroTickPeaks).map { step, peak in
            normalized(mix([
                noise(0.0025, gain: 0.06, cutoff: 0.7, seed: 0x71C0 + UInt32(step.offset)),
                partialTone(0.075, f: Note.e5 * pow(2, step.element / 12), partials: tickPartials, gain: 0.3, attack: 0.002),
            ]), peak: peak)
        }
        // "+N ITENS": four soft clicks getting darker (cards riffled together), then the tick's
        // timbre on an E5–B5 fifth that rings a little longer. Says "and more", not "level up".
        // Card pick: every tier opens with the card snapped down (a bright click and a short
        // papery slap), then a phrase in E that grows with rarity instead of getting louder.
        let cardSnap = { (seed: UInt32) -> [AVAudioPCMBuffer] in
            [self.noise(0.004, gain: 0.22, cutoff: 0.85, seed: seed),
             self.noise(0.03, gain: 0.22, cutoff: 0.22, seed: seed ^ 0x55)]
        }
        let glass: [Partial] = [(1, 1, 0), (2.76, 0.22, 0.012), (2, 0.1, 0.03)]
        let pickBells: [(at: Double, f: Double, gain: Double, ring: Double)] = [
            (0.01, Note.e5, 0.22, 0.16), (0.04, Note.gs5, 0.19, 0.16), (0.07, Note.b5, 0.17, 0.18),
        ]
        buffers[.upgradePick] = zip([
            // Common: a wooden tock on the fifth, B5, resolving up to E6.
            cardSnap(0x9C01) + [delayed(chimes([(Note.b5, 0.26), (Note.e6, 0.2)], step: 0.045, tail: 0.09,
                                               partials: tickPartials, lastRing: 1.6, attack: 0.002), by: 0.004)],
            // Rare: a glassy E5–B5–E6 roll.
            cardSnap(0x9C02) + [delayed(chimes([(Note.e5, 0.24), (Note.b5, 0.2), (Note.e6, 0.16)], step: 0.035, tail: 0.12,
                                               partials: glass, lastRing: 1.8, attack: 0.003), by: 0.004)],
            // Legendary: an E4 glow and a quick swell under an E major bell roll up to E6.
            cardSnap(0x9C03) + [
                partialTone(0.22, f: Note.e4, partials: ChainMusic.glow, gain: 0.16, attack: 0.006),
                sweptNoise(0.14, from: 0.05, to: 0.5, gain: 0.12),
                strikes(pickBells + [(0.1, Note.e6, 0.13, 0.3)], partials: ChainMusic.chime, attack: 0.004),
            ],
            // Fusion: the legendary roll with a detuned E6 twin that shimmers and a B6 glint.
            cardSnap(0x9C04) + [
                partialTone(0.24, f: Note.e4, partials: ChainMusic.glow, gain: 0.16, attack: 0.006),
                sweptNoise(0.16, from: 0.05, to: 0.6, gain: 0.14),
                strikes(pickBells + [(0.1, Note.e6, 0.13, 0.32), (0.1, Note.e6 * 1.006, 0.09, 0.32), (0.13, Note.b6, 0.06, 0.2)],
                        partials: ChainMusic.chime, attack: 0.004),
            ],
        ], CueMix.upgradePickPeaks).map { parts, peak in normalized(mix(parts), peak: peak) }
        buffers[.heroMore] = [normalized(mix([0.9, 0.75, 0.6, 0.45].enumerated().map { k, cutoff in
            delayed(noise(0.004, gain: 0.12, cutoff: cutoff, seed: 0x3A00 + UInt32(k)), by: Double(k) * 0.022)
        } + [
            delayed(chimes([(Note.e5, 0.24), (Note.b5, 0.17)], step: 0.04, tail: 0.16, partials: tickPartials,
                           lastRing: 1.4, attack: 0.003), by: 0.075),
        ]), peak: CueMix.heroMorePeak)]
        // Game over: the home key turns minor. A iv – V – i cadence in E minor in warm low bells,
        // (E4 A4 C5) → (D#4 F#4 B4) → (E4 G4 B4), with an E3 glow and a faint E5 on the last chord.
        buffers[.gameOver] = [normalized(mix([
            strikes([(0, Note.e4, 0.2, 0.45), (0.03, Note.a4, 0.2, 0.45), (0.06, Note.c5, 0.22, 0.45),
                     (0.32, Note.ds4, 0.2, 0.45), (0.35, Note.fs4, 0.2, 0.45), (0.38, Note.b4, 0.22, 0.45),
                     (0.7, Note.e4, 0.22, 1.1), (0.73, Note.g4, 0.2, 1.1), (0.76, Note.b4, 0.2, 1.1),
                     (0.8, Note.e5, 0.08, 1.0)], partials: ChainMusic.lowBell, attack: 0.01),
            delayed(partialTone(1.1, f: Note.e3, partials: [(1, 1, 0), (2, 0.4, 0.3)], gain: 0.2, attack: 0.03), by: 0.7),
        ]), peak: CueMix.gameOverPeak)]
        // Game-over tally: the hero tick's wooden "tock", shorter, climbing E minor pentatonic.
        buffers[.tally] = zip([Note.e5, Note.g5, Note.a5, Note.b5, Note.d6, Note.e6].enumerated(), CueMix.tallyPeaks).map { step, peak in
            normalized(mix([
                noise(0.002, gain: 0.05, cutoff: 0.75, seed: 0x7A11 + UInt32(step.offset)),
                partialTone(0.05, f: step.element, partials: tickPartials, gain: 0.3, attack: 0.0015),
            ]), peak: peak)
        }
        buffers[.tallyLand] = [normalized(mix([
            noise(0.004, gain: 0.18, cutoff: 0.8, seed: 0x7A40),
            noise(0.02, gain: 0.14, cutoff: 0.25, seed: 0x7A41),
            delayed(chimes([(Note.b5, 0.22), (Note.e6, 0.2)], step: 0.03, tail: 0.14, partials: glass,
                           lastRing: 1.7, attack: 0.002), by: 0.003),
        ]), peak: CueMix.tallyLandPeak)]
        // Record stamp: a rubber-stamp thump (falling 190→85 Hz body, a click and a short slap),
        // then major bells: the minor game-over cadence answered by the home key.
        let stamp = { (seed: UInt32) -> [AVAudioPCMBuffer] in
            [self.tone(0.09, from: 190, to: 85, wave: .sine, gain: 0.35, attack: 0.002),
             self.noise(0.004, gain: 0.25, cutoff: 0.85, seed: seed),
             self.noise(0.035, gain: 0.22, cutoff: 0.3, seed: seed ^ 0x55)]
        }
        buffers[.recordStamp] = zip([
            stamp(0x5C01) + [
                partialTone(0.3, f: Note.e4, partials: ChainMusic.glow, gain: 0.12, attack: 0.01),
                strikes([(0.03, Note.e5, 0.22, 0.18), (0.06, Note.gs5, 0.19, 0.18), (0.09, Note.b5, 0.17, 0.2),
                         (0.12, Note.e6, 0.14, 0.42), (0.15, Note.b6, 0.05, 0.25)], partials: ChainMusic.chime, attack: 0.004),
            ],
            stamp(0x5C02) + [
                strikes([(0.03, Note.b5, 0.2, 0.16), (0.055, Note.e6, 0.16, 0.2), (0.08, Note.gs6, 0.1, 0.34)],
                        partials: ChainMusic.chime, attack: 0.004),
            ],
        ], CueMix.recordStampPeaks).map { parts, peak in normalized(mix(parts), peak: peak) }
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
                    // Clean kinetic tap with a faint E5→B5 lift (the old chirp, far under the thump).
                    parts += [noise(0.003, gain: 0.2, cutoff: 0.6, seed: seed ^ 0x77),
                              tone(0.03, from: Note.e5, to: Note.b5, wave: .sine, gain: 0.05)]
                case .shoulderPods:
                    // A few embers popping off the muzzle.
                    parts.append(crackles(0.05, rate: 260, seed: seed ^ 0x33, gain: 0.12))
                case .ionCrown:
                    // A tiny electric arc.
                    parts.append(arc(0.03, low: 1400, high: 2800, hop: 0.004, seed: seed ^ 0x99, gain: 0.07, edge: 0.3))
                case .reactorHalo:
                    // A short glassy ping (E6, or B5 on the second timbre).
                    parts.append(partialTone(0.06, f: first ? Note.e6 : Note.b5,
                                             partials: [(1, 1, 0.02), (2.76, 0.3, 0.008)], gain: 0.09, attack: 0.002))
                case .voidCape:
                    // A hollow B4→E4 "whoo" with a slow beat between two detuned sines.
                    parts += [tone(0.07, from: Note.b4, to: Note.e4, wave: .sine, gain: 0.14, attack: 0.012),
                              tone(0.07, from: Note.b4 * 1.007, to: Note.e4 * 1.007, wave: .sine, gain: 0.1, attack: 0.012)]
                case .plasmaOrbit:
                    // An upward octave "bloop" (E4→E5; the second timbre starts a few cents sharper).
                    let f = first ? Note.e4 : Note.b3 * 1.34
                    parts.append(tone(0.04, from: f, to: f * 2, wave: .sine, gain: 0.16, attack: 0.003))
                }
                return normalized(mix(parts), peak: LaunchMix.peaks[family][timbre])
            }
        }
    }

    /// No square wave on purpose: every cue is built from sines and soft triangles.
    private enum Wave { case sine, triangle }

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
        let period = lap ?? loop.count
        return stride(from: 0, to: loop.count, by: period).flatMap { lapStart in
            let lapEnd = min(loop.count, lapStart + period)
            return stride(from: lapStart, to: lapEnd, by: Self.sizzleChunk).map { start in
                makeBuffer(Array(loop[start..<min(lapEnd, start + Self.sizzleChunk)]))
            }
        }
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
    private let chunks: [AVAudioPCMBuffer]
    private var next = 0
    private var scheduledFrames: AVAudioFramePosition = 0
    private var running = false

    init(chunks: [AVAudioPCMBuffer]) {
        self.chunks = chunks
    }

    func feed(lead: AVAudioFramePosition) {
        guard !chunks.isEmpty else { return }
        if !running || !player.isPlaying {
            player.stop()
            player.play()
            running = true
            scheduledFrames = 0
        }
        let played = player.lastRenderTime.flatMap { player.playerTime(forNodeTime: $0) }?.sampleTime ?? 0
        // Starved (e.g. after a frame hitch): restart the count from the playhead.
        if scheduledFrames < played { scheduledFrames = played }
        while scheduledFrames - played < lead {
            let chunk = chunks[next]
            next = (next + 1) % chunks.count
            player.scheduleBuffer(chunk, completionHandler: nil)
            scheduledFrames += AVAudioFramePosition(chunk.frameLength)
        }
    }

    func stop() {
        guard running else { return }
        player.stop()
        running = false
    }
}

/// Background music, synthesized off the main thread: seamless loops of 8 bars at 140 BPM
/// (13.7 s, exactly 604 800 frames at 44.1 kHz), all on one grid so they always line up.
/// The run music is in E major over one chord cycle (Eadd9 → C#m7 → Amaj9 → Bsus4–B, two
/// bars each): `pad` (soft chord bed), `pulse` (muted pluck arpeggio on eighths), `drums`
/// (kick on 1 and 3 with a push, snare on 2 and 4, hats on the off-beat, crash and roll at
/// the turnaround) and `bass` (saw eighths with octave pops, ducked under every kick).
/// The boss cue is the parallel minor on the same bar lines: `bossPad`, `bossDrive` (pluck
/// ostinato in sixteenths over a growling, saturated bass), `bossDrums` (four on the floor,
/// sixteenth hats, crash every two bars, tom fill) and `bossFury` (bowed tremolo pedal,
/// saturated brass "braams" on a 3-3-2 and a riser into each lap). Pure math on plain arrays,
/// so it can run on any thread.
nonisolated private enum MusicSynth {
    static let bpm = 140.0
    static let beat = 60 / bpm
    static let bar = 4 * beat
    static let chordSeconds = 2 * bar
    static let loopSeconds = 4 * chordSeconds

    static func frameCount(_ sampleRate: Double) -> Int { Int((loopSeconds * sampleRate).rounded()) }

    /// MIDI voicings per chord, kept between E3 and B4 so a phone speaker plays them and they
    /// sit under the effects (hits and chimes live at E5 and up). `bass` is an octave below.
    private static let chords: [(bass: Int, pad: [Int], arp: [Int])] = [
        (40, [52, 59, 66, 68], [52, 59, 64, 66, 68, 66, 64, 59]), // Eadd9: E B F# G#
        (37, [49, 56, 59, 64], [49, 56, 61, 64, 68, 64, 61, 56]), // C#m7: C# G# B E
        (45, [57, 64, 68, 71], [57, 64, 68, 69, 71, 69, 68, 64]), // Amaj9: A E G# B
        (47, [59, 64, 66, 71], [59, 66, 71, 73, 76, 73, 71, 66]), // Bsus4: B E F# B (E falls to D# halfway)
    ]

    private static func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    /// Adds one note into a circular buffer (the tail past the loop end wraps to the start, so
    /// the loop has no seam). Sines are advanced by complex rotation, no `sin` per sample.
    private static func addNote(
        into out: inout [Float], sampleRate: Double, start: Double, hold: Double, release: Double,
        attack: Double, freq: Double, partials: [(ratio: Double, amp: Double)], detuneCents: [Double],
        gain: Double, decay: Double = 0
    ) {
        let n = out.count
        let first = Int((start * sampleRate).rounded())
        let attackN = max(1, Int(attack * sampleRate))
        let holdN = Int(hold * sampleRate)
        let total = holdN + Int(release * sampleRate)
        let releaseK = exp(-1 / (release / 4.6 * sampleRate))
        let decayK = decay > 0 ? exp(-1 / (decay * sampleRate)) : 1
        var oscs: [(c: Double, s: Double, dc: Double, ds: Double, amp: Double)] = []
        for p in partials {
            for (k, cents) in detuneCents.enumerated() {
                let w = 2 * Double.pi * freq * p.ratio * pow(2, cents / 1200) / sampleRate
                guard w < Double.pi * 0.9 else { continue }
                // Different start phases per detuned twin, so the pair beats softly from the start.
                let phase = Double(k) * 1.9 + p.ratio * 0.7
                oscs.append((cos(phase), sin(phase), cos(w), sin(w), p.amp / Double(detuneCents.count)))
            }
        }
        // One oscillator at a time over raw pointers: the same math, and quick even unoptimized.
        var note = [Double](repeating: 0, count: total)
        note.withUnsafeMutableBufferPointer { buf in
            for o in oscs {
                var c = o.c, s = o.s
                for i in 0..<total {
                    buf[i] += s * o.amp
                    let turned = c * o.dc - s * o.ds
                    s = s * o.dc + c * o.ds
                    c = turned
                }
            }
        }
        var level = 1.0
        var decayLevel = 1.0
        out.withUnsafeMutableBufferPointer { dst in
            for i in 0..<total {
                // Raised-cosine attack, flat hold, exponential release (−40 dB at `release`).
                let a = i < attackN ? 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(attackN)) : 1
                if i >= holdN { level *= releaseK }
                decayLevel *= decayK
                dst[(first + i) % n] += Float(note[i] * a * level * decayLevel * gain)
            }
        }
    }

    /// Deterministic white noise in −1…1 (an LCG with a fixed seed), so every launch builds
    /// the same loop.
    private struct Noise {
        var seed: UInt32
        mutating func next() -> Double {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Double(Int32(bitPattern: seed)) / Double(Int32.max)
        }
    }

    /// Adds `length` seconds of `sample(t)` from `start` into the circular buffer.
    private static func render(
        into out: inout [Float], sampleRate: Double, start: Double, length: Double, _ sample: (Double) -> Double
    ) {
        let n = out.count
        let first = Int((start * sampleRate).rounded())
        let total = Int(length * sampleRate)
        out.withUnsafeMutableBufferPointer { dst in
            for i in 0..<total {
                dst[(first + i) % n] += Float(sample(Double(i) / sampleRate))
            }
        }
    }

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

    /// Soft clip: `drive` pushes the note into a tanh, then the level is put back where it was,
    /// so the saturation adds bite (odd harmonics a phone speaker can play) without getting louder.
    private static func saturate(_ x: inout [Float], drive: Float) {
        normalize(&x, peak: 1)
        for i in x.indices { x[i] = tanh(x[i] * drive) }
    }

    /// Sidechain: the loop dips by `depth` under each kick and recovers in ~`recover` s, so
    /// the bass breathes around the beat instead of masking it.
    private static func duck(_ x: inout [Float], kicks: [Double], depth: Double, recover: Double, sampleRate: Double) {
        let n = x.count
        var gain = [Float](repeating: 1, count: n)
        let length = Int(recover * 4 * sampleRate)
        for k in kicks {
            let first = Int((k * sampleRate).rounded())
            for j in 0..<length {
                let g = Float(1 - depth * exp(-Double(j) / (recover * sampleRate)))
                let i = (first + j) % n
                gain[i] = min(gain[i], g)
            }
        }
        for i in x.indices { x[i] *= gain[i] }
    }

    // MARK: Drum voices

    /// Kick: a sine body diving 160 → 50 Hz, a short "knock" at 190 Hz and its octave (a
    /// phone speaker plays almost nothing under ~300 Hz, so this is the beat it hears) and a
    /// 4 ms click.
    private static func kick(into out: inout [Float], sampleRate sr: Double, at start: Double, gain: Double, seed: UInt32) {
        var phase = 0.0, lp = 0.0
        var noise = Noise(seed: seed)
        render(into: &out, sampleRate: sr, start: start, length: 0.42) { t in
            phase += 2 * Double.pi * (50 + 110 * exp(-t / 0.035)) / sr
            let body = sin(phase) * exp(-t / 0.16)
            let knock = (sin(2 * Double.pi * 190 * t) + 0.4 * sin(2 * Double.pi * 380 * t)) * exp(-t / 0.045)
            lp += 0.5 * (noise.next() - lp)
            let click = t < 0.004 ? lp * (1 - t / 0.004) : 0
            return gain * (0.8 * body + 0.6 * knock + 0.4 * click)
        }
    }

    /// Snare: bright noise (differentiated, then tamed) with a fast tail over a two-mode drum
    /// body at `body` Hz.
    private static func snare(
        into out: inout [Float], sampleRate sr: Double, at start: Double, gain: Double, seed: UInt32, body: Double = 185
    ) {
        var noise = Noise(seed: seed)
        var previous = 0.0, lp = 0.0
        render(into: &out, sampleRate: sr, start: start, length: 0.32) { t in
            let white = noise.next()
            let bright = white - previous
            previous = white
            lp += 0.45 * (bright - lp)
            let rattle = lp * exp(-t / 0.075)
            let shell = (sin(2 * Double.pi * body * t) + 0.5 * sin(2 * Double.pi * body * 1.78 * t)) * exp(-t / 0.05)
            return gain * min(1, t / 0.001) * (0.9 * rattle + 0.45 * shell)
        }
    }

    /// Hi-hat: second-difference noise (all sizzle, no body) with a `decay` tail.
    private static func hat(into out: inout [Float], sampleRate sr: Double, at start: Double, gain: Double, decay: Double, seed: UInt32) {
        var noise = Noise(seed: seed)
        var p1 = 0.0, p2 = 0.0
        render(into: &out, sampleRate: sr, start: start, length: decay * 5) { t in
            let white = noise.next()
            let edge = white - 2 * p1 + p2
            p2 = p1
            p1 = white
            return gain * 0.5 * edge * exp(-t / decay) * min(1, t / 0.0005)
        }
    }

    /// Crash: a long, washy burst of bright noise.
    private static func crash(into out: inout [Float], sampleRate sr: Double, at start: Double, gain: Double, seed: UInt32) {
        var noise = Noise(seed: seed)
        var previous = 0.0, lp = 0.0
        render(into: &out, sampleRate: sr, start: start, length: 2.2) { t in
            let white = noise.next()
            let bright = white - previous
            previous = white
            lp += 0.6 * (bright - lp)
            return gain * lp * exp(-t / 0.55) * min(1, t / 0.002)
        }
    }

    /// Tom: a sine that sags 25% from `f` with its octave knock, for fills.
    private static func tom(into out: inout [Float], sampleRate sr: Double, at start: Double, f: Double, gain: Double) {
        var phase = 0.0
        render(into: &out, sampleRate: sr, start: start, length: 0.36) { t in
            phase += 2 * Double.pi * f * (0.75 + 0.25 * exp(-t / 0.06)) / sr
            return gain * (sin(phase) + 0.35 * sin(2 * phase)) * exp(-t / 0.13)
        }
    }

    // MARK: Run music (E major)

    static func pad(sampleRate: Double, peak: Float) -> [Float] {
        var out = [Float](repeating: 0, count: frameCount(sampleRate))
        // Soft, slightly reedy tone: a fundamental with a few weak harmonics, two twins ±5 cents.
        let tone: [(ratio: Double, amp: Double)] = [(1, 1), (2, 0.22), (3, 0.08), (4, 0.035)]
        for (c, chord) in chords.enumerated() {
            let t0 = Double(c) * chordSeconds
            for (k, note) in chord.pad.enumerated() {
                // Bsus4: the E (4th) leans into D# for the second half of the chord.
                if c == 3 && note == 64 {
                    addNote(into: &out, sampleRate: sampleRate, start: t0 + 0.05 * Double(k), hold: chordSeconds / 2,
                            release: 0.8, attack: 0.8, freq: hz(64), partials: tone, detuneCents: [-5, 5], gain: 0.2)
                    addNote(into: &out, sampleRate: sampleRate, start: t0 + chordSeconds / 2, hold: chordSeconds / 2,
                            release: 1.5, attack: 0.5, freq: hz(63), partials: tone, detuneCents: [-5, 5], gain: 0.2)
                    continue
                }
                // A little strum (50 ms per voice) so the chord blooms instead of switching on.
                addNote(into: &out, sampleRate: sampleRate, start: t0 + 0.05 * Double(k), hold: chordSeconds - 0.05 * Double(k),
                        release: 1.5, attack: 1.0, freq: hz(Double(note)), partials: tone, detuneCents: [-5, 5], gain: 0.2)
            }
            // Root an octave under: warm sine with a 2nd harmonic for small speakers.
            addNote(into: &out, sampleRate: sampleRate, start: t0, hold: chordSeconds, release: 1.0, attack: 0.4,
                    freq: hz(Double(chord.bass + 12)), partials: [(1, 1), (2, 0.35), (3, 0.1)], detuneCents: [0], gain: 0.26)
        }
        lowPass(&out, cutoff: 1800, sampleRate: sampleRate)
        // Slow swell, one breath every two chords: the bed moves without a beat.
        for i in out.indices {
            let t = Double(i) / sampleRate
            out[i] *= Float(0.85 + 0.15 * cos(2 * Double.pi * t / (2 * chordSeconds)))
        }
        normalize(&out, peak: peak)
        return out
    }

    static func pulse(sampleRate: Double, peak: Float) -> [Float] {
        var out = [Float](repeating: 0, count: frameCount(sampleRate))
        let step = beat / 2
        let pluck: [(ratio: Double, amp: Double)] = [(1, 1), (2, 0.35), (3, 0.15), (5, 0.04)]
        for (c, chord) in chords.enumerated() {
            let t0 = Double(c) * chordSeconds
            for s in 0..<16 {
                var midi = chord.arp[s % chord.arp.count]
                if c == 3 && s >= 8 && midi == 76 { midi = 75 }
                let accent = s % 8 == 0 ? 1.0 : (s % 2 == 0 ? 0.8 : 0.6)
                addNote(into: &out, sampleRate: sampleRate, start: t0 + Double(s) * step, hold: 0.02, release: 0.26,
                        attack: 0.003, freq: hz(Double(midi)), partials: pluck, detuneCents: [0], gain: 0.22 * accent, decay: 0.1)
            }
        }
        lowPass(&out, cutoff: 2800, sampleRate: sampleRate)
        normalize(&out, peak: peak)
        return out
    }

    /// Kick times of the run groove: 1 and 3 of every bar, plus a push on the "and" of 3 in
    /// every second bar, over `laps` laps. The bass ducks under exactly these.
    private static func runKicks(laps: Int = 1) -> [Double] {
        (0..<(8 * laps)).flatMap { b -> [Double] in
            let t0 = Double(b) * bar
            let eighths: [Double] = b % 2 == 1 ? [0, 4, 5] : [0, 4]
            return eighths.map { t0 + $0 * beat / 2 }
        }
    }

    /// Laps in the varied loops (`drums`, `bass`, `bossDrums`): they run two 8-bar laps (27.4 s)
    /// over the one-lap loops, so the groove turns differently every other lap. Chunked lap by
    /// lap (`chunked(_:lap:)`), so every loop keeps the same chunk boundaries and stays in step.
    static let variedLaps = 2

    /// Run drums over two laps. Lap A: kick on 1 and 3, snare on 2 and 4, off-beat hats, a
    /// crash on the downbeat and a snare roll into the next lap. Lap B turns the groove: ghost
    /// snares before beat 3 in its 2nd and 4th bars, sixteenth hats with an open hat on the
    /// "and" of 4 in its second half, and a two-beat snare-and-tom fill instead of the roll.
    static func drums(sampleRate sr: Double, peak: Float) -> [Float] {
        var out = [Float](repeating: 0, count: variedLaps * frameCount(sr))
        var seed: UInt32 = 0xD100
        func nextSeed() -> UInt32 { seed &+= 0x9E37; return seed }
        let eighth = beat / 2, sixteenth = beat / 4
        for (k, t) in runKicks(laps: variedLaps).enumerated() {
            let downbeat = (t / bar).rounded() == t / bar
            kick(into: &out, sampleRate: sr, at: t, gain: downbeat ? 1 : 0.85, seed: nextSeed() &+ UInt32(k))
        }
        for lap in 0..<variedLaps {
            let lapStart = Double(lap) * loopSeconds
            let turned = lap % 2 == 1
            for b in 0..<8 {
                let t0 = lapStart + Double(b) * bar
                // Snare on 2 and 4 (the last bar's 4 becomes the roll or the fill).
                snare(into: &out, sampleRate: sr, at: t0 + 2 * eighth, gain: 0.8, seed: nextSeed())
                if b != 7 { snare(into: &out, sampleRate: sr, at: t0 + 6 * eighth, gain: 0.8, seed: nextSeed()) }
                if turned && b % 2 == 1 && b != 7 {
                    snare(into: &out, sampleRate: sr, at: t0 + 7 * sixteenth, gain: 0.28, seed: nextSeed())
                }
                if turned && b >= 4 {
                    // Sixteenth hats, the off-beat eighth accented, an open hat on the "and" of 4.
                    for s in 0..<16 {
                        if b == 7 && s >= 8 { break }
                        let open = s == 14 && b != 7
                        let gain = open ? 0.42 : (s % 4 == 2 ? 0.5 : (s % 2 == 1 ? 0.16 : 0.26))
                        hat(into: &out, sampleRate: sr, at: t0 + Double(s) * sixteenth, gain: gain,
                            decay: open ? 0.13 : (s % 4 == 2 ? 0.04 : 0.016), seed: nextSeed())
                    }
                } else {
                    // Hats: open-ish on the off-beat, a ghost on the beat.
                    for e in 0..<8 {
                        let off = e % 2 == 1
                        hat(into: &out, sampleRate: sr, at: t0 + Double(e) * eighth, gain: off ? 0.55 : 0.2,
                            decay: off ? 0.045 : 0.018, seed: nextSeed())
                    }
                }
            }
            crash(into: &out, sampleRate: sr, at: lapStart, gain: turned ? 0.42 : 0.5, seed: nextSeed())
            let lastBar = lapStart + 7 * bar
            if turned {
                // Fill over beats 3 and 4: two snares, then toms falling high → floor, and a
                // flammed snare on the last sixteenth into the crash.
                let fill: [(s: Int, tom: Double?, gain: Double)] = [
                    (8, nil, 0.62), (9, nil, 0.34), (10, 220, 0.62), (11, 220, 0.45),
                    (12, 175, 0.68), (13, 175, 0.5), (14, 140, 0.78),
                ]
                for hit in fill {
                    let at = lastBar + Double(hit.s) * sixteenth
                    if let f = hit.tom {
                        tom(into: &out, sampleRate: sr, at: at, f: f, gain: hit.gain)
                    } else {
                        snare(into: &out, sampleRate: sr, at: at, gain: hit.gain, seed: nextSeed())
                    }
                }
                snare(into: &out, sampleRate: sr, at: lastBar + 15 * sixteenth - 0.012, gain: 0.35, seed: nextSeed())
                snare(into: &out, sampleRate: sr, at: lastBar + 15 * sixteenth, gain: 0.9, seed: nextSeed())
            } else {
                // Roll into the next lap: four rising snare sixteenths on the last beat.
                for k in 0..<4 {
                    snare(into: &out, sampleRate: sr, at: lastBar + 3 * beat + Double(k) * sixteenth,
                          gain: 0.4 + 0.15 * Double(k), seed: nextSeed())
                }
            }
        }
        lowPass(&out, cutoff: 12000, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// Run bass over two laps: saw eighths on the chord root, ducked under every kick. Lap A pops
    /// the octave on the "and" of 2 and of 4; lap B pops on the "and" of 2 and on 4 (a pushed
    /// feel) and walks into each next chord from a step away (D, G#, A#, D#).
    static func bass(sampleRate sr: Double, peak: Float) -> [Float] {
        var out = [Float](repeating: 0, count: variedLaps * frameCount(sr))
        let eighth = beat / 2
        // Saw (1/n partials up to the 12th): its harmonics carry the line on a phone speaker.
        let saw: [(ratio: Double, amp: Double)] = (1...12).map { (Double($0), 1 / Double($0)) }
        let approach = [38, 44, 46, 39]
        for lap in 0..<variedLaps {
            let turned = lap % 2 == 1
            for (c, chord) in chords.enumerated() {
                for e in 0..<16 {
                    let pop = turned ? (e % 8 == 3 || e % 8 == 6) : (e % 8 == 3 || e % 8 == 7)
                    var midi = chord.bass + (pop ? 12 : 0)
                    if turned && e == 15 { midi = approach[c] }
                    addNote(into: &out, sampleRate: sr,
                            start: Double(lap) * loopSeconds + Double(c) * chordSeconds + Double(e) * eighth,
                            hold: eighth * 0.55, release: 0.07, attack: 0.004, freq: hz(Double(midi)),
                            partials: saw, detuneCents: [-6, 6], gain: pop ? 0.75 : 1, decay: 0.25)
                }
            }
        }
        lowPass(&out, cutoff: 1100, sampleRate: sr)
        duck(&out, kicks: runKicks(laps: variedLaps), depth: 0.55, recover: 0.08, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    // MARK: Boss cue (E minor)

    /// The boss cycle, the parallel minor on the same grid: Em9 → Cmaj7 → Am7 → B7. The bass
    /// walks E → C → A → B and the B7's D# pulls back to E each lap. `pedal` is the fury
    /// layer's tremolo note: B4, B4, C5 (rubbing against the B before it), D#5 (leading tone).
    private static let bossChords: [(bass: Int, pad: [Int], pedal: Int)] = [
        (40, [52, 55, 59, 66], 71), // Em9: E G B F#
        (36, [48, 55, 59, 64], 71), // Cmaj7: C G B E
        (45, [57, 60, 64, 67], 72), // Am7: A C E G
        (47, [59, 63, 66, 69], 75), // B7: B D# F# A
    ]

    /// Boss bed: darker and quicker to bloom than the run bed (reedier tone, ±7 cent twins,
    /// filtered lower) and throbbing into every bar's downbeat.
    static func bossPad(sampleRate: Double, peak: Float) -> [Float] {
        var out = [Float](repeating: 0, count: frameCount(sampleRate))
        let tone: [(ratio: Double, amp: Double)] = [(1, 1), (2, 0.3), (3, 0.14), (4, 0.05), (5, 0.03)]
        for (c, chord) in bossChords.enumerated() {
            let t0 = Double(c) * chordSeconds
            for (k, note) in chord.pad.enumerated() {
                addNote(into: &out, sampleRate: sampleRate, start: t0 + 0.03 * Double(k), hold: chordSeconds - 0.03 * Double(k),
                        release: 1.0, attack: 0.4, freq: hz(Double(note)), partials: tone, detuneCents: [-7, 7], gain: 0.2)
            }
            addNote(into: &out, sampleRate: sampleRate, start: t0, hold: chordSeconds, release: 0.7, attack: 0.2,
                    freq: hz(Double(chord.bass + 12)), partials: [(1, 1), (2, 0.4), (3, 0.15)], detuneCents: [0], gain: 0.3)
        }
        lowPass(&out, cutoff: 1400, sampleRate: sampleRate)
        for i in out.indices {
            let t = Double(i) / sampleRate
            out[i] *= Float(0.8 + 0.2 * cos(2 * Double.pi * t / bar))
        }
        normalize(&out, peak: peak)
        return out
    }

    /// Kick times of the boss groove: four on the floor, a sixteenth pickup before the next
    /// bar, and two more pushes in every second bar (the last bar's pickup gives way to the fill).
    private static var bossKicks: [Double] {
        (0..<8).flatMap { b -> [Double] in
            var sixteenths: [Double] = [0, 4, 8, 12]
            if b != 7 { sixteenths.append(14) }
            if b % 2 == 1 { sixteenths += [7, 10] }
            return sixteenths.map { Double(b) * bar + $0 * beat / 4 }
        }
    }

    /// Boss drive: a palm-muted pluck ostinato on sixteenths on the chord root, accented 3-3-2
    /// with an octave pop and a fifth (the last bar walks down B → F# → D# into the next
    /// lap's E), over a growling bass: detuned saw eighths pushed into a soft clip and ducked
    /// under the kicks.
    static func bossDrive(sampleRate sr: Double, peak: Float) -> [Float] {
        let count = frameCount(sr)
        var pluckLine = [Float](repeating: 0, count: count)
        let step = beat / 4
        let pluck: [(ratio: Double, amp: Double)] = [(1, 1), (2, 0.45), (3, 0.2), (4, 0.08)]
        for (c, chord) in bossChords.enumerated() {
            let t0 = Double(c) * chordSeconds
            let root = chord.bass + 12
            for s in 0..<32 {
                let inGroup = s % 8
                let accent = inGroup == 0 || inGroup == 3 || inGroup == 6
                var midi = inGroup == 6 ? root + 12 : root
                if s % 16 == 14 { midi = root + 7 }
                if c == 3 && s == 28 { midi = root - 5 }
                if c == 3 && s == 30 { midi = root - 8 }
                let gain = 0.2 * (s % 16 == 0 ? 1.0 : (accent ? 0.85 : 0.45))
                addNote(into: &pluckLine, sampleRate: sr, start: t0 + Double(s) * step, hold: 0.01, release: 0.12,
                        attack: 0.003, freq: hz(Double(midi)), partials: pluck, detuneCents: [0], gain: gain,
                        decay: accent ? 0.06 : 0.035)
            }
        }
        lowPass(&pluckLine, cutoff: 2600, sampleRate: sr)
        var growl = [Float](repeating: 0, count: count)
        let saw: [(ratio: Double, amp: Double)] = (1...10).map { (Double($0), 1 / Double($0)) }
        for (c, chord) in bossChords.enumerated() {
            for e in 0..<16 {
                let pop = e % 8 == 7
                addNote(into: &growl, sampleRate: sr, start: Double(c) * chordSeconds + Double(e) * beat / 2,
                        hold: beat / 2 * 0.7, release: 0.06, attack: 0.004, freq: hz(Double(chord.bass + (pop ? 12 : 0))),
                        partials: saw, detuneCents: [-10, 10], gain: 1, decay: 0.3)
            }
        }
        saturate(&growl, drive: 3)
        lowPass(&growl, cutoff: 1500, sampleRate: sr)
        duck(&growl, kicks: bossKicks, depth: 0.5, recover: 0.07, sampleRate: sr)
        normalize(&pluckLine, peak: 0.75)
        normalize(&growl, peak: 1)
        var out = growl
        for i in out.indices { out[i] += pluckLine[i] }
        normalize(&out, peak: peak)
        return out
    }

    /// Boss drums over two laps: four on the floor, a heavy backbeat, sixteenth hats and a crash
    /// every two bars. Lap A falls into the next lap on a tom fill; lap B opens the off-beat hats
    /// in its last four bars and climbs a snare roll over the whole last bar instead.
    static func bossDrums(sampleRate sr: Double, peak: Float) -> [Float] {
        var out = [Float](repeating: 0, count: variedLaps * frameCount(sr))
        var seed: UInt32 = 0xB055
        func nextSeed() -> UInt32 { seed &+= 0x9E37; return seed }
        let sixteenth = beat / 4
        for lap in 0..<variedLaps {
            let lapStart = Double(lap) * loopSeconds
            let turned = lap % 2 == 1
            for t in bossKicks {
                let onBeat = (t / beat).rounded() == t / beat
                kick(into: &out, sampleRate: sr, at: lapStart + t, gain: onBeat ? 1 : 0.75, seed: nextSeed())
            }
            for b in 0..<8 {
                let t0 = lapStart + Double(b) * bar
                let rolling = turned && b == 7
                // Heavy backbeat, lower body than the run snare.
                snare(into: &out, sampleRate: sr, at: t0 + 4 * sixteenth, gain: 0.9, seed: nextSeed(), body: 165)
                if b != 7 { snare(into: &out, sampleRate: sr, at: t0 + 12 * sixteenth, gain: 0.9, seed: nextSeed(), body: 165) }
                // Sixteenth hats, accented on the off-beat eighth (opened up in lap B's last bars).
                let openUp = turned && b >= 4
                for s in 0..<16 {
                    if rolling && s >= 8 { break }
                    let gain = s % 4 == 2 ? (openUp ? 0.42 : 0.5) : (s % 2 == 1 ? 0.2 : 0.3)
                    hat(into: &out, sampleRate: sr, at: t0 + Double(s) * sixteenth, gain: gain,
                        decay: s % 4 == 2 ? (openUp ? 0.085 : 0.035) : 0.016, seed: nextSeed())
                }
                if b % 2 == 0 { crash(into: &out, sampleRate: sr, at: t0, gain: 0.45, seed: nextSeed()) }
            }
            let lastBar = lapStart + 7 * bar
            if turned {
                // Snare roll over the last bar's back half: sixteenths swelling, the last two doubled.
                for k in 0..<8 {
                    let at = lastBar + Double(8 + k) * sixteenth
                    snare(into: &out, sampleRate: sr, at: at, gain: 0.32 + 0.085 * Double(k), seed: nextSeed(), body: 165)
                    if k >= 6 {
                        snare(into: &out, sampleRate: sr, at: at + sixteenth / 2, gain: 0.3 + 0.1 * Double(k - 6),
                              seed: nextSeed(), body: 165)
                    }
                }
            } else {
                // Tom fill down into the next lap.
                for (k, f) in [190.0, 160, 135, 110].enumerated() {
                    tom(into: &out, sampleRate: sr, at: lastBar + Double(12 + k) * sixteenth, f: f, gain: 0.7 + 0.1 * Double(k))
                }
            }
        }
        lowPass(&out, cutoff: 12000, sampleRate: sr)
        normalize(&out, peak: peak)
        return out
    }

    /// Boss fury (enraged phases only): a bowed tremolo pedal on the sixteenth grid, brass
    /// "braams" (root, octave and fifth, saturated) on the 3-3-2 of every bar, and a riser
    /// (noise opening up and a tone gliding an octave up) over the last two bars, cut on the
    /// downbeat where the drums crash.
    static func bossFury(sampleRate sr: Double, peak: Float) -> [Float] {
        let count = frameCount(sr)
        var pedal = [Float](repeating: 0, count: count)
        let bow: [(ratio: Double, amp: Double)] = [(1, 1), (2, 0.35), (3, 0.18), (4, 0.06)]
        for (c, chord) in bossChords.enumerated() {
            let t0 = Double(c) * chordSeconds
            addNote(into: &pedal, sampleRate: sr, start: t0, hold: chordSeconds, release: 0.4, attack: 0.12,
                    freq: hz(Double(chord.pedal)), partials: bow, detuneCents: [-4, 4], gain: 0.2)
            addNote(into: &pedal, sampleRate: sr, start: t0, hold: chordSeconds, release: 0.4, attack: 0.12,
                    freq: hz(Double(chord.pedal - 12)), partials: bow, detuneCents: [0], gain: 0.1)
        }
        lowPass(&pedal, cutoff: 2500, sampleRate: sr)
        // Tremolo: one swell per sixteenth, peaking 20 ms after it (whole cycles per loop).
        let sixteenth = beat / 4
        for i in pedal.indices {
            let t = Double(i) / sr
            let swell = 0.5 + 0.5 * cos(2 * Double.pi * (t - 0.02) / sixteenth)
            pedal[i] *= Float(0.25 + 0.75 * swell * swell)
        }

        var braams = [Float](repeating: 0, count: count)
        let brass: [(ratio: Double, amp: Double)] = (1...10).map { (Double($0), 1 / Double($0)) }
        for (c, chord) in bossChords.enumerated() {
            for barInChord in 0..<2 {
                let t0 = Double(c) * chordSeconds + Double(barInChord) * bar
                for (e, length) in [(0, 3), (3, 3), (6, 2)] {
                    let first = e == 0
                    for (k, midi) in [chord.bass, chord.bass + 12, chord.bass + 19].enumerated() {
                        addNote(into: &braams, sampleRate: sr, start: t0 + Double(e) * beat / 2,
                                hold: Double(length) * beat / 2 * 0.6, release: 0.12, attack: 0.012,
                                freq: hz(Double(midi)), partials: brass, detuneCents: [-8, 8],
                                gain: (first ? 1 : 0.8) * (k == 0 ? 1 : 0.7), decay: 0.35)
                    }
                }
            }
        }
        saturate(&braams, drive: 2.5)
        lowPass(&braams, cutoff: 1700, sampleRate: sr)

        var riser = [Float](repeating: 0, count: count)
        let riseStart = loopSeconds - chordSeconds
        var noise = Noise(seed: 0x815E)
        var previous = 0.0, lp = 0.0, phase = 0.0
        render(into: &riser, sampleRate: sr, start: riseStart, length: chordSeconds) { t in
            let x = t / chordSeconds
            let white = noise.next()
            let bright = white - previous
            previous = white
            // The filter opens from ~300 Hz to ~6 kHz as it climbs.
            let cutoff = 300 * pow(20, x)
            lp += (1 - exp(-2 * Double.pi * cutoff / sr)) * (bright - lp)
            phase += 2 * Double.pi * hz(59 + 12 * x * x) / sr
            let level = x * x * min(1, (chordSeconds - t) / 0.004)
            return level * (lp * 2.5 + 0.35 * sin(phase))
        }

        normalize(&pedal, peak: 0.6)
        normalize(&braams, peak: 1)
        normalize(&riser, peak: 0.55)
        var out = pedal
        for i in out.indices { out[i] += braams[i] + riser[i] }
        normalize(&out, peak: peak)
        return out
    }
}
