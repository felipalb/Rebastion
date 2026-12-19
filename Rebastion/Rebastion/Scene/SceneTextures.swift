import SpriteKit
import UIKit

/// Procedurally generated textures shared by every scene node.
@MainActor
enum SceneTextures {
    /// Bright core with a soft halo. Tinted per ball / bullet with additive blending.
    static let glow: SKTexture = {
        let size = CGSize(width: 64, height: 64)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [
                UIColor.white.cgColor,
                UIColor.white.cgColor,
                UIColor.white.withAlphaComponent(0.45).cgColor,
                UIColor.white.withAlphaComponent(0).cgColor,
            ] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.22, 0.42, 1])!
            let center = CGPoint(x: 32, y: 32)
            context.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: 32, options: [])
        }
        return SKTexture(image: image)
    }()

    /// Soft dot used for particles.
    static let spark: SKTexture = {
        let size = CGSize(width: 24, height: 24)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            let center = CGPoint(x: 12, y: 12)
            context.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: 12, options: [])
        }
        return SKTexture(image: image)
    }()

    /// Four-point twinkle star with a soft halo: the "dazed" stars over a stunned enemy.
    /// White, tinted per use.
    static let star: SKTexture = {
        let size = CGSize(width: 32, height: 32)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let c = CGPoint(x: 16, y: 16)
            let path = CGMutablePath()
            // Long points on the axes, pinched waist between them.
            let outer: CGFloat = 13
            let inner: CGFloat = 3.6
            for i in 0..<8 {
                let angle = CGFloat(i) * .pi / 4 - .pi / 2
                let r = i.isMultiple(of: 2) ? outer : inner
                let p = CGPoint(x: c.x + cos(angle) * r, y: c.y + sin(angle) * r)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            cg.setShadow(offset: .zero, blur: 4, color: UIColor.white.withAlphaComponent(0.8).cgColor)
            cg.setFillColor(UIColor.white.cgColor)
            cg.addPath(path)
            cg.fillPath()
        }
        return SKTexture(image: image)
    }()

    /// Thin glowing ring for shockwaves. The stroke's center sits at `ringRadiusRatio` of the
    /// half-size, so a sprite can be sized to put the line exactly on a target radius.
    static let ringRadiusRatio: CGFloat = 52 / 64
    static let ring: SKTexture = {
        let size = CGSize(width: 128, height: 128)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let rect = CGRect(x: 12, y: 12, width: 104, height: 104)
            cg.setShadow(offset: .zero, blur: 8, color: UIColor.white.cgColor)
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(5)
            cg.strokeEllipse(in: rect)
            cg.setShadow(offset: .zero, blur: 0, color: nil)
            cg.strokeEllipse(in: rect)
        }
        return SKTexture(image: image)
    }()

    /// Tiro de Tabela charge around a ball: the stroke's center sits at `bankPipRadiusRatio` of
    /// the half-size. Index n (1…4) has 5 short arcs, the first n lit and the rest faint, so the
    /// player counts walls banked against the cap; index 5 is the closed ring (cap reached).
    /// Index 0 is the empty frame (all faint), unused while the charge is hidden.
    static let bankPipRadiusRatio: CGFloat = 22 / 32
    static let bankPips: [SKTexture] = (0...5).map { lit in
        let size = CGSize(width: 64, height: 64)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let c = CGPoint(x: 32, y: 32)
            let r: CGFloat = 22
            cg.setLineCap(.round)
            cg.setLineWidth(3.5)
            if lit >= 5 {
                cg.setShadow(offset: .zero, blur: 4, color: UIColor.white.cgColor)
                cg.setStrokeColor(UIColor.white.cgColor)
                cg.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                return
            }
            let slot = CGFloat.pi * 2 / 5
            let gap: CGFloat = 0.3
            for i in 0..<5 {
                let start = -.pi / 2 + CGFloat(i) * slot + gap / 2
                let on = i < lit
                cg.setShadow(offset: .zero, blur: on ? 4 : 0, color: on ? UIColor.white.cgColor : nil)
                cg.setStrokeColor(UIColor.white.withAlphaComponent(on ? 1 : 0.28).cgColor)
                cg.addArc(center: c, radius: r, startAngle: start, endAngle: start + slot - gap, clockwise: false)
                cg.strokePath()
            }
        }
        return SKTexture(image: image)
    }

    /// Soft horizontal beam: a white core fading out to the top and bottom edges. Stretched and
    /// rotated into lightning bolt segments.
    static let beam: SKTexture = {
        let size = CGSize(width: 8, height: 24)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [
                UIColor.white.withAlphaComponent(0).cgColor,
                UIColor.white.withAlphaComponent(0.35).cgColor,
                UIColor.white.cgColor,
                UIColor.white.withAlphaComponent(0.35).cgColor,
                UIColor.white.withAlphaComponent(0).cgColor,
            ] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.3, 0.5, 0.7, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 24), options: [])
        }
        return SKTexture(image: image)
    }()

    /// Four-pointed star with a hot center, used for muzzle flashes and impact flares.
    static let flare: SKTexture = {
        let size = CGSize(width: 96, height: 96)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let center = CGPoint(x: 48, y: 48)
            let path = UIBezierPath()
            for i in 0..<8 {
                let angle = CGFloat(i) * .pi / 4 - .pi / 2
                let radius: CGFloat = i.isMultiple(of: 2) ? 47 : 7
                let p = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                i == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            path.close()
            UIColor.white.withAlphaComponent(0.9).setFill()
            path.fill()
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: 22, options: [])
        }
        return SKTexture(image: image)
    }()

    /// The evolved Mecha's cannonball: a dark iron sphere with an ink outline, a cold specular
    /// glint up top and the forge's heat still glowing on its underside.
    static let cannonball: SKTexture = {
        let size = CGSize(width: 64, height: 64)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let ball = CGRect(x: 5, y: 5, width: 54, height: 54)
            UIColor(red: 0.05, green: 0.03, blue: 0.06, alpha: 1).setFill()
            cg.fillEllipse(in: ball.insetBy(dx: -3, dy: -3))
            cg.saveGState()
            cg.addEllipse(in: ball)
            cg.clip()
            let iron = [
                UIColor(red: 0.5, green: 0.5, blue: 0.56, alpha: 1).cgColor,
                UIColor(red: 0.24, green: 0.24, blue: 0.29, alpha: 1).cgColor,
                UIColor(red: 0.09, green: 0.08, blue: 0.11, alpha: 1).cgColor,
            ] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: iron, locations: [0, 0.5, 1])!
            cg.drawRadialGradient(gradient, startCenter: CGPoint(x: 24, y: 22), startRadius: 0,
                                  endCenter: CGPoint(x: 32, y: 32), endRadius: 30, options: [.drawsAfterEndLocation])
            // Heat on the underside.
            let heat = [
                UIColor(red: 1, green: 0.45, blue: 0.1, alpha: 0.75).cgColor,
                UIColor(red: 1, green: 0.2, blue: 0.05, alpha: 0).cgColor,
            ] as CFArray
            let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: heat, locations: [0, 1])!
            cg.drawRadialGradient(glow, startCenter: CGPoint(x: 40, y: 50), startRadius: 0,
                                  endCenter: CGPoint(x: 40, y: 50), endRadius: 24, options: [])
            cg.restoreGState()
            // Riveted band.
            UIColor(red: 0.04, green: 0.03, blue: 0.05, alpha: 0.6).setStroke()
            cg.setLineWidth(2.5)
            cg.strokeEllipse(in: CGRect(x: 6, y: 25, width: 52, height: 14))
            // Specular glint.
            UIColor.white.withAlphaComponent(0.9).setFill()
            cg.fillEllipse(in: CGRect(x: 17, y: 14, width: 10, height: 7))
            UIColor.white.withAlphaComponent(0.5).setFill()
            cg.fillEllipse(in: CGRect(x: 29, y: 13, width: 4, height: 3))
        }
        return SKTexture(image: image)
    }()

    /// `groundTopY` is the ground platform's top edge, measured from the top of the screen.
    /// `inset` is the overscan around the arena (the walls stand that far inside the edges).
    static func background(size: CGSize, groundTopY: CGFloat, inset: CGFloat = 0) -> SKTexture {
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let colors = [Neon.arenaTop.cgColor, Neon.arenaBottom.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])

            // Floor in perspective: the camera looks down the arena from the hero's side, so the
            // grid's long lines run to a vanishing point above the top edge and its cross lines
            // crowd together (and fade into the haze) toward the far end.
            let vanish = CGPoint(x: size.width / 2, y: -size.height * 0.62)
            let near = groundTopY
            let span = near - vanish.y
            cg.setLineWidth(1)
            let spacing: CGFloat = 34
            let reach = Int(size.width / spacing) + 8
            for i in -reach...reach {
                let xNear = size.width / 2 + CGFloat(i) * spacing
                let xFar = vanish.x + (xNear - vanish.x) * (1 - near / span)
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.05).cgColor)
                cg.move(to: CGPoint(x: xNear, y: near))
                cg.addLine(to: CGPoint(x: xFar, y: 0))
                cg.strokePath()
            }
            // Rows at equal floor depth: screen distance from the vanishing point falls as 1/z.
            var z: CGFloat = 1
            while true {
                let y = vanish.y + span / z
                guard y > 0 else { break }
                let haze = (y / near)
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.015 + 0.05 * haze).cgColor)
                cg.move(to: CGPoint(x: 0, y: y))
                cg.addLine(to: CGPoint(x: size.width, y: y))
                cg.strokePath()
                z += 0.11
            }
            // Far haze: the top of the arena sinks into a darker distance.
            let hazeColors = [UIColor.black.withAlphaComponent(0.34).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
            let haze = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: hazeColors, locations: [0, 1])!
            cg.drawLinearGradient(haze, start: .zero, end: CGPoint(x: 0, y: size.height * 0.4), options: [])
            // Side walls standing up from the floor: a lit inner face on the left (the key
            // light's side), a shaded one on the right, each with a contact shadow on the floor.
            let wall: CGFloat = 16
            for left in [true, false] {
                let edge: CGFloat = left ? inset : size.width - inset
                let inward: CGFloat = left ? 1 : -1
                let face = [UIColor.white.withAlphaComponent(left ? 0.07 : 0.025).cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
                let faceGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: face, locations: [0, 1])!
                cg.drawLinearGradient(faceGradient, start: CGPoint(x: edge, y: 0), end: CGPoint(x: edge + inward * wall, y: 0), options: [])
                let contact = [UIColor.black.withAlphaComponent(0.28).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
                let contactGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: contact, locations: [0, 1])!
                cg.drawLinearGradient(contactGradient, start: CGPoint(x: edge + inward * wall, y: 0), end: CGPoint(x: edge + inward * wall * 2.6, y: 0), options: [])
                cg.setStrokeColor(UIColor.white.withAlphaComponent(left ? 0.16 : 0.08).cgColor)
                cg.setLineWidth(1)
                cg.move(to: CGPoint(x: edge + inward * wall, y: 0))
                cg.addLine(to: CGPoint(x: edge + inward * wall, y: near))
                cg.strokePath()
            }

            // Soft blue glow rising from the ground platform's top edge.
            let glowColors = [Neon.heroBlue.withAlphaComponent(0).cgColor, Neon.heroBlue.withAlphaComponent(0.13).cgColor] as CFArray
            let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 1])!
            cg.drawLinearGradient(glow, start: CGPoint(x: 0, y: groundTopY - 56), end: CGPoint(x: 0, y: groundTopY), options: [])
        }
        return SKTexture(image: image)
    }
}
