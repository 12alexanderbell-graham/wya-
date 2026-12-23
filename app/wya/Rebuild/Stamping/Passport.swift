import SwiftUI
import LinkPresentation

/// YOUR PASSPORT (rebuild, page 1: REBUILD/04-STAMPING-DESIGN.md). One object: it comes out of the tools circle, where
/// it is kept, when you touch a country, opens on the page where that country's stamp is (or will go), and stays open
/// while you touch the next country, and the next: the pages turn to each one. Stamping, lifting a stamp, the
/// wishlist's , the pages turning: all of it lives here, the view only draws it.
@MainActor
@Observable
final class Passport {
    static let shared = Passport()

    // MARK: what it is open on

    /// the country it is open on (the map's index), nil when it is put away
    private(set) var place: Int?
    /// that country's code, as the store files it, and its name as the map spells it
    private(set) var id = ""
    private(set) var name = ""
    /// the stamped countries, oldest first: the passport's pages. Kept in memory and in step with every change, so
    /// opening never waits on the store (the old card waited ~0.5 s before anything moved)
    private(set) var order: [String] = []

    // MARK: the flight out of the tools circle and back (one progress drives the arc, the size and the cover)

    /// 0 inside the tools circle, 1 open in its place
    var out: CGFloat = 0
    /// the cover: 0 shut over the page, 90 edge-on at the spine (it swings once the flight is past 55%)
    var cover: Double = 0
    /// on the screen: from the frame it starts out until it is back in the circle
    private(set) var shown = false
    private(set) var closing = false
    /// DETAILS JUST KEPT: the place whose Details capsule says Saved, black, for 2 s (10 Dec: nothing said Details
    /// was kept; the undo drop's France saved waits while the book is up,
    /// so as Details closed into the book nothing said it was kept)
    private(set) var savedKey: PlaceKey?
    @ObservationIgnored private var savedJob = 0
    func showSaved(_ key: PlaceKey) {
        savedJob += 1
        let job = savedJob
        savedKey = key
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, job == self.savedJob else { return }
            self.savedKey = nil
        }
    }
    var isOpen: Bool { (place != nil || browsing) && !closing }
    /// the screen it covers, name to its lower pair (null when away): the map leaves what lies under it out of what
    /// VoiceOver reads (the countries under the book were read and touched before its own buttons, Lesotho over
    /// Verify?, Algeria over Stamp, 18 Dec)
    @ObservationIgnored var covers: CGRect = .null
    /// where it flies from and back to: the tools circle's centre (set from the layout when it opens)
    private(set) var home: CGPoint = .zero

    // MARK: pages

    /// the page showing (0 is page 1)
    private(set) var page = 0
    /// a page turn in progress: the page it goes to and how far the leaf has turned (0 flat, 1 edge-on at the spine)
    var turnTo: Int?
    var turn: CGFloat = 0
    /// a turn the passport makes by itself (to a touched country's page, to a stamp's): when it began. Its leaf is drawn
    /// from the time since then (PassportLeaves' timeline), never from an animation that must wait for the leaf to be
    /// drawn first: every way of waiting raced SwiftUI's drawing and lost one turn in some (10 Dec 00:43, 01:08, 01:19)
    private(set) var turnBegan: Date?
    static let turnTime = 0.42
    /// how far the self-made turn is at `now`: a critically damped spring's way, settled at turnTime (Apple's smooth)
    func turnAt(_ now: Date) -> CGFloat? {
        guard let b = turnBegan else { return nil }
        let t = max(0, now.timeIntervalSince(b)), w = 2 * Double.pi / Self.turnTime
        return CGFloat(min(1, 1 - (1 + w * t) * exp(-w * t)))
    }

    // MARK: a stamp on its way

    /// the stamp moving between the Stamp button and its slot (nil when none is)
    private(set) var flying: String?
    /// 0 at the button's centre, 1 over its slot
    var travel: CGFloat = 0
    /// how high it is over the paper: 1 held up (its shadow wide), 0 on the paper
    var height: CGFloat = 0
    /// the page giving under the press: 0 at rest, 1 pressed in (0.8%)
    var give: CGFloat = 0
    /// THE GLASS LIFTING OFF THE INK after the press: the glass it was carried in rises off the page and goes, the ink
    /// stays. 0 on the paper, 1 gone
    private(set) var liftingOff: String?
    var liftOff: CGFloat = 0
    @ObservationIgnored private var liftOffJob = 0
    /// the flight's direction: landing (true) or lifting off (false)
    private(set) var landing = true
    /// the name of the place whose stamp is in flight (the write's words, if another country is touched meanwhile)
    @ObservationIgnored private var flightName = ""

    // MARK: a wish: the stamp you will get

    /// the wished place's stamp, faint and blue, in the slot it would take (0 to 1)
    var ghost: CGFloat = 0
    /// whose it is (kept apart from the open place, so touching the next one takes it back from where it is)
    private(set) var ghostID = ""
    @ObservationIgnored private var ghostJob = 0

    // MARK: the order, in step with the store

    @ObservationIgnored private var listening: UUID?
    /// read once, then kept by every change (a stamp, an unstamp, an undo, an import)
    func prepare() {
        guard listening == nil else { return }
        listening = MarkStore.shared.listen { [weak self] change in
            // (a change with no keys: the store opened late, everything in it is new to the book)
            guard let self, change.changed.isEmpty || change.changed.keys.contains(where: { $0.kind == .country }) else { return }
            Task { await self.reread() }
        }
        // once the marks are read, never before: asked at launch the store could still be shut or empty, and the book
        // then stood blank, page 1 of 1, under a country that said Stamped, until the next stamp (23 Dec)
        MarkStore.shared.afterLoad { [weak self] in Task { await self?.reread() } }
    }
    /// the days shown from an open Details, not yet written (DetailsState.showDay)
    @ObservationIgnored private var shownDays: [String: String] = [:]
    func showDay(_ id: String, _ day: String) {
        guard read, order.contains(id) else { return }
        shownDays[id] = day
        guard StampArt.days[id] != day else { return }
        StampArt.days[id] = day
        withAnimation(Motion.reduce ? nil : .easeInOut(duration: 0.4)) { inked[id, default: 0] &+= 1 }
    }
    /// Details closed: the store's days again (the same ones, once its write has landed; nothing written, the old ones)
    func endShownDays() {
        guard !shownDays.isEmpty else { return }
        shownDays = [:]
        Task { await reread() }
    }
    private func reread() async {
        let before = StampArt.days
        let now = await MarkStore.shared.passportOrder()
        // (a day shown from an open Details stays shown over the store's until Details closes)
        for (k, v) in shownDays { StampArt.days[k] = v }
        // a stamp whose day changed (a visit's day picked in Details, 10 Dec 05:58: Turkey's stamp kept the day it was
        // stamped until the page was drawn again) is inked again with its new day, the old fading as the new comes
        let redated = order.filter { before[$0] != nil && StampArt.days[$0] != nil && before[$0] != StampArt.days[$0] }
        if read, !redated.isEmpty {
            withAnimation(Motion.reduce ? nil : .easeInOut(duration: 0.4)) { for id in redated { inked[id, default: 0] &+= 1 } }
        }
        // (a stamp landing or lifting keeps its own order until it is done: the slot it is going to stays its slot)
        guard flying == nil else { pendingOrder = now; return }
        let first = !read
        read = true
        setOrder(now)
        // (touched before the first read finished: the pages turn to where its stamp really is; only then, never
        // after a lift, whose next free slot can be a page on)
        if first, place != nil, shown, !closing, turnTo == nil, pageOf(id) != page { go(to: pageOf(id)) }
    }
    /// THE ORDER CHANGES. A stamp that comes with another one's write (a territory stamps its country with it: Mount
    /// Athos brings Greece, filmed 10 Dec 00:10, where Greece's stamp was just there) is pressed onto its page a beat
    /// after the one you stamped, and goes with it the same way when that one is lifted: nothing appears or leaves
    /// without being stamped or lifted.
    private func setOrder(_ now: [String]) {
        guard now != order else { return }
        let came = now.filter { !order.contains($0) && (!landed.contains($0) || held.contains($0)) }
        let went = order.filter { !now.contains($0) && $0 != flying }
        guard shown, !closing, !(came.isEmpty && went.isEmpty), !Motion.reduce else {
            order = now; settleHeld(now); return
        }
        let beat = 0.14 * Self.slow
        withAnimation(.smooth(duration: 0.3 * Self.slow).delay(beat)) { order = now; settleHeld(now) }
        if !came.isEmpty || !went.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + beat) { Feel.tap() }
        }
    }
    /// how many times each stamp has been inked again with a new day (its picture is drawn anew each time)
    private(set) var inked: [String: Int] = [:]
    @ObservationIgnored private var pendingOrder: [String]?
    @ObservationIgnored private var read = false

    /// stamps on the paper whose write is still on its way (a few frames): drawn where they landed meanwhile
    private(set) var landed: [String] = []
    /// THE BOOK AS IT LOOKS: the store's order and the stamps just landed after it
    var book: [String] {
        var b = order
        for x in landed + reserved where !b.contains(x) { b.append(x) }
        return b
    }
    /// the places one stamp's write will add, in the store's order (the same moment, so by key: Greece before Mount
    /// Athos), kept from the tap so the flight goes to the slot its stamp will keep (it jumped a slot, 10 Dec 00:10)
    @ObservationIgnored private var reserved: [String] = []
    /// in the book but not yet on the paper: a stamp coming with another one's write, pressed on when the write is made
    private(set) var held: Set<String> = []
    /// a held stamp is let onto the paper once the order has it; a lifted one is let go once the order has lost it
    private func settleHeld(_ now: [String]) {
        held = held.filter { !now.contains($0) && (landed.contains($0) || reserved.contains($0) || order.contains($0)) }
    }
    /// THE PLACES THIS STAMP WRITES: itself, and its country when it is a territory and the country isn't stamped yet
    /// (MarkStore.stamp's own rule, the setting's default )
    private func group(_ id: String) -> [String] {
        var g = [id]
        if MapSettingsStore.shared.value.territories != "separate", let c = Territories.sovereign[id.lowercased()],
           c != id.lowercased(), !MarkStore.shared.state(.country(c)).stamped, !order.contains(c) {
            g.append(c)
        }
        return g.sorted()
    }
    /// the page this country's stamp is on, or the page of the next free slot when it isn't stamped
    func pageOf(_ id: String) -> Int { (book.firstIndex(of: id) ?? book.count) / 6 }
    /// the slot (0...5 on its page) of this country's stamp, or the next free one
    func slotOf(_ id: String) -> Int { (book.firstIndex(of: id) ?? book.count) % 6 }
    var pages: Int { max(1, book.count / 6 + 1) }
    /// this country shows as stamped: in the store, landed, or on its way down (the button is lime from the tap)
    func shownStamped(_ id: String) -> Bool {
        if flying == id { return landing }
        return landed.contains(id) || MarkStore.shared.state(.country(id)).stamped
    }

    // MARK: touching countries

    @ObservationIgnored private weak var map: MapController?
    @ObservationIgnored private weak var water: Water?

    /// A COUNTRY TOUCHED on the map. Put away: it comes out of the tools circle on this country's page. Open on another
    /// country: the pages turn to this one, nothing closes (Apple Maps swaps its card in place, seen 9 Dec 23:53).
    /// Open on this country: it goes back into the circle.
    func touch(_ i: Int, map: MapController, water: Water) {
        guard let w = map.world, i < w.places.count else { return }
        self.map = map
        self.water = water
        prepare()
        let pl = w.places[i]
        if place == i, !closing { close(); return }
        // a stamp still on its way finishes now, its write made: never lost to the next touch
        finishFlight()
        early = nil
        ghostJob += 1
        // (the wish shown for the last place goes back into Wishlist; set to 0 at once it went in one frame)
        let hadWish = ghost > 0
        withAnimation(.smooth(duration: 0.2)) { ghost = 0 }
        let wasOpen = (place != nil || browsing) && !closing
        // Details or Verify up for another country: they go down as the passport moves on. A map touch can't do this
        // (the touch that puts the water down opens nothing), but search and the driver can, and left up they showed
        // Spain's details under a passport on Japan (filmed 10 Dec 01:55)
        // (done after the passport's own state is set, at the end: closing them moves the water, and the passport's view
        // was drawn between its place being set and its being shown, and the showing after it never drawn: a passport open on Spain that
        // could not be seen, on the first run after an install, filmed 10 Dec 05:04 and 05:12)
        let closeDetails = DetailsState.shared.key.map { $0.id != pl.id } ?? false
        let closeVerify = VerifyState.shared.key.map { $0.id != pl.id } ?? false
        defer {
            if closeDetails { DetailsState.shared.close(water: water) }
            if closeVerify { VerifyState.shared.close(water: water) }
        }
        place = i
        id = pl.id
        name = pl.n
        map.kept = i
        if wasOpen {
            // (looking through it, a country touched: the passport is on that country now, its buttons come out)
            browsing = false
            Feel.tick()
            let turning = pageOf(pl.id) != page || turnTo != nil
            go(to: pageOf(pl.id))
            showWish(after: max(turning ? Self.turnTime : 0, hadWish ? 0.22 : 0))
            return
        }
        browsing = false
        comeOut(page: pageOf(pl.id), from: CGPoint(x: water.layout.rightX, y: water.layout.headY))
    }

    /// THE PASSPORT ON THIS COUNTRY, from a route that is not a touch on the map (a search pick, the Stamped list,
    /// Antarctica's own map): as a touch, but never the second touch that puts it away. Those routes still opened the
    /// old stamping card (filmed 10 Dec 04:28: Peru picked in search came up in the old card, its name plain, Details
    /// and Verify? greyed under an unstamped country)
    func show(_ i: Int, map: MapController, water: Water) {
        if place == i, !closing { return }
        // its Provinces read now, as the old card did (StampCard): opened later, Details had them from its first frame;
        // read only on opening, they came late and pushed every row under them down (lost in the rebuild, 10 Dec)
        if let w = map.world, i < w.places.count { DetailsRegions.prefetch(w.places[i].id.lowercased()) }
        touch(i, map: map, water: water)
    }

    /// OUT OF THE TOOLS CIRCLE (it is not stored in the country): shut, cover up, on one arc, opening
    /// on this page
    private func comeOut(page p: Int, from: CGPoint) {
        // still on its way home (a country touched just after the sea): it turns round where it is. Put back in the
        // circle, it jumped there in one frame and set off again (150 points in 16 ms, filmed 10 Dec 01:27)
        let turnRound = closing && shown
        closing = false
        home = from
        still {
            page = p
            turnTo = nil; turn = 0; turnBegan = nil
            if !turnRound { out = 0; cover = 0 }
            shown = true
        }
        // the water above its rest (50%, full): it goes down to 25% as the passport comes out, the way Apple Maps' sheet
        // gives way to a place's card; left up, the passport came out under it and was hidden (filmed 10 Dec 01:27)
        // (after the passport is shown: see touch)
        if let water, water.stop == .half || water.stop == .full, !water.settings { water.go(.quarter) }
        Feel.tap()
        let job = openJob &+ 1
        openJob = job
        // REDUCE MOTION: no flight and no swing; open where it stands, faded in
        if Motion.reduce {
            still { cover = 90 }
            opened = true
        } else {
            opened = false
        }
        // the flight starts once the book is drawn in the circle: from its own appearing (PassportView's onAppear).
        // Started on the next runloop, a touch from the map got there first some of the time, and the book was drawn
        // already in the middle with no flight at all (filmed 10 Dec 00:06 and again 01:45, the turns' race). Turning
        // round it is drawn already: it goes now.
        if turnRound { flyOut(job) } else {
            pendingFlight = job
            // (if its appearing were ever missed, a tenth of a second is long past a drawn frame)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.appeared() }
        }
    }

    /// THE BOOK IS DRAWN (PassportView's content appeared): its flight out begins
    @ObservationIgnored private var pendingFlight: Int?
    func appeared() {
        guard let job = pendingFlight else { return }
        pendingFlight = nil
        guard openJob == job, !closing else { return }
        flyOut(job)
    }

    private func flyOut(_ job: Int) {
        if Motion.reduce {
            withAnimation(Motion.tight) { out = 1 }
            return
        }
        withAnimation(.smooth(duration: 0.46 * Self.slow)) { out = 1 }
        // the cover swings open about the spine once the flight is past half (0.55 of 0.46 s); when it is open, the
        // name and the buttons come out of the page's glass
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * Self.slow) { [weak self] in
            guard let self, self.openJob == job, !self.closing else { return }
            withAnimation(.smooth(duration: 0.34 * Self.slow)) { self.cover = 90 } completion: { [weak self] in
                guard let self, self.openJob == job, !self.closing else { return }
                self.opened = true
                if self.early == nil { self.showWish(after: 0) }
                // (Stamp or Wishlist tapped while it was still coming out: done now it is out)
                if let e = self.early {
                    self.early = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18 * Self.slow) { [weak self] in
                        guard let self, self.openJob == job, !self.closing else { return }
                        switch e {
                        case .stamp: if !self.shownStamped(self.id) { self.stamp() }
                        case .wish: self.wish()
                        }
                    }
                }
            }
        }
    }
    // MARK: looking through it

    /// open with no country: from the tools' , a list's or a page's , Siri. The book
    /// alone; a stamp's tap shows its place, its hold Apple's menu; a country touched makes it that country's passport
    private(set) var browsing = false
    /// when it last went away (the touch that put it away opens nothing under it: one press, one job)
    @ObservationIgnored private(set) var closedAt: CFTimeInterval = 0
    /// the page it was left on when looked through, kept on this phone (the old book's)
    private static let keptPage = "passportPage"

    /// the map and the water it opens over (kept from launch, so the tools and Siri can open it before any touch)
    func attach(map: MapController, water: Water) {
        self.map = map
        self.water = water
        prepare()
    }

    /// YOUR PASSPORT, LOOKED THROUGH: out of the passport tool when the tools are out (out of the circle otherwise),
    /// on the page you left it on, or on `showing`'s stamp's page. Open already: turned to that stamp's page.
    /// times the Map was asked for before this opening (never asked for without end)
    @ObservationIgnored private var tabAsks = 0
    func open(showing sid: String? = nil) {
        guard let water else { return }
        // (the book is the Map's: asked for under Lists or the Profile, Siri's "Open my passport", the Map comes up
        // first and the book opens on it, as the Lists' Passport tile does; it opened unseen behind them, 17 Dec critic)
        if TabNow.value != 0, tabAsks < 3 {
            tabAsks += 1
            TabNow.choose(0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.open(showing: sid) }
            return
        }
        tabAsks = 0
        prepare()
        let target = sid.map { pageOf($0) }
        if shown, !closing {
            // (open as another country's card, it becomes the book looked through before it turns, as it opens: it
            // turned to the other stamp's page under the first country's name, Stamp | Wishlist and Details still that
            // country's, 18 Dec critic)
            if let sid, place != nil, id.lowercased() != sid.lowercased() {
                place = nil; id = ""; name = ""; browsing = true; map?.kept = nil
            }
            if let target { go(to: target) }
            return
        }
        finishFlight()
        early = nil
        ghostJob += 1
        ghost = 0
        place = nil
        id = ""
        name = ""
        browsing = true
        map?.kept = nil
        let kept = UserDefaults.standard.integer(forKey: Self.keptPage)
        comeOut(page: max(0, min(target ?? kept, pages - 1)), from: toolPoint(water))
    }
    func toggle() { shown && !closing ? close() : open() }
    /// where the passport tool is: in the head's row when the tools are out (the old book's), the circle otherwise
    private func toolPoint(_ water: Water) -> CGPoint {
        let L = water.layout
        if water.head?.toolsOpen == true {
            let spacing = (L.rightX - L.W / 2) / 4
            return CGPoint(x: L.rightX - 3 * spacing, y: L.headY)
        }
        return CGPoint(x: L.rightX, y: L.headY)
    }

    // MARK: a stamp on the page (the old book's, kept: 17 Sep, 4.3.3)

    /// a place's name as the map spells it
    func placeName(_ sid: String) -> String {
        let n = map?.world?.places.first { $0.id == sid }?.n ?? PlacePageState.countryName(sid)
        return n.isEmpty ? sid.uppercased() : n
    }

    /// A STAMP TAPPED: the passport goes back into its place, then the map shows the stamp's place (Antarctica: its map)
    func showOnMap(_ sid: String) {
        guard let map, let water, let i = map.world?.places.firstIndex(where: { $0.id == sid }) else { Feel.refuse(); return }
        Feel.tap()
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            if sid == "aq" { map.show(continent: "Antarctica") } else { map.show(place: i, sheetTop: water.layout.top(.quarter)) }
        }
    }

    /// A STAMP HELD: Apple's menu, its place's name over Open its page · Details · Verify · Unstamp (red). Details and
    /// Verify rise in the water once the passport is back in its place; its page grows out of the stamp, the passport
    /// open under it
    func menu(for sid: String) -> [StampMenuItem] {
        let key = PlaceKey.country(sid)
        let place = map?.world?.places.firstIndex { $0.id == sid }
        let name = placeName(sid)
        return [
            StampMenuItem(title: "Open page") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    let mid = CGPoint(x: (self?.map?.view.width ?? 0) / 2, y: (self?.map?.view.height ?? 0) / 2)
                    PlacePageState.shared.open(key, name: name, country: sid,
                                               from: PassportPage.frames[sid] ?? CGRect(x: mid.x - 22, y: mid.y - 22, width: 44, height: 44))
                }
            },
            StampMenuItem(title: "Details") { [weak self] in
                guard let self, let water = self.water else { return }
                // (Apple's menu runs a row as it starts to fade: the cover shut under the fade and was seen for its last
                // two frames only, filmed 10 Dec 03:00; the passport goes away once the menu has gone)
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.menuGone) { [weak self] in
                    self?.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { DetailsState.shared.open(key, name: name, water: water) }
                }
            },
            StampMenuItem(title: "Verify") { [weak self] in
                guard let self, let water = self.water, let place else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.menuGone) { [weak self] in
                    self?.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { VerifyState.shared.open(key, name: name, place: place, water: water) }
                }
            },
            // (10 Dec: Share and the Stamped list had no way in a person could reach since the rebuild)
            // SHARE SENDS THE STAMP (10 Dec 11:50: it sent the word France and a wya:// link only the app opens, under a
            // blank icon): the stamp as it is in the book, on its page's white, its place's name as the title
            StampMenuItem(title: "Share") {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.menuGone) {
                    let items: [Any] = StampArt.image(sid).map { [StampShare(Self.onPaper($0), name: name)] } ?? [name]
                    let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
                    let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                    var top = root
                    while let next = top?.presentedViewController { top = next }
                    top?.present(vc, animated: true)
                }
            },
            // (once the menu is gone, as the others: taken off under it, the menu's lifted stamp had nothing to go back
            // to and slid off to the page's corner while the stamp itself was already half gone, film pp-unst3)
            StampMenuItem(title: "Unstamp", destructive: true) {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.menuGone) {
                    Feel.lift()
                    Task { await MarkStore.shared.unstamp(key, name: name) }
                }
            },
        ]
    }

    /// a stamp on its page's white, a quarter of its long side round it, at the art's own 3x
    static func onPaper(_ art: UIImage) -> UIImage {
        let pad = max(art.size.width, art.size.height) / 4
        let size = CGSize(width: art.size.width + pad * 2, height: art.size.height + pad * 2)
        let f = UIGraphicsImageRendererFormat(); f.scale = art.scale; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in
            UIColor.white.setFill(); UIRectFill(CGRect(origin: .zero, size: size))
            art.draw(in: CGRect(x: pad, y: pad, width: art.size.width, height: art.size.height))
        }
    }

    /// how long Apple's menu takes to go after a row is chosen (its fade, measured at 60 fps: 0.1 to 0.2 s)
    static let menuGone = 0.25
    /// a hold menu's choice that takes away or moves the thing it was opened on, done once the menu has gone: done at
    /// once, the menu's lifted plate went back to an empty place for three frames (filmed 18 Dec, a plan's thing)
    static func afterMenu(_ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + menuGone, execute: f) }

    enum Early { case stamp, wish }
    /// a button tapped while it was still coming out of the page
    @ObservationIgnored var early: Early?
    /// the cover is open and the controls may come out of the page
    private(set) var opened = false
    @ObservationIgnored private var openJob = 0

    /// BACK INTO THE TOOLS CIRCLE: the cover shuts, then the passport flies home on the arc it came out on.
    /// `instant`: gone this frame (a tab change moves nothing)
    func close(instant: Bool = false) {
        guard place != nil || browsing, !closing else { return }
        closedAt = CACurrentMediaTime()
        if browsing { UserDefaults.standard.set(turnTo ?? page, forKey: Self.keptPage) }
        // back into the passport tool when the tools are out, the circle when they are not (they may have opened or
        // closed while it was out)
        if let water { home = toolPoint(water) }
        finishFlight()
        ghostJob += 1
        openJob &+= 1
        map?.kept = nil
        if instant {
            still { reset() }
            return
        }
        closing = true
        opened = false
        let job = openJob
        // (Reduce Motion: faded out where it stands, its cover left open)
        if Motion.reduce {
            withAnimation(Motion.tight) { out = 0; ghost = 0 } completion: { [weak self] in
                guard let self, self.openJob == job else { return }
                self.reset()
            }
            return
        }
        // (a wish's stamp stays on its page under the closing cover: going back into Wishlist, it crossed the page as
        // the cover came down over it)
        withAnimation(.smooth(duration: 0.24)) { cover = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + (Motion.reduce ? 0 : 0.12)) { [weak self] in
            guard let self, self.openJob == job else { return }
            withAnimation(Motion.reduce ? Motion.tight : .smooth(duration: 0.38)) { self.out = 0 } completion: { [weak self] in
                guard let self, self.openJob == job else { return }
                self.reset()
            }
        }
    }
    /// A CHANGE WITH NO ANIMATION, MADE PLAINLY (10 Dec 05:20): these were withTransaction(disablesAnimations), and a
    /// change of the passport's state inside an explicit transaction made SwiftUI draw the passport there and then,
    /// inside the change, from the values before it: the passport's view lost its watch on the passport, and a passport
    /// open on Spain was never drawn (the stack: comeOut, Registrar.willSet, PassportOverMap.body). None of these is
    /// made inside an animation, so a plain change is already unanimated.
    @inline(__always) private func still(_ change: () -> Void) { change() }

    private func reset() {
        place = nil; closing = false; shown = false; landed = []; opened = false; reserved = []; held = []; early = nil
        browsing = false
        out = 0; cover = 0; ghost = 0; turnTo = nil; turn = 0; turnBegan = nil; lean = 0; dragTo = nil; dragging = false
        flying = nil; travel = 0; height = 0; give = 0; liftingOff = nil; liftOff = 0
    }

    // MARK: turning pages

    /// turn to a page: one leaf turn however far it is (the leaves between ride with it as one)
    func go(to p: Int) {
        let to = max(0, min(p, pages - 1))
        // a turn already going: it lands where it was going first, then this one starts from there
        if let t = turnTo { still { page = t; turnTo = nil; turn = 0; turnBegan = nil } }
        guard to != page else { return }
        // (Reduce Motion: no leaf turning; the page is there)
        if Motion.reduce { page = to; return }
        let began = Date()
        still { turnTo = to; turn = 0; turnBegan = began }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.turnTime) { [weak self] in
            guard let self, self.turnBegan == began else { return }
            still { self.page = to; self.turnTo = nil; self.turn = 0; self.turnBegan = nil }
        }
    }

    // MARK: browsing by hand (04-STAMPING-DESIGN §3.8)

    /// where the drag on the page goes: the next or the earlier page, this page (the last: it only leans, rubber),
    /// the cover (-1, back from page 1: 5 Sep), or nowhere (a drag that went up or down first is the map's way)
    @ObservationIgnored private var dragTo: Int?
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var dragNone = false
    /// the notch at the last page already felt in this drag
    @ObservationIgnored private var notched = false
    /// the page leaning up off the book under the finger where there is no page past it (degrees; never dead)
    var lean: Double = 0
    private var canBrowse: Bool { (place != nil || browsing) && !closing && opened && flying == nil }
    /// a leaf goes all the way over in the page's width under the finger
    private static func reach(_ w: CGFloat) -> CGFloat { w }
    /// how far over the leaf is for how far the finger has gone (0...1 of the width): its free edge stays under the
    /// finger (forward the edge is at cos of the angle, back it comes down at sin of it)
    private static func follow(_ x: CGFloat, back: Bool) -> CGFloat {
        let u = Double(Flow.clamp01(x))
        return CGFloat((back ? asin(u) : acos(1 - u)) / (.pi / 2))
    }

    /// the finger on the page: the leaf turns about the spine exactly as far as the finger has gone
    func browse(_ d: CGSize, width w: CGFloat) {
        guard canBrowse else { return }
        if !dragging {
            dragging = true
            dragTo = nil
            dragNone = false
            notched = false
            // a turn still going lands where it was going: the finger takes the page from there
            if let t = turnTo {
                still { page = t; turnTo = nil; turn = 0; turnBegan = nil }
            }
        }
        if dragTo == nil, !dragNone, abs(d.width) > 2 || abs(d.height) > 2 {
            if abs(d.height) > abs(d.width) { dragNone = true; return }
            if d.width < 0 { dragTo = page < pages - 1 ? page + 1 : page } else { dragTo = page > 0 ? page - 1 : -1 }
        }
        guard let to = dragTo, !Motion.reduce else { return }
        let back = to < page
        let k = Flow.clamp01((back ? d.width : -d.width) / Self.reach(w))
        still {
            // THE LAST PAGE DOES NOT LIFT (it could be lifted to show a page behind it): it leaned up to 22 degrees and the glass under it read as one more page. A passport's last page has
            // only its back cover behind it: it stays down, and the finger feels the end once, a notch
            if to == page { if k > 0.08, !notched { notched = true; Feel.notch() } }
            else if to == -1 { cover = 90 * Double(1 - k) }
            else { turnTo = to; turn = Self.follow(k, back: back) }
        }
    }

    /// the finger off: past half (where it was going, a flick included) it turns over and lands, felt; short of it, the
    /// leaf lies back down where it was. The spring takes the finger's speed, so it never stops and starts again.
    func browseEnd(_ d: CGSize, predicted: CGSize, velocity: CGSize, width w: CGFloat) {
        guard dragging else { return }
        dragging = false
        guard let to = dragTo else { return }
        dragTo = nil
        let back = to < page
        let reach = Self.reach(w)
        let k = Flow.clamp01((back ? d.width : -d.width) / reach)
        let going = (back ? predicted.width : -predicted.width) / reach
        let speed = (back ? velocity.width : -velocity.width) / reach
        let over = going > 0.5 && canBrowse
        if Motion.reduce {
            if over { if to == -1 { close() } else if to != page { page = to; Feel.tick() } }
            return
        }
        if to == page { return }
        if to == -1 {
            if over { close() } else { withAnimation(.smooth(duration: 0.3)) { cover = 90 } }
            return
        }
        guard canBrowse else {
            still { turnTo = nil; turn = 0 }
            return
        }
        let target: CGFloat = over ? 1 : 0
        // (the spring's start speed is measured against what is left to go)
        let left = target - Self.follow(k, back: back)
        let v = abs(left) > 0.01 ? Double(speed / left) : 0
        withAnimation(.interpolatingSpring(duration: 0.34, bounce: 0, initialVelocity: max(-12, min(12, v)))) { turn = target } completion: { [weak self] in
            guard let self, self.turnTo == to, !self.dragging else { return }
            still {
                if over { self.page = to }
                self.turnTo = nil; self.turn = 0
            }
            if over { Feel.tick() }
        }
    }

    // MARK: the stamp

    /// STAMP: the button goes lime at once (its own state); the stamp leaves the button, rises on an arc to above its
    /// slot, and presses. On the frame it meets the paper: the heavy haptic, the write (so the map fills and the count
    /// rolls on contact, not on the tap) and the page giving under it.
    func stamp() {
        // (Stamp tapped while its stamp is going back into the button: it turns round again where it is and comes down)
        if let f = flying, f == id, f == turnedBack, !landing, let i = place, !closing, !Motion.reduce { turnDown(f, place: i); return }
        guard let i = place, !closing, flying == nil else { Feel.refuse(); return }
        let key = PlaceKey.country(id), name = self.name, id = self.id
        flightName = name
        let g = group(id)
        reserved = g
        // its page: turned to first if the pages were elsewhere, and the stamp waits for the leaf to be mostly over (it
        // pressed by the spine while the leaf was still over that slot and was cut by it for three frames, 10 Dec 00:47)
        let turning = pageOf(id) != page || turnTo != nil
        if turning { go(to: pageOf(id)) }
        landing = true
        flying = id
        travel = 0
        height = 1
        // (Reduce Motion: no flight; the stamp is on its page at once, felt and written)
        if Motion.reduce { travel = 1; height = 0; contact(key, name: name, place: i); return }
        let slow = Self.slow
        // (two frames at least: the flying stamp is put on screen at its start first, then sent; started on the next
        // turn of the run loop it could be drawn first already at its end and never fly, 10 Dec film 124)
        DispatchQueue.main.asyncAfter(deadline: .now() + (turning ? 0.2 : 0.034)) { [weak self] in
            guard let self, self.flying == id, self.landing else { return }
            withAnimation(.smooth(duration: 0.30 * slow)) { self.travel = 1 } completion: { [weak self] in
                guard let self, self.flying == id, self.landing else { return }
                // the press: accelerating into the paper (it is pushed down, it meets the page at its fastest)
                withAnimation(.easeIn(duration: 0.09 * slow)) { self.height = 0 } completion: { [weak self] in
                    guard let self, self.flying == id, self.landing else { return }
                    self.contact(key, name: name, place: i)
                }
            }
        }
    }
    private func contact(_ key: PlaceKey, name: String, place i: Int) {
        Feel.stamp()
        // on the paper now: drawn in its slot by the page, no longer by the flight (and its country, if it brings one,
        // kept its slot, held off the paper until the write is made and it is pressed on)
        let g = reserved.isEmpty ? [key.id] : reserved
        reserved = []
        for x in g where !landed.contains(x) { landed.append(x) }
        held.formUnion(g.filter { $0 != key.id })
        flying = nil
        // the glass it came in lifts off the ink: up a little (8%), thinning to nothing, quickest at the start as a hand
        // lifting a stamp
        liftOffJob += 1
        let job = liftOffJob
        // (Reduce Motion: no flight, so no glass to lift)
        // (on screen at its start in the frame the flight's glass goes, then lifted two frames later: put on and sent in
        // one instant it was first drawn near its end, so the glass blinked off for two frames at the contact, came
        // back, and thinned in a third of its time, 10 Dec film 130)
        if !Motion.reduce {
            liftingOff = key.id; liftOff = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.034) { [weak self] in
                guard let self, self.liftOffJob == job else { return }
                withAnimation(.easeOut(duration: 0.26 * Self.slow)) { self.liftOff = 1 } completion: { [weak self] in
                    guard let self, self.liftOffJob == job else { return }
                    self.liftingOff = nil; self.liftOff = 0
                }
            }
        }
        // (wished a moment ago: its outline was still on the slot and stayed round the ink for up to
        // 2.9 s; the ink takes its place on the frame it meets the paper)
        if ghost > 0 {
            ghostJob += 1
            // (the ink takes its place on the frame it lands; it flies, so animated to 0 it would have gone back to
            // the button under the ink)
            ghost = 0
        }
        // the page gives under the press and comes back
        withAnimation(.smooth(duration: 0.07)) { give = 1 } completion: { [weak self] in
            withAnimation(.smooth(duration: 0.22)) { self?.give = 0 }
        }
        // THE MAP FILLS ON THIS FRAME (the page and the map are one act, 01-STAMPING-PREP idea 2): it waited for the
        // store's write and filled 0.3 s after the stamp met the paper (filmed 10 Dec 02:20). The write confirms it;
        // refused, the map is put back as the store has it
        showOnMap(g, stamped: true)
        let id = key.id
        Task {
            await MarkStore.shared.stamp(key, name: name)
            if !MarkStore.shared.state(key).stamped { putMapBack(g) }
            let now = await MarkStore.shared.passportOrder()
            setOrder(now)
            landed.removeAll { g.contains($0) }
            // (a write refused: nothing held stays held)
            held.subtract(g)
            _ = id
        }
    }

    /// STAMPED tapped: the same act backwards. The stamp leaves the paper (the light haptic and the write on that frame:
    /// the map empties as it lifts), rises, and flies back into the button, smaller as it goes in.
    func lift() {
        // (Stamped tapped while its stamp is still on the way down: it turns round where it is and goes back into the
        // button, nothing written. Refused there, the tap did nothing you could see, the stamp landing under it, film 252)
        if let f = flying, f == id, landing, !Motion.reduce { turnBack(f); return }
        guard place != nil, !closing, flying == nil else { Feel.refuse(); return }
        let key = PlaceKey.country(id), name = self.name, id = self.id
        guard book.contains(id) else { return }
        if pageOf(id) != page || turnTo != nil { go(to: pageOf(id)) }
        landing = false
        flying = id
        travel = 1
        height = 0
        Feel.lift()
        // (the map empties on the frame it leaves the paper, not when the write is back; refused, it is put back)
        showOnMap([id], stamped: false)
        Task {
            await MarkStore.shared.unstamp(key, name: name)
            if MarkStore.shared.state(key).stamped { putMapBack([id]) }
        }
        // (Reduce Motion: off the page at once, no flight back into the button)
        if Motion.reduce {
            if order.contains(id) { held.insert(id) }
            flying = nil; travel = 0; height = 1
            if let o = pendingOrder { pendingOrder = nil; setOrder(o) }
            return
        }
        let slow = Self.slow
        // (two frames: the stamp is put on screen on its slot first, as the way in starts at the button, film 124)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.034) { [weak self] in
            guard let self, self.flying == id, !self.landing else { return }
            withAnimation(.easeOut(duration: 0.12 * slow)) { self.height = 1 } completion: { [weak self] in
                guard let self, self.flying == id, !self.landing else { return }
                // THE WAY IN, RUN BACKWARDS (an undo is the same act backwards): the way in leaves the button at its
                // fastest and slows into the slot (measured per frame, it is timingCurve(0.25, 0.20, 0.15, 0.95) over
                // 0.32 s); this is its time reverse, slow off the slot, fastest into the button. On the same .smooth
                // as the way in, it crossed the page in three frames and then crept into the button as a dot for 0.2 s
                withAnimation(.timingCurve(0.85, 0.05, 0.75, 0.80, duration: 0.32 * slow)) { self.travel = 0 } completion: { [weak self] in
                    guard let self, self.flying == id else { return }
                    // (back in the button, it stays off the paper until the order has lost it: it showed in its slot
                    // again for 0.2 s before going, filmed 10 Dec 00:14)
                    if self.order.contains(id) { self.held.insert(id) }
                    self.flying = nil
                    if let o = self.pendingOrder { self.pendingOrder = nil; self.setOrder(o) }
                    else { Task { await self.reread() } }
                }
            }
        }
    }

    /// the map's colour for these countries now, ahead of the store's write (which then finds them already so)
    private func showOnMap(_ ids: [String], stamped on: Bool) {
        guard let map, let w = map.world else { return }
        var s = map.stamped, wi = map.wished
        for x in ids {
            guard let i = w.placeIndex[x] else { continue }
            if on { s.insert(i); wi.remove(i) } else { s.remove(i) }
        }
        if s != map.stamped { map.stamped = s }
        if wi != map.wished { map.wished = wi }
    }
    /// A STAMP TURNED ROUND IN FLIGHT: the button is Stamp again on this frame (the fill rule), and the stamp goes back
    /// along its arc into it from where it is. Its write was never made:
    /// that is made on the contact
    @ObservationIgnored private var backJob = 0
    /// the stamp going back after a turn round (only then, not a lift's: a lift's write is already made)
    @ObservationIgnored private var turnedBack: String?
    private func turnBack(_ id: String) {
        landing = false
        reserved = []
        turnedBack = id
        Feel.lift()
        backJob &+= 1
        let job = backJob, slow = Self.slow
        withAnimation(.smooth(duration: 0.12 * slow)) { height = 1 }
        // (a spring, as the flight is: a spring takes over the running one's speed, so the stamp slows, turns and goes
        // back; a timing curve is added on top of it, and the stamp went on falling to the page under Stamp, film 253)
        withAnimation(.smooth(duration: 0.30 * slow)) { travel = 0 } completion: { [weak self] in
            guard let self, self.backJob == job, self.flying == id, !self.landing else { return }
            self.flying = nil
            self.turnedBack = nil
            if let o = self.pendingOrder { self.pendingOrder = nil; self.setOrder(o) }
        }
    }

    private func turnDown(_ id: String, place i: Int) {
        let key = PlaceKey.country(id), name = self.name
        flightName = name
        reserved = group(id)
        landing = true
        turnedBack = nil
        backJob &+= 1
        let slow = Self.slow
        withAnimation(.smooth(duration: 0.30 * slow)) { travel = 1 } completion: { [weak self] in
            guard let self, self.flying == id, self.landing else { return }
            withAnimation(.easeIn(duration: 0.09 * slow)) { self.height = 0 } completion: { [weak self] in
                guard let self, self.flying == id, self.landing else { return }
                self.contact(key, name: name, place: i)
            }
        }
    }

    /// a write refused: the map shows what the store holds for them
    private func putMapBack(_ ids: [String]) {
        guard let map, let w = map.world else { return }
        var s = map.stamped, wi = map.wished
        for x in ids {
            guard let i = w.placeIndex[x] else { continue }
            let st = MarkStore.shared.state(.country(x))
            if st.stamped { s.insert(i) } else { s.remove(i) }
            if st.wished && !st.stamped { wi.insert(i) } else { wi.remove(i) }
        }
        if s != map.stamped { map.stamped = s }
        if wi != map.wished { map.wished = wi }
    }

    /// a stamp still moving when something else wants the passport: it is where it was going now, its write made
    private func finishFlight() {
        guard let f = flying else { return }
        if landing {
            // (the contact it was on its way to, made now: felt, written, drawn in its slot)
            still { travel = 1; height = 0 }
            contact(.country(f), name: flightName, place: place ?? 0)
            return
        } else {
            still { travel = 0; height = 1 }
            if order.contains(f) { held.insert(f) }
            flying = nil
            if let o = pendingOrder { pendingOrder = nil; setOrder(o) }
            return
        }
    }

    // MARK: the wishlist

    /// WISHLIST: blue at once; the stamp this place will put there comes into its slot, faint and blue, and stays while
    /// the place is open. A stamped place refuses (29 Oct: you can't wish for a place you've been).
    func wish() {
        guard place != nil, !closing else { return }
        let key = PlaceKey.country(id), name = self.name
        let s = MarkStore.shared.state(key)
        if shownStamped(id) { Feel.refuse(); refused &+= 1; return }
        if s.wished {
            Feel.lift()
            ghostJob += 1
            withAnimation(.smooth(duration: 0.3)) { ghost = 0 }
            Task { await MarkStore.shared.unwish(key, name: name) }
            return
        }
        Feel.tap()
        Task { await MarkStore.shared.wish(key, name: name) }
        let turning = pageOf(id) != page || turnTo != nil
        if turning { go(to: pageOf(id)) }
        ghostJob += 1
        let job = ghostJob
        ghost = 0
        ghostID = id
        // its page first: the outline is drawn on the page once the leaf has landed (hidden while the leaf turned, it
        // came in already half drawn)
        let start = turning && !Motion.reduce ? Self.turnTime : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + start) { [weak self] in
            guard let self, self.ghostJob == job else { return }
            withAnimation(.smooth(duration: 0.5)) { self.ghost = 1 }
        }
    }

    /// A WISHED PLACE SHOWS WHERE ITS STAMP WILL GO for as long as it is the one open (10 Dec 12:10: it showed only for
    /// 2.4 s after Wishlist was pressed, and a wish opened again later was an empty slot, nothing of the wish on the
    /// page: 01-PREP's job 2, wanting to go there, is answered by where its stamp would go). Comes in once its page lies
    /// still; goes when the wish is taken back, the place is stamped, or another place is touched.
    private func showWish(after d: Double) {
        guard place != nil, !id.isEmpty else { return }
        let key = PlaceKey.country(id)
        guard MarkStore.shared.state(key).wished, !shownStamped(id) else { return }
        ghostJob += 1
        let job = ghostJob, sid = id
        DispatchQueue.main.asyncAfter(deadline: .now() + (Motion.reduce ? 0 : d)) { [weak self] in
            guard let self, self.ghostJob == job, !self.closing, self.id == sid else { return }
            self.ghostID = sid
            withAnimation(.smooth(duration: 0.5)) { self.ghost = 1 }
        }
    }
    /// counts refusals (the Wishlist button shakes once for each)
    private(set) var refused = 0

    /// the simulator's slow motion for frame checks (1 = real speed)
    static var slow: Double = 1
}

/// the stamp handed to the share sheet: the picture, and its place's name and picture over the sheet (a bare picture
/// is titled "Image" there)
final class StampShare: NSObject, UIActivityItemSource {
    let image: UIImage, name: String
    init(_ image: UIImage, name: String) { self.image = image; self.name = name }
    func activityViewControllerPlaceholderItem(_ c: UIActivityViewController) -> Any { image }
    func activityViewController(_ c: UIActivityViewController, itemForActivityType t: UIActivity.ActivityType?) -> Any? { image }
    func activityViewController(_ c: UIActivityViewController, subjectForActivityType t: UIActivity.ActivityType?) -> String { name }
    func activityViewControllerLinkMetadata(_ c: UIActivityViewController) -> LPLinkMetadata? {
        let m = LPLinkMetadata()
        m.title = name
        m.imageProvider = NSItemProvider(object: image)
        return m
    }
}
