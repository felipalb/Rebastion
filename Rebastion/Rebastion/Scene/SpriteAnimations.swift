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
                cache[key] = zip(names, images).map { name, image in
                    image.map { SKTexture(image: $0) } ?? SKTexture(imageNamed: name)
                }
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
/// slow effects can scale or stop it. Switching clips can cross-fade through a ghost of the old frame.
///
/// The ghost is a child of the sprite, so it would inherit any mirroring applied after the switch
/// (a left-facing frame flipping into a right-facing one would show its ghost mirrored too). It
/// remembers the sprite's horizontal scale at the moment of the switch and cancels later changes,
/// so the old frame keeps its orientation while it dissolves into the new one.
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
    /// In-betweens: on every frame step inside a clip, the old frame dissolves into the new one
    /// over this fraction of a frame (0 = hard cuts), capped at `Volume.blendMax` seconds.
    var blend = 0.0
    /// Seconds left (and total) of the running in-between dissolve.
    private var inbetween = 0.0
    private var inbetweenLength = 0.0

    private(set) var clip = ""
    private(set) var playback: Playback = .loop
    private(set) var isFinished = false
    private var frames: [SKTexture] = []
    private var sequence: [Int] = []
    private var fps = 10.0
    private var time = 0.0
    private var shownFrame = -1
    private let ghost = SKSpriteNode()
    /// The sprite's `xScale` when the ghost was captured.
    private var ghostXScale: CGFloat = 1

    init(sprite: SKSpriteNode) {
        self.sprite = sprite
        ghost.anchorPoint = sprite.anchorPoint
        ghost.size = sprite.size
        ghost.alpha = 0
        ghost.zPosition = 0.05
        sprite.addChild(ghost)
    }

    /// Index into the current sequence.
    var step: Int { min(sequence.count - 1, Int(time * fps)) }
    /// Texture index currently shown (follows `sequence`), -1 before the first frame.
    var frame: Int { shownFrame }
    /// Seconds since the clip started.
    var elapsed: Double { time }

    func play(_ clip: String, frames: [SKTexture], sequence: [Int]? = nil, fps: Double, playback: Playback, fade: Double = 0, restart: Bool = true) {
        if !restart, clip == self.clip {
            self.fps = fps
            return
        }
        inbetween = 0
        if fade > 0 { crossfade(fade) } else if !ghost.hasActions() { ghost.alpha = 0 }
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

    /// Leaves a ghost of the frame on screen right now and dissolves it over `duration`. Call it
    /// before mirroring the sprite (or swapping its frames) so the change blends instead of popping.
    func crossfade(_ duration: Double) {
        guard duration > 0, let texture = sprite.texture else { return }
        // A ghost still fading out is a better "before" image than the half-formed new frame.
        if ghost.alpha > 0.5, ghost.hasActions() { return }
        ghost.texture = texture
        ghost.size = sprite.size
        ghost.color = sprite.color
        ghost.colorBlendFactor = sprite.colorBlendFactor
        ghostXScale = sprite.xScale
        ghost.xScale = 1
        ghost.removeAllActions()
        inbetween = 0
        ghost.alpha = 1
        let fade = SKAction.fadeOut(withDuration: duration)
        fade.timingMode = .easeIn
        ghost.run(fade)
    }

    /// Keeps the ghost facing the way the old frame did; call after the sprite's scale is set.
    func syncGhost() {
        guard ghost.alpha > 0 else { return }
        let current = sprite.xScale
        guard abs(current) > 0.01 else { return }
        ghost.xScale = ghostXScale / current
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
        if inbetween > 0 {
            inbetween -= dt
            ghost.alpha = inbetween > 0 ? CGFloat(inbetween / inbetweenLength) : 0
        }
        apply()
        syncGhost()
    }

    private func apply() {
        guard !sequence.isEmpty else { return }
        let frame = sequence[min(sequence.count - 1, Int(time * fps))]
        guard frame != shownFrame, frames.indices.contains(frame) else { return }
        // A step inside the clip (not a clip switch, nor over a running cross-fade): leave the old
        // frame on top and dissolve it, so 4-frame cycles read as motion instead of a slideshow.
        if blend > 0, shownFrame >= 0, !ghost.hasActions(), let old = sprite.texture {
            ghost.texture = old
            ghost.size = sprite.size
            ghost.color = sprite.color
            ghost.colorBlendFactor = sprite.colorBlendFactor
            ghostXScale = sprite.xScale
            ghost.xScale = 1
            ghost.alpha = 1
            inbetweenLength = min(Volume.blendMax, blend / fps)
            inbetween = inbetweenLength
        }
        shownFrame = frame
        sprite.texture = frames[frame]
        for follower in followers {
            follower.texture = frames[frame]
        }
    }
}
