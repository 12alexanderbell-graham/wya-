import SwiftUI

@MainActor
@Observable
final class Water {
    typealias Stop = SheetStop

    /// where everything sits on this phone; set from the window before the first frame
    var layout = Layout.placeholder {
        didSet { if oldValue != layout { relayout() } }
    }
    var screen: CGSize { CGSize(width: layout.W, height: layout.H) }
    func y(_ s: Stop) -> CGFloat { layout.top(s) }

    /// the body's top edge
    private(set) var level: CGFloat = Layout.placeholder.top(.quarter)
    /// how far the droplet reaches past the top edge (up), in points
    private(set) var drop: CGFloat = 0
    /// where along the edge the droplet hangs
    private(set) var dropX: CGFloat = 201
    private(set) var stop: Stop = .quarter
    /// true while a finger holds the water
    private(set) var held = false
    /// MAP SETTINGS are the water's content (Part 5.2): set while the gear is out; `settingsFrom` is the stop the water
    /// was at before, where it goes back to when they close
    var settings = false
    /// the rows' words are in (they roll in once the old content has gone, and out before it comes back)
    var settingsWords = false
    @ObservationIgnored var settingsFrom: Stop?

    /// MAP SETTINGS OPEN (A5.1): the water rises to 50% if it is lower (at 50% or full it stays), the caption's words
    /// roll out and the Cosmos moves down out of the water; then the rows' words roll in
    @ObservationIgnored private var settingsJob = 0
    @ObservationIgnored private var settingsClosing = false
    func openSettings() {
        // opened again while closing: the close is called off; the rows are still there (they stay until the water
        // lands), and the water turns back up
        if settings, settingsClosing {
            settingsJob += 1; settingsClosing = false
            onLand = nil
            settingsFrom = stop
            settingsWords = true
            if stop == .closed || stop == .quarter { go(.half) }
            return
        }
        guard !settings else { return }
        // (Details or Verify up at 50% go as settings come: the water goes back to the card's 25%, not their 50%)
        settingsFrom = details && stop == .half ? .quarter : stop
        // over the menu (6.3): from the menu stop down to 50% while the rows leave; closing brings the menu back
        if regions { leaveMenuRows() }
        // THE ROWS COME AND GO WITH THE WATER. The rows are in the water from the first frame and rise with it. Over
        // Regions' list they still wait for its rows to leave.
        let atRest = stop == .half && !held && !regions && !details
        let atOnce = !regions && !atRest
        settings = true
        if stop == .closed || stop == .quarter || regions { go(.half) }
        settingsJob += 1
        if atOnce { settingsWords = true; return }
        let me = settingsJob
        DispatchQueue.main.asyncAfter(deadline: .now() + (atRest ? 0.2 : 0.35)) { [weak self] in
            guard let self, self.settings, me == self.settingsJob else { return }
            // (rolled in, as when they come with the rows: set plainly they stood there in one frame)
            withAnimation(Motion.quick) { self.settingsWords = true }
        }
    }
    /// MAP SETTINGS CLOSE (A5.2): the water goes back to the stop it was at with the rows still in it, and they give
    /// the water back to the caption as it lands (a sheet's content changes when the sheet is where it belongs); where
    /// the water stays (it was at 50% or higher, or a pull's release took it), the rows go at once and the Cosmos and
    /// the caption come back by their own rules
    func closeSettings() {
        guard settings, !settingsClosing else { return }
        settingsClosing = true
        settingsJob += 1
        let me = settingsJob
        let back = settingsFrom
        settingsFrom = nil
        // landed: the rows' words roll out, then settings let the water go and the caption rolls in (it was one frame)
        let done = { [weak self] in
            guard let self, me == self.settingsJob else { return }
            withAnimation(.smooth(duration: 0.15)) { self.settingsWords = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                guard let self, me == self.settingsJob else { return }
                self.settingsClosing = false
                self.settings = false
            }
        }
        if regions { done(); go(.half); return }
        if let back, stop == .half || stop == .full, back != stop, grab == nil { onLand = done; go(back) }
        else if stop == .full, grab == nil { onLand = done; go(.half) }
        else { done() }
    }
    /// REGIONS' SELECTION MENU is the water's content (6.3): the water is at full, and a drag on it scrolls the list and
    /// never moves it.
    /// `regions` is on from the wheel landing on Regions until a country is picked or another mode comes; while
    /// settings or the upload sheet are up over it the water goes where they need it, and back to the menu after.
    var regions = false
    /// THE PROFILE TAB is the screen: the water holds its three numbers and rests at 25% or in the capsule, no higher
    var profile = false { didSet { UndoTab.profile = profile } }
    /// THE LISTS TAB is the screen: its page under the water, the water in the capsule; a drag scrolls its rows, never moves it
    var lists = false { didSet { UndoTab.lists = lists } }
    /// when the tab last changed: what a tab swaps in and out of the water is simply there (no roll)
    @ObservationIgnored var tabSwitchedAt: CFTimeInterval = 0
    /// THE TAB BUTTON TAPPED with Settings' Tabs on Start over (a tab you come back to resets by default, or
    /// keeps its place if you choose): the tab arrives fresh. Only a tap of the button: a page or list sent to the map
    /// from another tab keeps what it set up
    @ObservationIgnored var arriveFresh = false
    var tabSwitching: Bool { CACurrentMediaTime() - tabSwitchedAt < 0.4 }
    /// when the map's mode last changed: what the change swaps in and out of the water goes with no movement
    @ObservationIgnored var modeSwitchedAt: CFTimeInterval = 0
    var modeSwitching: Bool { CACurrentMediaTime() - modeSwitchedAt < 0.4 }
    /// the menu's rows are still on screen, leaving through the list's bottom edge as the water goes down
    var menuLeaving = false
    @ObservationIgnored private var menuJob = 0
    /// a place's page is up (16.1): the Regions list steps aside for it as for settings, and is back when it closes
    var pageUp = false {
        // (Regions' list under a page coming up: its rows go down with the water under the page growing out of one of
        // them; they were gone in one frame, the page growing out of a row no longer there, 2 Dec)
        didSet { if pageUp, !oldValue, regions, !profile, !settings, !details, !upload { leaveMenuRows() } }
    }
    var menuShown: Bool { regions && !profile && !settings && !details && !upload && !pageUp }
    /// the head, for the menu's search (set once by the screen)
    @ObservationIgnored weak var head: HeadState?
    /// the menu is the whole screen, as the old native app's Regions list was (, clear glass with the world under
    /// it); never a height between half and full
    var menuTop: CGFloat { layout.top(.full) }
    /// where the water rests for a stop (the menu's own place while it shows)
    func restTop(_ s: Stop) -> CGFloat {
        if s == .half, let f = fitHalf, !(menuShown || lists) { return f }
        // (the Lists tab: its page is the screen and the water rests in the floating capsule, as on every pushed page,
        // every screen, 2 Dec; it was the whole screen of clear glass, the tabs bare on it)
        if lists { return layout.top(.closed) }
        return menuShown ? menuTop : layout.top(s)
    }
    /// A SHEET AS HIGH AS WHAT IT HOLDS: a sheet shorter than 50% (a chosen pin's) sets its own top here; its 50%
    /// stop is that height and it goes no higher, so no empty glass stands under its last row (Apple's sheets fit
    /// their content the same way). nil: the ordinary stops.
    var fitHalf: CGFloat? {
        didSet {
            guard fitHalf != oldValue, grab == nil, stop == .half || stop == .full else { return }
            go(.half)
        }
    }
    /// HISTORY (13.4): the journey on the map; the water at 25% holds its dates and range bar
    var historyUp = false
    /// A6.5: the water goes to the menu stop from wherever it is (it is never a stop a drag can reach)
    /// Coming into Regions it is simply there, with no movement (a mode change has no motion);
    /// `instant: false` keeps the move for the Map tab's way back to the list
    func openMenu(instant: Bool = false) {
        menuJob += 1
        menuLeaving = false
        regions = true
        if instant { jump(.half) } else { go(.half) }
    }
    /// leaving the menu (another mode, or a country picked): the water goes to `to` while the rows leave through the
    /// list's bottom soft edge; they are kept on screen until the water is down
    func closeMenu(to s: Stop = .quarter, instant: Bool = false) {
        guard regions else { return }
        // the rows leave only if they were showing (not from under settings or the upload sheet); leaving Regions for
        // another mode, they simply go with it
        if menuShown, !instant { leaveMenuRows() }
        regions = false
        if instant, !settings, !upload {
            if settingsFrom == .half { settingsFrom = .quarter }
            if uploadFrom == .half { uploadFrom = .quarter }
            jump(s); return
        }
        // what settings or the upload go back to when they close: never the list's stop
        if settingsFrom == .half { settingsFrom = .quarter }
        if uploadFrom == .half { uploadFrom = .quarter }
        if settings || upload { return }
        go(s)
    }
    /// the rows stay on screen while the water takes them down through the list's bottom edge
    private func leaveMenuRows() {
        menuLeaving = true
        menuJob += 1
        let job = menuJob
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if self?.menuJob == job { self?.menuLeaving = false }
        }
    }

    /// DETAILS are the water's content (Part 4.4): the water rises to 50% (or stays if higher); `detailsFrom` is the
    /// stop it goes back to when they close; `detailsWords` as settingsWords
    var details = false
    var detailsWords = false
    @ObservationIgnored var detailsFrom: Stop?
    // (the same jobs as settings': a close in the open's first 0.35 s left Details, or Verify, up with no place)
    @ObservationIgnored private var detailsJob = 0
    @ObservationIgnored private var detailsClosing = false
    func openDetails() {
        if details, detailsClosing {
            detailsJob += 1; detailsClosing = false
            onLand = nil
            detailsFrom = stop
            detailsWords = true
            if DetailsState.shared.rollingOut { DetailsState.shared.rollWords(out: false) }
            if stop == .closed || stop == .quarter { go(.half) }
            return
        }
        guard !details else { return }
        detailsFrom = stop
        // (as settings: the rows are in the water from the first frame)
        // FROM THE CAPTION (25% or closed): the caption's words roll out where they stand, then the water rises with
        // Details' words rolling in, as a way down waits for them (`go`); World 9 was Details and Done in one frame
        // before the water moved, film 193
        let low = stop == .closed || stop == .quarter
        let rolls = low
        if rolls { DetailsState.shared.rollWords(out: true, still: true) }
        details = true
        detailsJob += 1
        detailsWords = true
        if rolls {
            let me = detailsJob
            // (counted from the frame the sheet is first drawn, 0.2 s for the caption's 0.15 s roll: building the sheet
            // stalls that frame, 0.5 s in the simulator, and a wait counted from the tap ran out inside the stall, the
            // water rising past letters still mid-roll, films 194-196)
            DispatchQueue.main.async { DispatchQueue.main.async {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self, me == self.detailsJob, self.details, !self.detailsClosing else { return }
                    DetailsState.shared.rollWords(out: false)
                    if self.stop == .closed || self.stop == .quarter { self.go(.half) }
                }
            } }
        } else if low { go(.half) }
    }
    /// `rolled`: the sheet's words have already rolled out (back to the Stamped list, A4.21), so no wait for them
    func closeDetails(rolled: Bool = false) {
        guard details, !detailsClosing else { return }
        detailsClosing = true
        detailsJob += 1
        let me = detailsJob
        let back = detailsFrom
        detailsFrom = nil
        let gone = { [weak self] in
            guard let self, me == self.detailsJob else { return }
            self.detailsWords = false
            self.detailsClosing = false
            self.details = false
        }
        // landed: the rows' words roll out, then Details let the water go and the caption rolls in, as settings' do
        // (both were swapped in one frame, Details and Done for World 9, film 191)
        let done = { [weak self] in
            guard let self, me == self.detailsJob else { return }
            if rolled { gone(); return }
            DetailsState.shared.rollWords(out: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                guard me == self.detailsJob else { return }
                gone()
                DetailsState.shared.rollWords(out: false)
            }
        }
        // back to where it was with its rows still in it (they go as the water lands, as settings' do), unless a
        // pull's release already took it somewhere below 50%; back to the Stamped list, at once (A4.21)
        if !rolled, let back, stop != back, stop.rawValue >= Stop.half.rawValue, grab == nil, !settings { onLand = done; go(back) }
        else {
            done()
            if rolled, let back, stop != back, stop.rawValue >= Stop.half.rawValue, grab == nil, !settings { go(back) }
        }
    }

    /// THE UPLOAD SHEET is the water's content (Part 9.3): at 25% (the water comes there from where it was);
    /// `uploadFrom` is the stop it goes back to when it closes
    var upload = false
    @ObservationIgnored var uploadFrom: Stop?
    func openUpload() {
        guard !upload else { return }
        uploadFrom = stop
        if regions { leaveMenuRows() }
        upload = true
        if stop != .quarter { go(.quarter) }
    }
    func closeUpload() {
        guard upload else { return }
        upload = false
        let back = uploadFrom
        uploadFrom = nil
        if regions { go(.half); return }
        if let back, back != stop, grab == nil { go(back) }
    }

    /// THE STAMPED LIST is the water's content (Part 4.6): opened by the caption's number, at full; `listFrom` is the
    /// stop it goes back to
    var stampedList = false
    /// a place's page is up and its own sheet is in the water (16.6)
    var pageSheet = false
    /// THE TABS MINIMISED (F141): a page scrolled down, the tab capsule draws in to a circle round the tab you are on,
    /// so it no longer sits over the page's rows; scrolled back up, or tapped, it is the whole capsule again. 0 to 1
    private(set) var mini: CGFloat = 0
    /// the tabs drawn in (1) or out (0), moved as the water moves: stepped by its clock, so the glass, the tab icons and
    /// the edge that cuts them are one value each frame (as a SwiftUI animation the glass's outline, worked out from the
    /// end value, jumped to the circle in one frame while the icons eased behind it, 18 Dec)
    func setMini(_ want: CGFloat) {
        miniSpring.target = want * 100
        if Motion.reduce { miniSpring.snap(); mini = want; return }
        run()
    }
    @ObservationIgnored var listFrom: Stop?
    func openList() {
        guard !stampedList, head?.mode != .pins else { return }
        listFrom = stop
        stampedList = true
        if stop != .full { go(.full) }
    }
    /// closed by the number again or a pull (`to` nil: stay where the pull left it)
    /// the list stays on screen this long after it is closed, while its rows leave (A4.19 reversed)
    var listLeaving = false
    @ObservationIgnored private var leaveJob = 0
    func closeList(to: Stop? = nil, back: Bool = true, instant: Bool = false) {
        guard stampedList else { return }
        stampedList = false
        // (a mode change: simply gone, never leaving over the next mode's own rows)
        if instant { listLeaving = false; listFrom = nil; return }
        listLeaving = true
        leaveJob += 1
        let job = leaveJob
        DispatchQueue.main.asyncAfter(deadline: .now() + StampedList.leaving(StampedList.animated)) { [weak self] in
            if self?.leaveJob == job { self?.listLeaving = false }
        }
        let s = to ?? (back ? listFrom : nil)
        listFrom = nil
        if let s, s != stop { go(s) }
    }

    /// THE START CREDIT (BUILD-BOOK 1.4, A1.20): the OpenStreetMap words on the water; once at every cold launch, for
    /// 5 s or until the first touch on the map
    var credit = false
    @ObservationIgnored private(set) var creditDone = false
    #if DEBUG
    /// (the test driver's: shown again, as at a cold launch)
    func creditAgain() { creditDone = false; showCredit() }
    #endif
    func showCredit() {
        guard !creditDone else { return }
        credit = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38 + 5) { [weak self] in self?.hideCredit() }
    }
    /// back down into the edge, from wherever it is; not again until the next cold launch
    func hideCredit() {
        // a touch before it has started doesn't count: it is still shown once
        guard !creditDone, credit else { return }
        creditDone = true
        credit = false
    }

    // MARK: the shape's numbers, from the level
    struct Form: Equatable {
        var box: CGRect
        var corner: CGFloat
        /// 0 in the capsule, 1 once it is the sheet
        var sheet: CGFloat
        /// 0 up to half, 1 at full (the page)
        var page: CGFloat
        var drop: CGFloat
        var dropX: CGFloat
        var top: CGFloat { box.minY }
        var bottom: CGFloat { box.maxY }
        var left: CGFloat { box.minX }
        var right: CGFloat { box.maxX }
    }

    func form(level l: CGFloat? = nil) -> Form {
        let L = layout
        let lv = l ?? level
        let A = L.capsule(mini: mini)
        let Q = L.top(.quarter), Hf = L.top(.half)
        // out of the capsule: the top edge rises first, and the sides and the bottom widen to the sheet's in the
        // second part of the way (the old sheetBase:)
        let q = Flow.clamp01((A.minY - lv) / max(1, A.minY - Q))
        let wide = Flow.smooth(0.3, 1, q)
        // past half it becomes the page: its edges go out to the screen's
        let pg = Flow.clamp01((Hf - lv) / max(1, Hf))
        let pageEase = pg * pg * (3 - 2 * pg)
        // at full the glass has no edge anywhere on the screen: on the way there its sides, its bottom and its top go
        // on out past the screen's own edges, so no rim or corner is ever seen
        let past = Self.pastEdge * pageEase
        let inset = L.sheetInset * (1 - pageEase) - past
        let left = Flow.lerp(A.minX, inset, wide)
        let right = Flow.lerp(A.maxX, L.W - inset, wide)
        let bottom = Flow.lerp(A.maxY, L.H - inset, wide)
        let corner = Flow.lerp(Flow.lerp(L.capsuleCorner, L.sheetCorner, Flow.smooth(0, 0.7, q)), L.screenCorner, pageEase)
        let top = min(lv - past, bottom - 2 * L.capsuleCorner)
        return Form(box: CGRect(x: left, y: top, width: right - left, height: bottom - top),
                    corner: corner, sheet: wide, page: pg,
                    drop: drop * (1 - pageEase), dropX: dropX)
    }

    /// how far past the screen's edges the glass reaches at full, so its rim and corners are off the screen
    nonisolated static let pastEdge: CGFloat = 60

    // MARK: touch
    @ObservationIgnored private var body = Spring1(Layout.placeholder.top(.quarter), response: 0.42, damping: 1)
    /// where the water's top is going (its top now, once it has landed): what is framed above it is framed for this
    var goalTop: CGFloat { body.target }
    @ObservationIgnored private var dropSpring = Spring1(0, response: 0.3, damping: 1)
    /// the tabs' drawing in, 0 to 100 (in hundredths, so its settling is as fine as the body's in points)
    @ObservationIgnored private var miniSpring = Spring1(0, response: 0.38, damping: 1)
    @ObservationIgnored private var pubMini: CGFloat = 0

    @ObservationIgnored private var grab: (level: CGFloat, y: CGFloat, from: Stop)?
    @ObservationIgnored private var fingerTop: CGFloat = 0
    @ObservationIgnored private var lastPassed: Stop?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var landingSpeed: CGFloat = 0
    /// a move into the capsule waiting for the caption's words to roll out
    @ObservationIgnored private var pendingGo: UUID?
    /// pulled up from half, past the point where a release goes on to full
    @ObservationIgnored private var pastCommit = false

    /// a finger has started to move the water (the head puts settings or the AI away then)
    @ObservationIgnored var onTouch: (() -> Void)?
    /// the Map tab tapped again: what a reset closes besides the water and the camera (2.3)
    @ObservationIgnored var onMapAgain: (() -> Void)?
    /// another tab chosen
    @ObservationIgnored var onTabChange: (() -> Void)?
    /// a mode picked from the Map tab's hold menu (11.5): the mode, and the current one
    @ObservationIgnored var onModePick: ((Int) -> Void)?
    @ObservationIgnored var currentMode: (() -> Int)?

    func begin(at p: CGPoint) {
        // the menu stop: a drag scrolls the list, the water stays (6.3); the Lists tab the same
        if menuShown || lists { return }
        // caught before a waiting move into the capsule started: it is still where it was
        if pendingGo != nil {
            pendingGo = nil
            stop = Stop.allCases.min(by: { abs(layout.top($0) - body.value) < abs(layout.top($1) - body.value) }) ?? stop
        }
        grab = (body.value, p.y, stop)
        Hints.shared.usedWater()
        pastCommit = false
        fingerTop = body.value
        dropX = p.x
        held = true
        lastPassed = stop
        run()
    }

    func move(to p: CGPoint) {
        guard let g = grab else { return }
        let L = layout
        dropX = p.x
        // where the top edge would be if it were glued to the finger
        var t = g.level + (p.y - g.y)
        let lo = L.top(.full), hi = L.top(.closed)
        // past full it does not go at all: no give and no spring back at the top
        if t < lo { t = lo }
        // NO WATER PHYSICS: the sheet is a plain sheet under the finger, one to one, with hard ends: no give past a
        // stop, no harder band above 50%, no ticks, no droplet, no lag behind the finger the upload sheet has no 50%
        // while choosing (9.3), and at history height the line needs the map (13.4): pulled up, it stays at its own
        // height
        if upload, UploadState.shared.phase != .review { t = max(t, L.top(.quarter)) }
        if historyUp, !stampedList, !details { t = max(t, restTop(.quarter)) }
        // the Route row (Pins) is the caption's line at 25%: nothing above it to show (its 50% was empty glass)
        if PinRoutes.shared.open { t = max(t, L.top(.quarter)) }
        // no full-screen solar system any more: over the plain Countries map the water goes no higher than 50%; full
        // is for what fills it (a list, settings, Details, a page's sheet, the other modes' sheets)
        if !fullAllowed { t = max(t, L.top(.half)) }
        // a country's region map with nothing open: its levels line at 25% is all there is (50% was empty glass)
        if !halfAllowed { t = max(t, L.top(.quarter)) }
        if let f = fitHalf { t = max(t, f) }
        if t > hi { t = hi }
        fingerTop = t
        body.target = t
        body.snap()
        run()
    }

    func end(velocity v: CGFloat) {
        guard let g = grab else { return }
        grab = nil
        held = false
        // the upload sheet: pulled down (past 40 pt or flicked) it closes and the water goes back to where it was;
        // pulled up it settles back to 25% with a refuse (9.3)
        // the review (9.5) can be pulled up to its rows like any sheet; pulled down past 25% it is left
        // (a flick down from higher up goes to the next stop; only a pull or flick down from about 25% leaves it)
        if upload, UploadState.shared.phase == .review, fingerTop <= layout.top(.quarter) + 40,
           v <= 300 || fingerTop < layout.top(.quarter) - 40 {
            // falls through to the ordinary stops below
        } else if upload {
            let q = layout.top(.quarter)
            if fingerTop > q + 40 || v > 300 {
                go(.quarter, speed: v, released: true)
                UploadState.shared.close()
            } else {
                if fingerTop < q - 4 { Feel.refuse() }
                go(.quarter, speed: v, released: true)
            }
            return
        }
        // HISTORY HEIGHT (13.4): pulled up it settles back with a refuse; pulled (or flicked) down to 25% or below,
        // history turns off and the water settles at 25% (the tool's own off, A13.3)
        // (the journey's rows up at full: a pull down puts them away and the water goes back to history height, 13.4)
        if historyUp, stampedList {
            if fingerTop > layout.top(.full) + 40 || v > 300 { closeList() } else { go(.full, speed: v, released: true) }
            return
        }
        if historyUp, !details {
            let q = layout.top(.quarter)
            if fingerTop >= q - 4 || v > 300 {
                head?.history = false
                historyUp = false
                go(.quarter, speed: v, released: true)
            } else {
                if fingerTop < restTop(.quarter) - 4 { Feel.refuse() }
                go(.quarter, speed: v, released: true)
            }
            return
        }
        // where a release goes (a plain sheet's rule): the stop nearest to where the sheet would coast to at this
        // speed (0.1 s of it), never more than one stop from where it was picked up
        let order = Stop.allCases
        let projected = fingerTop + v * 0.1
        var best = order.min(by: { abs(restTop($0) - projected) < abs(restTop($1) - projected) }) ?? .quarter
        if fitHalf != nil, best == .full { best = .half }
        if best == .full, !fullAllowed { best = .half }
        if !halfAllowed, best == .half || best == .full { best = .quarter }
        if PinRoutes.shared.open, best == .half || best == .full { best = .quarter }
        if abs(best.rawValue - g.from.rawValue) > 1 {
            best = order[g.from.rawValue + (best.rawValue > g.from.rawValue ? 1 : -1)]
        }
        // (Places' menu has nothing to show at 25%: pulled down from 50% the water goes into the capsule, pulled up
        // out of it to 50%)
        if best == .quarter, placesMenuUp() { best = g.from == .closed ? .half : .closed }
        go(best, speed: v, released: true)
    }

    /// to a height. A release has the softest give at the end (water settling); anything else lands without one;
    /// the page never bounces against the screen's edges.
    /// THE WATER'S FIRST-TIME HINT (A3.15): its top rises 24 pt and settles back, 0.8 s, the one time it moves by
    /// itself; a finger takes it from wherever it is
    /// whether the water may be pulled to full: not over the plain Countries map (the full-screen solar system went)
    var fullAllowed: Bool {
        // (nor over Pins' map: its toolkit, your list and a chosen pin's sheet hold at 50%; only typing a pin's name
        // or note, and a route's colour, go to full, for the keyboard and the picker) (on the Profile: only while
        // your nationalities' search is typed in, clear of the keyboard)
        if profile { return ProfileEdit.shared.searching }
        if stampedList || settings || details || upload || pageSheet || regions { return true }
        switch head?.mode ?? .countries {
        case .countries, .places: return false
        case .pins: return PinStore.shared.typing || PinRoutes.shared.colouring != nil || PinDrawings.shared.colouring != nil
        case .regions: return true
        }
    }

    /// whether the water may rise above 25%: not over a country's bare region map, where nothing fills it
    var halfAllowed: Bool {
        // (on the Profile: only for its picture's and nationalities' sheets)
        // (not under Stats or Badges: their own pages, the water closed under them)
        if profile { let s = ProfileEdit.shared.sheet; return s != nil && s?.page != true }
        // (Upload's two choices are all there is while you choose: the water stays at 25%, never an empty 50% or full)
        if upload, UploadState.shared.phase == .choosing { return false }
        // (Pins with nothing kept yet: nothing to list over 25%, so no empty water above the tools)
        if head?.mode == .pins, !stampedList, !settings, !details, !upload, !pageSheet, PinStore.shared.selected == nil,
           PinRoutes.shared.colouring == nil, PinDrawings.shared.colouring == nil,
           PinStore.shared.pins.isEmpty, PinRoutes.shared.routes.isEmpty, PinDrawings.shared.all.isEmpty, PinMaps.shared.all.isEmpty {
            return false
        }
        return !(regionMapUp() && head?.mode == .regions && !stampedList && !settings && !details && !upload && !pageSheet
          && !regions && !historyUp)
    }
    /// a country's region map is on screen (set once by the screen)
    @ObservationIgnored var regionMapUp: () -> Bool = { false }
    /// Places with no set picked: its menu is up, which stands at 50% and has nothing for 25% (set once by the screen)
    @ObservationIgnored var placesMenuUp: () -> Bool = { false }

    /// A REFUSAL SAID (12 Dec): a tap the app refuses was only the double tick, so on a phone with haptics off it read as a
    /// dead button (History with nothing dated). Now the caption's last line rolls to why for 1.8 s and rolls back,
    /// by the caption's own text roll (as Upload says "No places in this history"); VoiceOver reads it.
    var refusal: String? = nil
    @ObservationIgnored private var refusalJob = 0
    /// a refusal said in words from a view that holds no water of its own (a list's editor, a page's rows)
    static func refuse(_ words: String) {
        if let w = AIContext.head?.water { w.refuse(words) } else { Feel.refuse() }
    }
    func refuse(_ words: String, act: (() -> Void)? = nil) {
        Feel.refuse()
        UIAccessibility.post(notification: .announcement, argument: words)
        // (where the caption is not drawn, Pins, a region map, a menu, its words went nowhere and the refusal was a buzz
        // alone, critic 18 Dec: the undo drop says them there; and a refusal that has a way out, Settings, is the drop
        // whatever is drawn, its tap the way out, as Apple puts a Settings button by "Location is off")
        if act != nil || !captionDrawn() { ask(words, act: act); return }
        refusalJob += 1
        let me = refusalJob
        refusal = words
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self, me == self.refusalJob else { return }
            self.refusal = nil
        }
    }

    /// a wait said the same way, held until it is over (nil): "Finding you" while Around you waits for a fix, which
    /// the first time can take seconds with nothing else moving
    func waiting(_ words: String?) {
        if !captionDrawn() { ask(words ?? "", act: nil, stays: words != nil); return }
        refusalJob += 1
        if let w = words { UIAccessibility.post(notification: .announcement, argument: w) }
        refusal = words
    }

    /// words that stay until the trouble is over ("Can’t open your stamps"): a refusal said over them rolls back to
    /// them, not to nothing (critic 18 Dec: the first refused tap's timer wiped the line meant to stay)
    /// (in the drop on every screen, its tap the way out: in the caption's tail it read "World 0 Can't open your
    /// stamps" as if a count, and a tap on it did nothing, critic 19 Dec)
    @ObservationIgnored private var standing: String? = nil
    @ObservationIgnored private var standingAct: (() -> Void)? = nil
    var standingWords: String? { standing }
    /// the caption is on screen now (set once by the screen, with the caption's own rule)
    @ObservationIgnored var captionDrawn: () -> Bool = { true }
    /// WORDS FOR THE DROP: the undo drop rises with them (no undo in it; a tap does `act` if there is one, else only
    /// sinks it); "" sinks a drop that holds such words
    @ObservationIgnored private(set) var dropWords: (words: String, act: (() -> Void)?, stays: Bool) = ("", nil, false)
    private(set) var dropAsks = 0
    /// SAID IN THE DROP in every mode: a wait (up till its answer) or a refusal (a buzz, its own 8 s; `act` its way
    /// out). Around you's words: in the caption's tail they read as the count's ("World 47 Finding you", critic 18 Dec),
    /// and Pins draws no caption at all
    func dropSay(_ words: String, refused: Bool, act: (() -> Void)? = nil) {
        if refused { Feel.refuse() }
        UIAccessibility.post(notification: .announcement, argument: words)
        ask(words, act: act, stays: !refused)
    }
    /// a wait over: its words taken back wherever they were said (the caption's tail or the drop)
    func endWaiting(_ words: String) {
        if refusal == words { waiting(nil) }
        if dropWords.words == words { ask("", act: nil) }
    }
    /// (`stays`: a wait's words, up until the wait is over, never sunk by the drop's own timer)
    private func ask(_ words: String, act: (() -> Void)?, stays: Bool = false) {
        dropWords = (words, act, stays)
        dropAsks &+= 1
    }
    func stand(_ words: String?, act: (() -> Void)? = nil) {
        let old = standing
        standing = words
        standingAct = act
        if let words {
            UIAccessibility.post(notification: .announcement, argument: words)
            ask(words, act: act, stays: true)
        } else if let old, dropWords.words == old { ask("", act: nil) }
    }
    /// "Can’t open your stamps", its tap trying the store again: opened, the words go and the map reads the stamps;
    /// not, a buzz and the words rise again (the drop sank at the tap)
    func standStoreShut() {
        stand("Can’t open your stamps", act: { [weak self] in
            Task { @MainActor in
                if await MarkStore.shared.reopen() { self?.stand(nil) } else { Feel.refuse() }
            }
        })
    }
    /// the standing words said again in the drop once another drop’s words have sunk, on every screen
    /// (Pins, a region map: the next drop replaced "Can't open your stamps" for good, critic 18 Dec)
    func standAgain() {
        guard let w = standing, dropWords.words != w else { return }
        ask(w, act: standingAct, stays: true)
    }

    func hint() {
    }

    /// the water at a stop at once, no movement (a mode's own content swapped in, not moved)
    func jump(_ s: Stop) {
        pendingGo = nil
        landingSpeed = 0
        stop = s
        body.target = restTop(s)
        body.snap()
        pubLevel = body.value
        level = body.value
    }

    func go(_ s: Stop, speed: CGFloat = 0, released: Bool = false) {
        // sent into the capsule (not let go by a finger) with the caption's words showing: the words roll out first
        // (0.15 s), then the water goes down, so the edge never passes over them (A2.5; the old content leaves first)
        if s == .closed, !released, level <= layout.capsule.minY - 134, stop != .closed {
            stop = s
            let me = UUID()
            pendingGo = me
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.pendingGo == me, self.stop == .closed, self.grab == nil else { return }
                self.pendingGo = nil
                self.body.target = self.layout.top(.closed)
                self.body.response = 0.42
                self.body.damping = 1
                self.run()
            }
            return
        }
        pendingGo = nil
        // (Places' menu stands at 50%: sent to 25%, it is 50%)
        var s = s == .quarter && placesMenuUp() ? .half : s
        // (full only where something fills it: over the plain Countries map 50% is the top)
        if s == .full, !fullAllowed { s = .half }
        if s == .full, fitHalf != nil { s = .half }
        if !halfAllowed, s == .half || s == .full { s = .quarter }
        // the Route row is the caption's line at 25%: nothing above it (as a drag, so anything asking for more)
        if PinRoutes.shared.open, s == .half || s == .full { s = .quarter }
        stop = s
        body.target = restTop(s)
        // Reduce Motion: the same settle, shorter (Part 19)
        // (0.42 s in real time: about 0.45 s to settle, Apple's sheet; 0.35 stepped once a frame was 0.7 s at 120 Hz)
        body.response = 0.42 * (Motion.reduce ? 0.65 : 1)
        body.damping = 1
        // (no landing haptic: a plain sheet lands silently)
        landingSpeed = 0
        run()
    }


    private func relayout() {
        // a new screen (the first layout, or the phone turned): sit at the same height, no movement
        body.target = restTop(stop)
        body.snap()
        level = body.value
        drop = 0
        dropSpring.value = 0; dropSpring.target = 0
    }

    /// how far the body's edge has come for a droplet pulled `s` past the capsule: nothing for the first 40 points,
    /// then it follows ever more closely, at most 120 points behind (GlassForm's `behind`)
    nonisolated static func behind(_ s: CGFloat) -> CGFloat {
        let x = max(0, s - 40)
        return x - 80 * (1 - exp(-x / 80))
    }

    // MARK: the movement: two springs with no bounce, stepped only while something moves
    private func run() {
        guard !running else { return }
        running = true
        // (in real time: the sheet takes the same time on any phone; stepped once a frame it took twice as long at 60 Hz
        // as at 120, and longer still whenever frames dropped)
        Clock.shared.run(self, realTime: true, step: { [weak self] dt in self?.step(dt) ?? false },
                         frame: { [weak self] in self?.publish() })
    }

    @ObservationIgnored private var pubLevel: CGFloat = Layout.placeholder.top(.quarter)
    @ObservationIgnored private var pubDrop: CGFloat = 0

    /// what happens as the water lands where it was sent (within 6 pt of it, no finger on it): settings' and Details'
    /// rows give the water back
    @ObservationIgnored private var onLand: (() -> Void)?

    private func step(_ dt: CGFloat) -> Bool {
        #if DEBUG
        // (a test's slow motion slows the water with everything else)
        let dt = dt / CGFloat(max(1, Motion.slow))
        #endif
        body.step(dt)
        if let f = onLand, grab == nil, abs(body.value - body.target) < 6 { onLand = nil; f() }
        // the droplet is what the body lags behind the finger, upward only, and at most 90 points
        // (no droplet any more: the sheet is under the finger)
        let lead: CGFloat = 0
        dropSpring.target = lead
        dropSpring.response = grab != nil ? 0.06 : 0.28
        dropSpring.step(dt)
        if dropSpring.value < 0 { dropSpring.value = 0; dropSpring.velocity = max(0, dropSpring.velocity) }
        miniSpring.step(dt)
        let moving = grab != nil || !body.settled || !dropSpring.settled || !miniSpring.settled
        if !moving {
            body.snap(); dropSpring.snap(); miniSpring.snap()
            if landingSpeed > 0 { Feel.land(speed: landingSpeed); landingSpeed = 0 }
        }
        pubLevel = body.value
        pubDrop = dropSpring.value
        pubMini = min(1, max(0, miniSpring.value / 100))

        if !moving { running = false; publish() }
        return moving
    }

    private func publish() {
        if level != pubLevel { level = pubLevel }
        if drop != pubDrop { drop = pubDrop }
        if mini != pubMini { mini = pubMini }
    }
}

/// The water's outline: a rounded box whose top edge carries the droplet (GlassForm's outline: the drop is a hill,
/// wide at its foot and round at its end, flowing into the edge and its corners; one closed curve, no straight line
/// anywhere it shouldn't be).
nonisolated struct WaterShape: Shape {
    var form: Water.Form

    func path(in rect: CGRect) -> Path {
        let b = form.box
        guard b.width > 1, b.height > 1 else { return Path() }
        let pts = DropOutline.points(b, corner: form.corner, cx: form.dropX, drop: form.drop)
        var p = Path()
        guard let first = pts.first else { return p }
        p.move(to: first)
        // a smooth curve through the points: each segment is a quadratic through the midpoints
        for i in 1 ..< pts.count {
            let a = pts[i - 1], c = pts[i]
            p.addQuadCurve(to: CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2), control: a)
        }
        p.addLine(to: pts[pts.count - 1])
        p.closeSubpath()
        return p
    }
}

/// GlassForm's outline maths (the old app's), for a top edge.
nonisolated enum DropOutline {
    static func smooth(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        guard b > a else { return x < a ? 0 : 1 }
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }
    /// how wide the droplet is: from 42 points (just out) to the whole edge (long)
    static func spread(_ d: CGFloat) -> CGFloat { smooth(0, 40, d) }
    /// how round its end is
    static func roundness(_ d: CGFloat) -> CGFloat { smooth(0, 36, d) }
    /// the droplet's height across its width (`v` 0 at its foot, 1 in the middle): a hill, wide at its foot and
    /// round at its top
    static func profile(_ v: CGFloat, round r: CGFloat) -> CGFloat {
        let v = min(1, max(0, v))
        let point = 1 - cos(.pi * v / 2)
        let pulled = pow((1 - cos(.pi * v)) / 2, 1.6)
        return point + (pulled - point) * min(1, max(0, r))
    }

    static func points(_ b: CGRect, corner: CGFloat, cx: CGFloat, drop d: CGFloat, steps: Int = 48) -> [CGPoint] {
        let R = max(0, min(corner, b.width / 2, b.height / 2))
        let half = b.width / 2
        let w = spread(d)
        let a = min(half, 21 + (half - 21) * w)
        let lo = b.minX + a, hi = b.maxX - a
        let c0 = lo <= hi ? min(max(cx, lo), hi) : b.midX
        let mid = c0 + (b.midX - c0) * w * 0.6
        let r = roundness(d)
        func inset(_ x: CGFloat) -> CGFloat {
            let e = min(x - b.minX, b.maxX - x)
            guard R > 0, e < R else { return 0 }
            let t = R - max(0, e)
            return R - max(0, R * R - t * t).squareRoot()
        }
        func bulge(_ x: CGFloat) -> CGFloat {
            guard d > 0.3, a > 0.5 else { return 0 }
            let u = abs(x - mid) / a
            return u >= 1 ? 0 : d * profile(1 - u, round: r)
        }
        var xs: [CGFloat] = [b.minX, b.maxX]
        for i in 0 ... steps { xs.append(b.minX + b.width * (1 - cos(.pi * CGFloat(i) / CGFloat(steps))) / 2) }
        if d > 0.3 { for i in 0 ... steps { xs.append(mid - a + 2 * a * CGFloat(i) / CGFloat(steps)) } }
        xs = xs.map { min(b.maxX, max(b.minX, $0)) }.sorted()
        var edge: [CGFloat] = []
        for x in xs where edge.last.map({ x - $0 > 0.25 }) ?? true { edge.append(x) }

        var pts: [CGPoint] = []
        pts.reserveCapacity(edge.count + 20)
        // the top edge, left to right, with the droplet rising out of it
        for x in edge { pts.append(CGPoint(x: x, y: b.minY + inset(x) - bulge(x))) }
        // the bottom corners and edge, right to left
        func arc(_ x: CGFloat, _ y: CGFloat, _ from: CGFloat, _ to: CGFloat) {
            for i in 0 ... 8 {
                let t = from + (to - from) * CGFloat(i) / 8
                pts.append(CGPoint(x: x + R * cos(t), y: y + R * sin(t)))
            }
        }
        arc(b.maxX - R, b.maxY - R, 0, .pi / 2)
        arc(b.minX + R, b.maxY - R, .pi / 2, .pi)
        pts.append(pts[0])
        return pts
    }
}
