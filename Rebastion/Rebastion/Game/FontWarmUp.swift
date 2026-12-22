import CoreGraphics
import CoreText
import Foundation

/// The arena's SpriteKit labels use Avenir Next Heavy, which has no "⇄" (the evolved Seraph's
/// confusion marks over the hero), "♥" (the hero's damage and heal callouts) or "▲". The first
/// label that draws one of them makes CoreText open a fallback system font (a large CID font)
/// from disk, inside SKView's render on the main thread: ~45 ms of file page-ins, which was the
/// 54–74 ms frame right after the Seraph evolves (System Trace, 2026-12-22). Laying out and
/// drawing those glyphs once off the main thread when a run starts leaves the fallback font in
/// CoreText's cache and its pages in memory, so the label's first frame only reads the cache.
enum FontWarmUp {
    /// The font every arena label uses (`GameScene`), and the characters it lacks.
    nonisolated static let arenaFont = "AvenirNext-Heavy"
    nonisolated static let glyphs = "⇄?♥▲−×+"

    private static var started = false

    static func startOnce() {
        guard !started else { return }
        started = true
        Task.detached(priority: .utility) { run() }
    }

    /// Thread-safe (CoreText and a private bitmap context).
    nonisolated private static func run() {
        guard let context = CGContext(data: nil, width: 160, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return }
        for size in [16.0, 26.0] {
            let font = CTFontCreateWithName(arenaFont as CFString, size, nil)
            let text = NSAttributedString(string: glyphs, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let line = CTLineCreateWithAttributedString(text)
            context.textPosition = CGPoint(x: 2, y: 12)
            CTLineDraw(line, context)
        }
    }
}
