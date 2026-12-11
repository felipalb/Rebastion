import SwiftUI
import UIKit

/// Decoded boss intro frames (`<base>_Intro_01…04`, drawn at iPhone screen size). A full-screen
/// frame is about 12 MB decoded, so only one boss's set is held: decoded in the background during
/// the wave before the boss, dropped once the intro is over.
@MainActor
enum BossIntroArt {
    private static var loaded: (variant: BossVariant, frames: [UIImage])?
    private static var preparing: BossVariant?

    static func frames(for variant: BossVariant) -> [UIImage] {
        if let loaded, loaded.variant == variant { return loaded.frames }
        // Not prepared in time: fall back to lazy images, decoded on first draw.
        let frames = names(variant).compactMap { UIImage(named: $0) }
        loaded = (variant, frames)
        return frames
    }

    static func prepare(_ variant: BossVariant) {
        guard loaded?.variant != variant, preparing != variant else { return }
        preparing = variant
        let names = names(variant)
        Task {
            var frames: [UIImage] = []
            for name in names {
                guard let image = UIImage(named: name) else { continue }
                frames.append(await image.byPreparingForDisplay() ?? image)
            }
            guard preparing == variant else { return }
            preparing = nil
            loaded = (variant, frames)
        }
    }

    static func release() {
        loaded = nil
    }

    /// Mecha and Seraph cards are animated scenes: frame 1 types the subtitle, frames 2…4 loop the
    /// boss hovering and its signature attack hitting the hero. The others play once and hold.
    static func loops(_ variant: BossVariant) -> Bool {
        variant == .mecha || variant == .seraph
    }

    private static func names(_ variant: BossVariant) -> [String] {
        (1...SpriteAnimations.frameCount).map { "\(variant.animationBase)_Intro_0\($0)" }
    }
}

/// Reads the engine's intro clock on its own, so only this layer redraws every frame of the intro.
struct BossIntroLayer: View {
    let engine: GameEngine

    var body: some View {
        if let time = engine.bossIntroElapsed {
            BossIntroCard(
                frames: BossIntroArt.frames(for: engine.bossVariant),
                loops: BossIntroArt.loops(engine.bossVariant),
                time: time
            )
            .onDisappear { BossIntroArt.release() }
        }
    }
}

/// FÚRIA TOTAL: a short spell card before a boss's final phase. Uses `<base>_SpellIntro_01…04`
/// when the boss has them; otherwise a black slash card with the attack name.
struct SpellCutInLayer: View {
    let engine: GameEngine

    var body: some View {
        if let time = engine.spellCutInElapsed {
            SpellCutInCard(variant: engine.bossVariant, time: time)
        }
    }
}

private struct SpellCutInCard: View {
    let variant: BossVariant
    let time: Double

    private var frames: [UIImage] {
        (1...SpriteAnimations.frameCount).compactMap { UIImage(named: "\(variant.animationBase)_SpellIntro_0\($0)") }
    }

    var body: some View {
        let duration = GameEngine.spellCutInDuration
        let enter = min(1, time / 0.12)
        let exit = max(0, (time - (duration - 0.2)) / 0.2)
        let frames = frames
        ZStack {
            Color.black.opacity(0.55)
            if !frames.isEmpty {
                Image(uiImage: frames[min(frames.count - 1, Int(time / 0.11) % frames.count)])
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(1.04 + 0.05 * time / duration)
                    .clipped()
            } else {
                // Diagonal band sweeping in with the attack's name.
                VStack(spacing: 6) {
                    Text("FÚRIA TOTAL")
                        .font(.system(size: 44, weight: .black, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [GamePalette.coral, GamePalette.gold], startPoint: .leading, endPoint: .trailing))
                        .shadow(color: GamePalette.coral.opacity(0.8), radius: 12)
                    Text(variant.title)
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(.white.opacity(0.85))
                        .tracking(2)
                }
                .padding(.vertical, 26)
                .frame(maxWidth: .infinity)
                .background {
                    Rectangle()
                        .fill(.black)
                        .overlay(alignment: .top) { Rectangle().fill(GamePalette.coral).frame(height: 3) }
                        .overlay(alignment: .bottom) { Rectangle().fill(GamePalette.coral).frame(height: 3) }
                }
                .rotationEffect(.degrees(-8))
                .offset(x: (1 - enter) * -500 + (exit * 500))
                .scaleEffect(1.15)
            }
        }
        .opacity(min(enter, 1 - exit))
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityLabel("Fúria total")
    }
}

/// The boss's cutscene over the whole screen: fades in, plays the frames (once and holding the last,
/// or looping the action frames), with a slow push-in, then fades out.
private struct BossIntroCard: View {
    let frames: [UIImage]
    let loops: Bool
    let time: Double

    private static let frameStep = 0.13
    private static let fadeIn = 0.15
    private static let fadeOut = 0.3
    /// Looping cards: how long frame 1 (subtitle still typing) stays up before the loop starts.
    private static let loopLead = 0.3
    private static let loopStep = 0.14

    /// One-shot: 1, 2, 3, 4, 4, 4…  Looping: 1, then 2, 3, 4, 3, 2, 3, 4… so the hover bobs smoothly.
    private var frameIndex: Int {
        let count = frames.count
        guard loops, count > 2 else { return min(count - 1, Int(time / Self.frameStep)) }
        guard time >= Self.loopLead else { return 0 }
        let cycle = Array(1..<count) + Array((2..<count - 1).reversed())
        return cycle[Int((time - Self.loopLead) / Self.loopStep) % cycle.count]
    }

    var body: some View {
        let duration = GameEngine.bossIntroDuration
        let holdUntil = duration - Self.fadeOut
        let enter = min(1, time / Self.fadeIn)
        let exit = max(0, (time - holdUntil) / Self.fadeOut)
        Color.black
            .overlay {
                if !frames.isEmpty {
                    Image(uiImage: frames[frameIndex])
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(1 + 0.04 * min(time, holdUntil) / holdUntil)
                }
            }
            .clipped()
            .opacity(min(enter, 1 - exit))
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
