import SceneKit
import SpriteKit
import UIKit

// SceneKit is soft-deprecated from iOS 26 (no new features, still supported). It is the only 3D
// renderer that draws inside the SpriteKit scene graph (`SK3DNode`), so the boss model shares the
// z-order with balls and shots, and the deployment target (iOS 17) rules out `RealityView`. All
// SceneKit use is kept in this file, behind `BossArrival3D`, so a later move to RealityKit stays
// local. The 3D view only exists while a boss drops in (about 2–4 s per boss wave).

/// Timing and look of the boss's 3D arrival. The boss's entrance (`.bossSpawned` → 3 s →
/// `.bossArrived`, `GameEngine.bossEntranceProgress`) is safe: it neither attacks nor takes hits.
/// For that stretch the 2D sprite is hidden and this model falls from near the camera onto the
/// boss's post, where it lands at the sprite's size and hands over to it.
enum BossArrivalFeel {
    /// The model is drawn into a square this many times the boss sprite, so the camera can dolly
    /// from "high in the sky" (big) down to the sprite's size without upscaling the texture.
    static let viewportScale: CGFloat = 3.2
    /// Camera distance at landing (the model then fills 1 / `viewportScale` of the viewport).
    static let landDistance: Float = 25
    /// Camera distance at spawn: closer means bigger, so the boss reads as high above the floor.
    static let skyDistance: Float = 10.5
    /// The camera orbits this far around the model while it falls, then settles in front of it.
    static let orbit: Float = .pi * 1.15
    /// Camera pitch (above the model) at spawn and at landing.
    static let skyPitch: Float = 1.05
    static let landPitch: Float = 0.42
    /// Floor shadow: offset (down-right, light from the top left) and softness at spawn → landing.
    static let shadowSkyOffset = CGVector(dx: 54, dy: -70)
    static let shadowLandOffset = CGVector(dx: 6, dy: -10)
    static let shadowSkyAlpha: CGFloat = 0.18
    static let shadowLandAlpha: CGFloat = 0.6
    /// Where the fall starts: this fraction of the arena height below the landing spot, pulled
    /// this fraction of the way toward the center line (near the camera, in full view).
    static let skyDrop: CGFloat = 0.2
    static let skyPull: CGFloat = 0.5
    /// Fall curve exponent (progress^power): >1 hangs high, then plunges.
    static let fallPower: CGFloat = 1.9
    /// Cross-fade from the model to the sprite after the landing.
    static let handoff = 0.24
    /// Without a landing event (`.bossArrived`), the model hands off after this long.
    static let maxDuration = 4.5
    /// The model fades in over this long when the entrance starts.
    static let fadeIn = 0.22
    /// Landing flash on the model.
    static let flashDecay = 7.0
}

/// The boss's 3D arrival: a procedural model per boss (no assets), lit by a key light, a rim light
/// in the boss color and a generated environment, rendered through `SK3DNode` with a perspective
/// camera that dives and orbits while the boss falls to its post. A floor shadow tracks its height.
final class BossArrival3D: SKNode {
    let variant: BossVariant
    private let view3D: SK3DNode
    private let scene3D = SCNScene()
    private let pivot = SCNNode()
    private let spinners: [SCNNode]
    private let camera = SCNNode()
    private let glowMaterials: [SCNMaterial]
    private let glowColor: UIColor
    private let backGlow = SKSpriteNode(texture: SceneTextures.glow)
    let shadow = SKSpriteNode(texture: SceneTextures.glow)
    private let reduceMotion: Bool
    private let landedSide: CGFloat

    private(set) var progress: CGFloat = 0
    /// The fall: it hangs near the camera, then plunges faster and faster into the floor
    /// (ease-in), so the landing hits. Distance, path and shadow follow it.
    var eased: CGFloat { pow(progress, BossArrivalFeel.fallPower) }
    /// Where the boss will land, in the parent's space: the shadow waits there.
    var landing: CGPoint = .zero
    private var shadowOffset = CGVector.zero
    private(set) var age = 0.0
    private(set) var landed = false
    private var handoffTime = 0.0
    private var flash = 0.0

    /// `side` is the boss sprite's side in points (what the model must match at landing).
    init(variant: BossVariant, side: CGFloat, reduceMotion: Bool) {
        self.variant = variant
        self.reduceMotion = reduceMotion
        landedSide = side
        glowColor = variant.color
        let build = BossModels.build(variant, into: pivot)
        spinners = build.spinners
        glowMaterials = build.glows
        let viewport = side * BossArrivalFeel.viewportScale
        view3D = SK3DNode(viewportSize: CGSize(width: viewport, height: viewport))
        super.init()

        scene3D.rootNode.addChildNode(pivot)
        scene3D.lightingEnvironment.contents = BossModels.environment(variant.color)
        scene3D.lightingEnvironment.intensity = 2
        BossModels.addLights(to: scene3D.rootNode, rim: variant.color)

        let lens = SCNCamera()
        lens.fieldOfView = 24
        lens.zNear = 1
        lens.zFar = 80
        camera.camera = lens
        scene3D.rootNode.addChildNode(camera)

        view3D.scnScene = scene3D
        view3D.pointOfView = camera
        view3D.autoenablesDefaultLighting = false
        view3D.isPlaying = true

        shadow.color = .black
        shadow.colorBlendFactor = 1
        shadow.size = CGSize(width: side * 0.95, height: side * 0.42)
        shadow.zPosition = -0.6
        addChild(shadow)

        backGlow.color = variant.color
        backGlow.colorBlendFactor = 1
        backGlow.blendMode = .add
        backGlow.size = CGSize(width: side * 1.7, height: side * 1.7)
        backGlow.zPosition = -0.4
        addChild(backGlow)

        addChild(view3D)
        apply(progress: 0, dt: 0)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError() }

    /// Called while the boss descends: `progress` 0 at spawn → 1 at its post.
    func update(progress raw: CGFloat, dt: Double) {
        age += dt
        flash = max(0, flash - dt * BossArrivalFeel.flashDecay)
        if landed {
            handoffTime += dt
            let t = CGFloat(min(1, handoffTime / BossArrivalFeel.handoff))
            alpha = 1 - t
            setScale(1 + 0.12 * t)
            spin(dt: dt, rate: 0.4)
            return
        }
        progress = max(progress, min(1, raw))
        // Materializes over `fadeIn` (the intro card has just tipped away).
        view3D.alpha = CGFloat(min(1, age / BossArrivalFeel.fadeIn))
        apply(progress: progress, dt: dt)
    }

    /// The handoff is over: the node can be removed.
    var finished: Bool { landed && handoffTime >= BossArrivalFeel.handoff }

    func land() {
        guard !landed else { return }
        landed = true
        progress = 1
        apply(progress: 1, dt: 0)
        flash = 1
        updateGlow()
    }

    private func apply(progress p: CGFloat, dt: Double) {
        let e = Float(pow(p, BossArrivalFeel.fallPower))
        // The orbit and the tilt settle on a smoothstep, so the model faces front before impact.
        let settle = Float(p * p * (3 - 2 * p))
        let distance = BossArrivalFeel.skyDistance + (BossArrivalFeel.landDistance - BossArrivalFeel.skyDistance) * e
        let orbit = reduceMotion ? 0 : BossArrivalFeel.orbit * (1 - settle)
        let pitch = BossArrivalFeel.skyPitch + (BossArrivalFeel.landPitch - BossArrivalFeel.skyPitch) * settle
        camera.simdPosition = SIMD3(
            distance * cos(pitch) * sin(orbit),
            distance * sin(pitch),
            distance * cos(pitch) * cos(orbit)
        )
        camera.simdLook(at: SIMD3(0, 0, 0))
        // The model tumbles while it falls and rights itself before landing.
        if !reduceMotion {
            pivot.simdEulerAngles = SIMD3(0.5 * (1 - settle) * sin(Float(age) * 2.2), 0, 0.35 * (1 - settle) * cos(Float(age) * 1.7))
        }
        spin(dt: dt, rate: 1 + 2 * Double(1 - settle))

        let cp = CGFloat(e)
        let off = CGVector(
            dx: BossArrivalFeel.shadowSkyOffset.dx + (BossArrivalFeel.shadowLandOffset.dx - BossArrivalFeel.shadowSkyOffset.dx) * cp,
            dy: BossArrivalFeel.shadowSkyOffset.dy + (BossArrivalFeel.shadowLandOffset.dy - BossArrivalFeel.shadowSkyOffset.dy) * cp
        )
        shadowOffset = off
        placeShadow()
        shadow.alpha = BossArrivalFeel.shadowSkyAlpha + (BossArrivalFeel.shadowLandAlpha - BossArrivalFeel.shadowSkyAlpha) * cp
        // A high object casts a wide, soft shadow; it tightens as it nears the floor.
        shadow.setScale(1.6 - 0.6 * cp)
        backGlow.alpha = 0.22 + 0.25 * (1 - cp) + 0.5 * CGFloat(flash)
        backGlow.setScale(1.5 - 0.5 * cp)
        updateGlow()
    }

    /// Keeps the shadow on the landing spot while the model travels toward it.
    func placeShadow() {
        shadow.position = CGPoint(x: landing.x - position.x + shadowOffset.dx, y: landing.y - position.y + shadowOffset.dy)
    }

    private func spin(dt: Double, rate: Double) {
        guard !reduceMotion else { return }
        for (i, node) in spinners.enumerated() {
            let dir: Float = i % 2 == 0 ? 1 : -1
            node.simdEulerAngles.y += dir * Float(dt * rate * (1.2 + 0.5 * Double(i)))
        }
    }

    private func updateGlow() {
        let boost = CGFloat(flash)
        let color = glowColor.mixed(with: .white, by: 0.15 + 0.6 * boost)
        for material in glowMaterials {
            material.emission.contents = color
            material.emission.intensity = 1.4 + 2.5 * boost
        }
    }
}

/// Low-poly procedural models (SceneKit primitives only) and their lighting.
private enum BossModels {
    struct Build {
        var spinners: [SCNNode] = []
        var glows: [SCNMaterial] = []
    }

    static func build(_ variant: BossVariant, into root: SCNNode) -> Build {
        var out = Build()
        let glow = emissive(variant.color)
        out.glows.append(glow)
        switch variant {
        case .void:
            // Faceted obsidian core in two counter-rotating rings, with shards in orbit.
            let core = SCNSphere(radius: 1)
            core.isGeodesic = true
            core.segmentCount = 3
            core.firstMaterial = metal(UIColor(red: 0.3, green: 0.22, blue: 0.4, alpha: 1), metalness: 0.75, roughness: 0.3)
            root.addChildNode(SCNNode(geometry: core))
            let eye = SCNSphere(radius: 0.32)
            eye.segmentCount = 16
            eye.firstMaterial = glow
            let eyeNode = SCNNode(geometry: eye)
            eyeNode.position = SCNVector3(0, 0.05, 0.82)
            root.addChildNode(eyeNode)
            for (i, tilt) in [Float(0.45), -0.7].enumerated() {
                let holder = SCNNode()
                holder.eulerAngles = SCNVector3(tilt, 0, Float(i) * 0.6)
                let spinner = SCNNode()
                let ring = SCNTorus(ringRadius: 1.55 + CGFloat(i) * 0.22, pipeRadius: 0.06)
                ring.ringSegmentCount = 40
                ring.pipeSegmentCount = 8
                ring.firstMaterial = glow
                spinner.addChildNode(SCNNode(geometry: ring))
                holder.addChildNode(spinner)
                root.addChildNode(holder)
                out.spinners.append(spinner)
            }
            let shards = SCNNode()
            for i in 0..<6 {
                let shard = SCNPyramid(width: 0.28, height: 0.5, length: 0.28)
                shard.firstMaterial = metal(UIColor(red: 0.4, green: 0.3, blue: 0.5, alpha: 1), metalness: 0.7, roughness: 0.3)
                let node = SCNNode(geometry: shard)
                let a = Float(i) / 6 * 2 * .pi
                node.position = SCNVector3(cos(a) * 2.05, sin(a * 2) * 0.35, sin(a) * 2.05)
                node.eulerAngles = SCNVector3(a, a * 0.5, 0)
                shards.addChildNode(node)
            }
            root.addChildNode(shards)
            out.spinners.append(shards)
        case .hydra:
            // A scaled body with three necks fanning up, each head with glowing eyes.
            let body = SCNSphere(radius: 0.9)
            body.isGeodesic = true
            body.segmentCount = 3
            body.firstMaterial = metal(UIColor(red: 0.08, green: 0.2, blue: 0.12, alpha: 1), metalness: 0.6, roughness: 0.35)
            root.addChildNode(SCNNode(geometry: body))
            let skin = metal(UIColor(red: 0.12, green: 0.32, blue: 0.16, alpha: 1), metalness: 0.55, roughness: 0.4)
            let heads = SCNNode()
            for i in 0..<3 {
                let a = Float(i - 1) * 0.75
                let arm = SCNNode()
                arm.eulerAngles = SCNVector3(0, 0, -a)
                let neck = SCNCapsule(capRadius: 0.2, height: 1.5)
                neck.radialSegmentCount = 10
                neck.firstMaterial = skin
                let neckNode = SCNNode(geometry: neck)
                neckNode.position = SCNVector3(0, 1.1, 0)
                arm.addChildNode(neckNode)
                let head = SCNBox(width: 0.62, height: 0.42, length: 0.7, chamferRadius: 0.16)
                head.firstMaterial = skin
                let headNode = SCNNode(geometry: head)
                headNode.position = SCNVector3(0, 1.9, 0.12)
                for side in [Float(-1), 1] {
                    let eye = SCNSphere(radius: 0.07)
                    eye.segmentCount = 8
                    eye.firstMaterial = glow
                    let eyeNode = SCNNode(geometry: eye)
                    eyeNode.position = SCNVector3(side * 0.18, 0.08, 0.33)
                    headNode.addChildNode(eyeNode)
                }
                arm.addChildNode(headNode)
                heads.addChildNode(arm)
            }
            heads.position = SCNVector3(0, -0.45, 0)
            root.addChildNode(heads)
            let halo = SCNTorus(ringRadius: 1.25, pipeRadius: 0.05)
            halo.ringSegmentCount = 36
            halo.pipeSegmentCount = 6
            halo.firstMaterial = glow
            let haloSpin = SCNNode(geometry: halo)
            haloSpin.position = SCNVector3(0, -0.2, 0)
            root.addChildNode(haloSpin)
            out.spinners.append(haloSpin)
        case .mecha:
            // Chamfered armor block, head with a glowing visor, shoulder cannons and a reactor ring.
            let steel = metal(UIColor(white: 0.32, alpha: 1), metalness: 0.95, roughness: 0.28)
            let dark = metal(UIColor(white: 0.12, alpha: 1), metalness: 0.9, roughness: 0.4)
            let torso = SCNBox(width: 1.7, height: 1.3, length: 1.1, chamferRadius: 0.16)
            torso.firstMaterial = steel
            root.addChildNode(SCNNode(geometry: torso))
            let head = SCNBox(width: 0.8, height: 0.5, length: 0.7, chamferRadius: 0.1)
            head.firstMaterial = dark
            let headNode = SCNNode(geometry: head)
            headNode.position = SCNVector3(0, 0.92, 0.05)
            root.addChildNode(headNode)
            let visor = SCNBox(width: 0.62, height: 0.1, length: 0.05, chamferRadius: 0.02)
            visor.firstMaterial = glow
            let visorNode = SCNNode(geometry: visor)
            visorNode.position = SCNVector3(0, 0.95, 0.42)
            root.addChildNode(visorNode)
            for side in [Float(-1), 1] {
                let shoulder = SCNBox(width: 0.55, height: 0.55, length: 0.75, chamferRadius: 0.1)
                shoulder.firstMaterial = dark
                let shoulderNode = SCNNode(geometry: shoulder)
                shoulderNode.position = SCNVector3(side * 1.12, 0.45, 0)
                root.addChildNode(shoulderNode)
                let barrel = SCNCylinder(radius: 0.13, height: 1.1)
                barrel.radialSegmentCount = 12
                barrel.firstMaterial = steel
                let barrelNode = SCNNode(geometry: barrel)
                barrelNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
                barrelNode.position = SCNVector3(side * 1.12, 0.45, 0.65)
                root.addChildNode(barrelNode)
                let muzzle = SCNCylinder(radius: 0.09, height: 0.04)
                muzzle.radialSegmentCount = 12
                muzzle.firstMaterial = glow
                let muzzleNode = SCNNode(geometry: muzzle)
                muzzleNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
                muzzleNode.position = SCNVector3(side * 1.12, 0.45, 1.21)
                root.addChildNode(muzzleNode)
            }
            let core = SCNCylinder(radius: 0.26, height: 0.06)
            core.radialSegmentCount = 18
            core.firstMaterial = glow
            let coreNode = SCNNode(geometry: core)
            coreNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            coreNode.position = SCNVector3(0, -0.05, 0.57)
            root.addChildNode(coreNode)
            let ring = SCNTorus(ringRadius: 1.45, pipeRadius: 0.07)
            ring.ringSegmentCount = 40
            ring.pipeSegmentCount = 8
            ring.firstMaterial = glow
            let holder = SCNNode()
            holder.eulerAngles = SCNVector3(0.3, 0, 0)
            let spinner = SCNNode(geometry: ring)
            holder.addChildNode(spinner)
            holder.position = SCNVector3(0, -0.75, 0)
            root.addChildNode(holder)
            out.spinners.append(spinner)
        case .seraph:
            // Gold octahedron core under a halo, wreathed by six blades that turn like wings.
            let gold = metal(UIColor(red: 0.85, green: 0.68, blue: 0.3, alpha: 1), metalness: 1, roughness: 0.2)
            let blade = metal(UIColor(white: 0.85, alpha: 1), metalness: 1, roughness: 0.12)
            for flip in [Float(1), -1] {
                let half = SCNPyramid(width: 1.1, height: 0.95, length: 1.1)
                half.firstMaterial = gold
                let node = SCNNode(geometry: half)
                node.eulerAngles = SCNVector3(flip < 0 ? Float.pi : 0, Float.pi / 4, 0)
                root.addChildNode(node)
            }
            let gem = SCNSphere(radius: 0.22)
            gem.segmentCount = 12
            gem.firstMaterial = glow
            let gemNode = SCNNode(geometry: gem)
            gemNode.position = SCNVector3(0, 0, 0.45)
            root.addChildNode(gemNode)
            let wings = SCNNode()
            for i in 0..<6 {
                let arm = SCNNode()
                arm.eulerAngles = SCNVector3(0, 0, Float(i) / 6 * 2 * .pi)
                let sword = SCNBox(width: 0.16, height: 1.5, length: 0.04, chamferRadius: 0.02)
                sword.firstMaterial = blade
                let swordNode = SCNNode(geometry: sword)
                swordNode.position = SCNVector3(0, 1.45, -0.15)
                arm.addChildNode(swordNode)
                let edge = SCNBox(width: 0.04, height: 1.3, length: 0.05, chamferRadius: 0)
                edge.firstMaterial = glow
                let edgeNode = SCNNode(geometry: edge)
                edgeNode.position = SCNVector3(0, 1.5, -0.12)
                arm.addChildNode(edgeNode)
                wings.addChildNode(arm)
            }
            root.addChildNode(wings)
            out.spinners.append(wings)
            let halo = SCNTorus(ringRadius: 0.62, pipeRadius: 0.05)
            halo.ringSegmentCount = 32
            halo.pipeSegmentCount = 6
            halo.firstMaterial = glow
            let haloNode = SCNNode(geometry: halo)
            haloNode.position = SCNVector3(0, 1.05, 0)
            haloNode.eulerAngles = SCNVector3(0.25, 0, 0)
            root.addChildNode(haloNode)
        }
        return out
    }

    static func metal(_ color: UIColor, metalness: CGFloat, roughness: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metalness
        m.roughness.contents = roughness
        return m
    }

    static func emissive(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.emission.contents = color
        return m
    }

    /// Key light from the top left (where the floor shadow falls from), a rim light in the boss
    /// color from behind and a dim cool fill, so the volume reads at any orbit angle.
    static func addLights(to root: SCNNode, rim: UIColor) {
        let key = SCNLight()
        key.type = .directional
        key.intensity = 2600
        key.color = UIColor(red: 1, green: 0.95, blue: 0.88, alpha: 1)
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.simdLook(at: SIMD3(0.6, -1, -0.5), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        root.addChildNode(keyNode)

        let back = SCNLight()
        back.type = .directional
        back.intensity = 2200
        back.color = rim
        let backNode = SCNNode()
        backNode.light = back
        backNode.simdLook(at: SIMD3(-0.3, -0.2, 1), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        root.addChildNode(backNode)

        let fill = SCNLight()
        fill.type = .ambient
        fill.intensity = 420
        fill.color = UIColor(red: 0.45, green: 0.55, blue: 0.9, alpha: 1)
        let fillNode = SCNNode()
        fillNode.light = fill
        root.addChildNode(fillNode)
    }

    /// A tiny equirectangular sky for the metal reflections: dark arena below, the boss color on
    /// the horizon and a pale top, so the edges catch a colored highlight.
    static func environment(_ color: UIColor) -> UIImage {
        let size = CGSize(width: 64, height: 32)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [
                UIColor(white: 0.95, alpha: 1).cgColor,
                UIColor(white: 0.7, alpha: 1).cgColor,
                color.mixed(with: .white, by: 0.4).cgColor,
                UIColor(red: 0.16, green: 0.18, blue: 0.26, alpha: 1).cgColor,
            ] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.35, 0.5, 0.8])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
    }
}
