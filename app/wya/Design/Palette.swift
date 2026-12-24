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

/// A NAME OVER THE MAP IS PLAIN WORDS (a rule: never a white shading behind text to make it read; black
/// or white). The cream halo a card's name had over Apple's map is gone: its words are black, and white over Apple's
/// photo of the earth (`MapController.appleDark`), where black would not read
extension MapController {
    var wordsInk: Color { onPhoto ? Palette.white : Palette.ink }
    /// PLAIN WORDS STRAIGHT ON OUR MAP (no glass under them) at this point of the screen: white where the map there is
    /// in night, as on Apple's photo. The night sea is at 44% of its light: black words stood on it at about 2.6 to 1,
    /// a region's name over the Mediterranean at 2 a.m. barely there; white reads on the night sea and land alike.
    /// Words on the glass controls keep `wordsInk` (the glass lifts the map under them)
    func plainInk(at s: CGPoint) -> Color { onPhoto || night(at: s) ? Palette.white : Palette.ink }
    /// the same, for a point of the upright screen while the map is turned in full screen (its view landscape-sized and
    /// turned about the screen's middle): the point turned back into the map view's own frame first. The full-screen
    /// marks stand on the screen, not on the turned map; read as the map's own points they looked at the wrong place,
    /// and three stood black on the night sea
    func plainInk(screen s: CGPoint) -> Color {
        let side = Sideways.shared
        guard side.on else { return plainInk(at: s) }
        let r = side.angle * .pi / 180
        let vx = Double(s.x - layout.W / 2), vy = Double(s.y - layout.H / 2)
        let u = CGPoint(x: vx * cos(r) + vy * sin(r) + Double(view.width) / 2, y: -vx * sin(r) + vy * cos(r) + Double(view.height) / 2)
        return plainInk(at: u)
    }
    /// our map is in night at this point of the screen, as its shader draws it: the sun below the point's horizon past
    /// the middle of its twilight (`sunLight`'s day, smoothstep(-0.21, 0.06, up), under a half). Apple's map is in night
    /// all at once (23 Dec: it was never night here, and black words over its sea were 2.2 to 1)
    func night(at s: CGPoint) -> Bool {
        // (Apple's not drawn yet: ours still stands there, 24 Dec: the clock and the dot were black for that moment)
        if onApple, appleSeen { return appleNight }
        // (read, so what is drawn by it is drawn again when the night comes or goes on the screen)
        _ = nightOver
        guard let sun = Self.sunNow() else { return false }
        return dark(s, sun)
    }
    private static func sunNow() -> (lat: Double, lon: Double)? {
        guard UserDefaults.standard.object(forKey: "wya.sunLight") as? Bool ?? true else { return nil }
        let s = SunPosition.subsolar(at: Date().addingTimeInterval(UserDefaults.standard.double(forKey: "wya.sunShift")))
        return (Double(s.lat), Double(s.lon))
    }
    private func dark(_ s: CGPoint, _ sun: (lat: Double, lon: Double)) -> Bool {
        // (by our own map's place, the one seen: Apple's, coming in, is not where it belongs yet)
        let g = EqualEarth.unproject(c + (SIMD2(Double(s.x), Double(s.y)) - SIMD2(Double(view.width), Double(view.height)) / 2) / k)
        let r = Double.pi / 180, lat = g.lat * r, lon = g.lon * r
        return sin(lat) * sin(sun.lat) + cos(lat) * cos(sun.lat) * cos(sun.lon - lon) < -0.075
    }
    /// WHERE THE NIGHT LIES ON THE SCREEN, five points across and twelve down, looked at ten times a second as our map is
    /// drawn (24 Dec: the map moved from night into day under the white clock, and it stayed white on the pale land)
    func lookForNight(_ now: CFTimeInterval) {
        guard now - nightLooked > 0.1, view.width > 0, !(onApple && appleSeen) else { return }
        nightLooked = now
        var m: UInt64 = 0
        if let sun = Self.sunNow() {
            for y in 0 ..< 12 { for x in 0 ..< 5 {
                let p = CGPoint(x: view.width * (CGFloat(x) + 0.5) / 5, y: view.height * (CGFloat(y) + 0.5) / 12)
                if dark(p, sun) { m |= 1 << UInt64(y * 5 + x) }
            } }
        }
        if m != nightOver { nightOver = m }
    }
    /// Apple's photo of the earth is under the clear glass (satellite, hybrid): the words on the glass controls over
    /// it are white too (a rule, 11 Dec: white where black would not read; black Stamp, Details
    /// and the sheet's count went under on Agra's photo). Only the words change, never the glass
    var onPhoto: Bool { (onApple || photoGoing) && appleDark && appleSeen }
    /// the chrome's words (head, zoom column, tabs, the sheet's count) at this point of the move to full: white over
    /// a photo below full, as on the old night page
    /// (`water`: Lists' and Profile's own pages are light, whatever map lies under them)
    func chromeNight(_ page: CGFloat, _ water: Water) -> Bool {
        FullView.night(page) || (onPhoto && page < 0.55 && !water.lists && !water.profile)
    }
}
