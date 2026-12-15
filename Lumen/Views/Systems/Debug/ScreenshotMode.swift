import Foundation
import Observation
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Screenshot signal

/// Shared trigger used by the DEBUG screenshot mode to drive page-internal
/// scenarios (breathe hold, collections expand, room preset jumps) that
/// cannot be reached from `CoreNavigation` alone. Views observe
/// `generation` and react to `scenario`. Inert unless the capture
/// sequence fires it.
@MainActor
@Observable
final class ScreenshotSignal {

    static let shared = ScreenshotSignal()

    private(set) var scenario = ""
    private(set) var generation = 0

    func fire(_ scenario: String) {
        self.scenario = scenario
        generation &+= 1
    }
}

// MARK: - Screenshot mode

/// Screenshot mode: when the app is launched with `LUMEN_CAPTURE=1`, it
/// walks every page and scenario itself and writes PNGs of the real key
/// window to the output directory (env `LUMEN_SHOT_DIR`, default
/// `~/Pictures/LumenShots`). This needs no Screen Recording or
/// Accessibility permission — an app can always snapshot its own window.
/// Debug chrome (surface borders, FPS overlay, room debug overlay) is
/// suppressed while the mode is enabled so captures show the shipping UI.
enum ScreenshotMode {

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["LUMEN_CAPTURE"] != nil
    }

    static var outputDirectory: URL {
        if let dir = ProcessInfo.processInfo.environment["LUMEN_SHOT_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir)
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Pictures/LumenShots", isDirectory: true)
    }

    @MainActor
    static func capture(named name: String) -> Bool {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow
            ?? scenes.first?.keyWindow
            ?? scenes.first?.windows.first(where: { $0.isKeyWindow })
            ?? scenes.first?.windows.first
        else { return false }

        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return false }

        let renderer = UIGraphicsImageRenderer(bounds: bounds)
        let image = renderer.image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        guard let data = image.pngData() else { return false }

        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            try data.write(to: outputDirectory.appendingPathComponent(name))
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    /// Walks all pages and scenarios, capturing the key window at each
    /// settled state. Timings cover the dwell/commit springs (0.5s),
    /// neighbour warming (1s), the breathe hold (1.0s + ramp), the
    /// collections expand (dwell), and room preset jumps (1.2s).
    /// Writes `_done.txt` (one line per capture) into the output
    /// directory when finished.
    @MainActor
    static func runSequence(controller: NavigationController, reduceMotion: Bool) async {
        func pause(_ seconds: TimeInterval) async {
            try? await Task.sleep(for: .seconds(seconds))
        }

        var log: [String] = []
        func shot(_ name: String) async {
            var ok = false
            for _ in 0 ..< 3 where !ok {
                ok = capture(named: name)
                if !ok { await pause(0.4) }
            }
            log.append("\(name): \(ok ? "ok" : "FAILED")")
            print("[LumenCapture] \(name): \(ok ? "ok" : "FAILED")")
        }

        let signal = ScreenshotSignal.shared

        // Startup greeting (visible from launch until ~1.15s, unmounts ~1.65s).
        await pause(0.8)
        await shot("00-greeting.png")
        await pause(1.8)
        await shot("01-home.png")

        controller.go(to: .memory, reduceMotion: reduceMotion)
        await pause(1.8)
        await shot("02-memory.png")

        controller.go(to: .breathe, reduceMotion: reduceMotion)
        await pause(1.8)
        await shot("03-breathe-idle.png")

        signal.fire("breathe-hold")
        await pause(0.55) // mid press-ramp: blob at pressed scale
        await shot("04-breathe-hold.png")
        await pause(1.6) // hold completes at 1.0s: breathing cycle active
        await shot("05-breathe-active.png")

        signal.fire("breathe-release")
        await pause(1.0)

        controller.go(to: .collections, reduceMotion: reduceMotion)
        await pause(1.8)
        await shot("06-collections.png")

        signal.fire("collections-expand")
        await pause(1.4)
        await shot("07-collections-expanded.png")

        signal.fire("collections-collapse")
        await pause(0.8)

        controller.go(to: .room, reduceMotion: reduceMotion)
        await pause(2.8) // first live mount: scene attach + preset settle
        await shot("08-room-overview.png")

        signal.fire("room-preset-1")
        await pause(2.0)
        await shot("09-room-livingroom.png")

        signal.fire("room-preset-2")
        await pause(2.0)
        await shot("10-room-bedroom.png")

        signal.fire("room-preset-3")
        await pause(2.0)
        await shot("11-room-kitchen.png")

        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        try? log.joined(separator: "\n")
            .write(to: outputDirectory.appendingPathComponent("_done.txt"), atomically: true, encoding: .utf8)
        print("[LumenCapture] sequence complete")
    }
}
