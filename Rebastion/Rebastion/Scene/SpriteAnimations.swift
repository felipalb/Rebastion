import SpriteKit
import UIKit

/// Frame textures for every character action (`<base>_<Action>_01…04` in the asset catalog).
/// Source frames are 512 px; each set is downsampled once to the size it is drawn at, which keeps
/// memory sane, and the cache can be warmed up a few frames at a time so no spawn ever hitches.
@MainActor
enum SpriteAnimations {
    static let frameCount = 4

    private static var cache: [String: [SKTexture]] = [:]
    private static var warmUpQueue: [(base: String, action: String)] = []
    #if DEBUG
    /// Clips held in the cache (the frame probe's memory line).
    static var debugCachedClips: Int { cache.count }
    #endif

    nonisolated static let enemyActions = ["Idle", "Move", "Dash", "Dodge", "Attack", "Hit"]
    nonisolated static let heroActions = ["Idle", "DashLeft", "DashRight", "Shoot", "Hit", "Surprised", "Dust", "MoveDust"]
    nonisolated static let groundActions = ["Idle", "Break", "Debris"]

    static func frames(_ base: String, _ action: String) -> [SKTexture] {
        let key = "\(base)_\(action)"
        if let cached = cache[key] { return cached }
        let pixels = pixelSize(for: base)
        let textures = (1...frameCount).map { index -> SKTexture in
            let name = "\(key)_0\(index)"
            guard let image = UIImage(named: name) else { return SKTexture(imageNamed: name) }
            return SKTexture(image: downsample(image, to: pixels))
        }
        cache[key] = textures
        return textures
    }

    /// Projectile frames (`<art>_01…04`, `Projectiles` in the asset catalog). Shots are drawn
    /// small, so their 256 px sources are cut down hard.
    static func projectileFrames(_ art: String) -> [SKTexture] {
        if let cached = cache[art] { return cached }
        let textures = (1...frameCount).map { index -> SKTexture in
            let name = "\(art)_0\(index)"
            guard let image = UIImage(named: name) else { return SKTexture(imageNamed: name) }
            return SKTexture(image: downsample(image, to: projectilePixels(art)))
        }
        cache[art] = textures
        return textures
    }

    /// Queue a projectile so `warmUp()` decodes it before its first shot.
    static func enqueueProjectile(_ art: String) {
        if cache[art] == nil, !warmUpQueue.contains(where: { $0.base == art && $0.action.isEmpty }) {
            warmUpQueue.append((art, ""))
        }
    }

    /// Queue every action of a character so `warmUp()` can decode it in the background of normal frames.
    static func enqueue(_ base: String, actions: [String] = enemyActions) {
        for action in actions where cache["\(base)_\(action)"] == nil {
            if !warmUpQueue.contains(where: { $0.base == base && $0.action == action }) {
                warmUpQueue.append((base, action))
            }
        }
    }

    /// The Hydra's split form: the split frames and the three snakes.
    static func enqueueHydra() {
        enqueue("SpriteBossHydra", actions: ["Split"])
        for side in ["Left", "Center", "Right"] {
            enqueue("SpriteBossHydraSnake\(side)", actions: ["Idle", "Move", "Dash", "Attack", "Hit"])
        }
    }

    /// The full-fury transformation and the evolved form's clips (and the Seraph's sword).
    static func enqueueFinale(_ variant: BossVariant) {
        let base = variant.animationBase
        switch variant {
        case .mecha:
            enqueue(base, actions: ["Transform", "EvolvedIdle", "EvolvedMove", "EvolvedDash", "EvolvedHit", "TurretSpin", "TurretAttack"])
        case .seraph:
            enqueue(base, actions: ["Transform", "EvolvedIdle", "EvolvedMove", "NoSwordsIdle", "SummonSwords",
                                    "ThrowSword1", "ThrowSword2", "ThrowSword3", "ThrowSword4"])
            enqueueProjectile(BulletKind.sword.art)
        case .void, .hydra:
            break
        }
    }

    /// Queued actions being decoded off the main thread right now (at most `maxWarming`).
    private static var warming = 0
    private static let maxWarming = 3

    /// Call once per frame: hands the next queued action to a background task (up to
    /// `maxWarming` at once), which decodes and downsamples its frames; the textures are made
    /// back on the main thread.
    /// Decoding here on the main thread cost ~20–25 ms a frame, a dozen frames in a row when a
    /// boss wave opened. A clip asked for before its turn still decodes on the spot (`frames`).
    static func warmUp() {
        guard warming < maxWarming, !warmUpQueue.isEmpty else { return }
        let next = warmUpQueue.removeFirst()
        let key = next.action.isEmpty ? next.base : "\(next.base)_\(next.action)"
        guard cache[key] == nil else { return }
        let pixels = next.action.isEmpty ? projectilePixels(next.base) : pixelSize(for: next.base)
        let names = (1...frameCount).map { "\(key)_0\($0)" }
        warming += 1
        Task.detached(priority: .utility) {
            let images = names.map { name in UIImage(named: name).map { downsample($0, to: pixels) } }
            await MainActor.run {
                warming -= 1
                guard cache[key] == nil else { return }
                let textures = zip(names, images).map { name, image in
                    image.map { SKTexture(image: $0) } ?? SKTexture(imageNamed: name)
                }
                cache[key] = textures
                // Ready for the GPU now, not on the clip's first frame on screen (the evolved
                // Seraph's first frames stalled the render ~50 ms right after FÚRIA TOTAL).
                SKTexture.preload(textures) {}
            }
        }
    }

    /// Bosses are big; only the one currently in play is kept around.
    static func evictBosses(except base: String) {
        // A boss may own extra bases (the Hydra's snakes are "SpriteBossHydraSnake…"); the void
        // boss's bare "SpriteBoss" would match every boss, so it only keeps its own keys.
        for key in cache.keys where key.hasPrefix("SpriteBoss") && !key.hasPrefix(base + "_")
            && (base == "SpriteBoss" || !key.hasPrefix(base)) {
            cache[key] = nil
        }
    }

    private static func pixelSize(for base: String) -> Int {
        if base.hasPrefix("SpriteBossHydraSnake") { return 320 }
        if base.hasPrefix("SpriteBoss") { return 400 }
        if base == "SpriteHero" { return 288 }
        if base == "SpriteTank" { return 320 }
        return 256
    }

    /// Shots are drawn small; boss props (the Seraph's swords) much bigger than ordinary shots.
    private static func projectilePixels(_ art: String) -> Int {
        art.hasPrefix("SpriteBoss") ? 256 : 128
    }

    /// Thread-safe (UIGraphicsImageRenderer), so the warm-up runs it off the main thread.
    private nonisolated static func downsample(_ image: UIImage, to pixels: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: pixels, height: pixels)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// Plays frame sequences on a sprite. Time is pushed in from outside so hit-stop, freeze and
/// slow effects can scale or stop it. Frames cut hard, like hand-drawn animation: a clip switch
/// or a frame step never leaves a second, fading copy of the art on screen (player feedback
/// 2026-12-21 #2 (c): "the sprite looks doubled"). The weight comes from the body's motion.
@MainActor
final class FrameAnimator {
    enum Playback {
        /// Repeats the sequence.
        case loop
        /// Plays once and then reports `isFinished`, staying on the last frame.
        case once
    }

    let sprite: SKSpriteNode
    /// Extra sprites (e.g. the white hit-flash overlay) that must always show the same frame.
    var followers: [SKSpriteNode] = []

    private(set) var clip = ""
    private(set) var playback: Playback = .loop
    private(set) var isFinished = false
    private var frames: [SKTexture] = []
    private var sequence: [Int] = []
    private var fps = 10.0
    private var time = 0.0
    private var shownFrame = -1

    init(sprite: SKSpriteNode) {
        self.sprite = sprite
    }

    /// Index into the current sequence.
    var step: Int { min(sequence.count - 1, Int(time * fps)) }
    /// Texture index currently shown (follows `sequence`), -1 before the first frame.
    var frame: Int { shownFrame }
    /// Seconds since the clip started.
    var elapsed: Double { time }

    func play(_ clip: String, frames: [SKTexture], sequence: [Int]? = nil, fps: Double, playback: Playback, restart: Bool = true) {
        if !restart, clip == self.clip {
            self.fps = fps
            return
        }
        self.clip = clip
        self.frames = frames
        self.sequence = sequence ?? Array(frames.indices)
        self.fps = fps
        self.playback = playback
        time = 0
        isFinished = false
        shownFrame = -1
        apply()
    }

    func setRate(fps: Double) {
        // Keep the current frame when the speed changes mid-loop.
        let position = time * self.fps
        self.fps = max(0.01, fps)
        time = position / self.fps
    }

    func update(_ dt: Double) {
        guard !sequence.isEmpty else { return }
        time += dt
        let duration = Double(sequence.count) / fps
        if time >= duration {
            switch playback {
            case .loop:
                time = time.truncatingRemainder(dividingBy: duration)
            case .once:
                time = duration
                isFinished = true
            }
        }
        apply()
    }

    private func apply() {
        guard !sequence.isEmpty else { return }
        let frame = sequence[min(sequence.count - 1, Int(time * fps))]
        guard frame != shownFrame, frames.indices.contains(frame) else { return }
        shownFrame = frame
        sprite.texture = frames[frame]
        for follower in followers {
            follower.texture = frames[frame]
        }
    }
}
