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
    /// words on a clear glass control standing there: white over Apple's photo, black where what lies under it is light
    /// (`with`: the controls it stands among, see `lightOnPhoto(at:with:)`)
    func wordsInk(at s: CGPoint, with group: [CGPoint] = []) -> Color {
        onPhoto && !lightOnPhoto(at: s, with: group) ? Palette.white : Palette.ink
    }
    /// PLAIN WORDS STRAIGHT ON OUR MAP (no glass under them) at this point of the screen: white where the map there is
    /// in night, as on Apple's photo. The night sea is at 44% of its light: black words stood on it at about 2.6 to 1,
    /// a region's name over the Mediterranean at 2 a.m. barely there; white reads on the night sea and land alike.
    /// Words on the glass controls keep `wordsInk` (the glass lifts the map under them)
    func plainInk(at s: CGPoint, with group: [CGPoint] = []) -> Color {
        (onPhoto ? !lightOnPhoto(at: s, with: group) : night(at: s)) ? Palette.white : Palette.ink
    }
    /// the same, for a point of the upright screen while the map is turned in full screen (its view landscape-sized and
    /// turned about the screen's middle): the point turned back into the map view's own frame first. The full-screen
    /// marks stand on the screen, not on the turned map; read as the map's own points they looked at the wrong place,
    /// and three stood black on the night sea
    func plainInk(screen s: CGPoint, with group: [CGPoint] = []) -> Color {
        let side = Sideways.shared
        guard side.on else { return plainInk(at: s, with: group) }
        // (over Apple's photo always as it lies at rest: read through the turning map, the marks turned white as they left)
        let r = (onPhoto ? 90 * side.dir : side.angle) * .pi / 180
        let W = onPhoto ? Double(layout.H) : Double(view.width), H = onPhoto ? Double(layout.W) : Double(view.height)
        func turned(_ s: CGPoint) -> CGPoint {
            let vx = Double(s.x - layout.W / 2), vy = Double(s.y - layout.H / 2)
            return CGPoint(x: vx * cos(r) + vy * sin(r) + W / 2, y: -vx * sin(r) + vy * cos(r) + H / 2)
        }
        return plainInk(at: turned(s), with: group.map(turned))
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
    /// WHERE THE PHOTO IS LIGHT: a stamped country's lime, the ice, the sand. White words over lime were 1.2 to 1 by day (24 Dec);
    /// there they are black, as on our own map. The light is read from a tiny picture of the map itself (`MapLines.light`) at
    /// the night's own points, the head's three circles, and wherever a control has asked (`wordsInk(at:)`), once the map
    /// rests
    func lookForLight(fresh: Bool, _ light: (CGPoint) -> CGFloat) {
        let points = lightPoints
        // (black over 0.22 of the light, where black reads better than white, lime at night among it. While the map stands each
        // keeps its side unless the light is well past the line, 0.17 or 0.27: Niger's sand lies on it to a hair, and full
        // screen's marks turned after they had come in. A new place, or another look of the map, is judged by itself: the lock
        // stayed black over Italy when you came from Algeria's lime, and was white when you came from Regions, 24 Dec)
        // (in four steps: under 0.13 dark, over 0.3 light, and between them the two halves of what either would read on)
        let now = points.map { p -> UInt8 in
            var line: CGFloat = 0.22
            if !fresh, let i = lightAt.firstIndex(of: p), i < lightOver.count { line = lightOver[i] > 1 ? 0.17 : 0.27 }
            let l = light(p)
            return l > 0.3 ? 3 : l > line ? 2 : l > 0.13 ? 1 : 0
        }
        lightAt = points
        if now != lightOver { lightOver = now }
    }
    private var lightPoints: [CGPoint] {
        let W = view.width, H = view.height
        var all: [CGPoint] = []
        for y in 0 ..< 12 { for x in 0 ..< 5 {
            all.append(CGPoint(x: W * (CGFloat(x) + 0.5) / 5, y: H * (CGFloat(y) + 0.5) / 12))
        } }
        let edge = layout.side + layout.circle / 2
        for x in [edge, W / 2, W - edge] { all.append(CGPoint(x: x, y: layout.headY)) }
        return all + lightAsked
    }
    enum PhotoPart { case search, dot, more, sheet, at(CGPoint, with: [CGPoint]) }
    /// the photo is light under that part of the chrome: the head's circles and the zoom column's marks by their own
    /// points, the sheet's words by most of what lies under them
    func lightOnPhoto(_ part: PhotoPart) -> Bool {
        guard lightOver.count > 62, view.width > 0 else { return false }
        switch part {
        case .search: return Self.light(lightOver[60], among: [lightOver[60], lightOver[62]])
        case .dot: return lightOver[61] > 1
        case .more: return Self.light(lightOver[62], among: [lightOver[60], lightOver[62]])
        case .at(let p, let group): return lightOnPhoto(at: p, with: group)
        case .sheet:
            // (the words stand in the middle three of the five)
            let row = view.height / 12, top = sheetTop > 0 ? min(sheetTop, layout.top(.quarter)) : layout.top(.quarter)
            var light = 0, all = 0
            for y in 0 ..< 12 where (CGFloat(y) + 0.5) * row > top {
                for x in 1 ... 3 { all += 1; if lightOver[y * 5 + x] > 1 { light += 1 } }
            }
            return all > 0 && light * 2 >= all
        }
    }
    /// MARKS THAT STAND TOGETHER ARE ONE COLOUR where either colour reads: full screen's four over the Sahara's sand were white,
    /// black, white, black, each on its own side of the line by a hair (24 Dec). One on clearly light or dark ground goes by
    /// that; the ones between go with those, and with none clear by what most of them lie on
    private static func light(_ own: UInt8, among all: [UInt8]) -> Bool {
        if own == 0 || own == 3 { return own == 3 }
        let dark = all.count { $0 == 0 }, light = all.count { $0 == 3 }
        if dark != light { return light > dark }
        return all.count { $0 > 1 } * 2 > all.count
    }
    func lightOnPhoto(at s: CGPoint, with group: [CGPoint] = []) -> Bool {
        let own = lightStep(at: s)
        return group.isEmpty ? own > 1 : Self.light(own, among: group.map { lightStep(at: $0) })
    }
    /// at one point of the screen: its own if it was looked at, else the nearest one, and it is asked for
    private func lightStep(at s: CGPoint) -> UInt8 {
        let over = lightOver
        var best = -1, near = CGFloat.infinity
        for (i, p) in lightAt.enumerated() where i < over.count {
            let d = hypot(p.x - s.x, p.y - s.y)
            if d < near { near = d; best = i }
        }
        if near > 12, onPhoto, !lightAsked.contains(where: { hypot($0.x - s.x, $0.y - s.y) <= 12 }) {
            lightAsked.append(s)
            if lightAsked.count > 40 { lightAsked.removeFirst() }
            DispatchQueue.main.async { if let v = PinsMapState.shared.view { MapLines.ask(v) } }
        }
        return best >= 0 ? over[best] : 0
    }
    /// the chrome's words (head, zoom column, tabs, the sheet's count) at this point of the move to full: white over
    /// a photo below full, as on the old night page
    /// (`water`: Lists' and Profile's own pages are light, whatever map lies under them)
    func chromeNight(_ page: CGFloat, _ water: Water, _ part: PhotoPart = .sheet) -> Bool {
        FullView.night(page) || (onPhoto && page < 0.55 && !water.lists && !water.profile && !lightOnPhoto(part))
    }
}
