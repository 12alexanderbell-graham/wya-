import SwiftUI

/// SIDEWAYS FULL SCREEN (Part 1.11, A1.14): the map alone, landscape, bigger. The app stays portrait; the turn is ours.
/// Enter: every card and sheet over the map closes first, then the head slides up past the top edge, the zoom column
/// off the right edge and the water pours into the capsule as the capsule slides down past the bottom edge (chrome
/// curve); when the chrome is half way the map turns a quarter about the screen's centre (0.5 s), drawn into a square
/// the size of the screen's diagonal so no corner is ever empty, and the camera frames the world (or the continent)
/// for landscape in the same move; at rest it is drawn at landscape size (the same content); then one row of marks
/// (plus, minus, reset, out of full screen) slides in along the landscape bottom edge, 0.05 s apart, each glyph upright
/// in landscape. Leave: the reverse, the camera framing portrait as it turns back; through both turns the screen never
/// shows past the world's top or bottom edge.
@Observable @MainActor
final class Sideways {
    static let shared = Sideways()

    /// anything but plain portrait (entering, sideways, leaving)
    private(set) var on = false
    /// the head, the column and the water away
    private(set) var chromeOut = false
    /// the map at its quarter turn
    private(set) var turned = false
    /// the map drawn into the diagonal square (while it turns)
    private(set) var square = false
    /// the map drawn at landscape size (at rest sideways)
    private(set) var landscape = false
    /// Apple's map has full screen's room, not the head's and the sheet's: from the turn's start until the way back's
    private(set) var room = false
    /// the four marks in (plus, minus, reset, out)
    private(set) var marks = [false, false, false, false]
    /// -1: north toward the screen's left edge (the phone turned clockwise); 1: toward the right (counterclockwise)
    private(set) var dir: Double = -1

    /// Apple's map through the turn: what it shows upright and sideways (nil: our own map, or at rest)
    private(set) var apple: AppleTurn?
    private func appleTurn(_ way: AppleTurn.Way) -> AppleTurn? {
        guard let m = map, m.onApple, let w = water, let v = PinsMapState.shared.view else { return nil }
        if apple == nil { PinsMapState.shared.limits() }
        return AppleTurn(way, v, m, w, home: PinsMapState.shared.nearHome, during: apple)
    }
    /// the turn's size asked for; after another turn still under way or settling, that one's own map gone on with
    private func appleSquare(after was: AppleTurn?, at deg: Double, scale: CGFloat) {
        guard let a = apple else { return }
        if let was {
            if a.follow(was, at: deg, scale: scale) { return }
            was.drop()
        }
        a.square(at: deg, was: scale)
    }
    /// (its last size given in the frames after: until then the margins are the turn's)
    private func appleRests(sideways: Bool) {
        guard let a = apple else { return }
        a.rest(sideways: sideways)
        let me = job
        afterFrames(2) { [weak self] in
            guard let self, me == self.job else { return }
            self.apple = nil
        }
    }

    var atRest: Bool { on && landscape }
    #if DEBUG
    /// a frame of the turn held still (0 to 1), drawn into the diagonal square, for the frame checks
    var testTurn: Double? { didSet { square = testTurn != nil } }
    #endif
    /// the map's turn now, in degrees
    var angle: Double {
        #if DEBUG
        if let t = testTurn { return 90 * dir * t }
        #endif
        if let t = turnAt { return turnFrom + (90 * dir - turnFrom) * t }
        if let f = flipAt { return 90 * (dir + (flipTo - dir) * f) }
        return turned ? 90 * dir : 0
    }
    /// TURNED OVER (critic 18 Dec: which way the map lay was guessed once, from the phone at the tap, which is upright, so
    /// it always lay north-left; held the other way it was upside down and stayed so): the phone turned to the other
    /// landscape while sideways turns the map over to match, as Photos and Maps do; the marks go out and come back on
    /// the new bottom edge
    private(set) var flipAt: Double?
    @ObservationIgnored private var flipTo: Double = -1
    func flip(to d: Double) {
        guard atRest, d != dir, turnAt == nil, flipAt == nil else { return }
        job += 1
        let me = job
        flipTo = d
        withAnimation(Motion.quick) { marks = [false, false, false, false] }
        let was = apple, s = was?.taken == true ? was?.scale(90) ?? 1 : 1
        apple = appleTurn(.over)
        appleSquare(after: was, at: 90, scale: s)
        square = true
        flipAt = 0
        // (the camera held as the entrance turn holds it: through the upright middle of the turn the world's top and
        // bottom edges showed, 18 Dec film; zoomed in just enough at each angle, back where it was at the end)
        let m = map, L = water?.layout
        let at = m.map { (c: $0.c, k: $0.k) }
        let from = dir
        whenDrawn { [weak self] in self?.runTurn(step: { [weak self] p in
            self?.flipAt = p
            if let s = self { s.apple?.step(s.angle) }
            if let m, let at, let L {
                m.turnCamera(from: at, to: at, p: p, deg: 90 * (from + (d - from) * p), end: 90 * d, screen: CGSize(width: L.W, height: L.H))
            }
        }, end: { [weak self] in
            guard let self, me == self.job else { return }
            self.dir = d; self.flipAt = nil; self.square = false
            self.appleRests(sideways: true)
            // (no feel: nobody tapped, the phone was turned, critic 18 Dec)
            // (turned back while it turned over: that event was refused, so the phone is read again now)
            if self.followPhone() { return }
            if let m, let L { self.lookUnder(m, L) }
            for k in 0 ..< 4 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(3 - k)) { [self] in
                    guard me == self.job else { return }
                    withAnimation(Motion.chrome) { self.marks[k] = true }
                }
            }
        }) }
    }
    /// at once on our own map; on Apple's once it has drawn itself at the turn's size, its last picture over it till then
    private func whenDrawn(_ then: @escaping () -> Void) {
        guard let a = apple, a.waits else { then(); return }
        let me = job
        afterFrames(3) { [weak self] in
            guard let self, me == self.job else { return }
            self.apple?.bare()
            then()
        }
    }
    /// the phone's own landscape side now, where it differs from the map's: the map turned over to it (true if so)
    private func followPhone() -> Bool {
        let o = UIDevice.current.orientation
        guard o == .landscapeLeft || o == .landscapeRight else { return false }
        let d: Double = o == .landscapeLeft ? 1 : -1
        guard d != dir else { return false }
        flip(to: d)
        return true
    }
    /// the turn now (0 upright, 1 sideways) while it runs, driven frame by frame with the camera
    private(set) var turnAt: Double?
    /// where the entrance turn set off from, in degrees (0, or the angle it was at when the phone was turned the other way)
    @ObservationIgnored private var turnFrom: Double = 0
    /// the entrance turn's camera goal and its end, kept so it can be steered while it runs
    @ObservationIgnored private var enterTo: (c: SIMD2<Double>, k: Double)?
    @ObservationIgnored private var enterEnd: (() -> Void)?
    /// THE PHONE TURNED DURING THE ENTRANCE (critic 18 Dec: tap, then turn the phone the other way, the usual order: the
    /// map turned a quarter the wrong way and then over by a half): the turn heads for the phone's side from the angle
    /// it is at, the camera going on to the same framing; before the turn has begun, it simply sets off that way
    func steer(to d: Double) {
        guard on, !turned, !landscape, d != dir else { return }
        guard let t = turnAt else { if flipAt == nil { dir = d }; return }
        guard let m = map, let w = water, let to = enterTo, let end = enterEnd else { return }
        let a = turnFrom + (90 * dir - turnFrom) * t
        turnFrom = a; dir = d
        let L = w.layout
        let portrait = CGSize(width: L.W, height: L.H)
        let from = (c: m.c, k: m.k)
        turnAt = 0
        runTurn(step: { [weak self] p in
            self?.turnAt = p
            if let s = self { s.apple?.step(s.angle) }
            m.turnCamera(from: from, to: to, p: p, deg: a + (90 * d - a) * p, end: 90 * d, screen: portrait)
        }, end: end)
    }
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var linkTarget: TurnTick?
    /// how far through its time the turn is (0 to 1), and when it was last moved on
    @ObservationIgnored private var turned01 = 0.0
    @ObservationIgnored private var ticked: CFTimeInterval = 0
    @ObservationIgnored private var turnStep: ((Double) -> Void)?
    @ObservationIgnored private var turnEnd: (() -> Void)?
    /// the turn's length (Reduce Motion: shorter, never a cut)
    private var turnDur: Double { Motion.reduce ? 0.3 : 0.5 }

    /// THE TURN AND THE CAMERA AS ONE MOVE (two actions at the same time, never one after the other): each frame the map's angle and the camera take the same eased step, so the framing happens while it
    /// turns, and the camera is held so the screen never shows past the world's top or bottom edge
    private func runTurn(step: @escaping (Double) -> Void, end: @escaping () -> Void) {
        link?.invalidate()
        turnStep = step; turnEnd = end
        turned01 = 0; ticked = CACurrentMediaTime()
        let t = TurnTick { [weak self] in self?.tick() }
        linkTarget = t
        let l = CADisplayLink(target: t, selector: #selector(TurnTick.fire))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
        MapLayer.turn(true)
        tick()
    }
    private func tick() {
        // (never more than a thirtieth of a second at a time: Apple's map holds everything while it takes the turn's size, and
        // the turn was over before it was seen, 24 Dec)
        let t = CACurrentMediaTime()
        turned01 = min(1, turned01 + min(t - ticked, 1.0 / 30) / turnDur)
        ticked = t
        let x = turned01
        // ease in and out (a smooth start and a calm landing)
        let p = x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        turnStep?(p)
        // (the map in the same transaction as its angle: MapLayer.turn)
        MapLayer.drawTurn()
        if x >= 1 {
            MapLayer.turn(false)
            link?.invalidate(); link = nil; linkTarget = nil
            let e = turnEnd; turnStep = nil; turnEnd = nil
            e?()
        }
    }
    /// WHAT LIES UNDER THE FOUR MARKS, looked at before they come in: over the Sahara they came in black, by what had last lain
    /// near there, and turned white once they stood (24 Dec)
    private func lookUnder(_ m: MapController, _ L: Layout) {
        guard m.onPhoto, let v = PinsMapState.shared.view else { return }
        let at = Self.spots(dir, L)
        // (reading asks for the spot)
        for p in at { _ = m.plainInk(screen: p, with: at) }
        MapLines.look(v)
    }
    /// where the four marks stand on the upright screen: along the landscape bottom edge, landscape left to right plus, minus,
    /// reset, out (landscape right is the screen's top when north is to the left)
    static func spots(_ dir: Double, _ L: Layout) -> [CGPoint] {
        let x = dir < 0 ? L.W - L.side - 22 : L.side + 22
        return [66, 22, -22, -66].map { CGPoint(x: x, y: L.H / 2 + (dir < 0 ? $0 : -$0)) }
    }

    /// so many frames on, whatever held the first of them
    func afterFrames(_ n: Int, _ then: @escaping () -> Void) {
        var left = n, l: CADisplayLink?
        let t = TurnTick {
            left -= 1
            guard left <= 0 else { return }
            l?.invalidate(); l = nil
            then()
        }
        l = CADisplayLink(target: t, selector: #selector(TurnTick.fire))
        l?.add(to: .main, forMode: .common)
    }
    private func stopTurn() {
        MapLayer.turn(false)
        link?.invalidate(); link = nil; linkTarget = nil; turnStep = nil; turnEnd = nil
    }
    @ObservationIgnored private var job = 0
    @ObservationIgnored private weak var water: Water?
    @ObservationIgnored private weak var map: MapController?
    @ObservationIgnored private var watching: NSObjectProtocol?

    /// the sideways mark (portrait)
    func enter(water w: Water, head: HeadState, map m: MapController, close: () -> Void) {
        guard !on else { return }
        // blocked while uploads are finding or reviewing (9.3 to 9.5): the water is theirs
        if w.upload { Feel.refuse(); return }
        Feel.tap()
        close()
        head.searching = false; head.toolsOpen = false; head.putAway()
        water = w; map = m
        let o = UIDevice.current.orientation
        dir = o == .landscapeLeft ? 1 : -1
        on = true
        job += 1
        let me = job
        // (the sheet goes down as it is, its words in it: no folding into the capsule first, so leaving brings it
        // back whole in the same move as the head and the turn)
        // (APPLE'S MAP TAKES THE TURN'S SIZE FIRST, while everything still stands: it holds the app while it does, and with the
        // head and the sheet already on their way they stood still half a second and were gone in one frame, 24 Dec)
        let onApple = m.onApple
        if onApple {
            apple = appleTurn(.enter)
            apple?.square(at: 0)
            // (found before the new size: while the map takes it there is no strip to find)
            AppleWorldView.softEdge(PinsMapState.shared.view, shown: false)
            square = true
        } else { withAnimation(Motion.chrome) { chromeOut = true } }
        // the turn starts as the chrome sets off (0.08 s), so the head, the sheet and the map go as one; the camera
        // frames the world (or your continent) sideways during the turn itself
        let turn = { [self] in
            guard me == job else { return }
            apple?.bare()
            if onApple { withAnimation(Motion.chrome) { chromeOut = true } }
            let L = w.layout
            let portrait = CGSize(width: L.W, height: L.H)
            let from = (c: m.c, k: m.k)
            let to = m.target(for: CGSize(width: L.H, height: L.W)) { m.frameSideways() } ?? from
            square = true
            room = true
            if apple == nil { PinsMapState.shared.turnRoom() }
            turnFrom = 0
            turnAt = 0
            enterTo = to
            let end = { [self] in
                guard me == job else { return }
                // the same picture at landscape size; nothing reloads
                enterTo = nil; enterEnd = nil; turnFrom = 0
                turned = true; turnAt = nil
                square = false; landscape = true
                appleRests(sideways: true)
                Feel.land(speed: 0)
                // THE PHONE TURNED WHILE THE MAP TURNED (critic 18 Dec: the usual way, tap then turn the phone, landed
                // inside the entrance turn, was refused, and no second event came: upside down as before): read now
                if followPhone() { return }
                let marksIn = { [self] in
                    guard me == job else { return }
                    lookUnder(m, L)
                    for k in 0 ..< 4 {
                        // the one nearest the corner first
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(3 - k)) { [self] in
                            guard me == job else { return }
                            withAnimation(Motion.chrome) { marks[k] = true }
                        }
                    }
                }
                // (over Apple's photo once the map has its landscape size: their spots are looked at first)
                if m.onPhoto { afterFrames(2, marksIn) } else { marksIn() }
            }
            enterEnd = end
            runTurn(step: { [self] p in
                turnAt = p
                apple?.step(angle)
                m.turnCamera(from: from, to: to, p: p, deg: 90 * dir * p, end: 90, screen: portrait)
            }, end: end)
        }
        if onApple { afterFrames(3, turn) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: turn) }
        watch()
    }

    /// out of full screen: the mark, turning the phone back to portrait, a link, leaving the tab
    func leave(feel: Bool = true) {
        guard on else { return }
        if feel { Feel.tap() }
        job += 1
        let me = job
        stopWatching()
        enterTo = nil; enterEnd = nil
        // the marks go as the turn starts: no still moment before it (critic 3 Dec)
        withAnimation(Motion.quick) { marks = [false, false, false, false] }
        do {
            let done = { [self] in
                guard me == job else { return }
                square = false
                on = false
                appleRests(sideways: false)
                AppleWorldView.softEdge(PinsMapState.shared.view, shown: true)
                Feel.land(speed: 0)
                // the sheet's top as it is now (it was not followed while sideways)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
                    guard me == job, let m = map, let w = water else { return }
                    m.sheetMoved(top: w.form().top)
                }
            }
            // LEFT DURING A TURN-OVER (critic 18 Dec: the flip's own end was skipped, so flipAt stayed set, the map stood
            // at its angle in portrait and never flipped again until relaunch): the way back starts from the angle it is at
            var from1 = 1.0
            // (1 where the map has not taken the turn's size yet: it is still drawn as it rested)
            let over = apple, wasScale = over?.taken == true ? over?.scale(angle) ?? 1 : 1
            if let f = flipAt {
                let a = 90 * (dir + (flipTo - dir) * f)
                dir = a >= 0 ? 1 : -1
                from1 = max(0.001, abs(a) / 90)
                flipAt = nil
            }
            // (left before it had turned: the way in's own view upright, put back as it ends)
            if turned { apple = appleTurn(.leave) }
            landscape = false
            if room { room = false; if apple == nil { PinsMapState.shared.turnRoom() } }
            // left before the turn began (a link right after entering): nothing to turn back, so it ends now
            guard turned, let m = map, let w = water else {
                stopTurn(); turnAt = nil
                // a camera the turn left part way: back inside the world for portrait
                // (the least zoom here is the country's own when one is open: Russia is seen from further out than the world)
                if let m = map {
                    if m.continent == "Antarctica" { m.homeUnderPolar() } else if m.k < m.kMin { m.goHome() } else { m.holdInside() }
                }
                withAnimation(Motion.chrome) { chromeOut = false }
                done(); return
            }
            let L = w.layout
            let portrait = CGSize(width: L.W, height: L.H)
            let from = (c: m.c, k: m.k)
            // where portrait puts it: a continent framed again for portrait (its room above the sheet); the world home if
            // it was zoomed out further than portrait allows, else the place you were looking at
            let to = m.target(for: portrait) {
                if let sc = m.regionScene { m.frameRegion(sc.place) }
                // Antarctica's round map stays up: only the world under it goes back to its home for portrait
                else if m.continent == "Antarctica" { m.homeUnderPolar() }
                else if let k = m.continent ?? m.drawnContinent, m.world?.contViews[k] != nil { m.show(continent: k) }
                else if m.k < m.kMin { m.goHome() } else { m.holdInside() }
            } ?? from
            appleSquare(after: over, at: 90 * from1, scale: wasScale)
            stopTurn()
            square = true
            turned = false
            turnAt = from1
            var chromeBack = false
            whenDrawn { [self] in runTurn(step: { [self] p in
                turnAt = from1 * (1 - p)
                apple?.step(angle)
                m.turnCamera(from: from, to: to, p: p, deg: 90 * from1 * (1 - p), end: 0, screen: portrait)
                // the head, the column and the sheet (its words in it) come back with the turn, landing as it lands:
                // one move, never the map first and the chrome after
                if p >= 0.15, !chromeBack {
                    chromeBack = true
                    withAnimation(Motion.chrome) { chromeOut = false }
                }
            }, end: { [self] in
                turnAt = nil
                done()
            }) }
        }
    }

    /// turning the phone back to portrait leaves sideways (the interface itself stays portrait)
    private func watch() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        watching = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil,
                                                          queue: .main) { _ in
            MainActor.assumeIsolated {
                let s = Sideways.shared
                let o = UIDevice.current.orientation
                if s.atRest, o == .portrait { s.leave() }
                else if o == .landscapeLeft || o == .landscapeRight {
                    let d: Double = o == .landscapeLeft ? 1 : -1
                    if s.atRest { s.flip(to: d) } else { s.steer(to: d) }
                }
            }
        }
    }
    private func stopWatching() {
        if let w = watching { NotificationCenter.default.removeObserver(w) }
        watching = nil
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }
}

/// THE SIDEWAYS MARKS: plus, minus, reset and out of full screen, one row along the landscape bottom edge, centred on
/// it, each glyph turned to read upright in landscape; no lock (Part 1.11)
struct SidewaysMarks: View {
    let map: MapController
    let L: Layout
    @State private var side = Sideways.shared

    var body: some View {
        let spots = Sideways.spots(side.dir, L)
        let x = spots[0].x, ys = spots.map(\.y)
        ZStack(alignment: .topLeading) {
            mark(0, "plus", "Zoom in", dim: map.atMax, at: spots[0], of: spots) { map.zoomIn() }.position(x: x, y: ys[0])
            mark(1, "minus", "Zoom out", dim: map.atHome, at: spots[1], of: spots) { map.zoomOut() }.position(x: x, y: ys[1])
            mark(2, "reset", map.regionScene != nil ? "Back to the country" : "Back to the world",
                 dim: map.regionScene == nil && (map.onApple ? map.appleRest : map.atRest), at: spots[2], of: spots) {
                if map.onApple {
                    if let sc = map.regionScene { PinsMapState.shared.show(place: sc.place, world: map.world) } else { map.appleHome() }
                }
                else if map.regionScene != nil { map.frameSideways() } else { map.closePlace(); map.goHome() }
            }.position(x: x, y: ys[2])
            mark(3, "unfullscreen", "Out of full screen", dim: false, at: spots[3], of: spots) { side.leave(feel: false) }.position(x: x, y: ys[3])
        }
        .frame(width: L.W, height: L.H, alignment: .topLeading)
    }

    private func mark(_ k: Int, _ key: String, _ label: String, dim: Bool, at p: CGPoint, of all: [CGPoint], _ act: @escaping () -> Void) -> some View {
        Button {
            if dim { Feel.refuse(); return }
            Feel.tap(); act()
        } label: {
            // (plain marks straight on the map: white where the map under them is in night, as every plain word on it;
            // black stood at about 2.6 to 1 on the night sea, the way out of full screen nearly gone, critic 17 Dec)
            // (read again twice a second: the camera is not observed, it moves every frame, so a pan or a fly left them
            // in the ink of where the map had been)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                LimitIcon(key: key, ink: map.plainInk(screen: p, with: all), dim: dim)
            }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .rotationEffect(.degrees(90 * side.dir))
        }
        .buttonStyle(BareButton())
        .accessibilityLabel(label)
        // slides in from the landscape bottom edge, at its own size
        .offset(x: side.marks[k] ? 0 : (side.dir < 0 ? 70 : -70))
        .allowsHitTesting(side.marks[k])
    }
}

/// the display link's target (a class the link may hold without holding Sideways)
private final class TurnTick: NSObject {
    let f: () -> Void
    init(_ f: @escaping () -> Void) { self.f = f }
    @objc func fire() { MainActor.assumeIsolated { f() } }
}
