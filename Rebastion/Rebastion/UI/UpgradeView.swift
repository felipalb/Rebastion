import SwiftUI
import UIKit

/// Timing of the pick beat: the tapped card lights up and the others step back for `hold`
/// seconds before the engine takes the choice, so the decision lands instead of vanishing.
private enum PickBeat {
    static let hold = 0.24
    /// With Reduce Motion: no scaling or sliding, only the fade, and a shorter hold.
    static let holdReduced = 0.12
    static let spring = Animation.spring(duration: 0.28, bounce: 0.45)
    static let fade = Animation.easeOut(duration: 0.12)
    /// The chosen card's white flash fades over this.
    static let flashFade = 0.3
    static let chosenScale: CGFloat = 1.04
    static let passedScale: CGFloat = 0.94
    static let passedOpacity = 0.3
    static let passedDrop: CGFloat = 6
}

/// The level-up choice. It opens with a burst of sparkles, then slides up
/// as a bottom sheet over a barely tinted arena, so it reads as a reward and never as a loss.
/// Cards are dealt in 3D: each turns face up on its vertical axis, in perspective, one after
/// another (`Depth3D.cardStagger`), with a little swing on the hinge. Reduce Motion: no turn.
private struct CardDeal: ViewModifier {
    let index: Int
    let reduceMotion: Bool
    @State private var dealt = false

    func body(content: Content) -> some View {
        let shown = dealt || reduceMotion
        content
            .rotation3DEffect(.degrees(shown ? 0 : Depth3D.cardTurn * (index % 2 == 0 ? 1 : -1)), axis: (0, 1, 0), perspective: Depth3D.perspective)
            .rotation3DEffect(.degrees(shown ? 0 : 18), axis: (1, 0, 0), anchor: .bottom, perspective: Depth3D.perspective)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(duration: 0.5, bounce: 0.28).delay(0.12 + Double(index) * Depth3D.cardStagger)) { dealt = true }
            }
    }
}

struct UpgradeView: View {
    let engine: GameEngine
    let feedback: FeedbackHub

    @State private var appeared = false
    /// The card the player just committed, held for `PickBeat.hold` before the engine takes it.
    @State private var picked: UpgradeOption?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isChest: Bool { engine.upgradeContext == .bossChest || engine.upgradeContext == .pactReward }
    private var isPact: Bool { engine.upgradeContext == .pact }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 14) {
                header
                    .overlay {
                        // Level-ups come often and on top of the fight (player: "too much on
                        // screen"), so only the rare chest and pact get the burst.
                        if isChest || isPact {
                            SparkleBurst(colors: isPact ? [GamePalette.coral, GamePalette.magenta] : [GamePalette.gold, .white])
                        }
                    }
                ForEach(Array(engine.upgradeChoices.enumerated()), id: \.element.id) { index, option in
                    UpgradeCard(option: option, detail: detail(for: option), levelText: levelText(for: option),
                                pick: pickState(for: option), reduceMotion: reduceMotion) {
                        commit(option)
                    }
                    .disabled(engine.upgradeLockRemaining > 0)
                    .allowsHitTesting(picked == nil)
                    .modifier(CardDeal(index: index, reduceMotion: reduceMotion))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.spring(duration: 0.35, bounce: 0.3).delay(Double(index) * 0.06), value: engine.upgradeChoices)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 12)
            .frame(maxWidth: 460)
            .background {
                // The sheet's face is a Core Animation gradient layer, not a SwiftUI fill: the
                // material and the SwiftUI gradients were re-rasterized on the CPU on every frame
                // of the entrance (cycle 5: ~500 ms of the main thread's first second). Same
                // tones as before (dark glass, the accent wash on top, navy below).
                GradientPlate(colors: SheetFace.colors(accent), topCornerRadius: 30,
                              border: UIColor(accent.opacity(0.7)), borderWidth: 1.5)
                    .ignoresSafeArea(edges: .bottom)
            }
            .offset(y: appeared ? 0 : 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Keep the arena bright: a light glow in the accent color rising from the sheet,
            // never the dark fade of the game-over screen. A Core Animation layer (see the
            // sheet's face): drawn by the render server, never on the main thread.
            GradientPlate(colors: [UIColor(accent.opacity(0.08)), UIColor(accent.opacity(0.18)), UIColor(GamePalette.heroNavy.opacity(0.45))])
                .ignoresSafeArea()
        }
        .onAppear {
            withAnimation(.spring(duration: 0.45, bounce: 0.3)) { appeared = true }
        }
    }

    private func pickState(for option: UpgradeOption) -> UpgradeCard.PickState {
        guard let picked else { return .idle }
        return picked == option ? .chosen : .passed
    }

    /// Tap → the card's own sound and haptic right away, the highlight for `PickBeat.hold`,
    /// then the engine. Chained choices (several level-ups, chest, pact) reset the beat.
    private func commit(_ option: UpgradeOption) {
        guard picked == nil, engine.upgradeLockRemaining <= 0 else { return }
        feedback.sound.playUpgradePick(option.rarity)
        switch option.rarity {
        case .common: feedback.haptics.impact(.rigid, intensity: 0.7)
        case .rare: feedback.haptics.impact(.medium)
        case .legendary, .fusion: feedback.haptics.impact(.heavy)
        }
        withAnimation(reduceMotion ? PickBeat.fade : PickBeat.spring) { picked = option }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(reduceMotion ? PickBeat.holdReduced : PickBeat.hold))
            engine.choose(option)
            // Still choosing = the next card set is up; otherwise keep the highlight while the
            // sheet leaves.
            if engine.phase == .choosingUpgrade { picked = nil }
        }
    }

    private var accent: Color { isPact ? GamePalette.coral : isChest ? GamePalette.gold : GamePalette.primary }

    private var badgeSymbol: String {
        isPact ? "flame.fill" : isChest ? "shippingbox.fill" : "arrow.up.circle.fill"
    }

    private var badgeText: String {
        switch engine.upgradeContext {
        case .pact: "ALTAR"
        case .pactReward: "PACTO SELADO"
        case .bossChest: "RECOMPENSA"
        case .levelUp: "NÍVEL \(engine.level)"
        }
    }

    private var headline: String {
        switch engine.upgradeContext {
        case .pact: "ALTAR DO PACTO"
        case .pactReward: "PODER LENDÁRIO"
        case .bossChest: "BAÚ DO CHEFE"
        case .levelUp: "SUBIU DE NÍVEL!"
        }
    }

    private var subtitle: String {
        switch engine.upgradeContext {
        case .pact: "Aceite uma maldição em troca de um lendário garantido"
        case .pactReward: "O preço foi pago. Escolha seu lendário"
        case .bossChest: "Recompensa rara garantida"
        case .levelUp: "Escolha 1 melhoria para fortalecer o herói"
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: badgeSymbol)
                Text(badgeText)
                    .contentTransition(.numericText(value: Double(engine.level)))
            }
            .font(.caption.weight(.black))
            .foregroundStyle(.black)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(accent, in: Capsule())

            Text(headline)
                .font(.system(size: 28, weight: .black, design: .rounded))
                .foregroundStyle(isPact || isChest
                    ? AnyShapeStyle(accent)
                    : AnyShapeStyle(LinearGradient(colors: [GamePalette.primary, GamePalette.accent], startPoint: .leading, endPoint: .trailing)))
                .scaleEffect(appeared ? 1 : 0.5)
                .animation(.spring(duration: 0.5, bounce: 0.55).delay(0.1), value: appeared)
            // A level-up needs no explanation: the cards are the choice.
            if engine.upgradeContext != .levelUp {
                Text(subtitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func detail(for option: UpgradeOption) -> String {
        switch option {
        case .passive(let passive): passive.detail
        case .newBall(let type), .levelBall(let type), .fuse(let type): type.detail
        case .pact(let curse): curse.detail
        case .refusePact: "Nenhuma maldição, nenhuma recompensa."
        }
    }

    private func levelText(for option: UpgradeOption) -> String? {
        switch option {
        case .passive(let passive):
            let current = engine.passiveLevels[passive] ?? 0
            return passive == .fortify ? nil : "Nv \(current) → \(current + 1)"
        case .newBall:
            return "Novo"
        case .levelBall(let type):
            let current = engine.ballLevels[type] ?? 1
            return "Nv \(current) → \(current + 1)"
        case .fuse(let type):
            guard let (a, b) = type.recipe else { return nil }
            return "\(a.title) + \(b.title)"
        case .pact, .refusePact:
            return nil
        }
    }
}

/// The sheet's face: the old material's dark glass (ink) with the accent wash on top and navy
/// below, flattened into two nearly opaque stops.
private enum SheetFace {
    static let opacity: CGFloat = 0.96

    static func colors(_ accent: Color) -> [UIColor] {
        let glass = Tones.ink.ui
        let top = glass.mixed(with: Neon.heroNavy, by: 0.3).mixed(with: UIColor(accent), by: 0.24)
        let bottom = glass.mixed(with: Neon.heroNavy, by: 0.38)
        return [top.withAlphaComponent(opacity), bottom.withAlphaComponent(opacity)]
    }
}

/// A vertical gradient drawn by a `CAGradientLayer`: the render server paints it, so it costs
/// the main thread nothing while the views over it animate (a SwiftUI gradient this big was
/// re-rasterized on the CPU every frame). Optional rounded top corners and border.
private struct GradientPlate: UIViewRepresentable {
    let colors: [UIColor]
    var topCornerRadius: CGFloat = 0
    var border: UIColor?
    var borderWidth: CGFloat = 0

    final class PlateView: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }
    }

    func makeUIView(context: Context) -> PlateView {
        let view = PlateView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        let layer = view.layer as! CAGradientLayer
        layer.startPoint = CGPoint(x: 0.5, y: 0)
        layer.endPoint = CGPoint(x: 0.5, y: 1)
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        layer.cornerCurve = .continuous
        return view
    }

    func updateUIView(_ view: PlateView, context: Context) {
        let layer = view.layer as! CAGradientLayer
        let cgColors = colors.map(\.cgColor)
        if (layer.colors as? [CGColor]) != cgColors { layer.colors = cgColors }
        if layer.cornerRadius != topCornerRadius {
            layer.cornerRadius = topCornerRadius
            layer.masksToBounds = topCornerRadius > 0
        }
        if layer.borderWidth != borderWidth { layer.borderWidth = borderWidth }
        if layer.borderColor != border?.cgColor { layer.borderColor = border?.cgColor }
    }
}

/// A one-shot ring of stars and sparkles thrown out from the level-up title.
private struct SparkleBurst: View {
    let colors: [Color]

    @State private var fired = false

    private static let count = 14

    var body: some View {
        ZStack {
            ForEach(0..<Self.count, id: \.self) { i in
                let angle = Double(i) / Double(Self.count) * 2 * .pi
                let reach: CGFloat = i.isMultiple(of: 2) ? 160 : 115
                Image(systemName: i.isMultiple(of: 3) ? "star.fill" : "sparkle")
                    .font(.system(size: i.isMultiple(of: 2) ? 16 : 11, weight: .black))
                    .foregroundStyle(colors[i % colors.count])
                    .scaleEffect(fired ? 1 : 0.2)
                    .offset(x: fired ? cos(angle) * reach : 0, y: fired ? sin(angle) * reach * 0.6 : 0)
                    .opacity(fired ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeOut(duration: 1)) { fired = true }
        }
    }
}

struct UpgradeCard: View {
    /// Where the card stands in the pick beat.
    enum PickState { case idle, chosen, passed }

    let option: UpgradeOption
    let detail: String
    let levelText: String?
    var pick: PickState = .idle
    var reduceMotion = false
    let action: () -> Void

    @State private var shimmer = false
    /// Bumped when this card is chosen, to fire the white flash once.
    @State private var flashes = 0

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: option.symbol)
                    .font(.system(size: 24, weight: .black))
                    .foregroundStyle(option.color)
                    .frame(width: 54, height: 54)
                    .background(option.color.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(option.tag)
                            .font(.caption2.weight(.black))
                            .foregroundStyle(option.rarity.color)
                        if option.rarity != .common {
                            Text(option.rarity.label)
                                .font(.caption2.weight(.black))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .background(option.rarity.color, in: Capsule())
                        }
                    }
                    Text(option.title)
                        .font(.headline.weight(.black))
                        .foregroundStyle(.white)
                    Text(detail)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let levelText {
                        Text(levelText)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(option.color)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(borderStyle, lineWidth: option.rarity >= .legendary ? 2 : 1)
            }
            // Chosen: the border lights in the card's own color, a white flash fades off the
            // face and a check pops in where the eye already is.
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.white)
                    .keyframeAnimator(initialValue: 0.0, trigger: flashes) { face, value in
                        face.opacity(value)
                    } keyframes: { _ in
                        MoveKeyframe(reduceMotion ? 0.2 : 0.45)
                        CubicKeyframe(0, duration: PickBeat.flashFade)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(option.color, lineWidth: 2.5)
                            .opacity(pick == .chosen ? 1 : 0)
                    }
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if pick == .chosen {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22, weight: .black))
                        .foregroundStyle(.black, option.color)
                        .padding(10)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            // The glow around a chosen or legendary card: a hard halo stroke just outside the
            // edge, no blurred shadow (those were rasterized on every frame of the deal).
            // The legendary shimmer only fades the halo's opacity.
            .background {
                if let glow = glowColor {
                    RoundedRectangle(cornerRadius: 20 + Glow.width / 2, style: .continuous)
                        .stroke(glow, lineWidth: Glow.width)
                        .padding(-Glow.width / 2)
                        .opacity(pick == .chosen ? 1 : shimmer ? 1 : Glow.dim)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(CardPressStyle())
        .scaleEffect(reduceMotion ? 1 : pick == .chosen ? PickBeat.chosenScale : pick == .passed ? PickBeat.passedScale : 1)
        .offset(y: reduceMotion || pick != .passed ? 0 : PickBeat.passedDrop)
        .opacity(pick == .passed ? PickBeat.passedOpacity : 1)
        .onAppear {
            guard option.rarity >= .legendary else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) { shimmer = true }
        }
        .onChange(of: pick) { _, state in
            if state == .chosen { flashes += 1 }
        }
    }

    private enum Glow {
        static let width: CGFloat = 5
        /// The legendary halo's low point while it shimmers.
        static let dim = 0.35
    }

    private var glowColor: Color? {
        if pick == .chosen { return option.color.opacity(0.5) }
        return option.rarity >= .legendary ? option.rarity.color.opacity(0.55) : nil
    }

    private var borderStyle: AnyShapeStyle {
        if option.rarity == .fusion {
            return AnyShapeStyle(AngularGradient(colors: [GamePalette.magenta, GamePalette.cyan, GamePalette.gold, GamePalette.magenta], center: .center))
        }
        return AnyShapeStyle(option.rarity == .common ? Color.white.opacity(0.12) : option.rarity.color.opacity(0.8))
    }
}

struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .animation(.spring(duration: 0.15), value: configuration.isPressed)
    }
}
