#if DEBUG
import Foundation
import QuartzCore

/// Debug builds only: launching with `-frameProbe YES` logs the main thread's frame times, to
/// measure hitches without Instruments. Every 5 s of wall clock it prints one `[FRAME]` line
/// (mean frame, frames over 25 ms, worst frame, and the counters below), and every frame over
/// 80 ms (`-frameProbePeak`) gets its own line with the engine's state at that moment.
///
/// Frame time is the gap between display-link callbacks on the main run loop, so it catches
/// any main-thread stall (SpriteKit update, SwiftUI, audio setup, texture loads), not only the
/// game's own update.
final class DebugFrameProbe: NSObject {
    static let shared = DebugFrameProbe()
    static let enabled = UserDefaults.standard.bool(forKey: "frameProbe")
    /// `-frameProbePeak N`: frames over N ms get their own line (default 80).
    static let peakMs: Double = {
        let value = UserDefaults.standard.double(forKey: "frameProbePeak")
        return value > 0 ? value : 80
    }()

    /// Named counters any debug code can bump (`DebugFrameProbe.bump("GameView")`); printed and
    /// reset with each window, so they read as "per 5 s".
    private(set) static var counters: [String: Int] = [:]
    static func bump(_ name: String) {
        guard enabled else { return }
        counters[name, default: 0] += 1
    }

    /// State printed with each line (wave, enemies on screen…), set by the engine.
    var context: (() -> String)?

    private var link: CADisplayLink?
    private let launch = CACurrentMediaTime()
    private var last: CFTimeInterval = 0
    private var windowStart: CFTimeInterval = 0
    private var frames = 0
    private var slow = 0
    private var total = 0.0
    private var worst = 0.0

    func start() {
        guard Self.enabled, link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        print("[FRAME] sonda ligada")
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        defer { last = now }
        guard last > 0 else {
            windowStart = now
            return
        }
        let ms = (now - last) * 1000
        frames += 1
        total += ms
        worst = max(worst, ms)
        if ms > 25 { slow += 1 }
        if ms > Self.peakMs {
            // `unix` is the wall clock, to line the peak up with an Instruments trace.
            print(String(format: "[FRAME] pico %.0f ms em t=%.2f s unix=%.3f · %@", ms, now - launch,
                         Date().timeIntervalSince1970, context?() ?? ""))
        }
        guard now - windowStart >= 5 else { return }
        let counts = Self.counters.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print(String(format: "[FRAME] janela t=%.0f s: %d quadros, média %.2f ms, >25 ms %d, pior %.0f ms · %@ · %@",
                     now - launch, frames, total / Double(max(1, frames)), slow, worst, context?() ?? "", counts))
        Self.counters.removeAll(keepingCapacity: true)
        windowStart = now
        frames = 0
        slow = 0
        total = 0
        worst = 0
    }
}
#endif
