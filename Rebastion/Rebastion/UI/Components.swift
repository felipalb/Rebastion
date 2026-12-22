import SwiftUI
import UIKit

/// A color defined once and handed to SwiftUI (`color`) and SpriteKit (`ui`) alike.
struct Tone {
    let red: Double
    let green: Double
    let blue: Double

    var color: Color { Color(red: red, green: green, blue: blue) }
    var ui: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
}

/// Every color in the game. The brand is the hero's own colors, sampled from its sprite: all
/// chrome (title, buttons, HUD, aim, level-up) is built from those. The spectrum below them
/// stays for gameplay identity only: ball elements, enemy kinds, rarities.
enum Tones {
    static let background = Tone(red: 0.025, green: 0.035, blue: 0.07)
    static let arenaTop = Tone(red: 0.055, green: 0.075, blue: 0.14)
    static let arenaBottom = Tone(red: 0.025, green: 0.03, blue: 0.075)
    static let ink = Tone(red: 0.018, green: 0.025, blue: 0.075)

    // Hero brand.
    /// The glow of the eyes and the arm cannon.
    static let heroBlue = Tone(red: 0.1, green: 0.82, blue: 1)
    /// The armor joints.
    static let heroOrange = Tone(red: 1, green: 0.52, blue: 0.08)
    /// The armor plates.
    static let heroNavy = Tone(red: 0.09, green: 0.19, blue: 0.47)

    // Gameplay spectrum and semantics.
    static let lime = Tone(red: 0.69, green: 1, blue: 0.2)
    static let cyan = Tone(red: 0.2, green: 0.9, blue: 1)
    static let violet = Tone(red: 0.55, green: 0.35, blue: 1)
    static let coral = Tone(red: 1, green: 0.3, blue: 0.38)
    static let magenta = Tone(red: 1, green: 0.3, blue: 0.85)
    static let gold = Tone(red: 1, green: 0.82, blue: 0.25)
}

enum GamePalette {
    static let background = Tones.background.color
    static let arenaTop = Tones.arenaTop.color
    static let arenaBottom = Tones.arenaBottom.color
    static let ink = Tones.ink.color

    static let heroBlue = Tones.heroBlue.color
    static let heroOrange = Tones.heroOrange.color
    static let heroNavy = Tones.heroNavy.color
    /// Main accent: primary buttons, progress, selection, aim.
    static let primary = heroBlue
    /// Second accent: whatever has to pop against the blue.
    static let accent = heroOrange

    static let lime = Tones.lime.color
    static let cyan = Tones.cyan.color
    static let violet = Tones.violet.color
    static let coral = Tones.coral.color
    static let magenta = Tones.magenta.color
    static let gold = Tones.gold.color
}

/// UIKit mirror of the palette for SpriteKit nodes.
enum Neon {
    static let background = Tones.background.ui
    static let arenaTop = Tones.arenaTop.ui
    static let arenaBottom = Tones.arenaBottom.ui

    static let heroBlue = Tones.heroBlue.ui
    static let heroOrange = Tones.heroOrange.ui
    static let heroNavy = Tones.heroNavy.ui
    static let primary = heroBlue
    static let accent = heroOrange

    static let lime = Tones.lime.ui
    static let cyan = Tones.cyan.ui
    static let violet = Tones.violet.ui
    static let coral = Tones.coral.ui
    static let magenta = Tones.magenta.ui
    static let gold = Tones.gold.ui
}

struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = GamePalette.primary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.weight(.black))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            // A solid halo just outside the edge, not a blurred shadow: the cards these buttons
            // sit on swing in on a spring, and a blur was re-rasterized on every frame of it.
            .background {
                RoundedRectangle(cornerRadius: 16 + PrimaryHalo.width / 2, style: .continuous)
                    .stroke(tint.opacity(configuration.isPressed ? 0.12 : PrimaryHalo.alpha), lineWidth: PrimaryHalo.width)
                    .padding(-PrimaryHalo.width / 2)
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.18), value: configuration.isPressed)
    }
}

private enum PrimaryHalo {
    static let width: CGFloat = 5
    static let alpha = 0.32
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.weight(.bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(.white.opacity(configuration.isPressed ? 0.16 : 0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.14)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.18), value: configuration.isPressed)
    }
}

extension View {
    /// A centered card over a dimmed arena. The dim fades with the overlay's own transition;
    /// the card rises a little and settles on a spring (see `ModalCardEntrance`).
    func modalCard() -> some View {
        self
            .padding(24)
            .frame(maxWidth: 420)
            // Dark glass as a flat fill (no material blur under the 3D swing-in), the same tones
            // as the upgrade sheet's face: over the 72% dim the blur read as this anyway.
            .background(ModalGlass.fill, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white.opacity(0.12)))
            .modifier(ModalCardEntrance())
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.72))
    }
}

private enum ModalGlass {
    static let fill = Color(Tones.ink.ui.mixed(with: Tones.heroNavy.ui, by: 0.34)).opacity(0.94)
}

/// Card entrance: swings up from lying tilted back (hinged at its bottom edge, in perspective),
/// from 92% and 22 pt low, to rest on a slightly bouncy spring. With Reduce Motion on, the card
/// just fades in with the overlay.
private struct ModalCardEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let settled = shown || reduceMotion
        content
            .rotation3DEffect(.degrees(settled ? 0 : Depth3D.modalTilt), axis: (1, 0, 0), anchor: .bottom, perspective: Depth3D.perspective)
            .scaleEffect(settled ? 1 : 0.92)
            .offset(y: settled ? 0 : 22)
            .onAppear {
                withAnimation(.spring(duration: 0.5, bounce: 0.34)) { shown = true }
            }
    }
}

/// The interface's 3D language: cards and banners turn on a hinge in perspective, like slabs
/// in the arena, and titles are extruded toward the bottom right (the key light is top left,
/// as in the arena's shadows).
enum Depth3D {
    static let perspective: CGFloat = 0.55
    static let modalTilt: Double = 38
    /// Banner flip: in from edge-on (top edge away), out tipping toward the player.
    static let bannerIn: Double = -84
    static let bannerOut: Double = 70
    /// Upgrade cards are dealt turning on their vertical axis, one after another.
    static let cardTurn: Double = 82
    static let cardStagger = 0.07
    /// Extruded text: layers behind the face and the step between them (points).
    static let extrudeLayers = 6
    static let extrudeStep = CGSize(width: 0.45, height: 1.05)
}

/// Turns content around the x axis, in perspective, hinged at `anchor`.
struct Tilt3D: ViewModifier {
    let degrees: Double
    var anchor: UnitPoint = .center

    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(degrees), axis: (1, 0, 0), anchor: anchor, perspective: Depth3D.perspective)
    }
}

extension AnyTransition {
    /// In: swings down from edge-on (hinged at the top). Out: tips over toward the player and fades.
    static var flip3D: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: Tilt3D(degrees: Depth3D.bannerIn, anchor: .top), identity: Tilt3D(degrees: 0, anchor: .top))
                .combined(with: .opacity),
            removal: .modifier(active: Tilt3D(degrees: Depth3D.bannerOut, anchor: .bottom), identity: Tilt3D(degrees: 0, anchor: .bottom))
                .combined(with: .opacity)
        )
    }
}

/// A title with depth: darker copies stacked down and to the right behind a lit face.
struct DepthText: View {
    let text: String
    let font: Font
    let color: Color
    var layers = Depth3D.extrudeLayers

    var body: some View {
        ZStack {
            ForEach((1...layers).reversed(), id: \.self) { i in
                Text(text)
                    .font(font)
                    .foregroundStyle(color)
                    .brightness(-0.5 - 0.04 * Double(i))
                    .offset(x: Depth3D.extrudeStep.width * CGFloat(i), y: Depth3D.extrudeStep.height * CGFloat(i))
            }
            Text(text)
                .font(font)
                .foregroundStyle(LinearGradient(colors: [.white, color, color], startPoint: .top, endPoint: .bottom))
        }
    }
}

struct CoreBadge: View {
    let amount: Int

    var body: some View {
        // Not a Label: toolbars render labels icon-only, and the amount must always show.
        HStack(spacing: 6) {
            Image(systemName: "hexagon.fill")
            Text(amount, format: .number)
        }
        .font(.subheadline.weight(.heavy).monospacedDigit())
        .foregroundStyle(GamePalette.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(GamePalette.primary.opacity(0.12), in: Capsule())
        .contentTransition(.numericText())
        .fixedSize()
    }
}
