import SwiftUI
import CoreLocation
import MapKit
import simd

@MainActor
@Observable
final class MapController {
    // MARK: the world
    @ObservationIgnored private(set) var world: World?
    @ObservationIgnored private(set) var relief: Relief?
    private(set) var ready = false

    // MARK: what's on the map (your marks, from MarkStore; debug builds seed the demo account there)
    var stamped: Set<Int> = [] { didSet { marksChanged(stamped: oldValue, wished: wished, filter: filter); recount(was: oldValue) } }
    /// YOUR COUNT for the world and each continent (the Count service, Store/Count.swift), worked out again when your
    /// stamps or the Count setting change, never per frame
    private(set) var shares: [String: MapCounts.Share] = [:]
    func recount(was: Set<Int>? = nil) {
        guard let w = world else { return }
        let ids = Set(stamped.map { w.places[$0].id })
        let old = shares
        shares = MapCounts.shares(stamped: ids, world: w, count: CountKind.current)
        if let was, ready { noteFall(was: was, old: old, w: w) }
    }

    // MARK: A STAR FALLS INTO ITS PLANET (A2.20)
    /// a stamp whose star has not yet fallen: the place, the planet it falls into (CosmosView.planets' index), and the
    /// counts whose share it holds back until it lands (the planets' night grows only then)
    /// `seen`: the planets were seen at 50% since the stamp, so their night has already changed (Part 9's rule: the
    /// night sides change the next time 50% is seen, the stars fall the next time the full view is seen)
    struct Fall: Equatable { let place: Int; let into: Int; let held: [String]; var seen = false }
    /// the system is seen at 50%: every waiting stamp's share shows in its planets' night now
    func fallsSeen() {
        guard falls.contains(where: { !$0.seen }) else { return }
        for i in falls.indices { falls[i].seen = true }
    }
    /// waiting to fall, oldest first; star `placesLeft + j` is fall j's, so the star stays where it was until it goes
    private(set) var falls: [Fall] = []
    /// when the falls began (the full view seen); nil while they wait
    private(set) var fallStart: Date?
    /// how many of the first falls are going now (a stamp made meanwhile waits for the next time)
    private(set) var flying = 0
    /// (slowed with the test driver's slowmo)
    static var fallTime: Double { 0.7 * CardState.slow }
    static var fallGap: Double { 0.1 * CardState.slow }
    /// one place stamped (and it took a star: the world's count went up), or a waiting one unstamped
    private func noteFall(was: Set<Int>, old: [String: MapCounts.Share], w: World) {
        let added = stamped.subtracting(was), removed = was.subtracting(stamped)
        if added.count == 1, removed.isEmpty, let p = added.first {
            let up = shares.keys.filter { (shares[$0]?.have ?? 0) > (old[$0]?.have ?? 0) }
            guard up.contains("World") else { return }
            let into = w.placeConts[p].lazy.compactMap { k in up.contains(k) ? CosmosView.planets.firstIndex { $0.k == k } : nil }.first ?? 2
            falls.append(Fall(place: p, into: into, held: up))
        } else if !removed.isEmpty {
            // only one still waiting goes back (one in the air lands as it is)
            let waiting = falls.dropFirst(flying).filter { !removed.contains($0.place) }
            falls = Array(falls.prefix(flying)) + waiting
        }
    }
    /// the full view is seen: the waiting stars go, 0.1 s apart, and leave the list once the last has landed
    func startFalls() {
        guard !falls.isEmpty, flying == 0 else { return }
        let n = falls.count
        fallStart = Date()
        flying = n
        #if DEBUG
        NSLog("wya falls %d into %@", n, falls.map { CosmosView.planets[$0.into].n }.joined(separator: ","))
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fallGap * Double(n - 1) + Self.fallTime) { [weak self] in
            guard let self else { return }
            self.falls.removeFirst(min(n, self.falls.count))
            self.flying = 0
            self.fallStart = nil
        }
    }
    /// how far fall j has gone (0 waiting, 1 landed)
    func fallProgress(_ j: Int, at now: Date) -> Double {
        guard j < flying, let s = fallStart else { return 0 }
        return min(1, max(0, (now.timeIntervalSince(s) - Self.fallGap * Double(j)) / Self.fallTime))
    }
    var wished: Set<Int> = [] { didSet { marksChanged(stamped: stamped, wished: oldValue, filter: filter) } }
    /// the moon's stop: 0 Both, 1 Stamped, 2 Stamped+, 3 Wishlist+, 4 Wishlist (the + views come with counts)
    var filter = 0 { didSet { needsFrame = true; marksChanged(stamped: stamped, wished: wished, filter: oldValue) } }

    // MARK: A PLACE'S COLOUR (Part 1.5): it changes in one frame
    enum Look: Equatable { case plain, lime, blue }
    /// A LIST VIEWED ON THE MAP (Lists plan §4; P06:): its countries lime, everything else plain, until it is put
    /// away
    struct Viewing: Equatable {
        let name: String; let places: Set<Int>; let been: Int
        /// the list's own map colour; nil: lime
        var tint: SIMD4<Float>? = nil
        /// a colour for each place (a tier list: each tier's places in its own colour); empty: all in `tint`
        var tints: [Int: SIMD4<Float>] = [:]
    }
    var viewing: Viewing? { didSet { if viewing != oldValue { needsFrame = true } } }
    func look(of i: Int, stamped s: Set<Int>, wished w: Set<Int>, filter f: Int) -> Look {
        if let v = viewing { return v.places.contains(i) ? .lime : .plain }
        if f <= 2 && s.contains(i) { return .lime }
        if (f == 0 || f >= 3) && w.contains(i) { return .blue }
        return .plain
    }
    private func marksChanged(stamped s0: Set<Int>, wished w0: Set<Int>, filter f0: Int) {
        needsFrame = true
    }
    /// the moon is held: the caption shows the filter's name
    var moonHeld = false
    var showsStamped: Bool { filter <= 2 }
    var showsWished: Bool { filter == 0 || filter >= 3 }
    /// the place darkened under a finger (or for a moment after a search); the tap is felt only under a finger
    /// a finger has landed on the map (the head puts settings or the AI away then, and the touch goes on as normal)
    @ObservationIgnored var onTouch: (() -> Void)?
    /// a confirmed tap on a place (after the double-tap window): its index and the screen point (Part 4.2.1)
    @ObservationIgnored var onPlaceTap: ((Int, CGPoint) -> Void)?
    /// a confirmed tap with no place under it (the sea), after the same double-tap wait
    @ObservationIgnored var onSeaTap: (() -> Void)?
    /// the set's places named on their own middle now (TownNames): the name is the mark
    @ObservationIgnored var setMiddleNamed: Set<String> = []
    /// a thing found by search is framed: its card (ContentView)
    @ObservationIgnored var onThingFound: ((String) -> Void)?
    /// a town found by search has been framed: its card (the open country's code, the town's index in its scene)
    @ObservationIgnored var onTownFound: ((String, Int) -> Void)?
    /// whether a confirmed tap on a town's or thing's name may open its page now (the same guards a place's tap has:
    /// not sideways, not over the upload sheet, not the tap that closed search or the passport book)
    @ObservationIgnored var namePageAllowed: (() -> Bool)?
    /// FINDS (Part 9.4, 9.5): places an upload found that are not stamped yet, drawn darkened as a pressed place is (the
    /// relief darker, never grey or lime); they change in one frame, as every colour does
    var found: Set<Int> = [] { didSet { if found != oldValue { needsFrame = true } } }
    /// a place held darkened while its card is up (Part 0.2.3 keepPressed / releasePressed)
    var kept: Int? { didSet { if kept != oldValue { needsFrame = true } } }
    /// a tapped place held darkened from the finger's lift until its tap is handed over (the double-tap window): let go
    /// at the lift, it went back to its colour for those frames and darkened again as the passport took it, a flicker
    /// (a country flickering as it was pressed)
    var tapHeld: Int? { didSet { if tapHeld != oldValue { needsFrame = true } } }
    /// SOMETHING OF THE HEAD'S IS OVER THE MAP (search's results): the map behind goes softly out of focus, as behind
    /// a card (MapRenderer's lens), so the glass reads over soft colour, not over the map's detail
    @ObservationIgnored var lensAsked = false { didSet { if lensAsked != oldValue { needsFrame = true } } }
    /// the place held for Apple's hold menu (Part 11.3): darkened in place while the menu is up, then it drains
    @ObservationIgnored var menuHeld: Int? { didSet { if menuHeld != oldValue { needsFrame = true } } }
    /// the menu for a held place at a point (the map's hold, Part 11.3/11.5), nil for none; set by the screen
    @ObservationIgnored var menuFor: ((Int, CGPoint) -> UIMenu?)?
    /// a place's own menu with no point and nothing pressed (a search result's, 11.5), for VoiceOver's actions
    @ObservationIgnored var menuForPlace: ((Int) -> UIMenu?)?
    /// the same for a region of the open region map (its unit)
    @ObservationIgnored var menuForUnit: ((Int) -> UIMenu?)?
    /// the same for a town (its country's file and index) and a thing (its id), for Places' names
    @ObservationIgnored var menuForTown: ((String, Int, CGPoint) -> UIMenu?)?
    @ObservationIgnored var menuForThing: ((String) -> UIMenu?)?
    /// and your own place (its id)
    @ObservationIgnored var menuForOwn: ((String) -> UIMenu?)?
    /// when a touch on the map last closed something (a card, the book, Details, Verify, Map settings, the upload
    /// sheet): that press does nothing else, so it opens no hold menu (one press, one job)
    @ObservationIgnored var touchClosedAt: CFTimeInterval = 0
    @ObservationIgnored var pressed: Int? {
        didSet {
            guard pressed != oldValue else { return }
            // no haptic at touch-down (Part 0.3 rule 3: a map tap's haptic plays when the tap is confirmed, after the
            // double-tap wait, with the card or the stamp it opens: Step 5)
            needsFrame = true
        }
    }
    // THE PRESS DARKENING (A1.1): the whole place darkens the moment the finger lands and clears the moment it lifts,
    // as an iOS control highlights; drawn by the renderer from `pressed`
    /// the lock: the map still moves, but pressing a place does nothing
    var locked = false
    /// presses on the map while locked: the padlock presses in once for each (A1.9)
    private(set) var lockedPresses = 0
    func lockedPress() {
        lockedPresses &+= 1
        #if DEBUG
        NSLog("wya locked press %d", lockedPresses)
        #endif
        UIAccessibility.post(notification: .announcement, argument: "The map is locked")
    }
    /// the sun picked: the words show your streak instead of the count, and the fire rises
    var sunPicked = false
    /// weeks in a row with an act (Streak, from the store)
    var streakWeeks = 0
    /// the test driver's way to choose a planet as a tap would (simulator only)
    var testPlanet: Int?
    /// the test driver holding the moon at an angle in degrees, nil to let go (simulator only)
    var testMoon: Double?
    /// places in the world you haven't stamped: one star each in the night
    var placesLeft: Int {
        let sh = shares["World"]
        guard ready, let sh else { return 0 }
        return max(0, sh.total - sh.have)
    }

    // MARK: the camera
    @ObservationIgnored var c = SIMD2<Double>(500, 244)
    @ObservationIgnored var k: Double = 1.8
    @ObservationIgnored var view = CGSize(width: 402, height: 874) {
        // a new size (the sideways turn, 1.11) moves the limits: the marks' dimmed states follow at once
        didSet { if view != oldValue { updateHome() } }
    }
    /// where the chrome sits on this phone (the open map is between the head and the sheet)
    @ObservationIgnored var layout = Layout.placeholder
    @ObservationIgnored private(set) var homeX: Double = 500
    /// true while a frame is wanted (the Metal view goes to 30 a second when nothing moves)
    @ObservationIgnored var needsFrame = true
    /// THE PLACE UNDER A FINGER (screen point): a diamond within its reach, else the smallest place under it in what
    /// is drawn (the detailed tiles, or the world's shapes when zoomed out); a fingertip is about 10 points, so a
    /// piece smaller than that within it is what was meant the disputed piece under a screen point, if any (its hold
    /// menu's, 11.5)
    func piece(at p: CGPoint) -> String? {
        let m = mapPoint(p)
        return world?.piece(at: SIMD2(Float(m.x), Float(m.y)))
    }
    func hit(at p: CGPoint) -> Int? {
        guard let w = world else { return nil }
        // PLACES (7.4): a town under the finger answers (its country is the press's place; the town darkens)
        // (outside the open country, or on the world, a country answers as ever: the tap opens it)
        // A COLLECTION'S MAP (7.2): its places' marks answer, the press's place being the place's country
        if let c = markCollection {
            thingPressed = collectionHit(at: p)?.id
            // (an area set: the shape under the finger, where no name is)
            if thingPressed == nil, let sc = setScene {
                let mp = mapPoint(p)
                thingPressed = sc.hit(at: SIMD2(Float(mp.x), Float(mp.y)), among: CollectionStore.shared.ids(c))
            }
            if let id = thingPressed, let it = c.items.first(where: { $0.id == id }) {
                needsFrame = true
                // (a sea or a range is no country's: its tap comes as a tap off every country, ContentView's onSeaTap)
                return w.placeIndex[it.cc]
            }
        }
        if placesMode, let open = placeOpen {
            // your own places first (their marks sit over the towns), then the towns
            ownPressed = ownHit(at: p)
            if ownPressed != nil { townPressed = nil; thingPressed = nil; return open }
            // then the things (their marks sit over the towns' shapes)
            thingPressed = thingHit(at: p)?.id
            if thingPressed != nil { townPressed = nil; needsFrame = true; return open }
            townPressed = townHit(at: p)
            if townPressed != nil { return open }
        }
        // PLACES CLOSE IN WITH NO COUNTRY OPEN: the towns of the countries in view answer (the press's place their country)
        if placesMode, placeOpen == nil, placesCollection == nil, !nearbyTowns.isEmpty {
            thingPressed = thingHit(at: p)?.id
            if let id = thingPressed, let cc = ThingStore.shared.thing(id)?.cc, let i = w.placeIndex[cc] { townPressed = nil; needsFrame = true; return i }
            townPressed = townHit(at: p)
            if let t = townPressed, let i = w.placeIndex[t.cc] { return i }
        }
        // THE REGION MAP (6.5): only the open country's regions answer a finger (the faded world does nothing); the
        // region found is kept for the press's darkening and the tap
        if let sc = regionScene {
            // the towns level: its towns answer, not its regions
            if regionTowns {
                townPressed = townHit(at: p)
                return townPressed == nil ? nil : sc.place
            }
            regionPressed = regionUnit(at: p)
            return regionPressed == nil ? nil : sc.place
        }
        // no town, own place or thing under the finger: none kept from an earlier press answers this one
        if placesMode { townPressed = nil; ownPressed = nil; thingPressed = nil }
        let m = mapPoint(p)
        let mp = SIMD2(Float(m.x), Float(m.y)), reach = Float(10 / k), tiny = Float(14 / k)
        let small: (Int) -> Bool = { w.places[$0].tiny }
        let under: Int?
        if let det = details, det.drawsTiles { under = det.place(at: mp, reach: reach, tiny: tiny, small: small) }
        else { under = w.place(at: mp, reach: reach, tiny: tiny) }
        // A DIAMOND WINS when the finger is on it (8 pt), or near it (14 pt) over the sea or another small place; near it
        // over a big country's land, that country wins (Step 1f: at the world view a press in the middle of Sicily picked
        // Malta, Switzerland's picked Liechtenstein, Ukraine's Transnistria, all diamonds within 14 pt)
        if let d = diamond(at: p) {
            if d.d <= 8 || under == nil || under == d.place || w.places[under!].tiny { return d.place }
        }
        return under
    }
    /// HOW DARK A STAR HAS TO BE TO BE SEEN HERE: 0 over the sea, where white light shows; a little over a wished
    /// (blue) place; more over a stamped (lime) place; most over the white land. From what is drawn at this screen
    /// point (the detailed tiles when they are shown, else the world's shapes), with no finger's reach.
    func groundDark(at p: CGPoint) -> Double {
        guard let w = world else { return 0 }
        let m = mapPoint(p)
        let mp = SIMD2(Float(m.x), Float(m.y))
        let i: Int?
        if let det = details, det.drawsTiles { i = det.place(at: mp, reach: 0, tiny: 0) } else { i = w.place(at: mp) }
        guard let i else { return 0 }
        if showsStamped && stamped.contains(i) { return 0.45 }
        if wished.contains(i) { return 0.15 }
        return 0.8
    }
    /// THE SAME FOR MANY POINTS, worked out off the main thread (Step 1c: the stars' 687 lookups on the detailed map
    /// took 600 to 800 ms of main-thread turns after every rest, a few ms in each frame of the next pan or pinch). What
    /// is under the camera and the marks are copied first; the lookup itself reads only shapes that never change.
    func groundDark(at pts: [CGPoint]) async -> [Double] {
        guard let w = world else { return pts.map { _ in 0 } }
        let ms = pts.map { s -> SIMD2<Float> in let m = mapPoint(s); return SIMD2(Float(m.x), Float(m.y)) }
        let tiles = (details?.drawsTiles ?? false) ? details?.tilesShown : nil
        let stamped: Set<Int> = showsStamped ? self.stamped : [], wished = self.wished
        return await Task.detached(priority: .utility) {
            ms.map { mp -> Double in
                let i = tiles.map { DetailMaps.place(in: $0, at: mp, reach: 0, tiny: 0) } ?? w.place(at: mp)
                guard let i else { return 0 }
                if stamped.contains(i) { return 0.45 }
                if wished.contains(i) { return 0.15 }
                return 0.8
            }
        }.value
    }
    /// counts each time the camera comes to rest (a flight landed, fingers off with no glide, a held zoom ended), so
    /// work tied to what is under the camera (the stars' darkness) is done once per rest, never on a frame that moves
    private(set) var restVersion = 0 { didSet { checkCloseUp() } }
    /// CLOSE UP, APPLE'S MAP UNDER OURS: our land is one relief point a degree, so a town's worth of map was a white
    /// or lime field; past `closeIn` Apple's map takes over, ours coming back below `closeOut`. Decided only when the
    /// camera rests, ours or Apple's, so a pinch never changes map under the fingers
    private(set) var closeUp = false
    // Apple's map comes only deep in, about 14 times the world view, and goes again below 7
    static let closeIn: Double = 9, closeOut: Double = 7
    /// RELIEF STAYS CLOSE UP: the country under the middle of the screen, found as the camera rests from `fineFrom` in,
    /// so its finer relief (ReliefDetail, eight times the world picture) is on the phone before the zoom gets close
    @ObservationIgnored private(set) var underCentre: Int?
    static let fineFrom: Double = 3
    /// how much finer than the world picture the relief under the middle of the screen is (set by the renderer when that
    /// country's own relief is in; 1 without it): ours holds that much deeper in before Apple's map takes over, so a
    /// country card's flight never ends on a flat map once the card is closed. Capped, as the land round the country
    /// keeps the world picture
    @ObservationIgnored private(set) var fineHere: Double = 1
    /// the middle country changed at this rest and the renderer hasn't yet said how fine its relief is: the choice of
    /// map waits for it (deciding on the old value showed Apple's map for a frame and then ours again)
    @ObservationIgnored private var finePending = false
    /// the renderer's word on the relief under the middle (nil: still coming, the choice waits)
    func setFine(_ f: Double?) {
        guard let f else { return }
        let changed = f != fineHere || finePending
        fineHere = f
        finePending = false
        if changed, flight == nil, !touching { checkCloseUp() }
    }
    static let fineMax: Double = 3.2
    /// the countries that fill most of the screen as the camera rests (their pieces' boxes over the view, biggest
    /// first, at most `fineSlots`): the renderer lays in their finer relief too, so the land round the middle country is
    /// never flat beside it
    @ObservationIgnored private(set) var inView: [Int] = []
    static let fineSlots = 16
    private func mostInView(_ w: World, c: SIMD2<Double>, k: Double) -> [Int] {
        let hw = Float(view.width / 2 / k), hh = Float(view.height / 2 / k)
        let v = SIMD4(Float(c.x) - hw, Float(c.y) - hh, Float(c.x) + hw, Float(c.y) + hh)
        let whole = (v.z - v.x) * (v.w - v.y)
        var area: [Int: Float] = [:]
        // (each country's pieces in view, boxed together: a far piece, France's Guiana, never makes its box the world)
        var box: [Int: SIMD4<Float>] = [:]
        for r in w.rings where r.unit >= 0 {
            let o = w.unitOwner[r.unit]
            guard o >= 0 else { continue }
            let x = min(r.box.z, v.z) - max(r.box.x, v.x), y = min(r.box.w, v.w) - max(r.box.y, v.y)
            guard x > 0, y > 0 else { continue }
            area[o, default: 0] += x * y
            if let b = box[o] { box[o] = SIMD4(min(b.x, r.box.x), min(b.y, r.box.y), max(b.z, r.box.z), max(b.w, r.box.w)) }
            else { box[o] = r.box }
        }
        // biggest first; one whose land sits inside a box already chosen is drawn by that box's picture (the pictures
        // carry the heights of all the land in them), so its slot goes to the next (Andorra and Luxembourg inside
        // France's left Libya flat beside Tunisia, 25 Nov). A sliver at the screen's edge isn't worth a picture: at
        // least a third of a percent of the view
        var out: [Int] = []
        var chosen: [SIMD4<Float>] = []
        for (o, a) in area.sorted(by: { $0.value > $1.value }) where a > whole * 0.003 {
            guard let b = box[o] else { continue }
            if chosen.contains(where: { $0.x <= b.x && $0.y <= b.y && $0.z >= b.z && $0.w >= b.w }) { continue }
            out.append(o); chosen.append(b)
            if out.count == Self.fineSlots { break }
        }
        return out
    }
    func checkCloseUp() {
        // (the land under the camera is worked out at every rest, a flight with a card to come and under a card too, so
        // its finer relief is asked for at once; only the choice of map waits)
        if let w = world {
            let mid = k >= Self.fineFrom ? w.place(at: SIMD2(Float(c.x), Float(c.y))) : nil
            inView = k >= Self.fineFrom ? mostInView(w, c: c, k: k) : []
            if mid != underCentre { underCentre = mid; finePending = true; needsFrame = true }
        }
        guard afterFlight == nil, !CardState.shared.shown, !finePending else { return }
        // (the Countries map only: Places close up keeps Apple's map from the usual zoom, its city names under the
        // famous cities' marks; ours there named none of them between 7 and its own towns at 17.6)
        // (never before 2.5: where a country's finer relief isn't in yet, Apple's came up at 5 times the world view over
        // Ukraine, 10 Dec; ours without it is softer there but whole, its borders and your colours sharp)
        let f = placesMode ? 1 : min(max(fineHere, 2.5), Self.fineMax)
        let want = closeUp ? k > Self.closeOut * f : k >= Self.closeIn * f
        #if DEBUG
        NSLog("wya closeup k %.1f -> %d", k, want ? 1 : 0)
        #endif
        if want != closeUp { closeUp = want }
    }
    /// the detailed maps (set by the renderer), so a touch is answered from what is drawn
    @ObservationIgnored weak var details: DetailMaps?
    /// the camera's level for the zoom column: at home or not
    private(set) var atHome = true
    /// as close as it goes: the plus dims to 50% like the minus does at home
    private(set) var atMax = false
    /// the world at home, nothing to reset: the reset dims to 50% (BUILD-BOOK 1.9)
    private(set) var atRest = true
    /// the same for Apple's map, which has its own camera
    private(set) var appleRest = false

    @ObservationIgnored private(set) var flight: (from: SIMD3<Double>, to: SIMD3<Double>, t: Double, dur: Double, glide: Bool)?
    @ObservationIgnored var touching = false

    static let north = 2.2081   // map y of 83.64°N, the northernmost land (Greenland)

    /// the countries' marks as the map draws them (indices into the world's places); the streak from when they were made
    private func takeMarks(_ m: MarkStore) {
        guard let w = world else { return }
        var s = Set<Int>(), wi = Set<Int>()
        var sp: [Int: Int] = [:], wp: [Int: Int] = [:]
        for (k, st) in m.marks where k.kind == .country {
            guard let i = w.placeIndex[k.id] else { continue }
            if st.stamped {
                s.insert(i)
                // Stamped+ (1.14): lived is ink (0); a transit-only stamp one pass; a first real visit two, one more per
                // visit, at most five
                sp[i] = st.lived ? 0 : st.transitOnly ? 1 : min(5, 1 + max(1, st.visits))
            } else if st.wished {
                wi.insert(i)
                // Wishlist+: one pass per want level
                wp[i] = min(5, max(1, st.want))
            }
        }
        if sp != stampPasses { stampPasses = sp; needsFrame = true }
        if wp != wantPasses { wantPasses = wp; needsFrame = true }
        if s != stamped { stamped = s }
        if wi != wished { wished = wi }
        if !streakHeld { streakWeeks = Streak.weeks(acts: m.markDates) }
    }
    @ObservationIgnored private var marksListener: UUID?
    /// the filter's passes per place (1.14): stamped places for Stamped+ (0 = lived, ink), wished ones for Wishlist+
    @ObservationIgnored private(set) var stampPasses: [Int: Int] = [:]
    @ObservationIgnored private(set) var wantPasses: [Int: Int] = [:]
    /// Differentiate Without Colour (the system setting): stamped land hatched, wished dotted (1.14)
    var withoutColour: Bool {
        #if DEBUG
        if let t = testWithoutColour { return t }
        #endif
        return UIAccessibility.shouldDifferentiateWithoutColor
    }
    #if DEBUG
    @ObservationIgnored var testWithoutColour: Bool? { didSet { needsFrame = true } }
    #endif
    /// the test driver holding the streak at a number (simulator only)
    @ObservationIgnored var streakHeld = false

    // MARK: loading
    func load() async {
        guard world == nil else { return }
        // the saved Map settings set the borders view, your dispute picks and the count before the world is read
        diamondsOff = MapSettingsStore.shared.value.diamonds == "nowhere"
        diamondsEverywhere = MapSettingsStore.shared.value.diamonds == "everywhere"
        simple = MapSettingsStore.shared.value.style == "simple"
        let loaded: (World, Relief)? = await Task.detached(priority: .userInitiated) {
            guard let w = try? World.load(), let r = try? Relief.load() else { return nil }
            return (w, r)
        }.value
        guard let (w, r) = loaded else { return }
        world = w
        CollectionStore.shared.world = w
        // who borders whom (D19), worked out once in the background for search's suggestions
        Task.detached(priority: .utility) { _ = w.otherLanguageNames; _ = w.neighbours }
        relief = r
        // YOUR MARKS, from the store (Part 0.2.3: the map reads MarkState per place and listens to marksChanged)
        let marks = MarkStore.shared
        await marks.load()
        takeMarks(marks)
        recount()
        marksListener = marks.listen { [weak self] _ in self?.takeMarks(MarkStore.shared); self?.takeRegionMarks(); self?.takeTownMarks() }
        marks.onNewActDay = { [weak self] in
            guard let self, !self.streakHeld else { return }
            self.streakWeeks = Streak.weeks(acts: MarkStore.shared.markDates)
        }
        homeX = Self.homeLongitudeX(w)
        takeShapes(w)
        goHome(animated: false)
        ready = true
        needsFrame = true
    }

    /// what the map works out from whose each piece is (again after a borders view change)
    private func takeShapes(_ w: World) {
        tinyPlaces = w.places.indices.filter { w.places[$0].tiny && !w.places[$0].junk }
        territories = w.places.indices.filter { w.places[$0].k == "territory" && !w.places[$0].junk }
        // each tiny place's biggest piece across, in map units (the Vatican's is a speck)
        var big = [Double](repeating: 0, count: w.places.count)
        for (u, owner) in w.unitOwner.enumerated() where owner >= 0 {
            for ri in w.unitRings[u] {
                let b = w.rings[ri].box
                big[owner] = max(big[owner], Double(max(b.z - b.x, b.w - b.y)))
            }
        }
        // the size you actually see when close: the detailed map's (the world file's Vatican is a fifth of its true
        // 1 km, so its diamond went on while its own shape was already showing beside it)
        tinyBig = w.places.indices.map { i in w.places[i].dsz ?? (big[i] > 0 ? big[i] : 0.028) }
    }

    /// Map settings' Diamonds is Nowhere (read from the settings at load and at each change of the row) MAP SETTINGS'
    /// STYLE SIMPLE (Part 1.4): the sea blue 25% on cream, the land flat cream (no relief), your colours as on
    /// Detailed; changes in one frame
    @ObservationIgnored var simple = false {
        didSet { if simple != oldValue { needsFrame = true } }
    }
    /// the territories (drawn white when unmarked on Style Simple), worked out with the shapes
    @ObservationIgnored private(set) var territories: [Int] = []
    // MARK: PLACES (Part 7): our map's towns (PlacesMap.swift)
    /// Places is the mode: countries' fills drained; a country tapped opens with its towns
    /// Pins is the mode: Apple's map is up (PinsMap.swift) and the zoom column works it
    var pinsMode = false { didSet { if pinsMode != oldValue { holdZoom = 0; if !onApple { updateHome() } } } }
    /// THE MAP: APPLE (Map/AppleWorld.swift): Apple's map is under the map instead of ours (the Map setting, outside Pins)
    var appleWorld = false {
        didSet {
            guard appleWorld != oldValue else { return }
            holdZoom = 0
            // (our own map again: its points are its own, nothing follows Apple's frames)
            if !appleWorld { apple = nil; onFrame = nil; appleOwner = nil; backInside() }
            appleDrawn = false
            // (here and now: its view is still up, and gone a moment later; where another of Apple's maps follows it, Pins'
            // own, that one has already taken its place and this one says nothing)
            if !appleWorld, let go = appleGoes { appleGoes = nil; go() }
            if appleSeen, !photoGoing, !AppleHandover.on { withAnimation(.easeInOut(duration: 0.2)) { appleSeen = false } }
            // APPLE'S MAP HAS ONLY EARTH (no continent maps on it, the sheet just Earth): a continent picked
            // on ours is let go as Apple's comes up, so the ring turns to Earth and our map is the world when it returns
            if appleChosen, continent != nil || drawnContinent != nil { continent = nil; offContinent() }
            if !onApple { updateHome() }
        }
    }
    /// APPLE'S MAP HAS DRAWN (it is unseen until its first picture is whole): our names and marks stay until then, so
    /// the place a card was found for is never a bare blocky field with no name and no mark while its tiles come in
    /// Apple's map is a dark picture (a photo of the earth: satellite, hybrid): words over it are white
    var appleDark = false
    /// what Apple's map does as it is let go: its last picture eased away over ours
    @ObservationIgnored var appleGoes: (() -> Void)?
    /// Apple's map is taken into the night (AppleWorldView.night)
    var appleNight = false
    /// where our map is in night on the screen, a bit for each point looked at (`lookForNight`)
    var nightOver: UInt64 = 0
    @ObservationIgnored var nightLooked: CFTimeInterval = 0
    /// where Apple's photo of the earth is light on the screen, for each point looked at (`lookForLight`); empty: nowhere
    var lightOver: [UInt8] = []
    /// those points, and the ones the controls asked for
    @ObservationIgnored var lightAt: [CGPoint] = []
    @ObservationIgnored var lightAsked: [CGPoint] = []
    /// Apple's map has come in over ours (its fade begun): the words over it follow it to white only then, never over
    /// our light map still standing while its tiles come (0.3 s of white words on light grey at Agra, 11 Dec)
    var appleSeen = false
    /// Apple's photo of the earth is let go but its last picture still stands over ours: the words over it stay white till
    /// it fades, and turn with it (they were black at once, over the dark photo, for a quarter of a second)
    private(set) var photoGoing = false
    /// the words turning now go with a fade of Apple's map (between two of Apple's maps they turn at once, as the map does)
    static private(set) var wordsFade = false
    static func fadeWords(_ seconds: Double, _ change: () -> Void) {
        wordsFade = true
        withAnimation(.easeInOut(duration: seconds)) { change() }
        // (read as the change is drawn, in this turn of the main thread or the next)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { wordsFade = false }
    }
    func photoGoes(after wait: Double, over seconds: Double) {
        guard appleSeen, appleDark, !photoGoing else { return }
        photoGoing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, photoGoing else { return }
            guard !onApple else { photoGoing = false; return }
            Self.fadeWords(seconds) { self.photoGoing = false; self.appleSeen = false }
        }
    }
    @ObservationIgnored var appleDrawn = false { didSet { if appleDrawn != oldValue { needsFrame = true } } }
    /// which Apple map view set `apple` and `onFrame`
    @ObservationIgnored var appleOwner: ObjectIdentifier?
    /// Apple's map is the one on screen (Pins, or the Map setting): the zoom column, Reset and full screen move it
    var onApple: Bool { pinsMode || appleWorld }
    /// Apple's map because the Map setting chose it (not only come up for a close look at ours): it has only Earth,
    /// no continent maps
    var appleChosen: Bool {
        guard appleWorld, !pinsMode, !MapSettingsRows.notYet.contains("map") else { return false }
        let s = MapSettingsStore.shared.value
        return placesMode && s.placesMap != "same" ? s.placesMap.hasPrefix("apple") : s.map == "apple"
    }
    /// APPLE'S MAP UNDER THE MAP (Map/AppleWorld.swift): a point of ours on its screen and back, through Apple's own
    /// projection, so the names, marks and presses laid over it stand where Apple draws the place. nil: our map is up
    @ObservationIgnored var apple: (toScreen: (SIMD2<Double>) -> CGPoint, toMap: (CGPoint) -> SIMD2<Double>)?
    /// our camera kept where Apple's is (its middle, and its scale at the middle), so what our zoom decides (which
    /// towns, which names) follows Apple's map
    func followApple(centre: SIMD2<Double>, k: Double) {
        guard k.isFinite, k > 0 else { return }
        c = centre
        self.k = k
        needsFrame = true
    }
    /// our map again after Apple's: the camera Apple left is held inside the world as every touch holds it (critic
    /// 9 Dec: Reset on Apple's map brought ours back looking past Antarctica, the world's bottom edge a straight line
    /// through the sheet's number)
    func backInside() {
        guard apple == nil else { return }
        k = min(max(k, kMin), kMax)
        c = clamped(c, k)
        needsFrame = true
    }
    /// Pins came from Places: our map, seen for the few frames Apple's takes to come up, stays as Places drew it
    /// (fills drained, no diamonds), not the Countries map's stamps for three frames
    var pinsDrained = false
    var placesMode = false {
        didSet {
            guard placesMode != oldValue else { return }
            needsFrame = true; townPressed = nil
            // (the zoom Apple's map comes in at differs between Countries and Places: decided again where the camera is)
            defer { if flight == nil, !touching { checkCloseUp() } }
            if !placesMode {
                closePlace()
                // (a world region or collection framed in Places held its zoom floor and pan box on Countries: no zooming
                // out to the world, the pan kept in Southeast Asia, 17 Dec critic. The camera stays; the limits go)
                if continent == nil, focusPlace == nil, continentFrame != nil || continentK != nil { offContinent() }
                placesArea = nil; placesCollection = nil; placesType = nil; placesPicked = false; return
            }
            CollectionStore.shared.load()
            ThingIndex.shared.load()
            // (the towns too, as Places comes up: a sight stamped here is counted for the country it lies in, and the stamp
            // never waits on them; a launch straight into Places never passes the wheel that read them, 2 Dec critic)
            TownIndex.shared.load()
            // (Antarctica's round map has nothing of Places' on it, and its flat strip would show past the map's foot:
            // Places comes up on the world instead, 18 Dec, critic: every tap on it was a buzz)
            if continent == "Antarctica" { goHome() }
        }
    }
    /// THE CURRENT PLACES MAP when it is wider than a country (7.2): a continent or a world region by name; nil with a
    /// country open (placeOpen) or on Everywhere
    var placesArea: String?
    /// the current Places map is a collection (7.2), by id
    var placesCollection: String?
    /// the kind the set looked at is cut down to, or nil for all of it
    var placesType: String?
    /// a set was picked from Places' menu (until then the menu is its rows, none in lime, and the map the cities')
    var placesPicked = false
    /// the countries whose towns are drawn with none open (Places close in), and where the camera was when they were found
    // HISTORY (Part 13): the journey up, and how much of it is drawn (0 to 1), moving from `historyFrom` to `historyTo`
    @ObservationIgnored var historyTrack: HistoryTrack?
    @ObservationIgnored var historyShown: CGFloat = 0
    /// each frame our map draws (it draws on under Apple's map): Apple's map follows the journey with it
    @ObservationIgnored var onFrame: (() -> Void)?
    @ObservationIgnored private var historyAnim: (from: CGFloat, to: CGFloat, t0: CFTimeInterval, dur: Double)?
    /// the journey being played (its start, its length, the camera's middle and width followed, the last frame's time)
    @ObservationIgnored private var historyPlay: (t0: CFTimeInterval, dur: Double, centre: SIMD2<Double>, width: Double, last: CFTimeInterval)?
    /// the leg being played and how far along it (eased), for Apple's map to follow (Map/AppleWorld.swift); nil when
    /// no play is running
    @ObservationIgnored private(set) var historyLeg: (j: Int, e: Double)?
    /// a touch on Apple's map ends the play there, as one on ours does
    func endHistoryPlay() { endPlay(frame: true) }
    /// the play ended (a touch, the range moved, history off): the line whole and the journey framed
    private func endPlay(frame: Bool) {
        guard historyPlay != nil else { return }
        historyPlay = nil
        historyLeg = nil
        historyShown = historyTrack == nil ? 0 : 1
        if frame { frameHistory() }
        needsFrame = true
    }
    /// one frame of the play: how much is drawn and where the camera is
    private func stepPlay(_ now: CFTimeInterval) {
        guard var p = historyPlay, let t = historyTrack, t.stops.count > 1, t.points.count > 1 else { endPlay(frame: false); return }
        if touching { endPlay(frame: true); return }
        let legs = t.stops.count - 1, segs = t.points.count - 1
        // the clock starts with the first frame drawn and a late frame takes a tenth of a second of it at most: it ran
        // from the tap while the tool was still opening, and the first leg was there whole in one frame (25 Dec)
        let gap = p.last > 0 ? now - p.last : 1.0 / 60, dt = min(gap, 0.1)
        p.t0 = p.last > 0 ? p.t0 + gap - dt : now
        let x = min(1, (now - p.t0) / p.dur)
        let j = min(legs - 1, Int(x * Double(legs)))
        let u = x * Double(legs) - Double(j)
        // eased into each stop and out of it (smoothstep), so it reads as going place to place
        let e = u * u * (3 - 2 * u)
        historyLeg = (j, e)
        let s0 = j < t.legStart.count ? t.legStart[j] : 0
        let s1 = j + 1 < t.legStart.count ? t.legStart[j + 1] : segs
        let at = Double(s0) + Double(s1 - s0) * e
        historyShown = CGFloat(at / Double(segs))
        // the line's end now
        let i = min(segs - 1, Int(at)), f = at - Double(i)
        let tip = t.breaks.contains(i) ? t.points[i] : t.points[i] + (t.points[i + 1] - t.points[i]) * f
        // the camera follows it, wide enough for the leg it is on (a little room round it), never closer than the town
        // level's start, eased (a fixed share a frame at 60 a second)
        let a = t.stops[j].at, b = t.stops[j + 1].at
        let room = layout.room(sheetTop: layout.top(.quarter))
        let roomH = Swift.max(80, Double(room.upperBound - room.lowerBound) - 112)
        let leg = Swift.max(abs(b.x - a.x), abs(b.y - a.y) * Double(view.width) / roomH)
        let want = Swift.max(leg * 1.8, Double(view.width) / Swift.min(townsK, kMax))
        let cs = 1 - pow(1 - 0.12, dt * 60), ws = 1 - pow(1 - 0.08, dt * 60)
        p.centre += (tip - p.centre) * cs
        p.width += (Swift.min(want, Double(view.width) / kMin) - p.width) * ws
        p.last = now
        historyPlay = p
        k = Swift.max(kMin, Double(view.width) / p.width)
        // the end in the middle of the room between the head and the water at history height
        let top = Double(room.lowerBound) + 56, bottom = Double(room.upperBound) - 56
        c = clamped(p.centre + SIMD2(0, (Double(view.height) / 2 - (top + bottom) / 2) / k), k)
        updateHome()
        needsFrame = true
        if x >= 1 { endPlay(frame: true) }
    }

    /// every dated stop of the scope (all time) and what the caption and the range bar show
    @ObservationIgnored var historyAll: [HistoryTrack.Stop] = []
    var historyInfo: HistoryInfo?

    /// on (A13.1): the line draws along its length in 1.2 s; false when there is nothing dated to draw (the tool refuses)
    func historyOn() -> Bool {
        guard let w = world else { return false }
        // Countries: your countries' visits; Places: the towns, things and own places of the current map; Regions: the
        // open region map's regions (13.3)
        let all = regionScene.map { HistoryTrack.regionStops(scene: $0) }
            ?? (placesMode
                ? HistoryTrack.placeStops(world: w, countries: members(of: placesPick).map { Set($0.map { w.places[$0].id.lowercased() }) })
                : HistoryTrack.countryStops(world: w, continent: continent))
        let today = LocalDay(Date(), in: .current)
        guard let r = HistoryTrack.defaultRange(all, today: today) else { return false }
        historyAll = all
        let first = HistoryInfo.number(all.first!.from), last = max(HistoryInfo.number(today), HistoryInfo.number(all.last!.from))
        historyInfo = HistoryInfo(first: first, last: last, lo: HistoryInfo.number(r.0), hi: HistoryInfo.number(r.1), count: 0, km: 0)
        guard rebuildHistory() else { historyInfo = nil; return false }
        // (a new scope draws its line from the start again)
        historyShown = 0
        // THE JOURNEY PLAYED: the line draws itself from the first stop to the last, the camera following its end,
        // easing into each stop and out of it again, then the whole journey framed between the head and the water at
        // history height. A touch ends it there. Reduce Motion, or one stop: framed at once, the line drawn in 0.3 s.
        if !Motion.reduce, let t = historyTrack, t.stops.count > 1 {
            historyPlay = (CACurrentMediaTime(), min(3.6, max(2.4, 0.35 * Double(t.stops.count - 1))), c, Double(view.width) / k, 0)
            flight = nil
        } else {
            frameHistory()
            historyAnim = (0, 1, CACurrentMediaTime(), Motion.reduce ? 0.3 : 1.2)
        }
        needsFrame = true
        return true
    }
    /// A STOP JOINING OR LEAVING (A13.6, simplified: the line is redrawn as it now is, no draw-along of its own): a
    /// dated stamp made or undone while history is on. The range keeps where it was; if it reached the end, it still
    /// does, so a stop added today is in it. Nothing left: history stays on with no line.
    func refreshHistory() {
        guard historyTrack != nil, historyAnim == nil, historyPlay == nil, var info = historyInfo, let w = world else { return }
        let all = regionScene.map { HistoryTrack.regionStops(scene: $0) }
            ?? (placesMode
                ? HistoryTrack.placeStops(world: w, countries: members(of: placesPick).map { Set($0.map { w.places[$0].id.lowercased() }) })
                : HistoryTrack.countryStops(world: w, continent: continent))
        historyAll = all
        let today = HistoryInfo.number(LocalDay(Date(), in: .current))
        let atEnd = info.hi >= info.last
        if let a = all.first, let b = all.last {
            info.first = HistoryInfo.number(a.from)
            info.last = max(today, HistoryInfo.number(b.from))
        }
        info.lo = min(max(info.lo, info.first), info.last)
        info.hi = atEnd ? info.last : min(max(info.hi, info.lo), info.last)
        historyInfo = info
        _ = rebuildHistory()
        historyShown = 1
        needsFrame = true
    }
    /// a handle dragged, a year tapped, a menu row picked
    func setHistoryRange(lo: Int, hi: Int, live: Bool = false) {
        guard var info = historyInfo, historyTrack != nil else { return }
        // (a handle moved while the journey plays: the play ends where it is, the new range drawn whole)
        if historyPlay != nil { historyPlay = nil; historyLeg = nil }
        info.lo = min(lo, hi); info.hi = max(lo, hi)
        historyInfo = info
        _ = rebuildHistory()
        if historyAnim == nil { historyShown = 1 }
        needsFrame = true
    }
    @discardableResult private func rebuildHistory() -> Bool {
        guard world != nil, var info = historyInfo else { return false }
        let stops = HistoryTrack.within(historyAll, HistoryInfo.day(info.lo), HistoryInfo.day(info.hi))
        guard !stops.isEmpty else {
            info.count = 0; info.km = 0; historyInfo = info
            historyTrack = HistoryTrack(stops: [])
            return historyTrack != nil
        }
        let t = HistoryTrack(stops: stops)
        historyTrack = t
        // (places, each once however often you came back: a journey France, Turkey, France said three)
        info.count = Set(stops.map(\.key)).count; info.km = t.km
        if historyInfo != info { historyInfo = info }
        return true
    }
    /// off (A13.3): undrawn into its start in 0.6 s, twice as fast when something else is taking over
    func historyOff(fast: Bool = false, instant: Bool = false) {
        // (none, or already going: a second off never starts its draw-back again)
        guard historyTrack != nil, instant || historyAnim?.to != 0 else { return }
        historyPlay = nil; historyLeg = nil
        // (under settings the map draws no frames, so an undraw would stall half way: the line simply goes)
        if instant { historyAnim = nil; historyShown = 0; historyTrack = nil; historyInfo = nil; leaveHistoryZoom(instant: true); needsFrame = true; return }
        historyAnim = (historyShown, 0, CACurrentMediaTime(), (Motion.reduce ? 0.2 : 0.6) / (fast ? 2 : 1))
        needsFrame = true
    }
    func stepHistory(_ now: CFTimeInterval) {
        if historyPlay != nil { stepPlay(now); return }
        guard let a = historyAnim else { return }
        let x = min(1, (now - a.t0) / a.dur)
        // the settle curve's shape (47%, 82%, 95% at a quarter, a half, three quarters)
        let k = 6.4, e = 1 - (1 + k * x) * exp(-k * x), norm = 1 - (1 + k) * exp(-k)
        historyShown = a.from + (a.to - a.from) * CGFloat(e / norm)
        needsFrame = true
        if x >= 1 {
            historyShown = a.to
            historyAnim = nil
            if a.to == 0 { historyTrack = nil; historyInfo = nil; leaveHistoryZoom(instant: false) }
        }
    }
    /// history gone: the zoom past the world's least goes back to it (flown, or at once)
    private func leaveHistoryZoom(instant: Bool) {
        guard historyKMin != nil else { return }
        historyKMin = nil
        guard k < kMin else { return }
        if instant { c = clamped(c, kMin); k = kMin } else { fly(to: clamped(c, kMin), k: kMin, dur: 0.45) }
    }
    @ObservationIgnored var nearbyTowns: [String] = []
    @ObservationIgnored var nearbyAt = SIMD3<Double>(0, 0, 0)
    /// each place's box on the map, worked out once
    @ObservationIgnored var placeBoxes: [SIMD4<Float>?]?
    /// the things' marks on screen now (id: frame), kept by the names view each frame, for the hit test
    @ObservationIgnored var thingFrames: [String: CGRect] = [:]
    /// the thing under the finger (7.4), by id
    @ObservationIgnored var thingPressed: String?
    /// the country open in Places (its towns drawn), or the world
    var placeOpen: Int?
    /// Regions' towns level (6.6): the region map's last word, the country's towns drawn as Places draws them
    var regionTowns = false
    /// your own place under the finger (7.8), by id
    @ObservationIgnored var ownPressed: String?
    @ObservationIgnored var townScenes: [String: TownScene] = [:]
    /// an area set's shapes once they have come, by the set's id (SetScene)
    @ObservationIgnored var setScenes: [String: SetScene] = [:]
    @ObservationIgnored var setLoading: Set<String> = []
    @ObservationIgnored var townLoading: Set<String> = []
    /// places whose shapes failed to come (their towns are asked for again on the next opening)
    @ObservationIgnored var retryShapes: Set<String> = []
    /// the town under the finger (or held by its card)
    @ObservationIgnored var townPressed: (cc: String, i: Int)? { didSet { needsFrame = true } }
    @ObservationIgnored var townStamped: [String: Set<Int>] = [:]
    @ObservationIgnored var townWished: [String: Set<Int>] = [:]
    /// how many towns you have stamped anywhere (the Places caption)
    var townCount = 0
    /// bumped when a country's towns arrive or its marks change (the caption reads the ignored scenes and sets)
    var townsVersion = 0

    // MARK: REGIONS (Part 6)
    /// THE REGION MAP (6.5): the country whose regions are drawn, its scene, the region under the finger, and which
    /// regions are yours (from MarkStore's `r:` keys)
    private(set) var regionScene: RegionScene? { didSet { if regionScene != nil { regionComing = nil } } }
    /// the country asked for in Regions while its map is on its way (another's taken down for it): its name and levels
    /// stand in the water meanwhile, never the Countries caption ("World 9 of 263" for a second, 11 Dec film)
    private(set) var regionComing: Int?
    /// a region map up, or one on its way
    var regionUp: Bool { regionScene != nil || regionComing != nil }
    /// the country the camera is on in Regions: the rest of the world goes into the continent's one blue round it
    @ObservationIgnored private(set) var focusPlace: Int? { didSet { if focusPlace != oldValue { closeK = nil } } }
    /// A SMALL COUNTRY: the world's drawing of one is rougher than the screen it fills (Monaco's is twice the
    /// country's size and to one side of it, so the country sat small and off-centre under the zoom column;
    /// Singapore's is narrower than Singapore, which ran under the column; Tuvalu's is one islet), and the closest
    /// zoom left Monaco a third of the screen wide. A country whose frame is under about 100 km is framed again by
    /// its own first region level's shapes, gathered as the world's pieces are (kept here once read), and for one
    /// smaller than the closest zoom shows, that zoom goes to twice what its frame needs while the camera is held to
    /// it (its smallest quarter can still be zoomed to), never past five times the usual
    @ObservationIgnored var trueFrames: [Int: SIMD4<Double>] = [:]
    @ObservationIgnored private var closeK: Double?
    /// when the scene came (its borders draw in from then, the renderer)
    @ObservationIgnored private(set) var regionSince: CFTimeInterval = 0
    @ObservationIgnored var regionPressed: Int? { didSet { if regionPressed != oldValue { needsFrame = true } } }
    /// the borders between regions as they change (drawn in, kept, undrawn: A6.9, A6.13)
    @ObservationIgnored private(set) var regionLines: RegionLines?
    private(set) var regionStamped: Set<Int> = []
    private(set) var regionWished: Set<Int> = []
    @ObservationIgnored private(set) var regionStampedEntries: [Int] = []
    /// changes each time the region marks are worked out again (the renderer rebuilds their index then)
    @ObservationIgnored private(set) var regionMarksVersion = 0
    @ObservationIgnored private(set) var regionWishedEntries: [Int] = []
    /// your number at the open level (the Regions caption)
    var regionCount: Int { regionStamped.count }
    /// the level asked for (the level line's centre), and a level that could not be had (offline, 6.6)
    private(set) var regionRow = 0
    private(set) var regionNotReady: Int?
    /// that level could not be had because the server answered wrong, not because there is no network ( in place of,
    /// 12.5)
    private(set) var regionFailed = false
    /// a finer level still coming from the server after 0.4 s: the small working mark beside its word (12.5)
    private(set) var regionLoading: Int?
    @ObservationIgnored private var regionJob = 0
    /// the last job whose level came back (found or not)
    @ObservationIgnored private var regionAnswered = 0

    /// INTO A COUNTRY'S REGIONS (A6.7): the camera flies to the country framed in the room between the head and the
    /// 25% water, the rest of the world going into the one blue; the regions are read off the main thread (usually
    /// already, from the row's touch) and drawn when ready, the country's own fill staying until then
    /// `card`: the region asked for comes with its card once framed (found by search, as a found town does)
    func openRegions(_ i: Int, row: Int? = nil, focus: String? = nil, card: Bool = false) {
        guard let w = world, i >= 0, i < w.places.count else { return }
        // a region asked for (search) is shown on its level, not under the towns level
        if focus != nil { leaveRegionTowns() }
        // the level already drawn: only the region asked for is shown
        if let focus, let sc = regionScene, sc.place == i, row == nil || row == sc.row {
            // (a level still loading is dropped: this one is the one asked for now)
            regionJob += 1
            regionRow = sc.row; regionNotReady = nil; regionLoading = nil
            showRegion(focus, in: sc, card: card); return
        }
        regionJob += 1
        let job = regionJob
        let id = w.places[i].id.lowercased()
        guard let r = row ?? RegionCatalog.shared.first(id)?.row else { return }
        if regionScene?.place != i {
            leaveRegionTowns()
            // another country's borders go back into its outline as this one comes (never left drawn)
            if let old = regionScene { regionLines = RegionLines(shared: [], new: [], old: old.segs, start: CACurrentMediaTime(), delay: 0) }
            regionScene = nil; regionPressed = nil; frameRegion(i)
            regionComing = i
        }
        regionRow = r
        regionNotReady = nil
        regionLoading = nil
        // the level drawn now, for the borders both share (A6.9)
        let prev = regionScene?.place == i ? regionScene : nil
        // a level not on the phone comes from the server: past 0.4 s its word gets the working mark (12.2, 12.5)
        if !RegionCatalog.shared.has(id, row: r) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.regionJob == job, self.regionAnswered != job else { return }
                self.regionLoading = r
            }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let load = await RegionCatalog.shared.load(id, row: r)
            let file: RegionFile?
            if case .ok(let f) = load { file = f } else { file = nil }
            let failed: Bool
            if case .failed = load { failed = true } else { failed = false }
            // (a file whose regions name no parents: the next coarser level's file gives them, for the bolder lines)
            var coarser: RegionFile?
            if let f = file, !f.units.contains(where: { $0.parent != nil }) {
                let order = RegionCatalog.shared.used(id)
                if let k = order.firstIndex(where: { $0.row == r }), k > 0 { coarser = await RegionCatalog.shared.fetch(id, row: order[k - 1].row) }
            }
            let above = coarser
            // (its regions' English names, for their cards and pages)
            await RegionNames.load(id)
            let scene = file.flatMap { RegionScene(place: i, id: id, row: r, file: $0, above: above) }
            let lines = scene.map { RegionLines.between(prev, $0, start: 0, delay: prev == nil ? 0.3 : 0) }
            await MainActor.run { [weak self] in
                guard let self, self.regionJob == job else { return }
                self.regionAnswered = job
                self.regionLoading = nil
                guard self.focusPlace == i else { return }
                // a level that can't be had now: the one shown stays, its word says so (6.6); with nothing shown yet
                // (a finer level asked for at launch, offline), the country's bundled first level instead
                guard let scene else {
                    defer { if self.regionScene == nil && self.regionNotReady != nil { self.regionComing = nil } }
                    if self.regionScene == nil, let first = RegionCatalog.shared.first(id)?.row, first != r {
                        self.openRegions(i, row: first, focus: focus, card: card); return
                    }
                    self.regionNotReady = r; self.regionFailed = failed || scene == nil && file != nil
                    self.regionRow = self.regionScene?.row ?? r; return
                }
                // the region under the finger or held by its card, carried to the new level by its id (or let go)
                if let old = self.regionScene, let u = self.regionPressed, u < old.unitIDs.count {
                    self.regionPressed = scene.unitIDs.firstIndex(of: old.unitIDs[u])
                }
                self.regionScene = scene
                self.regionSince = CACurrentMediaTime()
                lines?.start = self.regionSince
                self.regionLines = lines
                self.takeRegionMarks()
                self.needsFrame = true
                if let focus { self.showRegion(focus, in: scene, card: card) }
                #if DEBUG
                NSLog("wya regions %@-%d: %d regions, %d entries, %d border segments", id, r, scene.unitIDs.count,
                      scene.runs.count, scene.segs.count / 10)
                #endif
            }
        }
    }
    /// out of the country (back to the menu, or out of Regions): the regions go, the world comes back
    func closeRegions(instant: Bool = false) {
        regionJob += 1
        regionLoading = nil
        leaveRegionTowns()
        // the inner borders undraw back into the country's outline (A6.13); out of Regions altogether they simply go
        if instant { regionLines = nil }
        else if let sc = regionScene { regionLines = RegionLines(shared: [], new: [], old: sc.segs, start: CACurrentMediaTime(), delay: 0) }
        regionScene = nil
        regionComing = nil
        regionPressed = nil
        regionStamped = []; regionWished = []; regionStampedEntries = []; regionWishedEntries = []
        if focusPlace != nil {
            focusPlace = nil
            // the camera is free of the country again (it stays where it is)
            continentFrame = nil; continentK = nil
            // (a country wider than the screen was seen from further out than the world allows: flown back in to the
            // world's least zoom, not jumped there in one frame)
            if k < worldKMin && !instant { fly(to: clamped(c, worldKMin), k: worldKMin, dur: 0.45) }
            else { c = clamped(c, max(k, worldKMin)); k = max(k, worldKMin) }
            updateHome()
            // (closer than the usual closest zoom, on a very small country: back out to it)
            if k > kMax { fly(to: clamped(c, kMax), k: kMax, dur: 0.45) }
        }
        needsFrame = true
    }
    /// the country framed in the room between the head's foot + 8 and the 25% water's top − 12 (6.5), centred in it,
    /// never past its box; the camera held to the country from then (its frame and zoom are the continent's limits)
    func frameRegion(_ i: Int) {
        boxShown = frameQuiet ? i : nil
        guard let w = world, let f0 = w.frame(of: i, whole: true) else { return }
        if let t = trueFrames[i] { frameArea(t, focus: i); return }
        let f = SIMD4<Double>(Double(f0.x), Double(f0.y), Double(f0.z), Double(f0.w))
        frameArea(f, focus: i)
        // a small one: its own shapes say where it is and how big (read off the main thread, a few KB)
        // (a middling one too, but only to find land the world's drawing has none of: the Marshall Islands opened on
        // the three atolls the world file knows)
        guard let asked = continentK else { return }
        let middling = asked >= baseKMax * 0.02
        let small = asked >= baseKMax * 0.1
        let id = w.places[i].id.lowercased()
        // (a place with no regions: Gibraltar, Clipperton, the Cocos Islands; its own shape is the detailed map's,
        // which is on screen once the flight has landed)
        guard let row = RegionCatalog.shared.first(id)?.row else {
            if middling { frameByDetail(i, world: f, asked: asked, tries: 6) }
            return
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let file = RegionCatalog.shared.file(id, row: row) else { return }
            var boxes: [SIMD4<Float>] = []
            // each region's own main land (its biggest piece)
            var mains: [String: SIMD4<Float>] = [:]
            func area(_ b: SIMD4<Float>) -> Float { (b.z - b.x) * (b.w - b.y) }
            for u in file.units { for ring in u.rings where ring.count >= 3 {
                var b = SIMD4<Float>(.greatestFiniteMagnitude, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
                for p in RegionScene.project(ring) { b = SIMD4(min(b.x, p.x), min(b.y, p.y), max(b.z, p.x), max(b.w, p.y)) }
                boxes.append(b)
                if mains[u.id].map({ area($0) < area(b) }) ?? true { mains[u.id] = b }
            } }
            // (a middling place: its regions' own shapes say where it is; a big one keeps the world's frame)
            var box: SIMD4<Double>
            if middling {
                guard let g = World.gather(boxes, cut: true) else { return }
                box = SIMD4<Double>(Double(g.x), Double(g.y), Double(g.z), Double(g.w))
            } else { box = f }
            // EVERY REGION ON SCREEN BY ITS MAIN LAND (3 Dec): Japan's frame, the world's, left Okinawa, one of its 47
            // prefectures, under the water; a region's biggest piece within a third of the country's size of it is
            // framed too (Okinawa Island, not the Yaeyama or Bonin Islands; Spain's Canaries, farther, stay off)
            let reach = max(box.z - box.x, box.w - box.y) / 3
            let base = box
            var added = false
            for b in mains.values {
                let m = SIMD4<Double>(Double(b.x), Double(b.y), Double(b.z), Double(b.w))
                guard m.x < base.x || m.y < base.y || m.z > base.z || m.w > base.w else { continue }
                let dx = max(base.x - m.z, 0, m.x - base.z), dy = max(base.y - m.w, 0, m.y - base.w)
                guard (dx * dx + dy * dy).squareRoot() <= reach else { continue }
                box = SIMD4(min(box.x, m.x), min(box.y, m.y), max(box.z, m.z), max(box.w, m.w))
                added = true
            }
            await MainActor.run { [weak self, box, base, added] in
                guard let self else { return }
                var box = box, added = added
                // (never farther out than the world's own least zoom for a piece the world's frame left off: the United
                // States with Alaska framed the contiguous states small with the flat blue past the map's top above them,
                // 3 Dec; Japan with Okinawa still fits)
                if added {
                    let room = self.layout.room(sheetTop: self.layout.top(.quarter))
                    let fit = min((Double(self.view.width) - 128) / max(0.05, box.z - box.x),
                                  max(80, Double(room.upperBound - room.lowerBound)) / max(0.05, box.w - box.y))
                    if fit < self.worldKMin { box = base; added = false }
                }
                // (shapes that lie where the world's drawing does: the two boxes meet)
                guard box.x < box.z, box.x <= f.z, box.z >= f.x, box.y <= f.w, box.w >= f.y else { return }
                guard small || added || (middling && (box.z - box.x > 1.5 * (f.z - f.x) || box.w - box.y > 1.5 * (f.w - f.y))) else { return }
                self.trueFrames[i] = box
                #if DEBUG
                NSLog("wya trueframe %@ world %@ own %@ focus %d k %.0f asked %.0f added %d", id, String(describing: f), String(describing: box), self.focusPlace ?? -1, self.continentK ?? 0, asked, added ? 1 : 0)
                #endif
                // (the same box, as near as makes no difference on the screen: the flight under way is the right one)
                let same = abs(box.x - f.x) + abs(box.z - f.z) + abs(box.y - f.y) + abs(box.w - f.w) < 2 / asked
                guard !same, self.focusPlace == i, self.continentK == asked, !self.touching, self.boxShown != i else { return }
                self.frameArea(box, focus: i)
            }
        }
    }
    /// A SMALL PLACE WITH NO REGIONS, FRAMED BY THE DETAILED MAP'S OWN SHAPE OF IT: the world's drawing of Gibraltar
    /// is shorter than Gibraltar, so its top stood under the head and its foot under the water. Once the first flight
    /// has landed and the detailed tiles are drawn, the place's pieces in them are gathered as the world's are, and
    /// if their box is not the frame's, the place is framed again by it (kept, so the next time is one flight)
    private func frameByDetail(_ i: Int, world f: SIMD4<Double>, asked: Double, tries: Int) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(tries == 6 ? 900 : 500))
            guard let self, self.focusPlace == i, self.continentK == asked, !self.touching, self.trueFrames[i] == nil else { return }
            guard let tiles = self.details?.tilesShown else {
                if tries > 1 { self.frameByDetail(i, world: f, asked: asked, tries: tries - 1) }
                return
            }
            var boxes: [SIMD4<Float>] = []
            for t in tiles { for (ii, it) in t.items.enumerated() where it.place == i { boxes += t.boxes[ii].filter { $0.x <= $0.z } } }
            // (the tiles up are not yet the close ones, or the place's own are still being read: looked at again)
            guard let g = World.gather(boxes) else {
                if tries > 1 { self.frameByDetail(i, world: f, asked: asked, tries: tries - 1) }
                return
            }
            let box = SIMD4<Double>(Double(g.x), Double(g.y), Double(g.z), Double(g.w))
            // (the same place: the two boxes meet, or lie within the detailed one's own size of each other; the
            // world's drawing of the smallest places is a sliver beside where they are)
            let near = max(box.z - box.x, box.w - box.y)
            guard box.x < box.z, box.x - near <= f.z, box.z + near >= f.x, box.y - near <= f.w, box.w + near >= f.y else { return }
            let same = abs(box.x - f.x) + abs(box.z - f.z) + abs(box.y - f.y) + abs(box.w - f.w) < 2 / asked
            #if DEBUG
            NSLog("wya detailframe %@ world %@ own %@ same %d", self.world?.places[i].id ?? "?", String(describing: f), String(describing: box), same ? 1 : 0)
            #endif
            guard !same else { return }
            self.trueFrames[i] = box
            guard self.boxShown != i else { return }
            self.frameArea(box, focus: i)
            // (the tiles on screen may not have held all of it: once more from the new frame, then it is kept)
            if tries > 1, let k2 = self.continentK {
                self.trueFrames[i] = nil
                self.frameByDetailAgain(i, box: box, asked: k2)
            }
        }
    }
    private func frameByDetailAgain(_ i: Int, box f: SIMD4<Double>, asked: Double) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard let self, self.focusPlace == i, self.continentK == asked, !self.touching else { return }
            var boxes: [SIMD4<Float>] = []
            for t in self.details?.tilesShown ?? [] { for (ii, it) in t.items.enumerated() where it.place == i { boxes += t.boxes[ii].filter { $0.x <= $0.z } } }
            guard let g = World.gather(boxes) else { self.trueFrames[i] = f; return }
            let box = SIMD4<Double>(Double(g.x), Double(g.y), Double(g.z), Double(g.w))
            self.trueFrames[i] = box
            let same = abs(box.x - f.x) + abs(box.z - f.z) + abs(box.y - f.y) + abs(box.w - f.w) < 2 / asked
            if !same, self.boxShown != i { self.frameArea(box, focus: i) }
        }
    }
    /// any box framed the same way (a world region's countries in Places, 7.2); with a focus, that country's the rest fades
    func frameArea(_ f: SIMD4<Double>, focus i: Int? = nil) {
        continent = nil
        drawnContinent = nil
        let W = Double(view.width), H = Double(view.height)
        let rest = sheetGoal > 0 ? sheetGoal : sheetTop
        let high = placesMode && rest > 0 && rest <= layout.top(.half) + 1
        let room = layout.room(sheetTop: layout.top(high ? .half : .quarter))
        let top = Double(room.lowerBound), bottom = Double(room.upperBound)
        let fw = max(0.05, f.z - f.x), fh = max(0.05, f.w - f.y)
        // centred, never shifted for the zoom column and never under it: the same room kept clear on both sides (the
        // column's 44 pt and its 16 pt margin, and 4 pt more)
        let side: CGFloat = 16 + 44 + 4
        // (a country wider than the screen at the world's least zoom, Russia or Canada, runs past the sides as the world
        // does, never out past the world's top and bottom: 11 Dec, the land past the north edge showed over Russia,
        // Greenland, Canada and Norway)
        let fit = max(worldKMin, min((W - 2 * Double(side)) / fw, max(80, bottom - top) / fh))
        // (one country to another: the rest of the world is back until the flight turns)
        if focusPlace != i { crossing = focusPlace != nil && i != nil; abroad = i != nil }
        focusPlace = i
        // a country smaller than the closest zoom shows: the zoom goes as far as its frame while the camera is on it
        closeK = i != nil && fit > baseKMax ? min(fit * 2, baseKMax * 5) : nil
        let nk0 = min(fit, i != nil ? baseKMax * 2.5 : baseKMax)
        #if DEBUG
        NSLog("wya framearea %@ fit %.2f nk %.2f room %.0f-%.0f", String(describing: f), fit, nk0, top, bottom)
        #endif
        let mid = SIMD2((f.x + f.z) / 2, (f.y + f.w) / 2)
        // as a continent is: zoomed in towards its middle sitting in the room's middle with the screen inside the world,
        // never past half as close again, nor past its width filling the screen (Russia zoomed in lost its west and
        // east and still sat at the top, the screen India's); the camera held inside the world for the rest (Greenland,
        // Russia, Canada sit high, as on the world)
        let roomMid = (top + bottom) / 2
        var nk = nk0
        if mid.y - Self.north > 1 { nk = max(nk, roomMid / (mid.y - Self.north)) }
        if self.bottom - mid.y > 1 { nk = max(nk, (H - roomMid) / (self.bottom - mid.y)) }
        nk = min(kMax, nk0 * 1.5, max(nk0, W / fw), max(nk0, nk))
        let centre = mid + SIMD2(0, (H / 2 - roomMid) / nk)
        // the pan's limits: the country's box plus half a screen each way (6.5)
        let hw = W / 2 / nk, hh = H / 2 / nk
        continentFrame = SIMD4(f.x - hw, f.y - hh, f.z + hw, f.w + hh)
        continentK = nk
        followMid = nil
        updateHome()
        needsFrame = true
        // (Apple's map up close: it is moved, and ours follows it, as show(place:) does; ours flown under it landed
        // after Apple's had gone on to the place picked, and the whole country came back with the flat blue over it,
        // 2 Dec: Lake Baikal picked after Lake Victoria)
        // (not when a place in it is framed straight after: Apple's map, sent to the whole country and then to the place,
        // finished the first move after the second and ended on Russia whole, Lake Ladoga picked after Lake Titicaca)
        // (a far one from Apple's close look is ours from the start, as a place's is: Apple's set off first, and stood half
        // a second with its edges smeared before ours took over, 24 Dec)
        if onApple, frameQuiet || !appleHandsBack(to: clamped(centre, nk), k: nk) {
            if !frameQuiet {
                // (its own outline where the world's drawing frames it; a small one's box is its own shapes')
                PinsMapState.shared.show(box: f, land: i.flatMap { i in trueFrames[i] == nil ? world.map { (i, $0) } : nil }, middle: true)
                appleFramed = i
                abroad = false
            }
            return
        }
        appleFramed = nil
        flyFar(to: clamped(centre, nk), k: nk, dur: Self.flight)
    }
    /// a country opened only to be the frame of a place in it framed at once (Places' set places): on Apple's map the
    /// country's own move is not sent
    @ObservationIgnored var frameQuiet = false
    /// the country Apple's map was sent to as it was opened: its region map or its towns, arriving, frame it no second time
    @ObservationIgnored var appleFramed: Int?
    /// the country a place of which is framed: nothing that comes later frames the country whole over it (24 Dec: Heidelberg
    /// found with Germany shut, its towns read before: Apple's map went to all of Germany and stayed there under its card)
    @ObservationIgnored var boxShown: Int?
    /// a region search has framed on Apple's map: its country's region map, arriving, leaves that frame
    @ObservationIgnored var regionFound: Int?
    /// A REGION FOUND BY SEARCH (1.10's rule on a region map): the camera frames it in the room above the 25% water (never
    /// zoomed out past the country's frame) and it stays darkened 1.2 s
    func showRegion(_ id: String, in sc: RegionScene, card: Bool = false) {
        guard let u = sc.unitIDs.firstIndex(of: id), let b = sc.box(of: u) else { return }
        regionPressed = u
        if onApple { regionFound = sc.place }
        showBox(b, place: sc.place)
        // (found by search, its card once the map has framed it, 2 Dec: Kyoto framed Lake Biwa's municipalities,
        // darkened one for two seconds and left nothing to say which it was; a found town comes with its card)
        guard card, let w = world, sc.place < w.places.count else { return }
        let cc = w.places[sc.place].id, country = w.places[sc.place].n
        let name = RegionNames.english(cc, sc.unitNames[u])
        // (once the camera has landed, as a found sight's card waits: after a fixed 850 ms a far flight, 1.4 s, was
        // still going and the card rose over a moving map, 18 Dec critic)
        Task { @MainActor [weak self] in
            await self?.untilLanded(after: 400)
            guard let self, self.regionScene === sc, !self.touching else { return }
            self.regionPressed = u
            ContentView.openRegionCard(u, in: sc, key: PlaceKey(.region, id), name: name, country: country, map: self)
        }
    }
    /// A FOUND THING FRAMED (a region on a region map, a town in Places): its box in the 25% room, at least the
    /// country's own zoom, the country pressed (so the region or town under it darkens) for two seconds after landing
    func showBox(_ b: SIMD4<Float>, place: Int) {
        boxShown = place
        let W = Double(view.width), H = Double(view.height)
        let room = layout.room(sheetTop: layout.top(.quarter))
        let top = Double(room.lowerBound), bottom = Double(room.upperBound)
        let fw = max(0.02, Double(b.z - b.x)), fh = max(0.02, Double(b.w - b.y))
        let nk = min(kMax, max(continentK ?? worldKMin, min((W - 32) / fw, max(80, bottom - top) / fh) * 0.6))
        let mid = SIMD2(Double(b.x + b.z) / 2, Double(b.y + b.w) / 2)
        var centre = mid + SIMD2(0, (H / 2 - (top + bottom) / 2) / nk)
        // (a region map: the country whole across the screen where it fits at that zoom, and where it doesn't, its edge
        // never brought in to leave the screen empty beyond it; the region found stays in sight, being inside it, and
        // at the same height, above where its card stands. Tirol found was centred, the screen's left third empty and
        // the east half of Austria off the screen, 2 Dec)
        if regionScene != nil, let f = trueFrames[place]
            ?? world?.frame(of: place, whole: true).map({ SIMD4<Double>(Double($0.x), Double($0.y), Double($0.z), Double($0.w)) }) {
            let a = (W / 2 - 16) / nk
            centre.x = min(max(centre.x, min(f.z - a, f.x + a)), max(f.z - a, f.x + a))
        }
        pressed = place
        // (Apple's map up, close in on Places: it is moved, and ours follows it, as show(place:) does; our camera flown
        // under it was taken straight back, so a town or sight picked while close up left the map where it was, 26 Nov)
        if onApple, !appleHandsBack(to: clamped(centre, nk), k: nk) { PinsMapState.shared.fly(centre: clamped(centre, nk), k: nk, size: view) }
        else {
            flyFar(to: clamped(centre, nk), k: nk, dur: 0.8)
            if placesMode, nk >= Self.closeIn { Self.warmApple(centre: clamped(centre, nk), k: nk, size: view) }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800 + 1200))
            guard let self, self.pressed == place, !self.touching else { return }
            self.pressed = nil
        }
    }

    /// A BOX IN SIGHT, THE MAP FREE AFTER (a sea, a range, a peak two countries share, found by search: no country to
    /// open, and nothing holds the map to its frame afterwards): its box in the room above the 25% water, clear of the
    /// zoom column
    func showFree(_ b: SIMD4<Float>) {
        continent = nil
        offContinent()
        let W = Double(view.width), H = Double(view.height)
        let room = layout.room(sheetTop: layout.top(.quarter))
        let top = Double(room.lowerBound), bottom = Double(room.upperBound)
        let fw = max(0.02, Double(b.z - b.x)), fh = max(0.02, Double(b.w - b.y))
        let nk = min(kMax, max(worldKMin, min((W - 128) / fw, max(80, bottom - top) / fh)))
        let mid = SIMD2(Double(b.x + b.z) / 2, Double(b.y + b.w) / 2)
        let to = clamped(mid + SIMD2(0, (H / 2 - (top + bottom) / 2) / nk), nk)
        if onApple, !appleHandsBack(to: to, k: nk) { PinsMapState.shared.fly(centre: to, k: nk, size: view); return }
        flyFar(to: to, k: nk, dur: Self.flight)
    }
    /// PLACES BROUGHT INTO SIGHT (12 Dec): when none of them stands in the room above the 25% water, the map turns to
    /// show them all, and is free after; one already in sight, nothing moves. (Upload's found places opened from the
    /// tools: two regions of Japan waiting, the map on Europe, the sheet said 2 found with nothing to be seen)
    /// With `every`, the map turns unless all of them are in sight (places just found, each to be seen darkening).
    func bringIntoSight(_ places: [Int], every: Bool = false) {
        guard let w = world else { return }
        let boxes = places.compactMap { w.frame(of: $0) }
        guard let first = boxes.first else { return }
        let room = layout.room(sheetTop: layout.top(.quarter))
        let a = mapPoint(CGPoint(x: 0, y: room.lowerBound)), b = mapPoint(CGPoint(x: view.width, y: room.upperBound))
        let inRoom = { (f: SIMD4<Float>) in Double(f.z) > a.x && Double(f.x) < b.x && Double(f.w) > a.y && Double(f.y) < b.y }
        let all = boxes.dropFirst().reduce(first) { u, f in SIMD4(min(u.x, f.x), min(u.y, f.y), max(u.z, f.z), max(u.w, f.w)) }
        // (all of them on one screen only where they fit at the least zoom: Peru and Japan together, framed by their
        // middle, showed neither; then one in sight is enough, and with none, the first is framed)
        let fw = max(0.02, Double(all.z - all.x)), fh = max(0.02, Double(all.w - all.y))
        let fits = min((Double(view.width) - 128) / fw, max(80, Double(room.upperBound - room.lowerBound)) / fh) >= worldKMin
        if every, fits { if !boxes.allSatisfy(inRoom) { showFree(all) }; return }
        if !boxes.contains(where: inRoom) { showFree(fits ? all : first) }
    }
    /// APPLE'S TILES ASKED FOR AS THE FLIGHT LEAVES (11 Dec): a sight picked from the Landmarks list lands close up,
    /// where Apple's map takes over, but its view is only made on landing and its tiles only asked for then: Liberty
    /// Island stood as a bare white coast with no name on it for two and a half seconds. A picture of the landing place
    /// is taken the moment the flight starts (and thrown away), so the tiles are in when Apple's map comes
    static func warmApple(centre: SIMD2<Double>, k: Double, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let hw = Double(size.width) / 2 / k, hh = Double(size.height) / 2 / k
        let a = EqualEarth.unproject(SIMD2(centre.x - hw, centre.y - hh)), b = EqualEarth.unproject(SIMD2(centre.x + hw, centre.y + hh))
        let m = EqualEarth.unproject(centre)
        AppleWarm.places = true
        AppleWarm.ask(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: m.lat, longitude: m.lon),
                                         span: MKCoordinateSpan(latitudeDelta: abs(a.lat - b.lat), longitudeDelta: abs(a.lon - b.lon))), size: size, first: true)
    }
    /// APPLE'S TILES ASKED FOR AHEAD (11 Dec): a picture of a place is taken and thrown away, so its tiles are in when
    /// Apple's map shows it; one at a time, a landing place first. Zoomed out of Apple's map close up, its picture shrank
    /// to a small square in an empty grey grid for a second (New York, five taps on minus): the two zooms out round the
    /// place are asked for as soon as it is up
    @MainActor enum AppleWarm {
        private static var queue: [(MKCoordinateRegion, CGSize)] = []
        private static var busy: MKMapSnapshotter?
        /// Places is on (its own look may be set apart from Style's)
        static var places = false
        static func ask(_ r: MKCoordinateRegion, size: CGSize, first: Bool = false) {
            guard size.width > 0, size.height > 0, r.span.latitudeDelta > 0, r.span.longitudeDelta > 0 else { return }
            let clamped = MKCoordinateRegion(center: r.center, span: MKCoordinateSpan(latitudeDelta: min(170, r.span.latitudeDelta), longitudeDelta: min(350, r.span.longitudeDelta)))
            if first { queue.insert((clamped, size), at: 0) } else { queue.append((clamped, size)) }
            // (only the newest few: a long walk about leaves no backlog of old places)
            if queue.count > 4 { queue.removeLast(queue.count - 4) }
            next()
        }
        private static func next() {
            guard busy == nil, !queue.isEmpty else { return }
            let (r, size) = queue.removeFirst()
            let o = MKMapSnapshotter.Options()
            o.region = r
            o.size = size
            // (the look Apple's map will draw: a photo's tiles are not the plain map's, and warming the plain ones left
            // the satellite map near black for a second on a zoom out, 11 Dec)
            switch AppleWorldView.look(places: places) {
            case "satellite": o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
            case "hybrid": o.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .flat)
            default: o.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
            }
            let shot = MKMapSnapshotter(options: o)
            busy = shot
            shot.start { _, _ in
                Task { @MainActor in if busy === shot { busy = nil }; next() }
            }
        }
    }

    /// a flight to somewhere more than two screens off at the zoom it is flown at goes out and in (as one continent to
    /// another does): out until both ends are on the screen, then in; one flight at the close zoom was half the world
    /// streaming past as a white blur (Lake Ladoga picked after Lake Titicaca, 2 Dec)
    private func flyFar(to p: SIMD2<Double>, k nk: Double, dur: Double) {
        // (still on its way out, for the country whole: it goes on, and turns to this place in it; sent again from half way
        // out it went straight there across bare land, 24 Dec)
        if outward, let f = flight, abs(p.x - f.to.x) * exp(f.to.z) < Double(view.width) / 2,
           abs(p.y - f.to.y) * exp(f.to.z) < Double(view.height) / 2 { afterFlight = { [weak self] in self?.fly(to: p, k: nk, dur: dur) }; return }
        let d = simd_distance(p, c)
        #if DEBUG
        NSLog("wya flyfar d %.0f k %.1f nk %.1f abroad %d crossing %d focus %d kmin %.2f", d, k, nk, abroad ? 1 : 0, crossing ? 1 : 0, focusPlace ?? -1, kMin)
        #endif
        guard d * min(k, nk) > Double(view.width) * 2 else {
            let between = crossing
            fly(to: p, k: nk, dur: dur)
            crossing = between
            return
        }
        // (from outside the country it ends in, out as far as the world allows: that country's own least zoom held it in close)
        let inside = !abroad
        let out = max(inside ? kMin : worldKMin, min(k, nk, Double(view.width) / (d * 1.3)))
        // (its middle inside the world, top to bottom: a country just opened may hold the camera past the world's edge
        // to frame it whole, and halfway Peru to Russia the top third was the flat blue)
        var m = (c + p) / 2
        let hh = Double(view.height) / 2 / out
        if Self.north + hh < bottom - hh { m.y = min(max(m.y, Self.north + hh), bottom - hh) }
        fly(to: clamped(m, out, framed: inside), k: out, dur: Self.flight) { [weak self] in self?.fly(to: p, k: nk, dur: dur) }
        crossing = !inside; outward = true
    }
    /// a far flight's first half: out until both ends are on the screen
    @ObservationIgnored private var outward = false
    /// ON THE WAY OUT OF ONE COUNTRY TO ANOTHER the whole world is drawn, and the rest goes again at the turn, as between two
    /// continents (24 Dec: Andorra's capital found from Luxembourg flew 0.9 s over a bare pale screen, the old country
    /// gone from the first frame and the new one not yet in sight)
    @ObservationIgnored private var crossing = false
    /// the open country has changed and the camera hasn't landed in it yet (known by the change, not by the country's box:
    /// Vladivostok under its card is south of Russia's, and Mongolia is inside it)
    @ObservationIgnored private var abroad = false
    /// what the map keeps while the rest of the world goes: a continent, or the open country ("place:12")
    var keptLand: String? { drawnContinent ?? (crossing && (outward ? flight != nil : (flight.map { $0.t < 0.25 } ?? false)) ? nil : focusPlace.map { "place:\($0)" }) }
    /// A LONG WAY FROM APPLE'S CLOSE LOOK (2 Dec): Apple's map, moved half the world in one animated step, stopped short
    /// and drew a wide view of the wrong continent (Lake Ladoga picked after Lake Titicaca came to rest over Asia whole,
    /// then ours took over there). Ours takes such a flight, from where Apple's was, and Apple's comes back as it lands,
    /// as it does when the flight starts on ours. Only Apple's close look (not Pins, not the Map setting's Apple)
    private func appleHandsBack(to p: SIMD2<Double>, k nk: Double) -> Bool {
        guard !pinsMode, closeUp, !appleChosen else { return false }
        // (or one that ends at another zoom altogether: Apple's, from a town out to a country, shrank its picture into
        // smeared letters as wide as the screen, 24 Dec)
        guard nk < Self.closeIn || max(k / nk, nk / k) > 3 || simd_distance(p, c) * min(k, nk) > Double(view.width) * 2 else { return false }
        closeUp = false
        return true
    }

    /// the region under a screen point, if the region map is up: the region whose shape holds the point; a region
    /// drawn as a diamond (too small to see) within 14 pt of it, where no bigger region's shape is under the finger
    func regionUnit(at p: CGPoint) -> Int? {
        guard let s = regionScene else { return nil }
        let m = mapPoint(p)
        let hit = s.unit(at: SIMD2(Float(m.x), Float(m.y)))
        if let hit, regionDiamondSize(hit) < 0.001 { return hit }
        var best: (u: Int, d: Double)?
        for u in s.unitSpot.indices where regionDiamondSize(u) > 0.001 {
            let q = screenPoint(SIMD2(Double(s.unitSpot[u].x), Double(s.unitSpot[u].y)))
            let d = hypot(Double(q.x - p.x), Double(q.y - p.y))
            if d < 14, d < (best?.d ?? 1e9) { best = (u, d) }
        }
        return best?.u ?? hit
    }
    /// A REGION TOO SMALL TO SEE: a region standing alone in the sea is a diamond while its biggest piece is under 6
    /// points across, shrinking into its shape between 5 and 6 points, tied to the zoom. None on the towns level, and
    /// none with Diamonds: Nowhere.
    func regionDiamondSize(_ u: Int) -> Double {
        guard !diamondsOff, !regionTowns, let s = regionScene, u >= 0, u < s.unitSpot.count else { return 0 }
        let across = Double(s.unitSpot[u].z)
        guard across.isFinite else { return 0 }
        return min(1, max(0, 6 - across * k))
    }
    /// which regions of the open scene are stamped and wished, from the store
    func takeRegionMarks() {
        guard let s = regionScene else { if !regionStamped.isEmpty { regionStamped = [] }; if !regionWished.isEmpty { regionWished = [] }; return }
        var st = Set<Int>(), wi = Set<Int>()
        let m = MarkStore.shared
        for (u, id) in s.unitIDs.enumerated() {
            let x = m.state(PlaceKey(.region, id))
            if x.stamped { st.insert(u) } else if x.wished { wi.insert(u) }
        }
        if st != regionStamped { regionStamped = st }
        if wi != regionWished { regionWished = wi }
        // the entries the renderer fills for them, worked out here once, not every frame
        regionStampedEntries = s.entries(of: st)
        regionWishedEntries = s.entries(of: wi)
        regionMarksVersion &+= 1
        needsFrame = true
    }

    /// REGIONS' SELECTION MENU IS UP (6.3), and in Regions generally: no aurora, no diamonds; the map keeps its fills
    /// (the renderer moves them)
    @ObservationIgnored var regionsMenu = false {
        didSet { if regionsMenu != oldValue { needsFrame = true } }
    }
    @ObservationIgnored var diamondsOff = false {
        didSet { if diamondsOff != oldValue { needsFrame = true } }
    }
    /// Map settings' Small places: Everywhere (5; 1.15): the small places' diamonds also under Regions' list, round an
    /// open country and on the Places map (Pins is Apple's map: not there)
    @ObservationIgnored var diamondsEverywhere = false {
        didSet { if diamondsEverywhere != oldValue { needsFrame = true } }
    }

    // MARK: the borders view (Map settings, Part 5.6 and 5.7)
    @ObservationIgnored private var bordersJob = 0
    /// DRAW THE WORLD IN ANOTHER BORDERS VIEW, with your own dispute picks and the view. The new world is read off
    /// the main thread while the old map stays on screen; when it is complete the map, the counts and the planets
    /// change in one frame (colour changes just appear). Rapid changes: only the last one lands.
    @discardableResult
    func setBorders(_ view: Borders.View, picks: [String: String] = [:], fallback: Borders.View = .deFacto) async -> Bool {
        bordersJob += 1
        let job = bordersJob
        Borders.view = view; Borders.picks = picks; Borders.fallback = fallback
        let made: World? = await Task.detached(priority: .userInitiated) { try? World.load() }.value
        guard job == bordersJob, let w = made else { return false }
        world = w
        // who borders whom (D19), worked out once in the background for search's suggestions
        Task.detached(priority: .utility) { _ = w.otherLanguageNames; _ = w.neighbours }
        takeShapes(w)
        takeMarks(MarkStore.shared)
        recount()
        needsFrame = true
        return true
    }

    /// Home is centred on where you are when your location is shared with the app; when it is not, on your passport's
    /// country (your first nationality in Profile); else 12°E. Location is never asked for here: only the last known
    /// one, when it is already allowed.
    static func homeLongitudeX(_ w: World) -> Double {
        let lm = CLLocationManager()
        if [.authorizedWhenInUse, .authorizedAlways].contains(lm.authorizationStatus), let l = lm.location {
            return Double(EqualEarth.project(lon: l.coordinate.longitude, lat: l.coordinate.latitude).x)
        }
        if let n = (UserDefaults.standard.stringArray(forKey: Self.nationalitiesKey) ?? []).first,
           let i = w.placeIndex[n.lowercased()] {
            return w.places[i].c[0]
        }
        return Double(EqualEarth.project(lon: 12, lat: 0).x)
    }
    /// the home again, when what it is centred on may have changed (location allowed, a nationality set)
    func refreshHome() {
        guard let w = world else { return }
        homeX = Self.homeLongitudeX(w)
    }
    /// your nationalities, first first, as place ids ("de", "us"): Profile writes them (Part 14); read here for home
    static let nationalitiesKey = "profileNationalities"

    // MARK: the small places
    /// the places too small to see at the world's size, drawn as diamonds
    @ObservationIgnored private(set) var tinyPlaces: [Int] = []
    /// one zoom for all of them: past it they are big enough to see as themselves
    var diamondsShown: Bool { k < kMin * 6 }
    @ObservationIgnored private(set) var tinyBig: [Double] = []
    /// THE DIAMONDS GO TOGETHER, except a place that would be lost when they go: one still under 6 points across at
    /// that zoom keeps its diamond until its own shape is 6 points across, so there is always something to see and
    /// touch
    func showsDiamond(_ i: Int) -> Bool { diamondSize(i) > 0.001 }
    /// THE MAP'S ONE MARK: a set's places, a country's things and your own places are all the map's diamond at one
    /// size, by the zoom alone: 4.6 pt across at the world's size, 9.5 pt from eight times that (its size as the
    /// diamond shader takes it; `markAcross` in points, tip to tip)
    var markPad: Double {
        let zt = min(1, max(0, (worldKMin > 0 ? k / worldKMin : 1) - 1) / 7)
        return 0.40 + 0.42 * zt * zt * (3 - 2 * zt)
    }
    var markAcross: CGFloat { CGFloat(2 * 5.8 * markPad) }

    /// A1.19: the shared diamonds shrink about their centres into their places across 5 to 6 x kMin, tied to the
    /// zoom (0.75 of their size a quarter of the way, gone at 6 x kMin, back the same way out); a kept one shrinks
    /// while its own shape grows from 5 to 6 points across. Never a pop.
    func diamondSize(_ i: Int) -> Double {
        // Map settings' Diamonds: Nowhere draws none (Main map and Everywhere differ only on region maps, Part 6)
        if diamondsOff { return 0 }
        if i < tinyBig.count, tinyBig[i] * kMin * 6 < 6 { return min(1, max(0, 6 - tinyBig[i] * k)) }
        if i < tinyBig.count { return min(1, max(0, min(6 - tinyBig[i] * k, 6 - k / kMin))) }
        return min(1, max(0, 6 - k / kMin))
    }
    var anyDiamond: Bool { diamondsShown || tinyPlaces.contains { showsDiamond($0) } }
    /// the diamond under a point of the screen, if they are shown
    func diamond(at s: CGPoint) -> (place: Int, d: Double)? {
        guard world != nil else { return nil }
        var best: (place: Int, d: Double)?
        // (where each is drawn, moved apart from a neighbour)
        for (i, m) in diamondSpots() {
            let sx = (m.x - c.x) * k + Double(view.width) / 2, sy = (m.y - c.y) * k + Double(view.height) / 2
            let d = hypot(sx - Double(s.x), sy - Double(s.y))
            if d < 14, d < (best?.d ?? 1e9) { best = (i, d) }
        }
        return best
    }

    /// TWO DIAMONDS NEVER TOUCH (critic 11 Dec: Mauritius and Réunion, and two by Cyprus, ran together into one white
    /// bow tie): a pair closer on screen than 15 pt, middle to middle, is moved apart along the line between them, each
    /// half the way, so each stands whole; its tap goes with it. Where each is drawn now, in map units.
    func diamondSpots() -> [Int: SIMD2<Double>] {
        guard let w = world, k > 0 else { return [:] }
        let ids = tinyPlaces.filter { showsDiamond($0) }
        var p: [SIMD2<Double>] = ids.map { SIMD2(w.places[$0].c[0], w.places[$0].c[1]) }
        let gap = 15 / k
        // (three rounds: a third close by moved into one just moved apart)
        for _ in 0 ..< 3 {
            for a in p.indices {
                for b in p.indices where b > a {
                    let d = p[b] - p[a], len = (d.x * d.x + d.y * d.y).squareRoot()
                    guard len < gap else { continue }
                    let dir = len < 1e-9 ? SIMD2<Double>(1, 0) : d / len
                    let push = (gap - len) / 2
                    p[a] -= dir * push
                    p[b] += dir * push
                }
            }
        }
        return Dictionary(uniqueKeysWithValues: zip(ids, p))
    }

    // MARK: limits
    /// the camera's south edge: the world's bottom upright; sideways (the view wider than tall) 60°S, so the flat
    /// Antarctica squashed along the bottom of the world is never on screen there (its own map is the round one)
    /// and the world fills the short side; Cape Horn and the South Sandwich Islands still in
    var bottom: Double { view.width > view.height + 1 ? Self.southSideways : worldBottom }
    var worldBottom: Double { Double(world?.height ?? 486.717) }
    static let southSideways = Double(EqualEarth.project(lon: 0, lat: -60).y)
    var worldKMin: Double { Double(view.height) / (bottom - Self.north) }
    /// as far out as the fingers go: the world, or on a continent the continent's own view (the old atRest)
    var kMin: Double { continentK ?? historyKMin ?? worldKMin }
    /// a journey wider than the world's least zoom shows (the Americas to Asia on a phone held upright): the zoom it was
    /// framed at, out past that least zoom as a country too wide is; nil once history is off
    @ObservationIgnored var historyKMin: Double?
    /// on a continent: its view's zoom, which never changes with the sheet (the old continentW)
    @ObservationIgnored private(set) var continentK: Double?
    /// on a continent: its frame, the view held inside it
    @ObservationIgnored private(set) var continentFrame: SIMD4<Double>?
    /// the continent the map draws (the rest of the world in the flat blue): it changes at the turn of a flight from
    /// one continent to another, at the world between them (the old renderer.setContinent)
    @ObservationIgnored private(set) var drawnContinent: String?
    /// as close as the old app: a quarter of a map unit across the screen, about 10 km; the slices carry the detail
    /// that far
    var kMax: Double { max(baseKMax, closeK ?? 0) }
    private var baseKMax: Double { Double(view.width) / 0.25 }

    /// the centre that keeps the land on screen, at scale `k`; on a continent its view is held to the continent's frame
    /// side to side (the old MapCamera.cbox)
    /// (`framed` false: held to the world alone, a flight on its way)
    func clamped(_ p: SIMD2<Double>, _ k: Double, framed: Bool = true) -> SIMD2<Double> {
        let hw = Double(view.width) / 2 / k, hh = Double(view.height) / 2 / k
        // sideways the sea goes on past the world's edge (the relief runs 90° further each way), so the pieces moved
        // over the date line beside their country (Chukotka's tip, the Aleutians) can be seen whole: the camera may go
        // a quarter of a screen past either edge
        var lo = hw / 2, hi = 1000 - hw / 2
        if framed, let f = continentFrame {
            let fx0 = max(0, f.x), fx1 = min(1000, f.z)
            if fx1 - fx0 >= 2 * hw { lo = max(lo, fx0 + hw); hi = min(hi, fx1 - hw) } else { lo = (fx0 + fx1) / 2; hi = lo }
            lo = min(max(lo, hw), 1000 - hw); hi = max(min(hi, 1000 - hw), lo)
        }
        let x = min(max(p.x, lo), hi)
        var y0 = Self.north + hh, y1 = bottom - hh
        if y0 > y1 { y0 = (Self.north + bottom) / 2; y1 = y0 }
        // on a continent's map the view is held to the continent, not the world (the old cbox): it may sit past the
        // world's edge, where everything is the same flat blue, so the continent is in the middle of the room
        // (never past the world's top or bottom, on a continent's map or a country's: 11 Dec)
        return SIMD2(x, min(max(p.y, y0), y1))
    }

    /// the camera's box in longitude and latitude (west, south, east, north), for the screen state (Part 20.7.1)
    func cameraBox() -> [Double] {
        let a = mapPoint(.zero), b = mapPoint(CGPoint(x: view.width, y: view.height))
        let g = EqualEarth.geoBox(x0: a.x, x1: b.x, y0: a.y, y1: b.y)
        return [g.lon0, g.lat0, g.lon1, g.lat1]
    }

    func mapPoint(_ s: CGPoint) -> SIMD2<Double> {
        if let a = apple { return a.toMap(s) }
        return c + (SIMD2(Double(s.x), Double(s.y)) - SIMD2(Double(view.width), Double(view.height)) / 2) / k
    }
    /// where a map point is on screen now (mapPoint's reverse)
    func screenPoint(_ m: SIMD2<Double>) -> CGPoint {
        if let a = apple { return a.toScreen(m) }
        let s = (m - c) * k + SIMD2(Double(view.width), Double(view.height)) / 2
        return CGPoint(x: s.x, y: s.y)
    }

    // MARK: fingers (from the Metal view, which owns the touches: one owner, so nothing ever jumps) The old app's
    // rule: the camera is held inside the world on every touch, even with a pinch held; there is no rubber band past
    // the north edge, past Antarctica or out past the world's size.

    /// a finger is down: anything moving stops where it is
    func grab() {
        // halfway from one continent to another: the new one is there at once, where the camera is
        if let then = afterFlight { afterFlight = nil; then() }
        flight = nil; touching = true
        grabbedAt = (c, k)
        needsFrame = true
    }
    /// moved by the fingers, in points
    func pan(by d: SIMD2<Double>) {
        c = clamped(c - d / k, k)
        updateHome()
        needsFrame = true
    }
    /// zoomed by the fingers about a point on the screen (the point under them stays under them)
    /// THE WORLD LEANS IN (the map's camera moves with what rises over it, rather than sitting still under a panel):
    /// as a card rises, the map comes a little closer about the place you touched,
    /// the place staying where it is; as it goes, the map eases back, unless a finger moved it meanwhile
    @ObservationIgnored private var leanFrom: (c: SIMD2<Double>, k: Double, to: SIMD2<Double>, tk: Double)?
    func lean(toward s: CGPoint) {
        guard !onApple, flight == nil, leanFrom == nil else { return }
        let nk = min(kMax, k * 1.06)
        guard nk > k else { return }
        let p = mapPoint(s)
        let sp = SIMD2(Double(s.x), Double(s.y)) - SIMD2(Double(view.width), Double(view.height)) / 2
        let to = clamped(p - sp / nk, nk)
        leanFrom = (c, k, to, nk)
        fly(to: to, k: nk, dur: 0.6)
    }
    /// where and when a place on the map was last tapped: a card opened by that tap leans about it (one opened from
    /// search, with no tap of its own, does not lean)
    @ObservationIgnored var lastTap: (p: CGPoint, t: CFTimeInterval)?
    func leanAtLastTap() {
        guard let l = lastTap, CACurrentMediaTime() - l.t < 1.5 else { return }
        lean(toward: l.p)
    }
    func unlean() {
        guard let l = leanFrom else { return }
        leanFrom = nil
        // (back only from where it leaned to, or on its way there: a map moved by a finger stays where it was put)
        let still = flight != nil || (simd_distance(c, l.to) * k < 1 && abs(log(k / l.tk)) < 0.001)
        guard still else { return }
        // (kept a moment: the touch that closed the card stops this flight as it lands; a tap, lifted unmoved, then
        // eases back after all, a drag keeps the map where the finger put it)
        leanBack = (l.c, l.k, CACurrentMediaTime())
        fly(to: l.c, k: l.k, dur: 0.45)
    }
    @ObservationIgnored private var leanBack: (c: SIMD2<Double>, k: Double, at: CFTimeInterval)?
    @ObservationIgnored private var grabbedAt: (c: SIMD2<Double>, k: Double)?

    func zoom(by f: Double, about s: CGPoint) {
        let anchor = mapPoint(s)
        let nk = min(kMax, max(kMin, k * f))
        let sp = SIMD2(Double(s.x), Double(s.y)) - SIMD2(Double(view.width), Double(view.height)) / 2
        k = nk
        c = clamped(anchor - sp / nk, nk)
        updateHome()
        needsFrame = true
    }
    /// A SET'S PLACE LET GO: a press on a sea, a range or a collection's stop that turned out to be no tap (a drag, a
    /// pinch, a hold, a refused tap) darkens nothing any more. Only on a set's map: a town's or a thing's press on the
    /// towns map is kept by its card.
    func dropSetPress() {
        guard markCollection != nil, thingPressed != nil else { return }
        thingPressed = nil
        needsFrame = true
    }

    /// the fingers are off. A quick one-finger flick glides on (never after a pinch); the glide's end is inside the world
    func release(velocity v: SIMD2<Double>?) {
        touching = false
        // (a card closed by this touch: the map eases back from its lean if the touch was a tap, not a drag)
        if let b = leanBack {
            leanBack = nil
            if CACurrentMediaTime() - b.at < 1.0, let g = grabbedAt, simd_distance(c, g.c) * k < 2, abs(log(k / g.k)) < 0.001 {
                fly(to: b.c, k: b.k, dur: 0.45)
                needsFrame = true
                return
            }
        }
        if let v, simd_length(v) > 250 {
            let target = clamped(c - v * 0.26 / k, k)
            fly(to: target, k: k, dur: 0.62, glide: true)
        } else { restVersion &+= 1 }
        needsFrame = true
    }

    /// two fingers tapped together: one step out about the point between them (Apple Maps' gesture; Part 1.3, A1.21)
    func twoFingerTap(at s: CGPoint) {
        Feel.tap()
        let target = max(kMin, k / 1.6)
        let p = mapPoint(s)
        let sp = SIMD2(Double(s.x), Double(s.y)) - SIMD2(Double(view.width), Double(view.height)) / 2
        fly(to: clamped(p - sp / target, target), k: target, dur: 0.45)
    }

    func doubleTap(at s: CGPoint) {
        Feel.tap()
        let target = min(kMax, k * 1.8)
        let p = mapPoint(s)
        let sp = SIMD2(Double(s.x), Double(s.y)) - SIMD2(Double(view.width), Double(view.height)) / 2
        fly(to: clamped(p - sp / target, target), k: target, dur: 0.45)
    }

    // MARK: the zoom column
    /// held plus (1) or minus (-1), 0 when not held; and how long it has been held
    @ObservationIgnored var holdZoom: Int = 0 { didSet { if holdZoom != oldValue { holdTime = 0; needsFrame = true } } }
    @ObservationIgnored private var holdTime: Double = 0
    /// THE MIDDLE OF WHAT YOU SEE of the map, between the head and the water as it stands: + and − zoom toward it, so
    /// what is in the room stays in the room (zoomed about the screen's middle, under the water at 50%, it slid up out
    /// of sight)
    var roomMiddle: CGFloat {
        let r = layout.room(sheetTop: sheetTop > 0 ? sheetTop : layout.top(.quarter))
        return (r.lowerBound + r.upperBound) / 2
    }
    func zoomIn() {
        if onApple { PinsMapState.shared.zoom(by: 1.6); return }
        zoomTap(min(kMax, k * 1.6))
    }
    func zoomOut() {
        if onApple { PinsMapState.shared.zoom(by: 1 / 1.6); return }
        zoomTap(max(kMin, k / 1.6))
    }
    /// a tap's zoom to `t`, the room's middle kept where it is on the screen
    private func zoomTap(_ t: Double) {
        let off = Double(roomMiddle) - Double(view.height) / 2
        let held = c + SIMD2(0, off / k)
        fly(to: clamped(held - SIMD2(0, off / t), t), k: t, dur: 0.45)
    }
    /// the continent picked from its planet, nil for the world: the caption names it and counts it
    var continent: String?

    /// your count and the total, for the world or the picked continent
    var count: (n: Int, of: Int) {
        // read the observed values first, so a view that asks before the world has loaded still updates when it does
        // the Count service's share (a country across two continents counts in both, the old Cosmos.share)
        let sh = shares, k = continent ?? "World"
        guard ready else { return (0, 263) }
        let s = sh[k] ?? MapCounts.Share()
        return (s.have, s.total)
    }

    /// THE CAMERA PUT BACK (19.2: the system ended the app in the background): where it was, at once, inside the limits
    func restore(c p: SIMD2<Double>, k nk: Double) {
        flight = nil
        k = min(kMax, max(kMin, nk))
        c = clamped(p, k)
        updateHome()
        needsFrame = true
    }

    // MARK: A1.16, the continent following the sheet
    /// the sheet's top as it is now (the water tells the map every frame it moves)
    @ObservationIgnored private(set) var sheetTop: CGFloat = 0
    /// the water has said where it is (its top is 0 at full too: read as "not told yet", the map under a full sheet
    /// offered VoiceOver every country, and its diamonds and names stood under the glass again)
    @ObservationIgnored private(set) var sheetKnown = false
    /// where the sheet is going (0: not told). A country opened in Places while the water is still rising to 50% is
    /// framed for the room it will have, not the one it has in that frame
    @ObservationIgnored private(set) var sheetGoal: CGFloat = 0
    /// the room's middle the camera is placed for (nil off a continent)
    @ObservationIgnored private var followMid: Double?
    /// THE SHEET MOVED (the one exception to, only on a continent's map): below 50% the continent slides down with it
    /// into the middle of the bigger room, same zoom; after a pan or pinch the camera still moves only as much as the
    /// room's middle moves
    func sheetMoved(top: CGFloat, goal: CGFloat? = nil) {
        sheetTop = top
        if top > 0 { sheetKnown = true }
        if let goal { sheetGoal = goal }
        if placesMode { needsFrame = true }
        guard continentFrame != nil, let was = followMid, flight == nil else { return }
        let r = layout.room(sheetTop: max(top, layout.top(.half)))
        // (the room's own middle, as the continent is framed in it: 16 in from the head and from the water alike)
        let mid = (Double(r.lowerBound) + Double(r.upperBound)) / 2
        guard abs(mid - was) > 0.01 else { return }
        followMid = mid
        let y = c.y - (mid - was) / k
        c = clamped(SIMD2(c.x, y), k)
        needsFrame = true
    }

    func goHome(animated: Bool = true) {
        continent = nil
        offContinent()
        let target = clamped(SIMD2(homeX, (Self.north + bottom) / 2), worldKMin)
        if animated { fly(to: target, k: worldKMin, dur: Self.flight) }
        else {
            // at once: any flight or glide still running is dropped with what it would have done after
            flight = nil; afterFlight = nil
            k = worldKMin; c = target; updateHome()
            restVersion &+= 1; needsFrame = true
        }
    }
    /// Antarctica's round map up (it covers the world): the world under it back to its home, Antarctica kept
    func homeUnderPolar() {
        fly(to: clamped(SIMD2(homeX, (Self.north + bottom) / 2), worldKMin), k: worldKMin, dur: Self.flight)
    }
    /// Apple's map back to the world (Reset, The world): the continent let go with it
    func appleHome() {
        continent = nil
        PinsMapState.shared.world()
    }
    /// Apple's map come to rest: a continent is let go once the view's middle has left its frame (a pan or a pinch
    /// away from it, as a search pick does on ours)
    func appleSettled() {
        checkCloseUp()
        guard let k = continent, let b = world?.contViews[k] else { return }
        if c.x < b.x || c.x > b.z || c.y < b.y || c.y > b.w { continent = nil }
    }
    private func offContinent() {
        drawnContinent = nil; continentFrame = nil; continentK = nil; followMid = nil; focusPlace = nil
        updateHome()
        needsFrame = true
    }
    /// A search result: the place fills the open map's width, 16 points from each side, or its height if it is a tall
    /// one, centred between the head and the sheet's top as it is now; a tiny place is shown among its neighbours,
    /// not blown up. It darkens for a moment so the eye finds it (BUILD-BOOK 1.10).
    func show(place i: Int, sheetTop: CGFloat? = nil) {
        guard let w = world else { return }
        let p = w.places[i]
        if continent != nil || drawnContinent != nil { continent = nil; offContinent() }
        let W = Double(view.width)
        let room = layout.room(sheetTop: sheetTop ?? layout.top(.quarter))
        let top = Double(room.lowerBound), bottom = Double(room.upperBound)
        let roomH = max(80, bottom - top)
        var mid = SIMD2(p.c[0], p.c[1])
        var target: Double
        if !p.tiny, let f = w.frame(of: i) {
            let fw = max(0.05, Double(f.z - f.x)), fh = max(0.05, Double(f.w - f.y))
            target = min((W - 32) / fw, roomH / fh)
            mid = SIMD2(Double(f.x + f.z) / 2, Double(f.y + f.w) / 2)
        } else {
            let ext = max(2.0, p.ext ?? 10)
            target = W * 0.35 / (ext * 2.8)
        }
        if p.tiny { target = min(target, kMin * 9) }
        target = min(kMax, max(kMin, target))
        let centre = mid + SIMD2(0, (Double(view.height) / 2 - (top + bottom) / 2) / target)
        #if DEBUG
        NSLog("wya show %@ frame %@ k %.3f (kMin %.3f) room %.0f-%.0f", p.id, String(describing: w.frame(of: i)), target, kMin, top, bottom)
        #endif
        // (Apple's map up: it frames the place, as Pins does, and ours follows it)
        if onApple {
            if !p.tiny, w.frame(of: i) != nil { PinsMapState.shared.show(place: i, world: w) }
            else { PinsMapState.shared.fly(centre: clamped(centre, target), k: target, size: view) }
            return
        }
        // the flash at the landing (A1.4), not as the flight sets off
        fly(to: clamped(centre, target), k: target, dur: 0.8) { [weak self] in self?.flash(i) }
    }

    /// the place darkened as under a finger for 1.5 s (A1.4)
    private func flash(_ i: Int) {
        pressed = i
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            if let self, self.pressed == i, !self.touching { self.pressed = nil }
        }
    }

    /// the journey in range framed: its points' box fitted inside the room between the head and the water at history
    /// height (25% + 56 pt), 40 pt in from the sides and 56 pt from the top and bottom (room for the capsules), never
    /// closer than the town level's start (a trip inside one city is not blown up)
    func frameHistory() {
        guard let t = historyTrack, !t.points.isEmpty else { return }
        let xs = t.points.map(\.x), ys = t.points.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return }
        let W = Double(view.width)
        let room = layout.room(sheetTop: layout.top(.quarter))
        let top = Double(room.lowerBound) + 56, bottom = Double(room.upperBound) - 56
        let roomH = Swift.max(80, bottom - top)
        let bw = Swift.max(1e-6, x1 - x0), bh = Swift.max(1e-6, y1 - y0)
        // (the room left of the zoom column: the journey's last stop sat behind its buttons)
        let colW = Double(layout.side) + 44 + 8
        var target = Swift.min((W - 32 - colW) / bw, roomH / bh)
        target = Swift.min(target, townsK, kMax)
        historyKMin = nil
        let fits = target >= kMin
        target = Swift.max(kMin, target)
        var mid = SIMD2((x0 + x1) / 2, (y0 + y1) / 2)
        // too wide for the screen even at the widest view (the United States to Turkey on a phone held upright): the
        // camera goes where most of the stops are (their middle one across), never the empty middle of the span
        if !fits, !t.stops.isEmpty {
            let sx = t.stops.map(\.at.x).sorted()
            mid.x = sx[sx.count / 2]
        }
        // its middle in the middle of that room (half the column's width left of the screen's middle)
        let centre = mid + SIMD2(colW / 2 / target, (Double(view.height) / 2 - (top + bottom) / 2) / target)
        fly(to: clamped(centre, target), k: target, dur: Self.flight)
    }

    /// a journey's start or end capsule tapped (13.4): the camera flies to frame that stop, the search flight's room
    /// between the head and the water as it is (a country by its frame, a town, thing or own place close in)
    func frameHistoryStop(_ s: HistoryTrack.Stop) {
        guard let w = world, s.place < w.places.count else { return }
        let W = Double(view.width)
        let room = layout.room(sheetTop: sheetTop > 0 ? sheetTop : layout.top(.quarter))
        let top = Double(room.lowerBound), bottom = Double(room.upperBound)
        let roomH = max(80, bottom - top)
        var mid = s.at
        var target: Double
        if s.key.kind == .country, !w.places[s.place].tiny, let f = w.frame(of: s.place) {
            let fw = max(0.05, Double(f.z - f.x)), fh = max(0.05, Double(f.w - f.y))
            target = min((W - 32) / fw, roomH / fh)
            mid = SIMD2(Double(f.x + f.z) / 2, Double(f.y + f.w) / 2)
        } else {
            target = max(k, townsK * 3)
        }
        target = min(kMax, max(kMin, target))
        let centre = mid + SIMD2(0, (Double(view.height) / 2 - (top + bottom) / 2) / target)
        fly(to: clamped(centre, target), k: target, dur: Self.flight)
    }

    /// the old CameraCurve.flightDuration: the critically damped 0.44 s spring's settling time × 0.9
    static let flight = 0.58

    /// a continent picked by hand (the zoom column's menu, the caption's, a planet): the card, the book, Details or
    /// Verify of the place before goes first
    @ObservationIgnored var leaveCard: (() -> Void)?
    func pick(continent k: String) {
        // (none on Apple's map: it has only Earth)
        if appleChosen, k != "World" { return }
        leaveCard?()
        show(continent: k)
    }

    /// THE CONTINENT SWITCH (the old MapView.setContinent and MapCamera.onContinent, as they were): - its view is the
    /// old contView frame, fitted to fill the room above the 50% sheet (its height, or for a tall one its width; a
    /// wide one runs past the screen's sides), its middle in the middle of that room - the map stays put under the
    /// sheet after that - the rest of the world and the sea go into the one flat blue as the camera goes in (the
    /// renderer) - from one continent to another the camera goes out to the world first, the rest coming back, then
    /// into the new one; picked again on the way, the last pick wins
    func show(continent k: String) {
        // (Apple's map under the world: the continent framed on it, as the zoom column's menu does; ours follows it)
        if appleWorld, !pinsMode {
            if k == "World" { appleHome(); return }
            continent = k
            if let b = world?.contViews[k] { PinsMapState.shared.show(box: b) }
            return
        }
        if k == "World" { goHome(); return }
        guard let w = world else { return }
        continent = k
        guard var f = w.contViews[k] else {
            // Antarctica: its own polar map is not built yet; the rest goes and the world stays where it is
            offContinent(); drawnContinent = k
            return
        }
        let W = Double(view.width)
        // the room at 50%, with the continent's own margins inside it
        // the continent fits whole in the room the water leaves now: 20 pt in from each side, 16 under the head, 16 over the water
        let room = layout.room(sheetTop: max(sheetTop > 0 ? sheetTop : layout.top(.quarter), layout.top(.half)))
        let top = Double(room.lowerBound) + 16, bottom = Double(room.upperBound) - 16
        let roomH = max(80, bottom - top)
        // its own land (inside its view's frame, whose margins were made for panning): framed by that, not the frame
        var b = SIMD4<Double>(.greatestFiniteMagnitude, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
        for r in w.rings where r.unit >= 0 && r.unit < w.unitConts.count && w.unitConts[r.unit].contains(k) {
            b = SIMD4(min(b.x, Double(r.box.x)), min(b.y, Double(r.box.y)), max(b.z, Double(r.box.z)), max(b.w, Double(r.box.w)))
        }
        b = SIMD4(max(b.x, f.x), max(b.y, f.y), min(b.z, f.z), min(b.w, f.w))
        if b.x >= b.z || b.y >= b.w { b = f }
        let s = min((W - 40) / (b.z - b.x), roomH / (b.w - b.y))
        var mid = SIMD2((b.x + b.z) / 2, (b.y + b.w) / 2)
        // Oceania's frame runs east over the Pacific's islands, so its middle sat east of Australia and half of
        // Australia went off the left edge: across, its middle is its biggest land's, Australia's
        if k == "Oceania" {
            var best: SIMD4<Float>?, ba: Float = 0
            for r in w.rings where r.unit >= 0 && r.unit < w.unitConts.count && w.unitConts[r.unit].contains(k) {
                let a = (r.box.z - r.box.x) * (r.box.w - r.box.y)
                if a > ba { ba = a; best = r.box }
            }
            // (its frame's west edge ran through Western Australia: widened to hold Australia whole, 4 units over)
            if let b = best { f.x = min(f.x, Double(b.x) - 4); mid = SIMD2(Double(b.x + b.z) / 2, Double(b.y + b.w) / 2) }
        }
        // in the middle of the room, always: zoomed in as far as it takes for the continent's middle to sit in the
        // room's middle with the screen still inside the world, so nothing past the world's edge is ever shown
        // (no longer zoomed in until the screen stays inside the world: past its edge the sea goes on, flat, and the
        // continent is what is framed)
        let roomMid = (top + bottom) / 2
        // THE WORLD'S EDGE IS NEVER ON SCREEN (11 Dec: past the world's top and below Antarctica showed on the
        // continents' maps; Antarctica's end is the end of the map): never further out than the world itself; zoomed in
        // towards the land's middle sitting in the room's middle with the whole screen inside the world, but never past half as close again (Europe's land
        // begins at the world's top: centred, it took 6.9 times the world's zoom and lost Iberia and Russia), and the
        // camera held inside the world, so a northern one sits high as it does on the world (a wide one runs past the
        // sides, as the world does)
        let H = Double(view.height)
        let least = max(worldKMin, s)
        var nk = least
        if mid.y - Self.north > 1 { nk = max(nk, roomMid / (mid.y - Self.north)) }
        if self.bottom - mid.y > 1 { nk = max(nk, (H - roomMid) / (self.bottom - mid.y)) }
        nk = min(kMax, least * 1.5, nk)
        let centre = mid + SIMD2(0, (H / 2 - roomMid) / nk)
        #if DEBUG
        NSLog("wya continent %@ land %.1f %.1f %.1f %.1f fit %.3f world %.3f", k, b.x, b.y, b.z, b.w, s, worldKMin)
        NSLog("wya continent %@ frame %.1f %.1f %.1f %.1f k %.3f -> %.3f view %.0fx%.0f room %.0f-%.0f", k, f.x, f.y, f.z, f.w, self.k, nk, view.width, view.height, top, bottom)
        #endif
        let go = { [weak self] in
            guard let self else { return }
            self.drawnContinent = k; self.continentFrame = f; self.continentK = nk
            // framed for the room at 50%: from here the camera follows the room's middle as the sheet moves (A1.16)
            // (the flight goes straight to where the sheet stands now: flown to the 50% framing with the water at 25%,
            // the continent landed high and then jumped down into the room's middle once the flight was over)
            // (framed for the room as it is now: the landing is the centre itself, past the world's edge if need be)
            let landing = centre
            self.followMid = roomMid
            self.updateHome()
            self.fly(to: self.clamped(landing, nk), k: nk, dur: Self.flight) { [weak self] in
                guard let self else { return }
                self.sheetMoved(top: self.sheetTop)
            }
        }
        if let was = drawnContinent, was != k, was != "Antarctica" {
            // out to the world, the rest coming back, then in
            offContinent()
            let home = clamped(SIMD2(homeX, (Self.north + self.bottom) / 2), worldKMin)
            fly(to: home, k: worldKMin, dur: Self.flight, then: go)
        } else {
            go()
        }
    }

    /// SIDEWAYS (1.11): once the map is at landscape size, the whole world framed in the whole view (no chrome to leave
    /// room for), or the continent you are on, its land whole; then `then`
    func frameSideways(then: (() -> Void)? = nil) {
        let W = Double(view.width), H = Double(view.height)
        // a region map: the country whole, 16 pt in from the screen's edges, still the country's map (6.5)
        if let sc = regionScene, let w = world, let f0 = w.frame(of: sc.place) {
            let f = SIMD4<Double>(Double(f0.x), Double(f0.y), Double(f0.z), Double(f0.w))
            let nk = min(kMax, max(worldKMin, min((W - 32) / max(0.05, f.z - f.x), (H - 32) / max(0.05, f.w - f.y))))
            let mid = SIMD2((f.x + f.z) / 2, (f.y + f.w) / 2)
            let hw = W / 2 / nk, hh = H / 2 / nk
            continentFrame = SIMD4(f.x - hw, f.y - hh, f.z + hw, f.w + hh); continentK = nk
            followMid = nil
            updateHome()
            fly(to: clamped(mid, nk), k: nk, dur: Self.flight, then: then)
            return
        }
        let k = continent ?? drawnContinent
        if let k, k == "Antarctica" || drawnContinent != k {
            // Antarctica (its polar map is not built), or halfway to another continent: kept as it is, the world framed
            flight = nil; afterFlight = nil
            fly(to: clamped(SIMD2(homeX, (Self.north + bottom) / 2), worldKMin), k: worldKMin, dur: Self.flight, then: then)
        } else if let k, let w = world, let f = w.contViews[k] {
            // the continent's own land, whole, 16 pt in from the screen's edges (its view's frame has wide margins
            // made for portrait, and a tall continent cropped to the width would lose its ends)
            var b = SIMD4<Double>(.greatestFiniteMagnitude, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
            for r in w.rings where r.unit >= 0 && r.unit < w.unitConts.count && w.unitConts[r.unit].contains(k) {
                b = SIMD4(min(b.x, Double(r.box.x)), min(b.y, Double(r.box.y)), max(b.z, Double(r.box.z)), max(b.w, Double(r.box.w)))
            }
            // never past its view's frame (Oceania's islands run both ways round the world)
            b = SIMD4(max(b.x, f.x), max(b.y, f.y), min(b.z, f.z), min(b.w, f.w))
            if b.x >= b.z || b.y >= b.w { b = f }
            let nk = min(kMax, max(worldKMin, min((W - 32) / (b.z - b.x), (H - 32) / (b.w - b.y))))
            let mid = SIMD2((b.x + b.z) / 2, (b.y + b.w) / 2)
            #if DEBUG
            NSLog("wya sideways %@ land %.1f %.1f %.1f %.1f k %.3f", k, b.x, b.y, b.z, b.w, nk)
            #endif
            continentFrame = f; continentK = nk; followMid = nil
            updateHome()
            fly(to: clamped(mid, nk), k: nk, dur: Self.flight, then: then)
        } else {
            continent = nil
            offContinent()
            fly(to: clamped(SIMD2(homeX, (Self.north + bottom) / 2), worldKMin), k: worldKMin, dur: Self.flight, then: then)
        }
    }

    /// THE TURN DRIVES THE CAMERA (1.11): where the usual framing would fly for a view of `size` (its continent state set
    /// as for that size), without flying; the turn then moves the camera itself, frame by frame, with the map's angle
    func target(for size: CGSize, _ frame: () -> Void) -> (c: SIMD2<Double>, k: Double)? {
        let was = view
        view = size
        flight = nil; afterFlight = nil
        frame()
        let t = flight.map { (c: SIMD2($0.to.x, $0.to.y), k: exp($0.to.z)) }
        flight = nil; afterFlight = nil
        view = was
        return t
    }
    /// out of full screen where nothing moves the camera: the place you were looking at, held inside the world
    func holdInside() {
        let nk = min(kMax, max(kMin, k))
        fly(to: clamped(c, nk), k: nk, dur: Self.flight)
    }
    /// one frame of the turn: the camera `p` of the way from `a` to `b` (the turn's own easing), the screen (portrait
    /// `screen`) turned `deg` from upright; while it turns the screen never shows past the world's top or bottom edge
    /// (no sea under Antarctica or over the Arctic): zoomed in just enough for its height across the map at that angle
    func turnCamera(from a: (c: SIMD2<Double>, k: Double), to b: (c: SIMD2<Double>, k: Double), p: Double, deg: Double,
                    end: Double, screen: CGSize) {
        flight = nil; afterFlight = nil
        if p >= 1 { c = b.c; k = b.k; updateHome(); needsFrame = true; return }
        var nk = exp(log(a.k) + (log(b.k) - log(a.k)) * p)
        var nc = a.c + (b.c - a.c) * p
        let r = deg * .pi / 180
        let tall = Double(screen.width) * abs(sin(r)) + Double(screen.height) * abs(cos(r))
        // the south edge turns with the map: the world's bottom upright, 60°S sideways
        let south = worldBottom + (Self.southSideways - worldBottom) * abs(sin(r))
        let worldH = south - Self.north
        let free = (c: nc, k: nk)
        nk = max(nk, tall / worldH)
        let hh = tall / 2 / nk
        nc.y = min(max(nc.y, Self.north + hh), south - hh)
        // a continent framed past the world's edge on purpose (its flat blue): the hold lets go toward the end, so the
        // turn lands on its framing without a jump
        // (asked at the angle the turn ends at, `end`: asked at the angle of the moment, the sideways framing was always
        // too far out for the upright middle of the turn, so every turn let go and showed under Antarctica, 23 Dec)
        let e = end * .pi / 180
        let endTall = Double(screen.width) * abs(sin(e)) + Double(screen.height) * abs(cos(e))
        let endH = worldBottom + (Self.southSideways - worldBottom) * abs(sin(e)) - Self.north
        let w = b.k * endH >= endTall - 0.5 ? 0 : p * p * p
        c = nc + (free.c - nc) * w
        k = exp(log(nk) + (log(free.k) - log(nk)) * w)
        needsFrame = true
    }

    #if DEBUG
    /// test only: the camera on a longitude and latitude at a zoom (in multiples of the world's size)
    func look(lon: Double, lat: Double, zoom: Double) {
        let q = EqualEarth.project(lon: lon, lat: lat)
        let t = min(kMax, max(kMin, kMin * zoom))
        fly(to: clamped(SIMD2(Double(q.x), Double(q.y)), t), k: t, dur: 0.5)
    }
    #endif

    /// AROUND YOU (Reset's menu, 11.5 / 1.12): the camera flies over a point, some 1,700 km across
    func showAround(lon: Double, lat: Double) {
        let q = EqualEarth.project(lon: lon, lat: lat)
        let t = min(kMax, max(kMin, kMin * 24))
        fly(to: clamped(SIMD2(Double(q.x), Double(q.y)), t), k: t, dur: 0.58)
    }

    private func fly(to p: SIMD2<Double>, k nk: Double, dur: Double, glide: Bool = false, then: (() -> Void)? = nil) {
        // What's here? names the point it was held on: the map flown elsewhere, it goes (it said "Amazonas, Brazil"
        // over Japan, critic 9 Dec)
        WhatsHere.shared.close()
        // Reduce Motion: the same move, shorter (Part 19; never a fade or a cut)
        flight = (SIMD3(c.x, c.y, log(k)), SIMD3(p.x, p.y, log(nk)), 0, Motion.reduce ? dur * 0.6 : dur, glide)
        details?.prefetch(c: p, k: nk, view: view)
        // (the land where it lands asked for its finer relief as it sets off, so the countries round a card's place are
        // in relief when the camera gets there, not flat until a moment after)
        if let w = world, nk >= Self.fineFrom {
            let mid = w.place(at: SIMD2(Float(p.x), Float(p.y)))
            inView = mostInView(w, c: p, k: nk)
            if mid != underCentre { underCentre = mid; finePending = true }
        }
        afterFlight = then
        crossing = false; outward = false
        needsFrame = true
    }
    /// what happens when this flight lands (the second half of a continent-to-continent move)
    @ObservationIgnored private var afterFlight: (() -> Void)?
    /// A CARD FOUND BY SEARCH RISES OVER ITS PLACE: at least `ms` after the flight set off, and never while the camera is
    /// still on its way (a sight in Japan picked over America rose over the Pacific, the flight out and in being longer
    /// than the wait, and longer still while a first launch drew slowly); at most three seconds more
    func untilLanded(after ms: Int) async {
        try? await Task.sleep(for: .milliseconds(ms))
        var waited = 0
        while flight != nil || afterFlight != nil || PinsMapState.shared.travelling || PinsMapState.shared.gliding, waited < 3000 {
            try? await Task.sleep(for: .milliseconds(50))
            waited += 50
        }
        if waited > 0 { try? await Task.sleep(for: .milliseconds(250)) }
    }

    /// PINS: the zoom column's dimmed marks follow Apple's map, the one on screen (set as its camera moves)
    func pinsLimits(out: Bool, close: Bool, rest: Bool) {
        guard onApple else { return }
        if rest != appleRest { appleRest = rest }
        if out != atHome { atHome = out }
        if close != atMax { atMax = close }
    }
    private func updateHome() {
        // (Pins: Apple's map says where the limits are, pinsLimits)
        if onApple { return }
        let h = k <= kMin * 1.01
        if h != atHome { atHome = h }
        let m = k >= kMax * 0.99
        if m != atMax { atMax = m }
        // at the world's size, on the world, centred where home puts it
        let hx = clamped(SIMD2(homeX, (Self.north + bottom) / 2), worldKMin).x
        let r = continent == nil && drawnContinent == nil && k <= worldKMin * 1.01 && abs(c.x - hx) < 0.5
        if r != atRest { atRest = r }
    }

    // MARK: every frame
    /// moves what moves; returns true while something still does
    func step(_ dt: Double) -> Bool {
        let moving = stepCamera(dt)
        return moving
    }
    private func stepCamera(_ dt: Double) -> Bool {
        // HOLDING PLUS OR MINUS: the zoom keeps going about the screen's middle, gently faster the longer it is held,
        // from one doubling a second to three at 1.2 s, until the limit or the finger lifts (Pins: the hold zooms
        // Apple's map, the one on screen; ours under it stays where it is)
        if holdZoom != 0, onApple {
            holdTime += dt
            let rate = (1 + 2 * Flow.smooth(0, 1.2, CGFloat(holdTime))) * log(2.0)
            if !PinsMapState.shared.zoomStep(exp(Double(holdZoom) * Double(rate) * min(dt, 1.0 / 30))) { holdZoom = 0 }
            return true
        }
        if holdZoom != 0 {
            flight = nil
            holdTime += dt
            let rate = (1 + 2 * Flow.smooth(0, 1.2, CGFloat(holdTime))) * log(2.0)
            let before = k
            zoom(by: exp(Double(holdZoom) * Double(rate) * min(dt, 1.0 / 30)),
                 about: CGPoint(x: view.width / 2, y: roomMiddle))
            if k == before { holdZoom = 0; restVersion &+= 1 }
            return true
        }
        guard var f = flight else { return false }
        // a flight is seen whole: a slow frame is a pause, never a jump
        f.t = min(1, f.t + min(dt, 1.0 / 30) / f.dur)
        // (only its end is held to the country's or continent's frame, by whoever sent it: held at every step, the map jumped
        // sideways over the new country in the flight's first frame, 24 Dec)
        // a glide slows to a stop; any other flight is the old camera curve (critically damped, 0.44 s)
        let e: Double
        if f.glide { e = 1 - pow(1 - f.t, 3.2) } else {
            e = Motion.camera(f.t)
        }
        // the old ZoomPath.even: the zoom changes by the same factor each moment, and the point of the map that is in
        // the same place on the screen in both views stays there all the way
        let ka = exp(f.from.z), kb = exp(f.to.z)
        let nk = exp(f.from.z + (f.to.z - f.from.z) * e)
        let ca = SIMD2(f.from.x, f.from.y), cb = SIMD2(f.to.x, f.to.y)
        if abs(kb - ka) / ka > 1e-4 {
            let fixed = (cb * kb - ca * ka) / (kb - ka)
            c = clamped(fixed - (fixed - ca) * (ka / nk), nk, framed: f.glide)
        } else {
            c = clamped(ca + (cb - ca) * e, nk, framed: f.glide)
        }
        k = nk
        updateHome()
        // (a far flight turns as it slows, 97% of the way out: eased to its very end it stood still over the sea for a
        // quarter of a second before it came in, 24 Dec)
        if f.t >= (outward ? 0.6 : 1) {
            flight = nil
            restVersion &+= 1
            let then = afterFlight
            afterFlight = nil
            if then == nil { abroad = false }
            #if DEBUG
            NSLog("wya landed abroad %d then %d", abroad ? 1 : 0, then == nil ? 0 : 1)
            #endif
            then?()
        } else {
            flight = f
        }
        return true
    }
}

/// Equal Earth (Šavrič, Patterson, Jenny 2018), the same numbers as the old app and tools/prep.py, into the
/// 1000-wide map box.
nonisolated enum EqualEarth {
    static let A1 = 1.340264, A2 = -0.081106, A3 = 0.000893, A4 = 0.003796
    static let M = 3.0.squareRoot() / 2
    static func raw(_ lon: Double, _ lat: Double) -> (Double, Double) {
        let l = lon * .pi / 180, p = lat * .pi / 180
        let th = asin(M * sin(p)), t2 = th * th, t6 = t2 * t2 * t2
        return (l * cos(th) / (M * (A1 + 3 * A2 * t2 + t6 * (7 * A3 + 9 * A4 * t2))),
                th * (A1 + A2 * t2 + t6 * (A3 + A4 * t2)))
    }
    static let RX = raw(180, 0).0
    static let RY = raw(0, 90).1
    static let S = 1000 / (2 * RX)
    static func project(lon: Double, lat: Double) -> SIMD2<Float> {
        let (x, y) = raw(lon, lat)
        return SIMD2(Float((x + RX) * S), Float((RY - y) * S))
    }
    /// a map point back to longitude and latitude (project's reverse: Newton's method on the parametric latitude)
    static func unproject(_ p: SIMD2<Double>) -> (lon: Double, lat: Double) {
        let x = p.x / S - RX, y = RY - p.y / S
        var th = y / A1
        for _ in 0 ..< 12 {
            let t2 = th * th, t6 = t2 * t2 * t2
            let f = th * (A1 + A2 * t2 + t6 * (A3 + A4 * t2)) - y
            let fp = A1 + 3 * A2 * t2 + t6 * (7 * A3 + 9 * A4 * t2)
            let d = f / fp
            th -= d
            if abs(d) < 1e-12 { break }
        }
        let t2 = th * th, t6 = t2 * t2 * t2
        let lat = asin(max(-1, min(1, sin(th) / M)))
        let lon = x * M * (A1 + 3 * A2 * t2 + t6 * (7 * A3 + 9 * A4 * t2)) / cos(th)
        return (lon * 180 / .pi, lat * 180 / .pi)
    }
    /// the world's width along the parallel at map y (360° there): the shift between the world and its copy past the
    /// date line (the same as wrapStep in MapShaders)
    static func wrapStep(y: Double) -> Double {
        let target = RY - y / S
        var th = target / A1
        for _ in 0 ..< 6 {
            let t2 = th * th, t6 = t2 * t2 * t2
            th -= (th * (A1 + A2 * t2 + t6 * (A3 + A4 * t2)) - target) / (A1 + 3 * A2 * t2 + t6 * (7 * A3 + 9 * A4 * t2))
        }
        th = min(max(th, -Double.pi / 3), Double.pi / 3)
        let t2 = th * th, t6 = t2 * t2 * t2
        return 2 * Double.pi * cos(th) / (M * (A1 + 3 * A2 * t2 + t6 * (7 * A3 + 9 * A4 * t2))) * S
    }
}
