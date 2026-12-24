import SwiftUI

/// THE CURVES (Part 0.4), all in one place: every animation in the app takes its curve from here, so a recording can be
/// checked against Part 0.4's table and the Reduce Motion version is one switch.
/// - chrome: anything a tap moves (smooth 0.38 s; 0.47 / 0.82 / 0.95 / 0.99 of the way at 25 / 50 / 75 / 100%)
/// - quick: small things (smooth 0.26 s)
/// - settle: anything a finger lets go of (smooth 0.42 s)
/// - tight: the Reduce Motion version of every move (0.2 s, "Part 0.4's tight spring")
/// - camera: flights, the fill front, the border redraw (1 − e^(−wt)(1 + wt), w = 2π / 0.44, time scaled to the flight)
/// - blend: the continent's away blend, the one allowed fade (bez(0.3, 0, 0.3, 1), 0.5 s)
/// The sheet's water has its own critically damped spring (Part 2.3, Water.swift).
/// THE TEXT ROLL (12 Nov) is for counters only: the caption (its name, number and total), the Profile's numbers, a count
/// that steps. Words (a row, a button's word, a name in a list, a message) change at once: `.contentTransition(.identity)`.
@MainActor
enum Motion {
    static var reduce: Bool { UIAccessibility.isReduceMotionEnabled }
    /// how many times slower the app's three motions run (the test driver's `slowmo N`, for watching middle frames on a
    /// loaded Mac whose recorder drops frames; always 1 outside test builds)
    nonisolated(unsafe) static var slow: Double = 1
    static var chrome: Animation { reduce ? tight : .smooth(duration: 0.38 * slow) }
    static var quick: Animation { reduce ? tight : .smooth(duration: 0.26 * slow) }
    static var settle: Animation { reduce ? tight : .smooth(duration: 0.42 * slow) }
    static let tight = Animation.smooth(duration: 0.2)
    /// the camera curve at t (0...1 of the move's own time): the old app's critically damped 0.44 s curve stretched to
    /// the move (0.67 / 0.94 / 0.99 / 1 at 25 / 50 / 75 / 100%)
    nonisolated static func camera(_ t: Double) -> Double {
        guard t < 1 else { return 1 }
        let w0 = 2 * Double.pi / 0.44, x = max(0, t) * 0.646
        return 1 - exp(-w0 * x) * (1 + w0 * x)
    }
    /// the continent blend at t (0...1 of 0.5 s): the old map.js cubic-bezier(.3, 0, .3, 1) (0.28 / 0.50 / 0.72 / 1)
    nonisolated static func blend(_ x0: Double) -> Double {
        let x = min(1, max(0, x0))
        // solve the curve's x(t) = x by Newton, then y(t)
        var t = x
        for _ in 0 ..< 8 {
            let u = 1 - t
            let fx = 3 * u * u * t * 0.3 + 3 * u * t * t * 0.3 + t * t * t - x
            let dx = 3 * u * u * 0.3 + 3 * t * t * 0.7
            if abs(dx) < 1e-6 { break }
            t = min(1, max(0, t - fx / dx))
        }
        let u = 1 - t
        return 3 * u * t * t + t * t * t
    }
    /// THE WATER'S PHYSICS can be switched off: every water animation reads this; the switch itself comes with the
    /// Settings book
    static var water: Bool {
        get { UserDefaults.standard.object(forKey: "waterPhysics") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "waterPhysics") }
    }
}

/// THE PRESS (25 Nov, Emil Kowalski's motion numbers): a word chip pressed goes to 97% in 0.15 s and
/// comes back on the quick curve when the finger lifts, so a tap is felt before anything happens. Glass buttons take
/// Apple's own press instead (`.interactive()` glass); rows don't shrink.
struct PressButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduce ? 0.97 : 1)
            .animation(configuration.isPressed ? .smooth(duration: 0.15) : Motion.quick, value: configuration.isPressed)
    }
}
extension ButtonStyle where Self == PressButton {
    static var press: PressButton { PressButton() }
}

extension ContentTransition {
    /// a number or a heading rolling over, letter by letter; with Reduce Motion the new one comes in the old one's place
    /// (the letters of "Cities" and "National parks" went through each other, 24 Dec)
    static func rolling(_ value: Double? = nil) -> ContentTransition {
        if Motion.reduce { return .opacity }
        return value.map { .numericText(value: $0) } ?? .numericText()
    }
}
