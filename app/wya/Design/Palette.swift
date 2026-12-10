import SwiftUI
import UIKit

/// THE TWELVE: Lime is wya's colour: the chosen thing, the AI, stamped land.
nonisolated enum Palette {
    static let cream     = Color(hex: 0xfbf6f2)
    static let beigeDark = Color(hex: 0xbcb8b6)
    static let white     = Color(hex: 0xffffff)
    static let ink       = Color(hex: 0x000000)
    static let grey      = Color(hex: 0xd7d2c7)
    static let lime      = Color(hex: 0xd4e249)
    static let blue      = Color(hex: 0x78aef8)
    /// THE SEA'S OWN BLUE (10 Dec): paler than the wish's, so the strong blue means one thing, a wish
    static let sea       = Color(hex: 0xa6cdf2)
    static let teal      = Color(hex: 0xb0e0cd)
    static let yellow    = Color(hex: 0xffe04a)
    static let red       = Color(hex: 0xd94f3d)
    static let brown     = Color(hex: 0xa9784f)

    /// the same twelve as plain numbers, for Metal (sRGB 0...1)
    static func rgb(_ v: UInt32) -> SIMD4<Float> {
        SIMD4(Float((v >> 16) & 0xff) / 255, Float((v >> 8) & 0xff) / 255, Float(v & 0xff) / 255, 1)
    }
    static let creamV = rgb(0xfbf6f2), beigeDarkV = rgb(0xbcb8b6), whiteV = rgb(0xffffff), inkV = rgb(0x000000)
    static let greyV = rgb(0xd7d2c7), limeV = rgb(0xd4e249), blueV = rgb(0x78aef8), seaV = rgb(0xa6cdf2)
    static let tealV = rgb(0xb0e0cd), yellowV = rgb(0xffe04a), redV = rgb(0xd94f3d), brownV = rgb(0xa9784f)
    /// THE FILTER'S PASSES (Part 1.14): a colour multiplied into the land n times (1 to 5), in steps small enough that
    /// the fifth lime still reads lime, never green (the book's glitch; checked on the review sheet): the power runs
    /// 1, 1.35, 1.7, 2.05, 2.4
    static func passes(_ v: SIMD4<Float>, _ n: Int) -> SIMD4<Float> {
        let e = 1 + 0.35 * Float(min(5, max(1, n)) - 1)
        return SIMD4(pow(v.x, e), pow(v.y, e), pow(v.z, e), 1)
    }
    /// the same twelve by name, for the living field's shader (LivingField, from the old app); greyDark is retired
    static let named: [String: SIMD3<Double>] = [
        "cream": hex3(0xfbf6f2), "beige-dark": hex3(0xbcb8b6), "white": hex3(0xffffff), "ink": hex3(0x000000),
        "grey": hex3(0xd7d2c7), "lime": hex3(0xd4e249), "blue": hex3(0x78aef8),
        "teal": hex3(0xb0e0cd), "yellow": hex3(0xffe04a), "red": hex3(0xd94f3d), "brown": hex3(0xa9784f),
    ]
    static func hex3(_ v: UInt32) -> SIMD3<Double> {
        SIMD3(Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
    }
}

nonisolated extension Color {
    init(hex v: UInt32) {
        self.init(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255,
                  blue: Double(v & 0xff) / 255, opacity: 1)
    }
}

/// The type (DL): SF for everything that isn't a name; Tellus only for names, Regular, never bolder, never numbers.
enum Typeface {
    static func nature(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom("Tellus-Regular", size: size, relativeTo: style)
    }
}

/// A NAME OVER APPLE'S MAP: the map's cream halo round the letters (as the towns' names have), so a card's name reads
/// over Apple's own labels; over our own calm map, nothing
struct MapHalo: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content
            .shadow(color: on ? Palette.cream : .clear, radius: 2.5)
            .shadow(color: on ? Palette.cream : .clear, radius: 1.2)
    }
}
extension View {
    func mapHalo(_ on: Bool) -> some View { modifier(MapHalo(on: on)) }
}
