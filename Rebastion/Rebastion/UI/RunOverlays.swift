import SwiftUI

struct PauseView: View {
    let session: GameSession

    private var engine: GameEngine { session.engine }

    var body: some View {
        VStack(spacing: 18) {
            Text("PAUSADO")
                .font(.system(size: 30, weight: .black, design: .rounded))
                .foregroundStyle(GamePalette.primary)

            BuildSummary(engine: engine)

            QuickSettingsGrid(session: session)

            VStack(spacing: 10) {
                Button("CONTINUAR") { engine.resume() }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Abandonar run") { engine.abandonRun() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .modalCard()
    }
}

struct BuildSummary: View {
    let engine: GameEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SUA BUILD")
                .font(.caption.weight(.black))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                BallChip(type: .basic, level: nil, count: engine.basicBallCount)
                ForEach(engine.ownedSpecialBalls, id: \.type) { entry in
                    BallChip(type: entry.type, level: entry.type.isFusion ? nil : entry.level, count: nil)
                }
            }
            let passives = Passive.allCases.filter { (engine.passiveLevels[$0] ?? 0) > 0 }
            if !passives.isEmpty {
                FlowRow(items: passives) { passive in
                    Label("\(passive.title) \(engine.passiveLevels[passive] ?? 0)", systemImage: passive.symbol)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(passive.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(passive.color.opacity(0.12), in: Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Minimal wrapping row for chips.
struct FlowRow<Item: Hashable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Timing of the game-over card's reveal. The game-over cadence (`SoundEngine.Sound.gameOver`)
/// strikes its chords at 0, 0.32 and 0.7 s, so the card settles first, the score counts up on
/// the last (minor) chord, and the record stamps answer it in major once it has faded.
private enum Tally {
    static let titleSpring = Animation.spring(duration: 0.45, bounce: 0.35)
    static let titleDrop: CGFloat = 1.25
    /// Stat cells rise in one after another under the title.
    static let cellsStart = 0.12
    static let cellStagger = 0.045
    static let cellRise: CGFloat = 12
    static let cellSpring = Animation.spring(duration: 0.4, bounce: 0.3)
    static let countStart = 0.7
    /// Count length grows with the score's digits: 0.55 s for a 2-digit score up to 1.05 s at 6+.
    static func countDuration(_ score: Int) -> Double {
        let digits = Double(String(max(1, score)).count)
        return 0.55 + 0.125 * min(4, max(0, digits - 2))
    }
    static let countReduced = 0.3
    /// Tick spacing slows from `tickFast` to `tickSlow` as the count eases out, like a ratchet
    /// running down; no ticks in the last `tickQuiet` of the count, so the landing stands alone.
    static let tickFast = 0.06
    static let tickSlow = 0.14
    static let tickQuiet = 0.9
    static let tickSteps = 6
    static let landScale = 1.15
    static let recordsDelay = 0.22
    static let recordStagger = 0.2
    static let stampScale: CGFloat = 1.9
    static let stampTilt = -9.0
    static let stampSpring = Animation.spring(duration: 0.36, bounce: 0.45)
    static let coresDelay = 0.25
}

struct GameOverView: View {
    let session: GameSession
    /// Back to the menu with the Lab open, offered when the cores already buy an upgrade.
    var openLab: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownCores = 0
    @State private var shownScore = 0
    /// Title and stat cells in place.
    @State private var revealed = false
    /// The count has landed: the score pops once and the "Recorde" line shows.
    @State private var landed = false
    /// Record chips stamped so far.
    @State private var stamped = 0

    private struct Record: Identifiable {
        let title: String
        let color: Color
        var id: String { title }
    }

    private var records: [Record] {
        guard let reward = session.lastReward else { return [] }
        var list: [Record] = []
        if reward.newBestScore { list.append(Record(title: "NOVO RECORDE!", color: GamePalette.gold)) }
        if reward.newBestWave { list.append(Record(title: "ONDA MÁXIMA!", color: GamePalette.primary)) }
        return list
    }

    var body: some View {
        let stats = session.engine.finalStats ?? RunStats()
        let reward = session.lastReward
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("RUN ENCERRADA")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(GamePalette.coral)
                    .scaleEffect(revealed || reduceMotion ? 1 : Tally.titleDrop)
                    .opacity(revealed ? 1 : 0)
                HStack(spacing: 8) {
                    ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                        RecordChip(title: record.title, color: record.color,
                                   stamped: index < stamped, reduceMotion: reduceMotion)
                    }
                }
            }

            VStack(spacing: 2) {
                Text(shownScore, format: .number)
                    .font(.system(size: 46, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .keyframeAnimator(initialValue: LandPop(), trigger: landed) { score, pop in
                        score
                            .scaleEffect(pop.scale)
                            .shadow(color: .white.opacity(0.7 * pop.glow), radius: 14 * pop.glow)
                    } keyframes: { _ in
                        KeyframeTrack(\.scale) {
                            CubicKeyframe(reduceMotion ? 1 : Tally.landScale, duration: 0.07)
                            SpringKeyframe(1, duration: 0.4, spring: .bouncy)
                        }
                        KeyframeTrack(\.glow) {
                            CubicKeyframe(1, duration: 0.06)
                            CubicKeyframe(0, duration: 0.45)
                        }
                    }
                    .accessibilityLabel(Text("Pontuação \(stats.score.formatted())"))
                // Without a new record, the best run is the target for the next one.
                if reward != nil, reward?.newBestScore != true {
                    Text("Recorde: \(session.profile.profile.bestScore.formatted()) · onda \(session.profile.profile.bestWave)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .opacity(landed ? 1 : 0)
                        .animation(.easeOut(duration: 0.3), value: landed)
                }
            }

            Grid(horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    StatCell(title: "Onda", value: "\(stats.wave)", color: GamePalette.primary)
                        .cascade(0, revealed: revealed, reduceMotion: reduceMotion)
                    StatCell(title: "Nível", value: "\(stats.level)", color: GamePalette.accent)
                        .cascade(1, revealed: revealed, reduceMotion: reduceMotion)
                    StatCell(title: "Abates", value: "\(stats.kills)", color: GamePalette.coral)
                        .cascade(2, revealed: revealed, reduceMotion: reduceMotion)
                }
                GridRow {
                    StatCell(title: "Combo", value: "\(stats.bestCombo)", color: GamePalette.gold)
                        .cascade(3, revealed: revealed, reduceMotion: reduceMotion)
                    StatCell(title: "Chefes", value: "\(stats.bossesDefeated)", color: .orange)
                        .cascade(4, revealed: revealed, reduceMotion: reduceMotion)
                    StatCell(title: "Fusões", value: "\(stats.fusions)", color: GamePalette.magenta)
                        .cascade(5, revealed: revealed, reduceMotion: reduceMotion)
                }
            }

            HStack {
                Text("Núcleos ganhos")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                CoreBadge(amount: shownCores)
            }

            VStack(spacing: 10) {
                let affordable = session.profile.affordableLabUpgrades
                if reward != nil, affordable > 0 {
                    Button(action: openLab) {
                        Label(affordable == 1 ? "1 melhoria disponível no Laboratório" : "\(affordable) melhorias disponíveis no Laboratório",
                              systemImage: "flask.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(GamePalette.gold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(GamePalette.gold.opacity(0.12), in: Capsule())
                            .overlay(Capsule().stroke(GamePalette.gold.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                Button("JOGAR DE NOVO") { session.restart() }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Menu") { session.engine.returnToMenu() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .modalCard()
        .task { await reveal(stats) }
    }

    /// Title and cells settle, the score counts up with ticks and lands, records are stamped,
    /// then the cores roll in. Leaving the card (restart, menu) cancels it mid-way.
    private func reveal(_ stats: RunStats) async {
        let sound = session.feedback.sound
        let haptics = session.feedback.haptics
        shownScore = 0
        shownCores = 0
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Tally.titleSpring) { revealed = true }
        guard await pause(Tally.countStart) else { return }

        let target = stats.score
        if target > 0 {
            let duration = reduceMotion ? Tally.countReduced : Tally.countDuration(target)
            let start = Date()
            var nextTick = 0.0
            while true {
                let elapsed = Date().timeIntervalSince(start)
                let t = min(1, elapsed / duration)
                shownScore = Int(Double(target) * (1 - pow(1 - t, 3)))
                if t >= 1 { break }
                if elapsed >= nextTick, t < Tally.tickQuiet {
                    sound.play(.tally, variant: min(Tally.tickSteps - 1, Int(t * Double(Tally.tickSteps))))
                    nextTick = elapsed + Tally.tickFast + (Tally.tickSlow - Tally.tickFast) * t
                }
                guard await pause(1.0 / 60) else { return }
            }
        }
        shownScore = target
        sound.play(.tallyLand)
        haptics.impact(.rigid, intensity: 0.6)
        landed = true

        let records = self.records
        if !records.isEmpty {
            guard await pause(Tally.recordsDelay) else { return }
            for index in records.indices {
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Tally.stampSpring) { stamped = index + 1 }
                sound.play(.recordStamp, variant: index)
                if index == 0 { haptics.notify(.success) } else { haptics.impact(.medium) }
                if index < records.count - 1 {
                    guard await pause(Tally.recordStagger) else { return }
                }
            }
        }

        guard await pause(Tally.coresDelay) else { return }
        if stats.coresEarned > 0 { sound.play(.gem, volume: 0.8) }
        withAnimation(.easeOut(duration: 0.9)) {
            shownCores = stats.coresEarned
        }
    }

    /// Sleeps; false when the card went away meanwhile.
    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}

/// The score's one-shot pop when the count lands.
private struct LandPop {
    var scale = 1.0
    var glow = 0.0
}

/// A record chip, stamped onto the card: it drops from big and tilted with a spring, and a
/// ring in its colour puffs out once. Hidden (but laid out) until stamped.
private struct RecordChip: View {
    let title: String
    let color: Color
    var stamped = true
    var reduceMotion = false

    var body: some View {
        // One line even with both chips on a narrow phone (it used to wrap "ONDA MÁXIMA!").
        Text(title)
            .font(.headline.weight(.black))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(.black)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(color, in: Capsule())
            .shadow(color: color, radius: 10)
            .background {
                Capsule()
                    .stroke(color, lineWidth: 2)
                    .keyframeAnimator(initialValue: StampRing(), trigger: stamped) { ring, value in
                        ring.scaleEffect(value.scale).opacity(value.opacity)
                    } keyframes: { _ in
                        KeyframeTrack(\.scale) {
                            MoveKeyframe(1)
                            CubicKeyframe(reduceMotion ? 1.15 : 1.5, duration: 0.42)
                        }
                        KeyframeTrack(\.opacity) {
                            MoveKeyframe(0.8)
                            CubicKeyframe(0, duration: 0.42)
                        }
                    }
            }
            .scaleEffect(stamped || reduceMotion ? 1 : Tally.stampScale)
            .rotationEffect(.degrees(stamped || reduceMotion ? 0 : Tally.stampTilt))
            .opacity(stamped ? 1 : 0)
            .accessibilityHidden(!stamped)
    }
}

private struct StampRing {
    var scale = 1.0
    var opacity = 0.0
}

private extension View {
    /// Stat cell rising into place, `index` steps after the first.
    func cascade(_ index: Int, revealed: Bool, reduceMotion: Bool) -> some View {
        opacity(revealed ? 1 : 0)
            .offset(y: revealed || reduceMotion ? 0 : Tally.cellRise)
            .animation((reduceMotion ? .easeOut(duration: 0.2) : Tally.cellSpring)
                .delay(Tally.cellsStart + Double(index) * Tally.cellStagger), value: revealed)
    }
}

struct StatCell: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.weight(.black).monospacedDigit())
                .foregroundStyle(color)
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
