import SwiftUI
import SpriteKit

/// Owns the long-lived game objects so the SpriteKit scene survives SwiftUI view updates.
@MainActor
@Observable
final class GameSession {
    let engine: GameEngine
    let feedback: FeedbackHub
    let profile: ProfileStore
    let gameCenter: GameCenterService
    @ObservationIgnored let scene: GameScene
    var lastReward: RunReward?
    /// True for the brief beat between tapping "Começar run" and the run going live,
    /// while the home screen chrome fades off the arena.
    private(set) var isLaunching = false

    init() {
        let engine = GameEngine()
        let feedback = FeedbackHub()
        let profile = ProfileStore()
        self.engine = engine
        self.feedback = feedback
        self.profile = profile
        self.gameCenter = GameCenterService()
        self.scene = GameScene(engine: engine, feedback: feedback)
        feedback.apply(profile.profile.settings)
        scene.showDamageNumbers = profile.profile.settings.damageNumbers
        profile.onSave = { [gameCenter] in gameCenter.sync($0) }
        previewHero()
    }

    /// Home screen → run: let the menu fade off the arena first, then start.
    func launchRun() {
        guard engine.phase == .menu, !isLaunching else { return }
        isLaunching = true
        feedback.sound.play(.select)
        feedback.haptics.impact(.light)
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            start()
            isLaunching = false
        }
    }

    func previewHero() {
        engine.preview(profile.runConfig())
    }

    func start() {
        lastReward = nil
        engine.start(config: profile.runConfig())
    }

    func restart() {
        start()
    }

    func commitRun() {
        guard let stats = engine.finalStats, lastReward == nil else { return }
        // Boss test runs (debug only) don't touch the profile or Game Center.
        guard GameEngine.bossTest == nil else { return }
        #if DEBUG
        // Neither do autopilot and wave-test validation runs.
        guard !GameEngine.autoPlay, GameEngine.waveTest == nil else { return }
        #endif
        lastReward = profile.record(stats)
        gameCenter.submitScores(stats)
    }

    func updateSettings(_ settings: GameSettings) {
        profile.updateSettings(settings)
        feedback.apply(settings)
        scene.showDamageNumbers = settings.damageNumbers
    }
}

struct ContentView: View {
    @State private var session = GameSession()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            GamePalette.background.ignoresSafeArea()
            GameView(session: session)
        }
        .preferredColorScheme(.dark)
        .onChange(of: session.engine.phase) { _, phase in
            if phase == .gameOver { session.commitRun() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session.engine.pause() }
        }
        .task {
            session.gameCenter.authenticate(syncing: session.profile.profile)
            #if DEBUG
            // Debug only: launching with `-autoStart YES` jumps straight into a run (pairs with
            // `-bossTest <boss>`), so a change can be checked on the simulator without taps.
            if UserDefaults.standard.bool(forKey: "autoStart") {
                try? await Task.sleep(for: .seconds(1.5))
                session.start()
            }
            // `-appStoreShot <mode>` (combat, combat_storm, fusion, boss_seraph…) stages a frozen
            // App Store screenshot scene.
            if let mode = UserDefaults.standard.string(forKey: "appStoreShot") {
                try? await Task.sleep(for: .seconds(1.5))
                session.engine.configureAppStoreShot(mode)
            }
            #endif
        }
    }
}

/// The arena is also the home screen: on the menu the same scene shows the idle hero with no
/// enemies, and the header, arena and footer slots hold menu chrome instead of the HUD. Both
/// layers stay laid out so the arena never changes size when one swaps for the other.
struct GameView: View {
    let session: GameSession

    @State private var sheet: MenuSheet?
    /// Set for a moment on the menu: an invisible upgrade sheet is built once, so the run's
    /// first real one doesn't pay SwiftUI's first-use costs mid-play (`GameEngine.upgradeWarmUp`).
    @State private var upgradeWarmUp: GameEngine?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var engine: GameEngine { session.engine }
    /// Banners flip in and out in 3D (`AnyTransition.flip3D`); a plain fade with Reduce Motion.
    private var bannerTransition: AnyTransition { reduceMotion ? .opacity : .flip3D }
    private var inMenu: Bool { engine.phase == .menu }
    private var showsMenu: Bool { inMenu && !session.isLaunching }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                HUDHeader(engine: engine)
                    .chromeLayer(visible: !inMenu)
                MenuHeader(cores: session.profile.profile.cores) { sheet = .settings }
                    .chromeLayer(visible: showsMenu)
            }
            .background(GamePalette.ink)
            ZStack(alignment: .top) {
                SpriteView(scene: session.scene, preferredFramesPerSecond: 120)
                if engine.lives == 1, engine.phase == .playing {
                    LastLifeVignette()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                if engine.showsMoveHint, !engine.canPulse {
                    MoveHint()
                        .padding(.bottom, 124)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                        .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
                }
                if engine.canPulse, engine.config.coachUltimate {
                    UltimateReadyHint(kind: engine.config.ultimate)
                        .padding(.bottom, 124)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                        .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
                }
                TopBanners(engine: engine, bannerTransition: bannerTransition)

                MenuStage(profile: session.profile, visible: showsMenu) {
                    session.launchRun()
                }
                .settlesHidden(!showsMenu)
            }
            .animation(.spring(duration: 0.35, bounce: 0.4), value: engine.canPulse)
            .animation(.spring(duration: 0.35, bounce: 0.4), value: engine.showsMoveHint)
            .animation(.easeInOut(duration: 0.3), value: engine.lives == 1)
            .clipped()
            ZStack {
                HUDFooter(engine: engine)
                    .chromeLayer(visible: !inMenu)
                MenuFooter(profile: session.profile) { sheet = $0 }
                    .chromeLayer(visible: showsMenu)
            }
            .background(GamePalette.ink)
        }
        .animation(.easeOut(duration: 0.26), value: showsMenu)
        .animation(.easeOut(duration: 0.3), value: inMenu)
        .overlay {
            if engine.canPulse {
                UltimateReadyEdges { engine.ultimateHoldRatio }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: engine.canPulse)
        .overlay {
            BossIntroLayer(engine: engine)
        }
        .overlay {
            SpellCutInLayer(engine: engine)
        }
        .overlay {
            if let upgradeWarmUp {
                UpgradeView(engine: upgradeWarmUp, feedback: session.feedback)
                    .opacity(0.001)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .task {
            guard inMenu else { return }
            upgradeWarmUp = .upgradeWarmUp()
            // A few frames on screen, so its appear animations, shadows and material render too.
            try? await Task.sleep(for: .milliseconds(500))
            upgradeWarmUp = nil
        }
        .overlay {
            switch engine.phase {
            case .choosingUpgrade:
                // Leaves by sinking a little as it fades, so the last pick reads as "put away".
                UpgradeView(engine: engine, feedback: session.feedback)
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .offset(y: 48))))
            case .paused:
                PauseView(session: session)
                    .transition(.opacity)
            case .gameOver:
                GameOverView(session: session) {
                    session.engine.returnToMenu()
                    sheet = .lab
                }
                .transition(.opacity)
            default:
                EmptyView()
            }
        }
        .animation(.spring(duration: 0.3), value: engine.phase)
        .onChange(of: session.profile.selectedCharacter) {
            session.previewHero()
        }
        .sheet(item: $sheet) { sheet in
            MenuSheetView(session: session, sheet: sheet) { self.sheet = nil }
        }
    }
}

/// The boss bar and the wave banner. Its own view so the boss's health, which changes on every
/// hit, re-evaluates only this and never the whole `GameView` (and its `SpriteView`).
private struct TopBanners: View {
    let engine: GameEngine
    let bannerTransition: AnyTransition

    var body: some View {
        VStack(spacing: 8) {
            if let ratio = engine.bossHealthRatio {
                BossBar(ratio: ratio, title: engine.bossVariant.title)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let banner = engine.banner {
                BannerView(banner: banner)
                    .id(banner.id)
                    .transition(bannerTransition)
            }
        }
        .padding(.top, 8)
        .allowsHitTesting(false)
        .animation(.spring(duration: 0.3, bounce: 0.4), value: engine.banner)
        .animation(.easeOut(duration: 0.3), value: engine.bossHealthRatio == nil)
    }
}

extension View {
    /// Cross-fades the menu and HUD layers that share the header and footer slots.
    func chromeLayer(visible: Bool) -> some View {
        settlesHidden(!visible)
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible ? 1 : 0.97)
            .allowsHitTesting(visible)
    }

    /// Takes a faded-out layer out of rendering and the accessibility tree once its fade has
    /// finished, keeping its size so the header and footer slots never change height.
    func settlesHidden(_ hidden: Bool) -> some View {
        modifier(SettlesHidden(hidden: hidden))
    }
}

private struct SettlesHidden: ViewModifier {
    let hidden: Bool

    @State private var settled = false

    func body(content: Content) -> some View {
        Group {
            if hidden && settled {
                content.hidden()
            } else {
                content
            }
        }
        .accessibilityHidden(hidden)
        .task(id: hidden) {
            settled = false
            guard hidden else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { settled = true }
        }
    }
}

#Preview {
    ContentView()
}
