import SwiftUI

/// PARTS SWITCHED OFF TO FIND WHAT COSTS FRAMES (the test driver's "off <part>", "on <part>"; observed, so a switch
/// takes effect on the next frame): map, cosmos, planets, sun, stars, caption, sheetglass, sheet, tabs, head, zoom,
/// pull. Built in every configuration because the views read it; only the test driver (DEBUG) ever fills it, so in a
/// release build the set stays empty and every part draws.
@MainActor @Observable
final class Perf {
    static let shared = Perf()
    var off: Set<String> = []
}
