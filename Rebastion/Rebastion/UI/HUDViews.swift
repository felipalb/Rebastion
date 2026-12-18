import SwiftUI

struct HUDHeader: View {
    let engine: GameEngine

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 3) {
                ScoreView(score: engine.score, combo: engine.combo)
                // Fixed-height slot so the combo appearing never resizes the arena.
                ZStack {
                    if engine.combo >= 2 {
                        ComboChip(combo: engine.combo, multiplier: engine.comboMultiplier)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(height: 24)
                .animation(.spring(duration: 0.25, bounce: 0.5), value: engine.combo >= 2)
            }

            HStack(alignment: .center) {
                LivesView(lives: engine.lives)

                Spacer(minLength: 0)

                Button {
                    engine.pause()
                } label: {
                    Image(systemName: "pause.fill")
                        .font(.headline)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pausar")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .foregroundStyle(.white)
    }
}

/// Big glowing score. Pops on every gain and glows hotter (combo color) while a combo runs.
struct ScoreView: View {
    let score: Int
    let combo: Int

    private var glow: Color { combo >= 2 ? ComboChip.color(for: combo) : GamePalette.gold }

    var body: some View {
        Text(score, format: .number)
            .font(.system(size: 34, weight: .black, design: .rounded).monospacedDigit())
            .foregroundStyle(LinearGradient(colors: [.white, GamePalette.gold], startPoint: .top, endPoint: .bottom))
            .shadow(color: glow.opacity(0.75), radius: combo >= 2 ? 10 : 6)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: 190)
            .contentTransition(.numericText(value: Double(score)))
            .animation(.snappy(duration: 0.2), value: score)
            .keyframeAnimator(initialValue: 1.0, trigger: score) { content, scale in
                content.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    SpringKeyframe(1.12, duration: 0.08)
                    SpringKeyframe(1.0, duration: 0.2)
                }
            }
            .accessibilityLabel("Pontuação")
            .accessibilityValue("\(score)")
    }
}

/// One heart with a "3x" life count badged on its bottom-right corner, sized to read at a glance.
/// Shakes and flashes white on damage, bounces green on heal, and throbs when one life is left.
struct LivesView: View {
    let lives: Int

    @State private var hurtTrigger = 0
    @State private var healTrigger = 0
    @State private var flash: Color?

    private var critical: Bool { lives == 1 }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "heart.fill")
                .font(.system(size: 19, weight: .black))
                .foregroundStyle(flash ?? GamePalette.coral)
                .shadow(color: GamePalette.coral.opacity(0.9), radius: 3)
                .symbolEffect(.bounce, value: healTrigger)
                .symbolEffect(.pulse, isActive: critical)
                .frame(width: 38, height: 38)
                .background(GamePalette.coral.opacity(critical ? 0.3 : 0.16), in: Circle())
                .overlay(Circle().stroke((flash ?? GamePalette.coral).opacity(critical ? 1 : 0.6), lineWidth: critical ? 2 : 1.5))
                .shadow(color: GamePalette.coral.opacity(critical ? 0.7 : 0.35), radius: critical ? 10 : 6)
            Text("\(lives)x")
                .font(.system(size: 13, weight: .black, design: .rounded).monospacedDigit())
                .foregroundStyle(GamePalette.ink)
                .contentTransition(.numericText(value: Double(lives)))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(flash ?? .white, in: Capsule())
                .overlay(Capsule().stroke(GamePalette.ink, lineWidth: 1.5))
                .offset(x: 10, y: 4)
        }
        .phaseAnimator([1.0, 1.06], trigger: critical) { content, scale in
            content.scaleEffect(critical ? scale : 1)
        } animation: { _ in .easeInOut(duration: 0.45) }
        .keyframeAnimator(initialValue: 0.0, trigger: hurtTrigger) { content, x in
            content.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(-7, duration: 0.05)
                LinearKeyframe(7, duration: 0.07)
                LinearKeyframe(-5, duration: 0.07)
                LinearKeyframe(4, duration: 0.07)
                LinearKeyframe(0, duration: 0.06)
            }
        }
        .animation(.snappy, value: lives)
        .onChange(of: lives) { old, new in
            guard new != old else { return }
            if new < old { hurtTrigger += 1 } else { healTrigger += 1 }
            withAnimation(.easeOut(duration: 0.08)) { flash = new < old ? .white : GamePalette.lime }
            withAnimation(.easeIn(duration: 0.45).delay(0.15)) { flash = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vidas")
        .accessibilityValue("\(lives)")
    }
}

struct ComboChip: View {
    let combo: Int
    let multiplier: Double

    static func color(for combo: Int) -> Color {
        switch combo {
        case ..<10: GamePalette.primary
        case ..<25: GamePalette.gold
        case ..<50: GamePalette.accent
        case ..<100: GamePalette.coral
        default: GamePalette.magenta
        }
    }

    private var color: Color { Self.color(for: combo) }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "flame.fill")
                .symbolEffect(.bounce, value: combo)
            Text("COMBO \(combo)")
                .contentTransition(.numericText(value: Double(combo)))
            Text("x\(multiplier, specifier: "%.1f")")
                .padding(.horizontal, 5)
                .background(.black.opacity(0.85), in: Capsule())
                .foregroundStyle(color)
        }
        .font(.system(size: 14, weight: .black, design: .rounded).monospacedDigit())
        .foregroundStyle(.black)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(color, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.6), lineWidth: 1))
        .shadow(color: color.opacity(0.9), radius: 8)
        .keyframeAnimator(initialValue: 1.0, trigger: combo) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            KeyframeTrack {
                SpringKeyframe(1.15, duration: 0.07)
                SpringKeyframe(1.0, duration: 0.2)
            }
        }
        .animation(.snappy(duration: 0.15), value: combo)
    }
}

struct BossBar: View {
    let ratio: Double
    let title: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption.weight(.black))
                .foregroundStyle(GamePalette.coral)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule()
                        .fill(LinearGradient(colors: [GamePalette.coral, .orange], startPoint: .leading, endPoint: .trailing))
                        .frame(width: proxy.size.width * ratio)
                        .shadow(color: GamePalette.coral, radius: 6)
                    ForEach([0.33, 0.66], id: \.self) { mark in
                        Rectangle()
                            .fill(.black.opacity(0.6))
                            .frame(width: 2)
                            .offset(x: proxy.size.width * mark)
                    }
                }
            }
            .frame(height: 10)
            .animation(.easeOut(duration: 0.15), value: ratio)
        }
        .padding(.horizontal, 40)
    }
}

struct BannerView: View {
    let banner: Banner

    private var color: Color {
        switch banner.style {
        case .wave: GamePalette.primary
        case .boss: GamePalette.coral
        case .combo: GamePalette.gold
        case .fusion: GamePalette.accent
        case .clear: GamePalette.primary
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(banner.title)
                .font(.system(size: banner.style == .combo ? 30 : 34, weight: .black, design: .rounded))
                .foregroundStyle(color)
                // One line, shrunk to fit: "ARMADURA COMPLETA" is ~402 pt at 34 pt, wider than
                // the iPhone 16e (390 pt), and a two-line title jumps the banner's height.
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .shadow(color: color.opacity(0.9), radius: 12)
            if let modifier {
                WaveModifierLine(modifier: modifier)
            } else if let subtitle = banner.subtitle {
                Text(subtitle)
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 22)
        .multilineTextAlignment(.center)
    }

    /// A wave with a modifier ("FRENESI") gets a badge and a hint; the engine fills `Banner.modifier`.
    private var modifier: WaveModifier? {
        guard banner.style == .wave, let modifier = banner.modifier, modifier != .standard else { return nil }
        return modifier
    }
}

// MARK: - Wave modifier on the banner

/// How a wave modifier reads on the banner: a two-to-three word hint and a wordless badge.
/// Presentation only: the rules live in `GameEngine` (`descentSpeed`, `healthScale`, spawn).
extension WaveModifier {
    var bannerHint: String {
        switch self {
        case .standard: ""
        case .frenzy: "rápidos e frágeis"
        case .armored: "duros e lentos"
        case .swarm: "muitos e sem trégua"
        }
    }

    var bannerTint: Color {
        switch self {
        case .standard: GamePalette.primary
        case .frenzy: GamePalette.coral
        case .armored: Color(red: 0.66, green: 0.76, blue: 0.95)
        case .swarm: GamePalette.lime
        }
    }
}

/// Badge, then the modifier's name over its hint. The badge pops in a beat after the title.
private struct WaveModifierLine: View {
    let modifier: WaveModifier
    @State private var shown = false

    var body: some View {
        HStack(spacing: 10) {
            WaveModifierBadge(modifier: modifier)
                .scaleEffect(shown ? 1 : 0.2)
                .rotationEffect(.degrees(shown ? 0 : -40))
                .opacity(shown ? 1 : 0)
            VStack(alignment: .leading, spacing: 0) {
                Text(modifier.title)
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(modifier.bannerTint)
                    .shadow(color: modifier.bannerTint.opacity(0.7), radius: 6)
                Text(modifier.bannerHint)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .opacity(shown ? 1 : 0)
                    .offset(x: shown ? 0 : -8)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.leading)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(modifier.title.capitalized): \(modifier.bannerHint)")
        .onAppear {
            withAnimation(.spring(duration: 0.4, bounce: 0.5).delay(0.12)) { shown = true }
        }
    }
}

/// Wordless sign of the modifier, drawn with the enemies' own art: a Runner with speed streaks
/// (frenzy), a Tank behind a shield (armored), a pack of three Grunts (swarm).
private struct WaveModifierBadge: View {
    let modifier: WaveModifier
    private static let side: CGFloat = 46

    var body: some View {
        ZStack {
            Circle()
                .fill(modifier.bannerTint.opacity(0.18))
            Circle()
                .strokeBorder(modifier.bannerTint, lineWidth: 2)
                .shadow(color: modifier.bannerTint.opacity(0.8), radius: 6)
            art
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var art: some View {
        switch modifier {
        case .frenzy:
            ZStack {
                // Streaks trail to the left and flicker, the Runner jitters forward.
                VStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule()
                            .fill(modifier.bannerTint)
                            .frame(width: i == 1 ? 14 : 9, height: 2.5)
                    }
                }
                .offset(x: -13)
                .phaseAnimator([0.35, 1.0]) { content, a in
                    content.opacity(a)
                } animation: { _ in .linear(duration: 0.09) }
                sprite("SpriteRunner_Move_01", side: 44)
                    .offset(x: 3)
                    .phaseAnimator([0.0, 2.5]) { content, dx in
                        content.offset(x: dx)
                    } animation: { _ in .easeInOut(duration: 0.08) }
            }
        case .armored:
            ZStack(alignment: .bottomTrailing) {
                // Heavy, slow bob; the shield is the armor.
                sprite("SpriteTank_Move_01", side: 50)
                    .phaseAnimator([0.0, 1.5]) { content, dy in
                        content.offset(y: dy)
                    } animation: { _ in .easeInOut(duration: 0.55) }
                Image(systemName: "shield.fill")
                    .font(.system(size: 15, weight: .black))
                    .foregroundStyle(modifier.bannerTint)
                    .shadow(color: .black.opacity(0.8), radius: 1.5)
                    .offset(x: -3, y: -4)
            }
            .frame(width: Self.side, height: Self.side)
        case .swarm:
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let spot: [CGSize] = [CGSize(width: -9, height: 6), CGSize(width: 9, height: 6), CGSize(width: 0, height: -7)]
                    sprite("SpriteGrunt_Move_01", side: 32)
                        .offset(spot[i])
                        .phaseAnimator([0.0, -2.0]) { content, dy in
                            content.offset(y: dy)
                        } animation: { _ in .easeInOut(duration: 0.22 + 0.05 * Double(i)) }
                }
            }
        case .standard:
            EmptyView()
        }
    }

    private func sprite(_ name: String, side: CGFloat) -> some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
    }
}

struct HUDFooter: View {
    let engine: GameEngine

    var body: some View {
        VStack(spacing: 8) {
            UltimateChargeBar(
                charge: engine.specialEnergy,
                kind: engine.config.ultimate,
                cooldown: engine.pulseCooldownSeconds,
                jammed: engine.ultimateJammed,
                holdRatio: { engine.ultimateHoldRatio }
            )

            // No ultimate button: it fires on its own once full. The bar burns down like a fuse,
            // and the rings closing on the hero and the glowing edges say it's about to go.
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    BallChip(type: .basic, level: nil, count: engine.basicBallCount)
                    // A new ball (or a fusion taking two slots' place) springs in; the ones fused
                    // away shrink out, and the empty slots slide over.
                    ForEach(engine.ownedSpecialBalls, id: \.type) { entry in
                        BallChip(type: entry.type, level: entry.type.isFusion ? nil : entry.level, count: nil)
                            .transition(.scale(scale: 0.2).combined(with: .opacity))
                    }
                    ForEach(0..<max(0, engine.maxSlots - engine.specialSlotsUsed), id: \.self) { _ in
                        Circle()
                            .strokeBorder(.white.opacity(0.15), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                            .frame(width: 34, height: 34)
                    }
                }
                .animation(.spring(duration: 0.45, bounce: 0.5), value: engine.ownedSpecialBalls.map(\.type))
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// The ultimate's charge, above the ball chips: fills in the ultimate's own color and shows the
/// percentage. Full, it reads "CHEIA" and burns down like a fuse (a white-hot spark eating the
/// bar from the right, `holdRatio` 0 → 1) until the ultimate fires on its own. During the
/// post-ultimate cooldown it counts the seconds instead.
struct UltimateChargeBar: View {
    let charge: Double
    let kind: UltimateKind
    let cooldown: Int
    /// The evolved Mecha jams the reactor: the bar greys out and stops charging.
    var jammed = false
    /// How far the full charge has waited toward its forced shot (0…1). Read every frame while
    /// full (the engine doesn't publish it), so it's a closure.
    var holdRatio: () -> Double = { 0 }
    /// Two seconds after it fills, the icon stops pulsing so the HUD settles down.
    @State private var settled = false
    /// Bumped when the reactor jams (short lock pulse) and when it frees up (spring pop).
    @State private var jamTrigger = 0
    @State private var unlockTrigger = 0

    private var ratio: Double { min(1, max(0, charge)) }
    private var ready: Bool { ratio >= 1 }
    private var percent: Int { Int((ratio * 100).rounded(.down)) }
    private var locked: Bool { jammed && !ready }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: locked ? "lock.fill" : kind.symbol)
                .font(.system(size: 11, weight: .black))
                .foregroundStyle(locked ? Color.red : ready ? .white : kind.color)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 38, alignment: .leading)
                .symbolEffect(.pulse, isActive: ready && !settled)
                .symbolEffect(.bounce, value: jamTrigger)
                .modifier(UnlockPop(trigger: unlockTrigger, peak: 1.45))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule()
                        .fill(LinearGradient(colors: jammed && !ready ? [.gray.opacity(0.5), .gray.opacity(0.7)] : [kind.color.opacity(0.7), kind.color],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: proxy.size.width * ratio)
                        .shadow(color: (jammed && !ready ? Color.clear : kind.color).opacity(ready ? 1 : 0.6), radius: ready ? 6 : 3)
                    ForEach([0.25, 0.5, 0.75], id: \.self) { mark in
                        Rectangle()
                            .fill(GamePalette.ink.opacity(0.7))
                            .frame(width: 1.5)
                            .offset(x: proxy.size.width * mark)
                    }
                    if ready && !jammed {
                        fuse(width: proxy.size.width)
                    }
                }
            }
            .frame(height: 6)
            .phaseAnimator([1.0, 0.55], trigger: ready) { content, glow in
                content.opacity(ready ? glow : 1)
            } animation: { _ in .easeInOut(duration: 0.5) }
            .animation(.easeOut(duration: 0.2), value: ratio)
            .animation(.easeOut(duration: 0.35), value: locked)
            Group {
                if locked {
                    Text("TRAVADA")
                        .foregroundStyle(.red)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .modifier(JamPulse(trigger: jamTrigger))
                } else if cooldown > 0 {
                    Text("\(cooldown)s")
                        .foregroundStyle(.white.opacity(0.5))
                } else if ready {
                    Text("CHEIA")
                        .foregroundStyle(kind.color)
                } else {
                    Text("\(percent)%")
                        .foregroundStyle(kind.color)
                        .contentTransition(.numericText(value: Double(percent)))
                }
            }
            .font(.system(size: 11, weight: .black, design: .rounded).monospacedDigit())
            // "TRAVADA" is ~57 pt in this font: shrink it into the slot instead of breaking
            // into "TRAVAD / A" on narrow phones (iPhone 16e).
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 50, alignment: .trailing)
            .modifier(UnlockPop(trigger: unlockTrigger, peak: 1.3))
            .animation(.snappy(duration: 0.2), value: percent)
            .animation(.spring(duration: 0.4, bounce: 0.5), value: locked)
        }
        .onChange(of: locked) { _, now in
            if now { jamTrigger += 1 } else { unlockTrigger += 1 }
        }
        .task(id: ready) {
            settled = false
            guard ready else { return }
            try? await Task.sleep(for: .seconds(UltimateReadyEdges.attention))
            settled = true
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Carga da ultimate")
        .accessibilityValue(locked ? "Travada" : ready ? "Cheia, dispara sozinha" : "\(percent)%")
    }

    /// The fuse: the burnt stretch on the right goes dark and a white-hot spark with a small
    /// glow sits on the burning point, flickering.
    private func fuse(width: CGFloat) -> some View {
        TimelineView(.animation) { context in
            let burnt = CGFloat(min(1, max(0, holdRatio())))
            let x = width * (1 - burnt)
            let flicker = 0.75 + 0.25 * sin(context.date.timeIntervalSinceReferenceDate * 40)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(GamePalette.ink.opacity(0.75))
                    .frame(width: max(0, width - x))
                    .offset(x: x)
                Circle()
                    .fill(.white)
                    .frame(width: 7, height: 7)
                    .shadow(color: kind.color, radius: 5)
                    .shadow(color: .white.opacity(flicker), radius: 2)
                    .scaleEffect(0.85 + 0.3 * flicker)
                    .offset(x: x - 3.5)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Spring overshoot when the ultimate comes back from the jam: pops past `peak` and settles.
private struct UnlockPop: ViewModifier {
    let trigger: Int
    let peak: CGFloat

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, scale in
            view.scaleEffect(scale)
        } keyframes: { _ in
            KeyframeTrack {
                SpringKeyframe(peak, duration: 0.1, spring: .snappy)
                SpringKeyframe(1.0, duration: 0.45, spring: .bouncy(duration: 0.45, extraBounce: 0.15))
            }
        }
    }
}

/// A ring bursting off a chip (scale 1 → 1.8, fading) whenever `trigger` changes.
private struct LevelFlash: ViewModifier {
    let trigger: Int
    let color: Color

    func body(content: Content) -> some View {
        content.overlay {
            Circle()
                .stroke(color, lineWidth: 2)
                .frame(width: 34, height: 34)
                .keyframeAnimator(initialValue: 1.0, trigger: trigger) { ring, t in
                    ring.scaleEffect(1 + 0.8 * t).opacity(1 - t)
                } keyframes: { _ in
                    KeyframeTrack {
                        LinearKeyframe(0, duration: 0)
                        CubicKeyframe(1, duration: 0.45)
                    }
                }
                .allowsHitTesting(false)
        }
    }
}

/// Short throb as the reactor locks: two quick beats, then still (no endless pulsing).
private struct JamPulse: ViewModifier {
    let trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, scale in
            view.scaleEffect(scale)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(1.0, duration: 0.12)
                SpringKeyframe(1.22, duration: 0.08)
                SpringKeyframe(1.0, duration: 0.14)
                SpringKeyframe(1.14, duration: 0.08)
                SpringKeyframe(1.0, duration: 0.2)
            }
        }
    }
}

struct BallChip: View {
    let type: BallType
    let level: Int?
    let count: Int?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: type.symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(type.color)
                .frame(width: 34, height: 34)
                .background(type.color.opacity(0.16), in: Circle())
                .overlay(Circle().stroke(type.color.opacity(type.isFusion ? 1 : 0.5), lineWidth: type.isFusion ? 2 : 1))
                .shadow(color: type.isFusion ? type.color : .clear, radius: 5)
            if let count {
                Text("\(count)")
                    .font(.system(size: 10, weight: .black).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 4)
                    .background(.white, in: Capsule())
            } else if let level {
                HStack(spacing: 1) {
                    ForEach(0..<BallType.maxLevel, id: \.self) { i in
                        Circle()
                            .fill(i < level ? type.color : .white.opacity(0.2))
                            .frame(width: 4, height: 4)
                    }
                }
                .padding(2)
                .background(.black.opacity(0.7), in: Capsule())
                .offset(x: -6, y: 2)
            }
        }
        // Levelling up: the chip pops and a ring of the ball's color bursts off it.
        .modifier(LevelFlash(trigger: level ?? 0, color: type.color))
        .modifier(UnlockPop(trigger: level ?? 0, peak: 1.28))
        .accessibilityLabel(type.title)
    }
}

/// Says what the full bar means while the ultimate waits for its moment. First run only; the
/// fuse on the bar and the glowing edges carry it on every run.
struct UltimateReadyHint: View {
    let kind: UltimateKind

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: kind.symbol)
            Text("ULTIMATE CHEIA · DISPARA SOZINHA")
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.system(size: 12, weight: .black))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(GamePalette.ink.opacity(0.85), in: Capsule())
        .overlay(Capsule().stroke(kind.color, lineWidth: 1.5))
        .foregroundStyle(kind.color)
        .shadow(color: kind.color.opacity(0.6), radius: 8)
        .accessibilityHidden(true)
    }
}

/// First run only: enemies are in view but out of the auto-aim lane and the player hasn't
/// touched the arena yet. Gone for good on the first drag or tap.
struct MoveHint: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.draw.fill")
            Text("ARRASTE PARA MOVER · TOQUE PARA MIRAR")
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.system(size: 12, weight: .black))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(GamePalette.ink.opacity(0.85), in: Capsule())
        .overlay(Capsule().stroke(GamePalette.primary, lineWidth: 1.5))
        .foregroundStyle(GamePalette.primary)
        .shadow(color: GamePalette.primary.opacity(0.6), radius: 8)
        .phaseAnimator([1.0, 1.06]) { content, scale in
            content.scaleEffect(scale)
        } animation: { _ in .easeInOut(duration: 0.5) }
        .accessibilityHidden(true)
    }
}

/// Red pulsing edges over the arena when the player is down to their last life.
struct LastLifeVignette: View {
    var body: some View {
        Rectangle()
            .fill(RadialGradient(colors: [.clear, .clear, GamePalette.coral.opacity(0.55)], center: .center, startRadius: 0, endRadius: 420))
            .phaseAnimator([0.35, 0.9]) { content, opacity in
                content.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.6) }
    }
}

/// "About to fire": while the full ultimate waits for its moment, the screen edges glow in the
/// hero's orange, brighter and pulsing faster as the fuse burns (`holdRatio` 0 → 1, forced shot
/// at 1): from dark at 1.5 Hz to full at 6 Hz. Nothing shows while the charge is just held
/// (empty screen); the overlay leaves the moment the ultimate fires.
struct UltimateReadyEdges: View {
    /// Seconds the bar's icon keeps pulsing once the ultimate is full.
    static let attention = 2.0
    private static let slowRate = 1.5
    private static let fastRate = 6.0

    let holdRatio: () -> Double

    private let color = GamePalette.heroOrange
    private let depth: CGFloat = 28

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let r = min(1, max(0, holdRatio()))
            // Phase of a chirp whose rate climbs linearly with the fuse, so it never jumps.
            let t = r * GameEngine.ultimateMaxHold
            let cycles = Self.slowRate * t + (Self.fastRate - Self.slowRate) * t * t / (2 * GameEngine.ultimateMaxHold)
            let beat = 0.5 + 0.5 * cos(2 * Double.pi * cycles)
            edges.opacity(pow(r, 0.7) * (0.45 + 0.55 * beat))
        }
    }

    private var edges: some View {
        ZStack {
            edge(.top)
            edge(.bottom)
            edge(.leading)
            edge(.trailing)
            Rectangle().strokeBorder(color.opacity(0.9), lineWidth: 2.5)
        }
    }

    private func edge(_ edge: Edge) -> some View {
        let start: UnitPoint, end: UnitPoint, alignment: Alignment
        switch edge {
        case .top: (start, end, alignment) = (.top, .bottom, .top)
        case .bottom: (start, end, alignment) = (.bottom, .top, .bottom)
        case .leading: (start, end, alignment) = (.leading, .trailing, .leading)
        case .trailing: (start, end, alignment) = (.trailing, .leading, .trailing)
        }
        let horizontal = edge == .top || edge == .bottom
        return LinearGradient(colors: [color.opacity(0.7), color.opacity(0)], startPoint: start, endPoint: end)
            .frame(width: horizontal ? nil : depth, height: horizontal ? depth : nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }
}
