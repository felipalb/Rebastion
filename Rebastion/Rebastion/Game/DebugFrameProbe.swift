#if DEBUG
import Foundation
import QuartzCore
import Darwin
import SpriteKit
import UIKit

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

    /// A short window opened by a game moment (`mark("modal", for: 1)`): from the next frame
    /// on, it counts that window's frames and prints one `[FRAME] marca …` line when it ends
    /// (first frame, worst, frames over 25 ms and frames lost at 60 Hz), to measure what one
    /// moment costs (the upgrade sheet opening, a level-up) apart from the rest of the run.
    private struct Mark {
        let label: String
        let duration: Double
        var start: CFTimeInterval = 0
        var frames = 0
        var first = 0.0
        var worst = 0.0
        var slow = 0
        var lost = 0
        var cpu = 0.0
    }
    private var marks: [Mark] = []

    func mark(_ label: String, for duration: Double = 1) {
        guard Self.enabled else { return }
        marks.append(Mark(label: label, duration: duration))
    }

    private func tickMarks(_ now: CFTimeInterval, _ ms: Double) {
        guard !marks.isEmpty else { return }
        for i in marks.indices {
            if marks[i].start == 0 {
                // The frame that holds the moment itself: its gap is the cost of reacting to it.
                marks[i].start = now - ms / 1000
                marks[i].first = ms
                marks[i].cpu = lastCPU
            }
            marks[i].frames += 1
            marks[i].worst = max(marks[i].worst, ms)
            if ms > 25 { marks[i].slow += 1 }
            marks[i].lost += max(0, Int((ms / (1000.0 / 60)).rounded()) - 1)
        }
        marks.removeAll { m in
            guard now - m.start >= m.duration else { return false }
            print(String(format: "[FRAME] marca %@ %.1f s: %d quadros, 1º %.0f ms, pior %.0f ms, >25 ms %d, perdidos %d, CPU do main %.0f ms · %@",
                         m.label, m.duration, m.frames, m.first, m.worst, m.slow, m.lost, (Self.mainCPU() - m.cpu) * 1000, context?() ?? ""))
            return true
        }
    }

    /// CPU time the main thread has used so far, in seconds (user + system). Busy time is what
    /// matters on the simulator: a fast Mac keeps the frames at 16 ms while the same work is
    /// several frames long on a phone.
    static func mainCPU() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let thread = pthread_mach_thread_np(pthread_self())
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds)
            + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }
    private var lastCPU = 0.0
    private var windowCPU = 0.0

    /// The app's memory as the system counts it against the jetsam limit (`phys_footprint`), in MB.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// The game's `SKView`, found once in the window hierarchy (SwiftUI's `SpriteView` hosts it).
    private weak var skView: SKView?

    /// Memory and scene size for the window line: footprint, live nodes, nodes running actions,
    /// and the frame-texture cache, to spot anything that keeps growing over a run (or across runs).
    private func memoryLine() -> String {
        MainActor.assumeIsolated {
            if skView?.scene == nil { skView = Self.findSKView() }
            var nodes = 0
            var acting = 0
            if let scene = skView?.scene {
                var stack: [SKNode] = [scene]
                while let node = stack.popLast() {
                    nodes += 1
                    if node.hasActions() { acting += 1 }
                    stack.append(contentsOf: node.children)
                }
            }
            return String(format: "mem %.1f MB nós %d com ação %d texturas %d", Self.footprintMB(), nodes, acting,
                          SpriteAnimations.debugCachedClips)
        }
    }

    @MainActor private static func findSKView() -> SKView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var stack: [UIView] = windows
        while let view = stack.popLast() {
            if let sk = view as? SKView, sk.scene != nil { return sk }
            stack.append(contentsOf: view.subviews)
        }
        return nil
    }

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
            windowCPU = Self.mainCPU()
            lastCPU = windowCPU
            return
        }
        let ms = (now - last) * 1000
        let cpu = Self.mainCPU()
        defer { lastCPU = cpu }
        frames += 1
        total += ms
        worst = max(worst, ms)
        if ms > 25 { slow += 1 }
        tickMarks(now, ms)
        if ms > Self.peakMs {
            // `unix` is the wall clock, to line the peak up with an Instruments trace.
            // Main-thread CPU inside the frame: close to the frame's length means the main thread
            // was busy (our work); far below it means it was waiting (a lock, I/O, the GPU) or the
            // host machine didn't schedule it (simulator noise under load).
            print(String(format: "[FRAME] pico %.0f ms (CPU do main %.0f ms) em t=%.2f s unix=%.3f · %@", ms,
                         (cpu - lastCPU) * 1000, now - launch, Date().timeIntervalSince1970, context?() ?? ""))
        }
        guard now - windowStart >= 5 else { return }
        let counts = Self.counters.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print(String(format: "[FRAME] janela t=%.0f s: %d quadros, média %.2f ms, >25 ms %d, pior %.0f ms, CPU do main %.0f%% · %@ · %@ · %@",
                     now - launch, frames, total / Double(max(1, frames)), slow, worst,
                     (cpu - windowCPU) / max(0.001, now - windowStart) * 100, context?() ?? "", memoryLine(), counts))
        windowCPU = cpu
        Self.counters.removeAll(keepingCapacity: true)
        windowStart = now
        frames = 0
        slow = 0
        total = 0
        worst = 0
    }
}
#endif
