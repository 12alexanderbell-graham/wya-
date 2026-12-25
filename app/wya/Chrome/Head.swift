import SwiftUI
import CoreLocation

/// The head's state: the mode, search, the plus's tools, and how far the top pull has come.
@MainActor
@Observable
final class HeadState {
    enum Mode: Int, CaseIterable {
        case countries, regions, places, pins
        var name: String { ["Countries", "Regions", "Places", "Pins"][rawValue] }
        var key: String { ["map-countries", "map-regions", "map-places", "map-pins"][rawValue] }
    }
    var mode: Mode = .countries { didSet { UndoTab.pins = mode == .pins } }
    var searching = false {
        // any other close (a result, the ×, a mode's change) forgets the map close's text: it is that close's only
        didSet { if oldValue, !searching, !closingFromMap { mapClosedSearchAt = 0 } }
    }
    @ObservationIgnored private var closingFromMap = false
    /// the mode search was closed from the map in (the text comes back only in that mode)
    @ObservationIgnored var mapClosedMode: Mode?
    var query = ""
    /// the keyboard's Search key pressed: the results run their first row
    var submitAsked = 0
    /// search closed by a touch on the map (1.10): the typed text comes back if search opens again within 10 s, and that
    /// touch opens nothing else
    @ObservationIgnored var mapClosedSearchAt: CFTimeInterval = 0
    /// a touch on the map with search open closes search only, keeping what was typed for 10 s
    func closeSearchFromMap() {
        guard searching else { return }
        Feel.tap()
        mapClosedSearchAt = CACurrentMediaTime()
        mapClosedMode = mode
        closingFromMap = true
        searching = false
        closingFromMap = false
    }
    var toolsOpen = false
    /// Regions' selection menu is up: search filters its rows (no results box), and quick stamping can't be used (6.3)
    var filtersMenu = false
    var quickStamp = false
    /// the water (a search result's hold menu is the country's, which acts on it)
    @ObservationIgnored weak var water: Water?
    var history = false
    /// the top pull, in points of finger travel (0 at rest): it brings the AI out of the dot (TopPull)
    var pull: CGFloat = 0
    /// where the top pull rests: 0 the head, 1 the AI out
    var pullStop: Int = 0
    /// the dot is held still (it is becoming the gear), and settings are open (the gear rolls in the head's middle)
    var dotHeld = false
    var settingsOpen = false
    /// how far the dot is the gear (0 the dot, 1 the gear); animated, or set by the finger when a pull starts from it
    var gear: CGFloat = 0
    /// the first-time hint of turning the dot: how far the wheel is shown turned toward the next mode (0 at rest)
    var turnHint: CGFloat = 0
    /// the gear's own turn while it rests (degrees), and when settings last opened (it rolls on from there)
    var gearRoll: Double = 0
    var settingsSince = Date()
    /// this pull started from the gear: its first part turns the gear back into the dot, the rest brings the AI out
    var pullFromGear = false

    /// the gear's turn at a moment: rolling one turn in 6 s while settings are open (BUILD-BOOK 5), still otherwise
    func roll(at d: Date) -> Double {
        settingsOpen ? gearRoll + d.timeIntervalSince(settingsSince) * 60 : gearRoll
    }
    /// SETTINGS CLOSE, from wherever: the gear keeps the turn it had (an eighth of a turn looks the same, so it is
    /// kept under 45 degrees) and goes back into the dot, unless a pull is taking it
    func closeSettings(animated: Bool = true) {
        guard settingsOpen else { return }
        gearRoll = roll(at: Date()).truncatingRemainder(dividingBy: 45)
        settingsOpen = false
        dotHeld = false
        if animated { withAnimation(Motion.chrome) { gear = 0 } }
    }
    func openSettings() {
        guard !settingsOpen else { return }
        Hints.shared.usedHold()
        settingsSince = Date()
        settingsOpen = true
        // the hold that opened them is done: a later hold starts fresh, whatever happened to the finger
        dotHeld = false
    }
    /// THE MAP OR THE SHEET TOUCHED: settings and the AI go back into the dot, and the touch goes on doing what it
    /// does. Before, a screen-wide catcher took every touch while they were out, so a drag on the map or the sheet
    /// did nothing at all.
    func putAway() {
        closeSettings()
        if pullStop > 0 || pull > 0.5 { settlePull(to: 0) }
    }
    /// A TOUCH ON THE WATER (Part 3.9, with the Map settings sheet built): the AI goes back into the dot, settings stay
    /// (the water is the settings: it scrolls, its rows are tapped, it is pulled)
    func putAwayAI() {
        if pullStop > 0 || pull > 0.5 { settlePull(to: 0) }
    }
    // MARK: the top pull (TopPullView's finger, and the tests, run these)
    @ObservationIgnored private var pullStart: CGFloat = 0
    @ObservationIgnored private var pullGearStart: CGFloat = 0
    func pullBegan() {
        // (search open: the dot is up in the island, so there is nothing to pull)
        if searching { return }
        Hints.shared.touched()
        pullStart = pull
        // from the gear (settings open): its first part turns the gear back into the dot, following the finger, then
        // the AI comes out of the dot
        if settingsOpen {
            pullGearStart = gear
            pullFromGear = true
            closeSettings(animated: false)
        } else if pull < 0.5 && gear < 0.001 {
            pullFromGear = false
        }
    }
    func pullMoved(_ dy: CGFloat) {
        if searching { return }
        var p = pullStart + dy
        if p < 0 { p = -Flow.rubber(-p, 30) }
        let cap = HeadState.aiStop
        if p > cap { p = cap + Flow.rubber(p - cap, 60) }
        let was = ai >= 1
        pull = p
        if pullFromGear { gear = pullGearStart * (1 - Flow.clamp01(ai / 0.35)) }
        if (ai >= 1) != was { Feel.notch() }
    }
    func pullEnded(velocity: CGFloat) {
        let projected = pull + Flow.project(velocity) * 0.5
        let out = projected > HeadState.aiStop / 2
        if out { Hints.shared.usedPull() } else if pullStop == 0 { Hints.shared.shortPull() }
        settlePull(to: out ? 1 : 0, speed: abs(velocity))
    }
    /// `speed`: the release's, for the landing (3.7: the `land` haptic by it, the thud above 15%); 900 for a settle
    /// that no finger let go of
    func settlePull(to s: Int, speed: CGFloat = 900) {
        if searching, s == 1 { return }
        pullStop = s
        withAnimation(Motion.settle) {
            pull = s == 1 ? HeadState.aiStop : 0
            // a pull from the gear never leaves half a gear behind: back to the dot, or on into the AI
            gear = 0
        } completion: {
            if self.pullStop == 0 && self.pull < 0.5 { self.pullFromGear = false }
        }
        Feel.land(speed: speed)
    }

    /// the AI's part of the pull as the dot morph draws it (after the gear has gone, when the pull started from it)
    var aiShown: CGFloat { pullFromGear ? Flow.clamp01((ai - 0.35) / 0.65) : ai }
    /// test only: holds the mode wheel mid-turn at this position, as if a finger were on it
    var testDial: CGFloat?
    /// a sideways drag on the tools capsule turns the wheel as if it were on the dot: the drag's translation while it
    /// lasts, and its predicted extra travel when it ends
    var capsuleDrag: CGFloat?
    var capsuleDragFling: CGFloat = 0

    /// how far down the AI is fully out
    static let aiStop: CGFloat = 72
    /// 0 the dot, 1 the AI out
    var ai: CGFloat { Flow.clamp01(pull / HeadState.aiStop) }
}

/// Two glyphs in one circle: the first rolls down out of it as the second comes down in from the top, cut only by the
/// circle's own round edge (never a fade).
struct IconRoll: View {
    let from: String
    let to: String
    let p: CGFloat
    let ink: Color
    var on = false
    var body: some View {
        ZStack {
            Icon5(key: from, on: on, ink: ink, size: 22)
                .scaleEffect(1 - 0.4 * p)
                .offset(y: p * 34)
            Icon5(key: to, ink: ink, size: 22)
                .scaleEffect(0.6 + 0.4 * p)
                .offset(y: (p - 1) * 34)
        }
        .frame(width: 44, height: 44)
        .clipShape(Circle())
    }
}

/// THE HEAD (Apple's toolbar: 44 glass circles 16 from the edges, centred 22 under the safe top): search · the mode
/// wheel · plus. Pulled from the top, the wheel's dot becomes the AI; held, it becomes the gear (TopPull). It stays
/// put at every height of the sheet, the night included.
struct HeadView: View {
    let map: MapController
    let water: Water
    @Bindable var head: HeadState
    @FocusState private var typing: Bool
    /// how far the tools capsule is out (0 the plus alone, 1 reaching the dot): one value drives the capsule, the
    /// tools and the dot becoming the first tool, so they can never drift apart
    @State private var toolsP: CGFloat = 0
    /// how far search is open (0 the circle, 1 the field with its results)
    @State private var searchP: CGFloat = 0
    /// the wheel's dot is away in the Dynamic Island for search (from the moment search starts opening until it is
    /// back in its place after search has closed)
    @State private var dotInIsland = false
    /// the gear turning back into the dot as search opens with Map settings open (it stays drawn until it is the dot)
    @State private var gearLeaving = false
    /// the wheel's dot is white over the map's night (it turns in a quarter of a second as the map moves into it)
    @State private var dotWhite: Bool?

    var body: some View {
        let L = water.layout
        let form = water.form()
        // (over Apple's photo each by what lies under its own circle: `lightOnPhoto`)
        let ink: Color = map.chromeNight(form.page, water, .more) ? Palette.white : Palette.ink
        let searchInk: Color = map.chromeNight(form.page, water, .search) ? Palette.white : Palette.ink
        // (the clock too, straight on the photo, by day as by night: black over its dark sea was 2.5 to 1, and everything
        // beside it was white)
        let photoInk = map.chromeNight(form.page, water, .dot) && !map.onPhoto && map.appleNight && !PlacePageState.shared.isOpen
        // (and what stands straight on the map with no glass under it, the clock and the wheel's dot, white over its night as
        // every plain word there, 24 Dec: the clock was 2.5 to 1 over Apple's night sea. The clock only where both its ends
        // are in night: white on the lit side would be gone)
        let onMap = form.page < 0.55 && !PlacePageState.shared.isOpen
        let dotNight = onMap && map.plainInk(at: CGPoint(x: L.W / 2, y: L.headY)) == Palette.white
        // (and not under the loading screen or the first open's full pages, light both: the clock stood white on their pale
        // yellow at every launch by night, 25 Dec)
        let mapSeen = Launch.shared.reveal > 0 && !Onboarding.shared.covers
        let clockNight = onMap && mapSeen && [0.23, 0.77].allSatisfy { map.plainInk(at: CGPoint(x: L.W * $0, y: L.safeTop / 2)) == Palette.white }
        let dotInk: Color = (ink == Palette.white && !map.onPhoto) || (dotWhite ?? dotNight) ? Palette.white : Palette.ink
        let aiOut = head.pull > 0.5 || head.pullStop > 0
        let tools = head.toolsOpen && !aiOut && !head.searching
        // the search grows out of its circle into the field, up to the plus
        let fieldW = L.W - 2 * L.side - L.circle - 8
        // the plus stretches to the left into one capsule that reaches the wheel's dot, which becomes the first tool
        let plusX = L.W - L.side - L.circle / 2
        let spacing = (plusX - L.W / 2) / 4
        ZStack(alignment: .topLeading) {
            // SEARCH: one capsule of glass for its whole life, grown from its circle into the field by the same value
            // that opens the results under it, so the two always move together, both ways SEARCH AND ITS RESULTS ARE
            // ONE GLASS: the results box starts as the search circle itself, in its place, and flows down out of it
            // as it grows; closing, it flows back up into the circle and is the circle again. One glass container, so
            // the two melt into each other and part the way water does.
            let gap = L.headBottom + 10 - (L.headY - L.circle / 2)
            GlassEffectContainer(spacing: 14) {
                ZStack(alignment: .topLeading) {
                    Animated(p: searchP) { p in
                        // (on a place's page the field searches the page's own lists, which narrow as you type: no box
                        // over them, one search per screen)
                        if p > 0.001, !PlacePageState.shared.isOpen || head.settingsOpen {
                            SearchResults(map: map, head: head, pick: pick, reveal: p,
                                          width: L.circle + (fieldW - L.circle) * p, fullWidth: fieldW, gap: gap,
                                          floor: form.top >= L.top(.half) - 1 ? form.top : L.capsule.minY)
                                .offset(y: -gap * (1 - p))
                        }
                    }
                    .frame(width: fieldW, alignment: .topLeading)
                    .padding(.leading, L.side)
                    .padding(.top, L.headBottom + 10)

                    Animated(p: searchP) { p in
                        searchCapsule(ink: searchInk, p: p, fieldW: fieldW)
                            .frame(width: L.circle + (fieldW - L.circle) * p, height: L.circle, alignment: .leading)
                            .clipShape(Capsule())
                            // open, the field is the sheet's glass like its results under it; shut, a head circle
                            // like the rest
                            .glassEffect(p > 0.01 ? PageGlass.surface : PageGlass.head, in: .capsule)
                            .greysMap(on: p < 0.01)
                    }
                    .frame(width: fieldW, height: L.circle, alignment: .leading)
                    .position(x: L.side + fieldW / 2, y: L.headY)
                }
                .frame(width: L.W, height: L.H, alignment: .topLeading)
            }
            .frame(width: L.W, height: L.H, alignment: .topLeading)

            // THE TOOLS' ROW CATCHES ITS OWN TAPS while they come out: each tool grows only as the capsule's end passes
            // its slot, and a tap on the passport's slot in that 0.2 s went through to the map under it and opened the
            // Åland Islands (filmed 10 Dec 02:43). A tap on a slot is that tool's, done at once (Upload is Apple's
            // menu, opened by its own button: that slot only keeps the tap off the map)
            if tools {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: plusX - 22 - (L.W / 2 + 22), height: 44)
                    .position(x: (L.W / 2 + 22 + plusX - 22) / 2, y: L.headY)
                    .onTapGesture(coordinateSpace: .global) { pt in
                        let i = Int(((pt.x - L.W / 2) / spacing).rounded())
                        if i == 1 || i == 2 { runTool(i) }
                    }
            }

            // PLUS: one capsule that stretches out of the plus to hold the tools
            ToolsCapsule(p: toolsP, full: 4 * spacing, spacing: spacing,
                         tool: { i, slot in toolButton(i, ink: ink, slot: slot).allowsHitTesting(tools) },
                         plus: plusButton(ink: ink))
                // a sideways drag anywhere on the open capsule turns the modes, as on the dot; a tap is still the
                // tool's (the drag needs 8 points)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { g in
                            // it starts only on the open capsule, then follows the finger even as the capsule draws back
                            if tools || head.capsuleDrag != nil { head.capsuleDrag = g.translation.width }
                        }
                        .onEnded { g in
                            guard head.capsuleDrag != nil else { return }
                            head.capsuleDragFling = g.predictedEndTranslation.width - g.translation.width
                            head.capsuleDrag = nil
                        }
                )
                // the capsule grows from the plus leftward inside a frame that never moves, so the plus stays put
                .frame(width: L.W - L.side, height: L.circle, alignment: .trailing)
                .position(x: (L.W - L.side) / 2, y: L.headY)

            // THE MODE WHEEL, no glass, in the middle, drawn over the capsule's end: with the tools out its dot is the
            // first tool; it goes into the hub only for search. While the dot is becoming the AI or the gear its top
            // glyph is hidden and the morph is drawn in its place, the same dot at the start (it keeps its touches, so
            // a hold that turns it into the gear is never lost halfway)
            let morphing = head.pull > 0.01 || head.pullStop > 0 || head.gear > 0.001
                || (head.settingsOpen && (!head.searching || gearLeaving))
            // (the mode's name under the wheel is plain words on the map, 38 pt under the head's middle: white over the
            // map's night there, as every plain word on it; the head's ink is the glass controls', critic 17 Dec)
            let nameInk: Color = ink == Palette.white && !map.onPhoto ? ink : map.plainInk(at: CGPoint(x: L.W / 2, y: L.headY + 38))
            ModeWheel(head: head, ink: dotInk, glassInk: ink, nameInk: nameInk, tools: tools, toolsP: toolsP, toolsFull: 4 * spacing, hideDot: morphing || dotInIsland, locked: map.locked,
                      quickRoute: { runTool(0) })
                .position(x: L.W / 2, y: L.headY)
                .allowsHitTesting(!head.searching && !aiOut)
                // (gone into the island for search: VoiceOver read the dial under the field)
                .accessibilityHidden(head.searching || aiOut)
            // FOR SEARCH THE DOT GOES UP INTO THE DYNAMIC ISLAND: it rises as search starts to grow and is in the
            // island before the field reaches it, so the two never overlap; closing, it drops back out of the island
            // once the field has drawn back.
            if dotInIsland {
                Animated(p: searchP) { p in
                    IslandDrop(p: p, dot: CGPoint(x: L.W / 2, y: L.headY), island: L.island, notch: L.notch, ink: dotInk)
                }
                .frame(width: L.W, height: L.H)
                .allowsHitTesting(false)
            }
            if morphing {
                // one view for every state, so nothing is ever swapped mid-move: it rolls while settings are open
                TimelineView(.animation(paused: !head.settingsOpen)) { tl in
                    DotMorph(ai: head.aiShown, gear: head.gear, roll: .degrees(head.roll(at: tl.date)), ink: dotInk)
                }
                .position(x: L.W / 2, y: L.headY)
                .accessibilityElement()
                .accessibilityLabel(aiOut ? "AI" : "Settings")
            }

        }
        .frame(width: L.W, height: L.H, alignment: .topLeading)
        .onChange(of: tools) { _, v in withAnimation(Motion.chrome) { toolsP = v ? 1 : 0 } }
        .onChange(of: (photoInk && mapSeen) || clockNight, initial: true) { _, v in StatusInk.set(v, for: "map") }
        // (Lists and Profile have light pages and no head of the map's: the clock stayed white on them, all but gone)
        .onDisappear { StatusInk.set(false, for: "map") }
        .onChange(of: dotNight, initial: true) { _, v in
            if dotWhite == nil { dotWhite = v } else { withAnimation(.easeInOut(duration: 0.25)) { dotWhite = v } }
        }
        // (over a place's page what is typed narrows the page's own lists; search shut, they are whole again)
        .onChange(of: head.query) { _, q in
            let f = head.searching && PlacePageState.shared.isOpen && !head.settingsOpen ? q : ""
            if PlacePageState.shared.filter != f { PlacePageState.shared.filter = f }
        }
        .onChange(of: head.searching) { _, v in
            if !v, !PlacePageState.shared.filter.isEmpty { PlacePageState.shared.filter = "" }
            if v {
                // the AI goes back into the dot; MAP SETTINGS STAY OPEN (search searches them, Part 3.4): the gear first
                // turns back into the dot (the hold's morph reversed), and only then does the dot rise into the island
                // and the field grow, so the gear is never under the field and never vanishes
                if head.pullStop > 0 || head.pull > 0 { head.pullStop = 0; withAnimation(Motion.settle) { head.pull = 0 } }
                if head.settingsOpen {
                    gearLeaving = true
                    withAnimation(Motion.quick) { head.gear = 0 } completion: {
                        gearLeaving = false
                        guard head.searching else { return }
                        dotInIsland = true
                        withAnimation(Motion.chrome) { searchP = 1 }
                    }
                    return
                }
                dotInIsland = true
            }
            let grow = {
                withAnimation(Motion.chrome) { searchP = v ? 1 : 0 } completion: {
                    if !head.searching {
                        dotInIsland = false
                        // settings still open: the dot out of the island becomes the gear again
                        if head.settingsOpen { withAnimation(Motion.quick) { head.gear = 1 } }
                    }
                }
            }
            // OPENING, THE GROW STARTS ONCE ITS VIEWS ARE BUILT (19 Dec, traced): the results are made only once the
            // grow is past 0.001, and their first build with the field taking the keys held the main thread for 80 to
            // 125 ms; begun before them, the grow's clock ran on unseen, so the first search after a launch stood as a
            // square at the circle and then jumped to two thirds of its width. Now the open is set just past that
            // point at once, with no animation (still the circle: the field circle-wide in the head's glass, the box
            // behind it), its views built in that frame, and the grow plays whole from there two turns later (the keys
            // asked for in the first, openSearch); the cross is the tap's answer meanwhile, with the tap's feel
            if v, searchP < 0.002 {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { searchP = 0.002 }
                DispatchQueue.main.async { DispatchQueue.main.async { if head.searching { grow() } } }
            } else { grow() }
        }
        .onChange(of: head.toolsOpen) { _, v in
            if v { putAIBack() }
            // quick stamping ends with the tools (3.6), unless Map settings' Quick stamping is Always on (Part 4.7)
            else if head.quickStamp, !MapSettingsStore.shared.value.quickAlways { withAnimation(Motion.chrome) { head.quickStamp = false } }
            // and history goes off with them (13.4:)
            if !v, head.history { head.history = false }
        }
        // held still, the dot becomes the gear over the hold; let go early and it goes back; held to the end,
        // settings open and the gear stays, rolling
        .onChange(of: head.dotHeld) { _, held in
            if held {
                guard !head.settingsOpen else { return }
                Feel.tick()
                withAnimation(.timingCurve(0.3, 0, 0.2, 1, duration: TopPull.holdForm)) { head.gear = 1 } completion: {
                    guard head.dotHeld, !head.settingsOpen else { return }
                    head.openSettings()
                    Feel.notch()
                }
            } else if !head.settingsOpen {
                withAnimation(Motion.quick) { head.gear = 0 }
            }
        }
        // settings opened from elsewhere (the profile, a test): the dot becomes the gear the same way
        // (checked against the state now, not the value that triggered it: settings opened and closed in one update,
        // as when the plus closes them, must never leave the gear standing on a closed head)
        .onChange(of: head.settingsOpen) { _, _ in
            if head.settingsOpen {
                // with search open the dot is in the island: the gear forms when search closes (its completion)
                if head.gear < 1 && !head.searching { withAnimation(Motion.chrome) { head.gear = 1 } }
            } else if !head.dotHeld && !head.pullFromGear && head.gear > 0 {
                withAnimation(Motion.chrome) { head.gear = 0 }
            }
        }
        .animation(Motion.chrome, value: head.searching)
        .animation(Motion.chrome, value: head.toolsOpen)
        .animation(Motion.quick, value: head.query.isEmpty)
    }

    // MARK: search
    /// the search glyph never moves or changes; the field's words are there from the start and are uncovered by the
    /// capsule as it grows, and covered again as it shrinks
    private func searchCapsule(ink: Color, p: CGFloat, fieldW: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            if p > 0.001 || head.searching {
                // the empty field's word in the ink at 50%, as every empty field in the app (not the system grey)
                TextField("", text: $head.query, prompt: Text("Search").foregroundStyle(ink.opacity(0.5)))
                    .font(.body)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(ink)
                    .focused($typing)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel("Search")
                    .onSubmit {
                        // over Regions' menu the search key opens the first country the list still shows
                        if head.filtersMenu { RegionsMenuModel.shared.pickFirst(query: head.query, map: map); return }
                        // otherwise the first row the results show, as its tap (an empty field: nothing to search)
                        if head.query.trimmingCharacters(in: .whitespaces).isEmpty { Feel.refuse(); return }
                        head.submitAsked += 1
                    }
                    .padding(.leading, 44)
                    .padding(.trailing, !head.query.isEmpty ? 44 : 14)
                    .frame(width: fieldW, height: 44, alignment: .leading)
                    .allowsHitTesting(head.searching)
            }
            // THE CLEAR BUTTON (critic 17 Dec: the only cross closed search, and a long name was backspaced letter by
            // letter; every Apple search field has one): the app's cross in the one grey, at the field's end while it
            // holds words, there at once as Apple's is (no fade). Search closed with words in it, the cross stays and the
            // shrinking capsule covers it as it covers the words (critic 19 Dec: it went in the first frame and the words'
            // end snapped from 44 to 14 under the capsule)
            if p > 0.001 || head.searching, !head.query.isEmpty {
                Button {
                    Feel.tap()
                    head.query = ""
                } label: {
                    Icon5(key: "cross", ink: ink.opacity(0.5), size: 15)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear text")
                .allowsHitTesting(head.searching)
                .accessibilityHidden(!head.searching)
                .frame(width: fieldW, height: 44, alignment: .trailing)
                .transition(.identity)
            }
            Button {
                putAIBack()
                if !head.searching { openSearch() }
            } label: {
                Icon5(key: "search", ink: ink, size: 22)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            // THE SEARCH CIRCLE'S HOLD MENU (11.5): your last searches (one flies there, as a result does) · Clear
            // recent; closed only (open, the circle is the field's glyph)
            .contextMenu {
                if !head.searching, let w = map.world {
                    let recent = SearchResults.recent.compactMap { w.placeIndex[$0] }.prefix(5)
                    Section {
                        ForEach(Array(recent), id: \.self) { i in
                            Button(w.places[i].n) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pick(i) } }
                        }
                    }
                    Button("Clear recent", role: .destructive) {
                        MapSettingsStore.shared.change { $0.recent = [] }
                        UserDefaults.standard.removeObject(forKey: "wya.search.recent")
                    }
                        .disabled(recent.isEmpty)
                }
            }
            .accessibilityLabel("Search")
            // (open, it is the field's glyph, and the field is Search: one, not two)
            .accessibilityHidden(head.searching)
        }
    }

    /// the open card (a country's or a region's), its book, Details and Verify put away, as ContentView's closeCard
    @MainActor static func putAwayCard(map: MapController, water: Water) {
        BookState.shared.close(instant: false)
        DetailsState.shared.close(water: water)
        VerifyState.shared.close(water: water)
        CardState.shared.close(map: map, instant: false)
        RegionCardState.shared.close(map: map, instant: false)
    }

    @MainActor private static var pickJob = 0

    /// the sheet stays where it is: the results sit under the field, over the map or the glass
    private func openSearch() {
        Feel.tap()
        head.toolsOpen = false
        // closed by a touch on the map less than 10 s ago: what was typed comes back (1.10)
        if CACurrentMediaTime() - head.mapClosedSearchAt > 10 || head.mapClosedMode != head.mode { head.query = "" }
        // (what came in while it was closed is used now)
        SearchResults.townCalls = ("", [:])
        if let w = map.world { Flags.prewarmRows(w.places.map { $0.id.lowercased() }) }
        head.searching = true
        // the keyboard comes the moment search opens; the field exists from the first frame of the opening
        DispatchQueue.main.async { typing = true }
    }
    /// what was typed stays until search opens again, so the rows don't change while they draw back into the field
    private func closeSearch() {
        typing = false
        head.searching = false
    }
    /// a result: the search closes and the map flies to the place, framed in the room the sheet leaves
    private func pick(_ i: Int) {
        Feel.tap()
        // a result picked over a page: the pages go first, so what it does on the map is seen (16.8)
        PlacePageState.shared.closeAll()
        // a card up (the recent searches' menu picks with search never opened): it goes, the new place's comes
        CardState.shared.close(map: map); RegionCardState.shared.close(map: map)
        Self.pickJob += 1
        let me = Self.pickJob
        if let id = map.world?.places[i].id { SearchResults.remember(id) }
        // Places: a country picked is opened with its towns (7.4)
        if map.placesMode { map.showPlacesMap(.country(i)); head.water?.go(.half); closeSearch(); return }
        // Pins: Apple's map frames the country (our map is under it, unseen)
        if map.pinsMode { PinsMapState.shared.show(place: i, world: map.world); closeSearch(); return }
        // Regions: its region map, as picked from Regions' list
        // (one already open: the new one comes in its place, the old borders going back into its outline, as a level
        // turned; through the list it went out to the white world and the Countries caption for a second first)
        if head.mode == .regions {
            closeSearch()
            if map.regionScene != nil { map.openRegions(i) } else { ContentView.openRegionMap(i, head: head, map: map) }
            return
        }
        // COUNTRIES: the card comes up ready to stamp. The water to 25%, the camera frames the place, and the card
        // grows out of it once the camera has landed, as from the Stamped list
        if water.stop != .quarter && water.stop != .closed { water.go(.quarter) }
        // Antarctica is shown on its own round map (Map/AntarcticaPolar.swift), never as the world's bottom strip; its
        // card grows from the map's middle
        let polar = map.world?.places[i].id == "aq"
        if polar { map.show(continent: "Antarctica") } else { map.show(place: i, sheetTop: water.layout.top(.quarter)) }
        closeSearch()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + 0.1) {
            // nothing came over the map meanwhile (another pick, search again, the tools, Upload, a page)
            guard me == Self.pickJob, let w = map.world, !map.placesMode, !map.pinsMode, map.regionScene == nil, !head.searching,
                  !head.toolsOpen, !water.upload, !water.settings, !PlacePageState.shared.isOpen, i < w.places.count else { return }
            // (the passport, rebuild page 1: it comes out of the tools circle as from a touch on the map)
            Passport.shared.show(i, map: map, water: water)
        }
    }

    // MARK: plus and its tools
    /// the plus: it turns into the × (its own film, a spin) and back; the capsule grows out of it (ToolsCapsule)
    private func plusButton(ink: Color) -> some View {
        // on a place's page the plus rolls into Share inside its own circle, with the page's growth (A16.1, 16.3)
        let page = PlacePageState.shared
        let share = page.isOpen && !head.searching ? page.p : 0
        return Button {
            Feel.tap()
            if page.isOpen && page.p > 0.5 && !head.searching { sharePage(); return }
            putAIBack()
            if head.searching { closeSearch() } else { head.toolsOpen.toggle() }
        } label: {
            // THE TOOLS BUTTON IS THREE DOTS; open, or with search open, it is the cross; on a page, Share
            Group {
                if share > 0.5 {
                    Icon5(key: "share", ink: ink, size: 22).transition(.identity)
                } else if head.toolsOpen || head.searching {
                    Icon5(key: "cross", ink: ink, size: 22).transition(.identity)
                } else {
                    ToolDots(ink: ink).transition(.identity)
                }
            }
            // (the swap alone: the dots' own ink turns with Apple's photo, as the search mark's does)
            .transaction(value: share > 0.5 ? 2 : head.toolsOpen || head.searching ? 1 : 0) { $0.animation = nil }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(page.isOpen && !head.searching ? "Share" : head.searching ? "Close search" : head.toolsOpen ? "Close tools" : "Tools")
        #if DEBUG
        // the test driver's `searchpick <id>`: a search result picked, through the same code as a tap on its row
        .onAppear { HeadTest.pick = { i in pick(i) } }
        #endif
    }

    /// a page's Share: the system share sheet with its name and an Apple Maps link to it (16.6; PlaceShare)
    private func sharePage() {
        let page = PlacePageState.shared
        guard let key = page.key else { return }
        var items: [Any] = [page.name]
        if let u = PlaceShare.url(name: page.name, key: key, cc: page.country) { items.append(u) }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        var top = root
        while let next = top?.presentedViewController { top = next }
        top?.present(vc, animated: true)
    }

    /// search or the plus while the AI is out or settings are open: those go back into the dot first, as they would
    /// by their own way out, while search or the tools open
    private func putAIBack() {
        head.closeSettings()
        guard head.pullStop > 0 || head.pull > 0 else { return }
        head.pullStop = 0
        withAnimation(Motion.settle) { head.pull = 0 }
    }

    /// WHAT A TOOL DOES on a tap (its button's, and the row's while the tool is still growing out of the plus)
    private func runTool(_ i: Int) {
        let pins = head.mode == .pins
        switch i {
        // with no country (Regions' menu) quick stamping is shown in place but refuses (6.3)
        case 0 where pins:
            head.toolsOpen = false
            if DrawTool.shared.on { PinsDockState.shared.reset() }
            else if let v = PinsMapState.shared.view, PinsMapState.shared.map?.locked != true {
                // (the dock's tool put away first: a Pin tool waiting dropped a pin at every corner tapped)
                PinsDockState.shared.reset()
                PinDrawings.shared.start(on: v, water: water, quick: true)
            }
            else { Feel.refuse() }
        case 0: if head.filtersMenu { Feel.refuse() } else { head.quickStamp.toggle() }
        // the passport tool: the book out of it and back into it (4.3); the tool shows filled while it is out
        case 1: Passport.shared.toggle()
        // (a map-wide view: an open card goes first; with Russia's card up the journey turned the card, its
        // buttons and the whole map lime, 18 Nov)
        case 2:
            if !head.history { Self.putAwayCard(map: map, water: water) }
            head.history.toggle()
        // Upload (9.2): the tools go back into the plus as the upload sheet opens in the water (the two never cross:
        // one is in the head, the other at the bottom)
        default:
            head.toolsOpen = false
            // (the journey goes as the upload comes: its line and its label were left on the map under the sheet;
            // and an open card goes too: Russia's passport stayed over the upload, 18 Nov)
            if head.history { head.history = false }
            Self.putAwayCard(map: map, water: water)
            UploadState.shared.open(water: water, map: map)
        }
    }

    @ViewBuilder
    private func toolButton(_ i: Int, ink: Color, slot: CGFloat) -> some View {
        // in Pins the first tool is the quick route (2 Oct): one stroke of the finger, kept as a line as it lifts
        let pins = head.mode == .pins
        let names = [pins ? "Quick route" : "Quick stamping", "Your passport", "Your history", "Upload"]
        let on = (i == 0 && !pins && head.quickStamp) || (i == 0 && pins && DrawTool.shared.on) || (i == 1 && Passport.shared.isOpen) || (i == 2 && head.history)
        let act = { runTool(i) }
        // (Pins: the quick route on a locked map, which draws nothing until it is unlocked)
        let dead = pins ? (i == 0 && !DrawTool.shared.on && map.locked)
                        : ((i == 0 && head.filtersMenu) || (i == 2 && water.regions))
        // the one row of its hold menu (11.4: the tool's name over a row that does what a tap does, named by it)
        let row = [pins ? "Quick route" : head.quickStamp ? "Quick stamping off" : "Quick stamping on",
                   Passport.shared.isOpen ? "Put the passport away" : "Passport",
                   head.history ? "History off" : "History on", "Upload"][i]
        // the icons: quick stamping a stamp, the passport a book, history the two ends joined, upload an arrow up out
        // of a line; on, a filled circle behind it and the icon in the other colour, there at once
        // (no grow, no fade)
        let key = [pins ? "route" : "quick", "passport", "history", "cal-out"][i]
        let face = ZStack {
            Circle().fill(ink).frame(width: 30 * 8 / 9, height: 30 * 8 / 9).opacity(on ? 1 : 0)
            Icon5(key: key, ink: on ? (ink == Palette.white ? Palette.ink : Palette.white) : ink, size: 17)
                // A TOOL THAT CANNOT ACT HERE IS DIMMED (12 Dec, as iOS draws a disabled button): quick stamping over
                // Regions' list with no country, history over that list; a tap still says no with the tick. Only the
                // icon, never the glass under it. (Where the caption shows, the refusal says why instead, Water.refuse.)
                // (at the app's one dim, 50%: it was 30%, a grey of its own, restudy 18 Dec)
                .opacity(dead ? 0.5 : 1)
                .animation(Motion.quick, value: dead)
        }
        .frame(width: slot, height: 44)
        .contentShape(Rectangle())
        if i == 3 {
            // UPLOAD IS APPLE'S MENU (25 Nov evening): a tap opens
            // the menu, and Photos opens Apple's Photos picker at once; each source goes straight into finding.
            // (it replaced a pair of two icons and two words over an empty water)
            Menu {
                // PINS' FILES (9 Dec: no longer a tool in Pins' row, where Import and Export popped out of nowhere):
                // a file of pins, routes and drawings brought in, or yours sent out, from the same menu as the uploads
                if pins {
                    Section {
                        Button("Import pins") { head.toolsOpen = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { PinsDockState.shared.importing = true } }
                            // (a locked map takes no new pins, as Pin, Route and Draw dim: Import still brought them in,
                            // critic 18 Dec)
                            .disabled(PinsMapState.shared.map?.locked == true)
                        Button("Export pins") { head.toolsOpen = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { PinFiles.export() } }
                    }
                }
                // (not while their review is already up: the row would do nothing)
                if UploadState.shared.hasWaiting, !UploadState.shared.isOpen {
                    Button("Found places") { uploadFrom { UploadState.shared.open(water: water, map: map) } }
                }
                Button("Photos") { uploadFrom { UploadState.shared.pickerUp = true } }
                Button("All photos") { uploadFrom { UploadState.shared.begin(.all, water: water, map: map) } }
                Button("Location history") { uploadFrom { UploadState.shared.importerUp = true } }
                Button("Where I am now") { uploadFrom { UploadState.shared.begin(.here, water: water, map: map) } }
            } label: { face }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { Feel.tap() })
            .accessibilityLabel(names[i])
        } else {
            Button {
                Feel.tap()
                act()
            } label: { face }
            .buttonStyle(.plain)
            .contextMenu {
                Section(names[i]) {
                    // once Apple's menu has closed, so the two never cross
                    Button(row) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { act() } }
                }
            }
            .accessibilityLabel(names[i])
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    /// a source picked from the Upload menu: the tools go back into the plus, the journey and an open card go, then the
    /// source opens (once Apple's menu has closed, so the two never cross)
    private func uploadFrom(_ go: @escaping () -> Void) {
        head.toolsOpen = false
        if head.history { head.history = false }
        Self.putAwayCard(map: map, water: water)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { go() }
    }
}

/// a ring of a given width inside its frame (as wide as the radius: the disc)
nonisolated struct ToolRing: Shape {
    var width: CGFloat
    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var p = Path(ellipseIn: rect)
        let w = min(width, rect.width / 2)
        if w < rect.width / 2 - 0.01 { p.addEllipse(in: rect.insetBy(dx: w, dy: w)) }
        return p
    }
}

/// A value that SwiftUI animates, handed to the content at every frame of the animation (a plain view only ever sees
/// where the value is going; this one sees where it is), so several things can be drawn from one moving value.
/// The wheel's dot on its way into the Dynamic Island and back (search): at 0 it is the dot exactly, in its place; it
/// rises, and as it reaches the island it widens into the island's own capsule,
/// black into black, so it is taken in rather than vanishing. Done by 60% of search's opening (the field passes the
/// dot's place at about 47%, by then the dot is above it); closing runs the same way back.
struct IslandDrop: View {
    let p: CGFloat
    let dot: CGPoint
    let island: CGRect
    var notch: CGRect = .zero
    let ink: Color

    var body: some View {
        let r = DotMorph.dotR
        // the island: it widens into the island's capsule. A notch (the 17e): it rises into the notch at its own size,
        // never widening, black into the notch's black (0.8.11; A3.2). No cutout at all: up past the screen's top edge
        let target = island != .zero ? island
            : notch != .zero ? CGRect(x: dot.x - r, y: notch.midY - r, width: 2 * r, height: 2 * r)
            : CGRect(x: dot.x - r, y: -3 * r, width: 2 * r, height: 2 * r)
        let travel = Flow.smooth(0, 0.5, p)
        let merge = Flow.smooth(0.28, 0.6, p)
        // a circle that becomes the island's capsule, never squashed or stretched on the way (no cartoon drop)
        let w = Flow.lerp(2 * r, target.width, merge)
        let h = Flow.lerp(2 * r, target.height, merge)
        let y = Flow.lerp(dot.y, target.midY, travel)
        if p < 0.995 {
            Capsule()
                .fill(ink.mix(with: .black, by: Double(merge)))
                .frame(width: w, height: h)
                .position(x: dot.x, y: y)
        }
    }
}

struct Animated<Content: View>: View, Animatable {
    var p: CGFloat
    @ViewBuilder let build: (CGFloat) -> Content
    var animatableData: CGFloat {
        get { p }
        set { p = newValue }
    }
    var body: some View { build(p) }
}

/// THE TOOLS CAPSULE: it grows leftward out of the plus while the plus stays exactly where it is and only turns. Each
/// tool sits in its own slot and grows from its middle as the capsule's end passes over it, the nearest first, so
/// none is ever drawn over the × or over another. Plain glass: Apple's interactive glass swells under the finger,
/// which pushed the plus forward and back.
private struct ToolsCapsule<Tool: View, Plus: View>: View, Animatable {
    var p: CGFloat
    let full: CGFloat
    let spacing: CGFloat
    let tool: (Int, CGFloat) -> Tool
    let plus: Plus
    var animatableData: CGFloat {
        get { p }
        set { p = newValue }
    }
    var body: some View {
        let e = max(0, p) * full
        ZStack(alignment: .trailing) {
            ForEach(1 ..< 4, id: \.self) { i in
                let slotAt = CGFloat(4 - i) * spacing
                // each stands in its own slot at its own size, never moving: the capsule's end passes over it and
                // uncovers it (opening), and covers it again as it comes back (closing). (23 Dec: each grew from a point
                // in the empty glass and shrank back into one)
                let there = e > slotAt - 0.25 * spacing
                tool(i, min(44, spacing))
                    .frame(width: 44)
                    .offset(x: -slotAt)
                    // (covered, it is not there to touch: the cut hides it, it does not take its touches away)
                    .allowsHitTesting(there)
                    // (shut in its slot it is not there for VoiceOver either: with the plus closed it read three
                    // buttons of no size, 9 Dec)
                    .accessibilityHidden(!there)
            }
            plus
        }
        .frame(width: 44 + e, height: 44, alignment: .trailing)
        .clipShape(Capsule())
        .glassEffect(PageGlass.head, in: .capsule)
        .greysMap()
    }
}

/// THE MODE WHEEL: black, no glass, turned, never tapped. The modes sit on a wheel whose hub is under the glyph; the
/// one at the top is the one you are on, a full black circle. While you turn it, its neighbours ride the rim left and
/// right, smaller and lower, in their unselected shapes; the one coming to the top fills in exactly as far as it has
/// come (no little film of its own, no holes). A tick at each mode it passes, a click when it lands; the name shows
/// under it while you hold it. Let go and the neighbours go back into the hub.
struct ModeWheel: View {
    @Bindable var head: HeadState
    var ink: Color
    /// the first tool's icon, on the tools' glass
    var glassInk: Color = Palette.ink
    /// the mode's name's ink (plain words on the map, white over its night)
    var nameInk: Color = Palette.ink
    /// the plus's tools are out: the dot is the mode's first tool (quick stamping in Countries)
    var tools = false
    /// how far the tools capsule is out: the dot becomes the first tool as the capsule's end reaches it
    var toolsP: CGFloat = 0
    /// how far the capsule's end goes, from the plus to the dot
    var toolsFull: CGFloat = 176
    /// the dot is being drawn by the AI / gear morph (TopPull's DotMorph) in its place
    var hideDot = false
    /// the map locked (the quick route then draws nothing: its tool dimmed)
    var locked = false
    /// Pins' first tool, the quick route, as the tools' row runs it
    var quickRoute: () -> Void = {}

    @State private var at: CGFloat = 0
    /// the hold that turns the dot into the gear: started a moment after the finger goes down, if it stays still
    @State private var holdTask: Task<Void, Never>?
    @State private var dragging = false
    @State private var startAt: CGFloat = 0
    @State private var lastTick = 0
    @State private var reveal: CGFloat = 0
    /// the first tool on (1) or off (0)
    @State private var lit: CGFloat = 0

    private let step: CGFloat = 35

    var body: some View {
        ZStack {
            WheelFace(at: at + head.turnHint, reveal: max(reveal, min(1, head.turnHint * 3)), ink: ink, cover: toolsP, hideTop: hideDot)
                .allowsHitTesting(false)
            FirstTool(p: toolsP, full: toolsFull, lit: head.mode == .pins ? (DrawTool.shared.on && tools ? 1 : 0) : lit, ink: ink, glassInk: glassInk, key: head.mode == .pins ? "route" : "quick",
                      // (dimmed where it cannot act, as the other tools: the quick route on a locked map, quick
                      // stamping over Regions' list)
                      dead: head.mode == .pins ? (!DrawTool.shared.on && locked) : head.filtersMenu)
                .allowsHitTesting(false)
            // A PAGE OPEN: the dot carries a white cross and a tap on it closes the page
            if PlacePageState.shared.isOpen && !tools && !hideDot {
                Icon5(key: "cross", ink: Palette.white, size: 12)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // THE MODE'S NAME under the wheel while you turn it (A3.4): its top edge 28 points under the wheel's
            // middle, clear of the circle; it rolls in by the text roll as the turn starts, rolls to the next name as
            // the wheel passes a mode, and rolls out when the wheel lands. Never scaled (0.8.5): placeholder spaces
            // when not shown.
            let i = Int(at.rounded()).clamped(0, 3)
            let name = HeadState.Mode(rawValue: i)!.name
            VStack(spacing: 0) {
                Color.clear.frame(width: 1, height: 100 + 28)
                Text(dragging ? name : String(repeating: "\u{2002}", count: name.count))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(nameInk)
                    .fixedSize()
                    // in rises, out goes down, a pass rolls the way the wheel turns
                    .contentTransition(.rolling(dragging ? Double(i + 1) : 0))
                    .animation(Motion.quick, value: dragging ? i + 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(width: 200, height: 200, alignment: .top)
            .allowsHitTesting(false)
        }
        .frame(width: 88, height: 44)
        // with the tools out the dot is one slot of the capsule: it touches over its own 44 pt only
        .contentShape(tools ? AnyShape(Rectangle().size(width: 44, height: 44).offset(x: 22)) : AnyShape(Rectangle()))
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { g in turn(g.translation.width) }
                .onEnded { g in letGo(g.predictedEndTranslation.width - g.translation.width) }
        )
        // HOLD THE DOT FOR SETTINGS: still for a moment, it starts turning into the gear; moving (turning the wheel)
        // or letting go before it is the gear puts it back
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if hypot(g.translation.width, g.translation.height) > 6 { endHold(); return }
                    guard holdTask == nil, !tools, !head.settingsOpen, head.pullStop == 0, !head.searching, !head.dotHeld,
                          !PlacePageState.shared.isOpen else { return }
                    holdTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(TopPull.holdDelay))
                        if !Task.isCancelled && !dragging { head.dotHeld = true }
                        holdTask = nil
                    }
                }
                .onEnded { _ in endHold(); holdTask = nil }
        )
        .onChange(of: head.capsuleDrag) { _, t in
            if let t { turn(t) } else if dragging { letGo(head.capsuleDragFling) }
        }
        // with the tools out a tap on the dot is the first tool; with settings open, a tap on the gear closes them;
        // the wheel itself is never tapped
        .simultaneousGesture(TapGesture().onEnded { tapDot() })
        .onAppear { at = CGFloat(head.mode.rawValue); lastTick = head.mode.rawValue; lit = head.quickStamp ? 1 : 0 }
        .onChange(of: head.quickStamp) { _, v in
            // on or off is there at once (no fade, no grow)
            var tr = Transaction(); tr.disablesAnimations = true
            withTransaction(tr) { lit = v ? 1 : 0 }
        }
        .onChange(of: head.testDial) { _, v in
            withAnimation(Motion.chrome) {
                if let v { dragging = true; reveal = 1; at = v } else { dragging = false; reveal = 0; at = CGFloat(head.mode.rawValue) }
            }
        }
        // a mode changed from elsewhere (the tabs' hold, a hold menu, the upload): the dot is simply the new mode's,
        // no turn through the ones between
        .onChange(of: head.mode) { _, m in
            if Int(at.rounded()) != m.rawValue && !dragging {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { at = CGFloat(m.rawValue) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(tools ? (head.mode == .pins ? "Quick route" : "Quick stamping, \(head.quickStamp ? "on" : "off")")
                            : PlacePageState.shared.isOpen ? "Close page" : "Map mode")
        // (with the tools out it is quick stamping, on or off in its name: no mode under it)
        .accessibilityValue(tools ? "" : head.mode.name)
        // (on a page it is the page's close as well as the wheel: a button, and VoiceOver's double tap does what a tap
        // does, not left to a made-up touch finding the tap)
        .accessibilityAction { tapDot() }
        // (the action alone made it a button on the map too, where a tap on it does nothing)
        .accessibilityAddTraits(PlacePageState.shared.isOpen || tools || head.settingsOpen ? .isButton : [])
        .accessibilityRemoveTraits(PlacePageState.shared.isOpen || tools || head.settingsOpen ? [] : .isButton)
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: choose(min(3, head.mode.rawValue + 1))
            case .decrement: choose(max(0, head.mode.rawValue - 1))
            @unknown default: break
            }
        }
    }

    /// a tap on the dot: a page's close, settings' close, or with the tools out quick stamping on or off
    private func tapDot() {
        if PlacePageState.shared.isOpen && !tools { Feel.tap(); PlacePageState.shared.close(); return }
        if head.settingsOpen { Feel.tap(); head.closeSettings(); return }
        guard tools else { return }
        // IN PINS THE DOT IS THE QUICK ROUTE (18 Dec, critic: drawn there as the first tool, its tap only turned quick
        // stamping on, which Pins never reads, so the tool did nothing): a tap starts it as the tool's own tap does
        if head.mode == .pins {
            if !DrawTool.shared.on && (locked || PinsMapState.shared.view == nil) { Feel.refuse(); return }
            Feel.tap()
            quickRoute()
            return
        }
        if head.filtersMenu { Feel.refuse(); return }
        Feel.tap()
        withAnimation(Motion.chrome) { head.quickStamp.toggle() }
    }

    private func endHold() {
        holdTask?.cancel()
        holdTask = nil
        if head.dotHeld { head.dotHeld = false }
    }

    /// the finger has moved `dx` sideways since it went down (on the wheel, or on the tools capsule) With settings
    /// open the wheel still turns and changes the mode; the gear stays on top.
    private func turn(_ dx: CGFloat) {
        // over a page the dot is the page's close, not the wheel
        if PlacePageState.shared.isOpen && !dragging { return }
        if !dragging {
            endHold()
            Hints.shared.usedTurn()
            withAnimation(Motion.quick) { dragging = true; reveal = 1 }
            startAt = at
            // turning from the first tool: the tools go back into the plus, the dot is the wheel again
            if head.toolsOpen { withAnimation(Motion.chrome) { head.toolsOpen = false } }
        }
        var v = startAt - dx / step
        if v < 0 { v = -Flow.rubber(-v, 0.5) }
        if v > 3 { v = 3 + Flow.rubber(v - 3, 0.5) }
        at = v
        let i = Int(v.rounded()).clamped(0, 3)
        if i != lastTick { lastTick = i; Feel.tick() }
    }
    /// the finger is off; `fling` is how much further it would have gone
    private func letGo(_ fling: CGFloat) {
        guard dragging else { return }
        let projected = at - fling / step * 0.3
        choose(Int(projected.rounded()).clamped(0, 3))
        withAnimation(Motion.quick) { dragging = false }
        withAnimation(Motion.chrome.delay(0.12)) { reveal = 0 }
    }

    private func choose(_ i: Int) {
        // landing on another mode starts it fresh, quick stamping off (BUILD-BOOK 3.1a, 4.7)
        let changed = i != head.mode.rawValue
        if changed { head.quickStamp = false }
        head.mode = HeadState.Mode(rawValue: i)!
        lastTick = i
        withAnimation(Motion.chrome) { at = CGFloat(i) }
        // (a turn that settles back on the same mode, e.g. a pull straight down on the dot, clicks nothing)
        if changed { Feel.notch() }
    }
}

/// THE FIRST TOOL IS THE DOT, BECOME A TOOL: as the capsule reaches it, the black dot draws in to the tools' own size
/// and hollows into the same ring the other three are, one shape changing (a solid circle is a ring as thick as its
/// radius); on, it is filled the way the others are when on. Closing is the same in reverse, ending as the dot
/// exactly.
private struct FirstTool: View, Animatable {
    /// how far the tools capsule is out (ToolsCapsule's p)
    var p: CGFloat
    /// how far the capsule's end goes, from the plus to the dot (ToolsCapsule's full)
    var full: CGFloat
    /// 0: off, 1: on
    var lit: CGFloat
    var ink: Color
    /// the icon's ink inside the tools' glass (the dot's is the map's)
    var glassInk: Color = Palette.ink
    /// its icon: quick stamping's stamp, or in Pins the quick route's
    var key = "quick"
    /// it cannot act here: its icon at 30%, as the other tools
    var dead = false

    /// the capsule's end reaches the dot over the last quarter of its way out: the dot changes over exactly that
    static let start: CGFloat = 0.75

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(p, lit) }
        set { p = newValue.first; lit = newValue.second }
    }

    var body: some View {
        // the dot's own size: the wheel draws it 30 points on the 9-unit icon box, so the circle is 8/9 of that
        let dot: CGFloat = 30 * 8 / 9
        // The capsule's end changes one for the other: the dot outside it, the icon inside, both cut by the same moving
        // edge, so nothing fades or shrinks. On, the dot stays behind the icon and the icon is white
        let end = full * (1 - p)
        if p > Self.start {
            ZStack {
                Circle().fill(ink).frame(width: dot, height: dot)
                    .frame(width: 44, height: 44)
                    .mask { if lit > 0.5 { Rectangle() } else { CapsuleEnd(x: end, outside: true).fill(style: FillStyle(eoFill: true)) } }
                Icon5(key: key, ink: lit > 0.5 ? (ink == Palette.white ? Palette.ink : Palette.white) : glassInk, size: 17)
                    .opacity(dead ? 0.3 : 1)
                    .animation(Motion.quick, value: dead)
                    .frame(width: 44, height: 44)
                    .mask { if lit > 0.5 { Rectangle() } else { CapsuleEnd(x: end) } }
            }
        } else if lit > 0.5 {
            // quick stamping left on with the tools away: its stamp stays on the dot in white, so a tap on the map is
            // seen to stamp
            Icon5(key: key, ink: ink == Palette.white ? Palette.ink : Palette.white, size: 17)
        }
    }
}

/// The tools capsule's round end over a 44 pt slot, `x` in from where it stands when it is all the way out; or all of
/// the slot but it (filled even-odd)
private struct CapsuleEnd: Shape {
    var x: CGFloat
    var outside = false
    func path(in r: CGRect) -> Path {
        var q = Path(roundedRect: CGRect(x: r.minX + x, y: r.minY, width: r.width * 4, height: r.height), cornerRadius: r.height / 2, style: .circular)
        if outside { q.addRect(CGRect(x: r.minX, y: r.minY, width: r.width * 6, height: r.height)) }
        return q
    }
}

/// The wheel's face at one position (animatable, so the fills follow the turn frame by frame).
struct WheelFace: View, Animatable {
    var at: CGFloat
    var reveal: CGFloat
    var ink: Color
    /// the glyphs on the wheel, first to last (the Map's four modes; the Lists tab's four kinds)
    var keys: [String] = HeadState.Mode.allCases.map(\.key)
    /// the first tool is drawn in the top glyph's place (it starts and ends as exactly that dot)
    var cover: CGFloat = 0
    /// the AI or gear morph is drawn in the top glyph's place
    var hideTop = false

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(at, reveal), cover) }
        set { at = newValue.first.first; reveal = newValue.first.second; cover = newValue.second }
    }

    private let radius: CGFloat = 70
    private let spacing: Double = 30

    var body: some View {
        ZStack {
            ForEach(0 ..< keys.count, id: \.self) { m in
                let d = Double(CGFloat(m) - at)
                let rad = d * spacing * .pi / 180
                let away = CGFloat(min(abs(d), 2))
                // full size at the top, two thirds one step away, gone two away (it shrinks, never fades)
                let size = away <= 1 ? 1 - 0.36 * away : 0.64 * (2 - away)
                // at the top a full circle; one step away its own unselected shape; in between, as far as it has come
                let fill = max(0, 1 - away)
                // only the one at the top shows when the wheel is at rest
                let shown = (cover > FirstTool.start || hideTop) && abs(d) < 0.5 ? 0 : max(fill > 0.5 ? 1 : 0, reveal)
                Icon5Still(key: keys[m], progress: fill, ink: ink, size: 30)
                    .scaleEffect(max(0.001, size * shown))
                    .offset(x: radius * CGFloat(sin(rad)) * shown, y: radius * (1 - CGFloat(cos(rad))) * shown)
            }
        }
    }
}

extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}

nonisolated enum ResultKey: Hashable { case place(Int), miss, setting(String), region(String), town(String), anyRegion(String), thing(String), pin(UUID), set(MapController.PlacesPick), item(String), continent(String) }

/// a search result's slot: how open it is (0 shut, 1 the row's full 44 pt) on the quick curve, moved by our own clock
/// so the rows are always laid out from where every slot is at that moment: a row's top is the sum of the slots above
/// it, and the box's bottom edge is the sum of them all. (SwiftUI's own animations failed here three ways: a removal
/// transition froze the row's layout, a transition's modifier wrapped the row's y too, and rows placed at their final
/// y overlapped slots still closing when letters came faster than the curve.) The curve is `Motion.quick`'s: a
/// critically damped spring of response 0.26 s (0.2 s with Reduce Motion), retargeted from its value and speed.
struct ResultSlot {
    var x0: Double, v0: Double, t0: Double, to: Double
    static var w: Double { 2 * .pi / (Motion.reduce ? 0.2 : 0.26) }
    func at(_ t: Double) -> (x: Double, v: Double) {
        let w = Self.w, dt = max(0, t - t0), d = x0 - to, b = v0 + w * d, e = exp(-w * dt)
        return (to + (d + b * dt) * e, (b - w * (d + b * dt)) * e)
    }
}

/// The search results: the places whose name, formal name, other names or the names people type match. The box is the
/// field's own width, under it.
private struct ResultMenu: View {
    let i: Int
    let id: String?
    let map: MapController
    let head: HeadState

    var body: some View {
        if let water = head.water, let id {
            let r = map.screenRect(of: i)
            if let m = ContentView.countryMenu(i, at: CGPoint(x: r.midX, y: r.midY), map: map, water: water, head: head,
                                               fromSearch: true) {
                MenuBridge(menu: m, before: { title in
                    if !["Stamp", "Unstamp", "Wish", "Unwish", "Share"].contains(title) { head.searching = false }
                })
                .id(id)
            }
        }
    }
}

struct SearchResults: View {
    let map: MapController
    @Bindable var head: HeadState
    var pick: (Int) -> Void
    /// how far search is open: the box is that much of its height, growing down from under the field, and as wide as
    /// the field is at that moment (it grows out from under the search circle with it); its rows keep their full width
    /// and are uncovered, never squeezed
    var reveal: CGFloat = 1
    var width: CGFloat = 0
    var fullWidth: CGFloat = 0
    /// from the search circle's top to the results' top: the rows stay where they will rest while the box (which starts
    /// as the circle) flows down over them, so none is ever seen inside the circle
    var gap: CGFloat = 0
    /// the lowest the box may reach with the keys down: the top of the sheet under it (critic 18 Dec: with no keys there
    /// was no limit, and eight tall rows on an SE ran off the screen where nothing could scroll to them)
    var floor: CGFloat = .greatestFiniteMagnitude
    /// THE ROOM ABOVE THE KEYS (critic 18 Dec: rows 6 to 8 sat under the keyboard and could not be tapped, the list had no
    /// scroll): the keyboard's top and the box's own top, both on the screen; the box stops above the keys and its rows
    /// scroll in it, the keys going down as they scroll (as Apple Maps' list does)
    @State private var keysTop: CGFloat?
    @State private var boxTop: CGFloat = 0

    #if DEBUG
    static func timed<T>(_ what: String, _ f: () -> T) -> T {
        let t = CACurrentMediaTime(); let v = f(); let ms = (CACurrentMediaTime() - t) * 1000
        if ms > 8 { NSLog("wya searchtime %@ %.0f ms", what, ms) }
        return v
    }
    #else
    static func timed<T>(_ what: String, _ f: () -> T) -> T { f() }
    #endif

    var body: some View {
        let typed = !head.query.trimmingCharacters(in: .whitespaces).isEmpty
        let hits = Self.timed("matches") { typed ? Self.matches(map: map, query: head.query) : Self.suggestions(map: map) }
        // a typo with no match: the nearest place, as a row of its own the index first; with nothing there, Apple
        // Intelligence's pick among the nearest names, once it has answered
        let near = Self.timed("nearest") { hits.isEmpty && typed ? Self.nearest(map: map, query: head.query) : nil }
        let guess = near ?? (hits.isEmpty && typed && smart?.q == head.query ? smart?.i : nil)
        // rows keyed by place, so a row that stays moves to its new y (A1.13); a guess is its place's own row, so
        // "Fra" to keeps the France row and only its note rolls to with Map settings open, the field searches the
        // settings (Part 3.4, 5.11)
        let settingHits = head.settingsOpen ? SettingsSearch.hits(head.query, map: map) : []
        // on a region map the field finds the country's regions at every level (6.5)
        let regionHits = map.regionScene != nil && !head.settingsOpen && typed
            ? RegionSearch.hits(head.query, place: map.regionScene!.id) : []
        // over Regions' menu the field filters the menu's own rows instead (6.3, A6.6)
        // (and after them the other countries found, 11 Dec: "France" typed over Algeria's map said No results; a
        // country picked there opens its own region map)
        let otherCountries: [ResultKey] = map.regionScene.map { sc in hits.filter { $0 != sc.place }.prefix(4).map { .place($0) } } ?? []
        let baseKeys: [ResultKey] = map.regionScene != nil && !head.settingsOpen
            ? (typed ? (regionHits.isEmpty && otherCountries.isEmpty ? [.miss] : regionHits.map { .region($0.key) } + otherCountries) : [])
            : head.filtersMenu && !head.settingsOpen ? [] : head.settingsOpen
            ? (typed ? (settingHits.isEmpty ? [.miss] : settingHits.map { .setting($0.id) }) : [])
            : hits.isEmpty ? (typed ? [guess.map { .place($0) } ?? .miss] : []) : hits.map { .place($0) }
        // PLACES (7.4's head): towns first, the open country's before everywhere else's, then the maps (countries) by name
        let placesSearch = map.placesMode && map.regionScene == nil && !head.settingsOpen
        // (Pins finds the same places, to go to them on Apple's map: a pin tool that finds only your own pins and
        // countries cannot be taken to Paris or the Eiffel Tower)
        let spotSearch = placesSearch || (map.pinsMode && !head.settingsOpen)
        let _ = spotSearch ? TownIndex.shared.load() : ()
        let onCountries = !spotSearch && map.regionScene == nil && !head.settingsOpen && !head.filtersMenu
        let townHits = Self.timed("towns") { spotSearch && typed ? Self.townsFor(head.query, open: map.placeOpenID)
            : onCountries && typed ? Self.townsFor(head.query, open: nil).filter { t in
                t.people >= 50_000 || t.people >= 500 && t.name.townFolded == head.query.trimmingCharacters(in: .whitespaces).townFolded
            }.enumerated().sorted { x, y in
                // (the small ones by how many languages name them, the known one first: Santorini's Oía, named in six,
                // before Oiã in Portugal, more peopled and named in none)
                let bx = x.element.people >= 50_000, by = y.element.people >= 50_000
                if bx != by { return bx }
                if !bx {
                    let nx = TownIndex.shared.otherNames(x.element.id).count, ny = TownIndex.shared.otherNames(y.element.id).count
                    if nx != ny { return nx > ny }
                }
                return x.offset < y.offset
            }.map(\.element) : [] }
        // (and on the Countries map: the best known sights too, the Eiffel Tower, a tap showing them in Places)
        let sightSearch = !placesSearch && !map.pinsMode && map.regionScene == nil && !head.settingsOpen && !head.filtersMenu
        let _ = spotSearch || sightSearch ? ThingIndex.shared.load() : ()
        // (the towns with them: a sight's row says the country it stands in only once they are read, and its stamp
        // waits for them, so the two read them together and agree from the first search, 2 Dec critic)
        let _ = sightSearch ? TownIndex.shared.load() : ()
        // (the sets' own places: the parks, peaks, lakes and the rest of Places' menu, the set looked at first)
        let _ = map.pinsMode || sightSearch ? CollectionStore.shared.load() : ()
        let spelled = Self.spelledOut(head.query)
        let itemTyped = Self.timed("sets") { (spotSearch || sightSearch) && typed ? CollectionStore.shared.find(head.query, first: map.placesCollection) : [] }
        let itemHits = itemTyped.isEmpty && (spotSearch || sightSearch) && typed && spelled != head.query
            ? CollectionStore.shared.find(spelled, first: map.placesCollection) : itemTyped
        // (a near spelling only with nothing else found: found Vinson Massif, then Tinson Pen Aerodrome)
        // (a sight that bears the very name of a city of its country, 100,000 and more, is that city, 3 Dec: "prague"
        // listed Prague the city, Prague the region, and again "Prague · Czechia", Wikidata's entry for the city)
        let isCityItself = { (h: ThingIndex.Hit) in
            townHits.contains { t in t.people >= 100_000 && t.file.lowercased() == h.file.lowercased() && t.name.townFolded == h.name.townFolded }
        }
        let thingHits00 = Self.timed("things") { (spotSearch || sightSearch) && typed
            ? Self.thingHits(head.query, spelled: spelled, open: map.placeOpenID, near: itemHits.isEmpty).filter { !isCityItself($0) } : [] }
        // (but one of the very best known sights a letter off still comes after a set's place: a national park of one
        // spelling hid the tower of the other; a lesser near match, an aerodrome, still never does)
        let thingHits0 = !thingHits00.isEmpty || itemHits.isEmpty || !(spotSearch || sightSearch) || !typed
            || head.query.trimmingCharacters(in: .whitespaces).count < 4 ? thingHits00
            : Array(ThingIndex.shared.hits(head.query, open: map.placeOpenID, near: true).filter { h in
                h.fame >= 3 && (1...6).contains(h.kind) && !itemHits.contains { $0.item.name.townFolded == h.name.townFolded }
            }.prefix(1))
        let typedFolded = head.query.trimmingCharacters(in: .whitespaces).townFolded
        let thingsNearOnly = !thingHits0.isEmpty && !thingHits0.contains { $0.name.townFolded.contains(typedFolded) }
        let townGuess0 = (spotSearch || onCountries) && typed && townHits.isEmpty && hits.isEmpty && itemHits.isEmpty && guess == nil
            && (thingHits0.isEmpty || thingsNearOnly) ? TownIndex.shared.guess(head.query) : nil
        // (only as near as the sights found or nearer: "eifel" is the Eiffel Tower, one slip, not Kiel, two)
        let townGuess = townGuess0.flatMap { g in
            thingHits0.isEmpty || ThingIndex.nearness(head.query, g.name) <= ThingIndex.nearness(head.query, thingHits0[0].name) ? g : nil
        }
        // COUNTRIES (1.10, D12): the countries found, then regions everywhere (the first two levels), up to eight rows
        let countriesSearch = !placesSearch && map.regionScene == nil && !head.settingsOpen && !head.filtersMenu
        let _ = countriesSearch ? RegionIndex.shared.load() : ()
        // (the towns' index too: it tells the regions' search how many people live in each)
        let _ = countriesSearch ? TownIndex.shared.load() : ()
        // (a country's finer level, its municipalities or communes, only from four letters typed or named whole: three
        // letters filled four rows of seven with small municipalities of another country)
        let regionTyped = head.query.trimmingCharacters(in: .whitespaces).townFolded
        // (never a territory found again as a region of its sovereign)
        let territoryNames = Set(hits.compactMap { i in map.world.flatMap { w in
            Territories.sovereign[w.places[i].id.lowercased()].map { w.places[i].n.townFolded + "|" + $0 } } })
        let anyRegionHits = Self.timed("regions") { countriesSearch && typed ? Self.regionHits(head.query).filter {
            ($0.row < 2 || regionTyped.count >= 4 || $0.name.townFolded == regionTyped)
                && !territoryNames.contains($0.name.townFolded + "|" + $0.place.lowercased())
                // (never a region inside one of its own name, the same place again, 3 Dec: "berlin" listed the state
                // Berlin and below it "Berlin, Berlin", its one district; Hamburg, Vienna the same)
                && ($0.parent.isEmpty || $0.parent.townFolded != $0.name.townFolded)
        } : [] }
        let _ = Self.readOutlines(anyRegionHits, query: regionTyped)
        // (two sights at most, the known ones, after the countries; a sight found means no country) (sights only:
        // landmarks, mountains, water, nature, spots, never a station, an airport or a hotel; a region named as typed
        // before them, "paris" the city first, the rest after)
        let whole0 = head.query.trimmingCharacters(in: .whitespaces).townFolded
        // (a city people know, typed whole: its universities are no sights of it, 26 Nov: "new york" listed New York
        // University among the city's sights; "harvard" still finds Harvard University)
        let cityTyped = townHits.contains { t in
            let n = t.name.townFolded
            // (or begun, from four letters: a university is no sight of a known city whose name is being typed)
            return (n == whole0 || n == whole0 + " city" || whole0.count >= 4 && n.hasPrefix(whole0))
                && Self.famousCityNames().contains(n + "|" + t.file.lowercased())
        }
        // (a sight found only by a near spelling stays out when several places that really start with what was typed
        // were found: five letters led with a stadium one letter off, above three places that start with them; a
        // single such place still leaves the near sight its row)
        let beginsTyped = { (n: String) -> Bool in let f = n.townFolded; return f.hasPrefix(whole0) || f.contains(" " + whole0) }
        let placesBegin = anyRegionHits.filter { beginsTyped($0.name) }.count + townHits.filter { beginsTyped($0.name) }.count >= 2
        let thingSights = sightSearch ? thingHits0.filter { ($0.fame >= 3 || $0.fame >= 2 && $0.name.townFolded == whole0) && (1...6).contains($0.kind)
            && !(cityTyped && PlacePageState.isStudy($0.name))
            && (!placesBegin || $0.name.townFolded.contains(whole0)) }.prefix(2) : []
        let sightIDs = Set(thingSights.map(\.id)), fold0 = head.query.trimmingCharacters(in: .whitespaces).townFolded
        let setSights = sightSearch ? itemHits.filter { f in
            let n = f.item.name.townFolded
            // (not one a region or town of its name in its country already says: "bali" listed Bali, Indonesia twice,
            // the province and the island)
            let twin = anyRegionHits.contains { $0.place.lowercased() == f.item.cc && $0.name.townFolded == n }
                || townHits.contains { $0.file.lowercased() == f.item.cc && $0.name.townFolded == n }
                // (or a country found of its name, 3 Dec: Greenland the territory and Greenland the island)
                || hits.contains { i in map.world.map { $0.places[i].id.lowercased() == f.item.cc.lowercased() && $0.places[i].n.townFolded == n } ?? false }
            return !twin && !sightIDs.contains(f.item.id) && (n.hasPrefix(fold0) || n.contains(" " + fold0) || n.hasWordsApart(fold0)) && (n == fold0 || fold0.count >= 4 || f.item.fame >= 3)
        } : []
        let setNamed = setSights.filter { $0.item.name.townFolded == fold0 }
        // (only when none better known was found: put Kyiv's Golden Gate over the Golden Gate Bridge)
        let topFame = thingSights.map(\.fame).max() ?? 0
        let thingNamed = thingSights.filter { $0.name.townFolded == fold0 && $0.fame >= topFame }
        let sights = Array((setNamed.map { ResultKey.item($0.key) } + thingSights.filter { t in !thingNamed.contains { $0.id == t.id } }.map { ResultKey.thing($0.key) }
            + setSights.filter { $0.item.name.townFolded != fold0 }.map { ResultKey.item($0.key) }).prefix(2))
        let lowSights = Set(thingSights.filter { $0.fame < 3 }.map { ResultKey.thing($0.key) } + setSights.filter { $0.item.fame < 3 }.map { ResultKey.item($0.key) })
        let typedFold = head.query.townFolded
        let namedRegions = anyRegionHits.filter { $0.name.townFolded.hasPrefix(typedFold) }
        // (a region named "Canton of <it>", "County of <it>" and the like is named as typed, 26 Nov: "lucerne" listed the
        // Canton of Lucerne last, after two villages in America: its names are Luzern and Canton of Lucerne)
        let ofTyped = anyRegionHits.filter { r in
            let n = r.name.townFolded
            guard let of = n.range(of: " of "), n[of.upperBound...] == typedFold else { return false }
            return ["canton", "county", "province", "state", "region", "department", "district", "governorate",
                    "prefecture", "municipality", "parish", "oblast", "voivodeship"].contains(String(n[..<of.lowerBound]))
        }
        let otherRegions = anyRegionHits.filter { !$0.name.townFolded.hasPrefix(typedFold) && !ofTyped.contains($0) }
        // (: a traveller types a city: big towns, 50,000 people and more, found by their own or other names ( is
        // Luzern), two at most; and a name typed whole leads: "bali" is Bali before Belize, a country that only looks
        // like it)
        let townFold0 = Self.spelledOut(head.query).townFolded
        // (in tiers: a big town, 50,000 and more, named as typed; a big one whose other name is it ( is Luzern, which
        // two small Lucernes in California had pushed off); a small one named as typed (Santorini's Oía); then the
        // rest in their order (Goiânia only holds "oia"))
        // (a city people know, named as typed, before bigger ones of its name, 25 Nov: "valencia" led with Venezuela's
        // and California's, Spain's fifth)
        let knownCities = Self.famousCityNames()
        // (a city people know that starts with what was typed comes before a town nobody knows that is named it, 2 Dec:
        // typing san gave San in Mali second and never San Francisco or San Diego)
        let tier = { (t: TownIndex.Hit) -> Int in
            let n = t.name.townFolded, own = n == typedFold || n == townFold0, big = t.people >= 50_000
            let known = knownCities.contains(n + "|" + t.file.lowercased())
            if big && own { return known ? -1 : 1 }
            if known && t.people >= 200_000 && (n.hasPrefix(typedFold) || n.hasPrefix(townFold0)) { return 0 }
            if big && TownIndex.shared.otherNames(t.id).contains(where: { $0 == typedFold || $0 == townFold0 }) { return 2 }
            return own ? 3 : 4
        }
        let rankedTowns = countriesSearch && typed ? townHits.enumerated().sorted { x, y in
            let tx = tier(x.element), ty = tier(y.element)
            return tx != ty ? tx < ty : x.offset < y.offset
        }.map(\.element) : []
        let bigTowns = Array(rankedTowns.prefix(2))
        let w0 = map.world
        // (a country one of whose later words starts with it counts too, after those that start with it, from three
        // letters)
        let countryStarts0 = hits.filter { i in w0.map { $0.places[i].n.townFolded.hasPrefix(typedFold) || $0.aliases[typedFold] != nil } ?? false }
        // (a word that only says what kind of place it is never counts)
        let kindWords: Set<Substring> = ["islands", "island", "isles", "republic", "united", "states", "kingdom", "federated",
                                         "democratic", "new", "saint", "st", "of", "and", "the", "territory", "territories", "city"]
        let countryWords = typedFold.count < 3 ? [] : hits.filter { i in
            // (its second word, or one straight after "and")
            guard !countryStarts0.contains(i), let w = w0 else { return false }
            let ws = w.places[i].n.townFolded.split(whereSeparator: { !$0.isLetter })
            return ws.indices.dropFirst().contains { k in
                (k == 1 || ws[k - 1] == "and") && !kindWords.contains(ws[k]) && ws[k].hasPrefix(typedFold)
            }
        }
        let countryStarts = countryStarts0 + countryWords
        // (the places found that are no country and not named as typed whole: territories, Mount Athos for "mount")
        let minorStarts = Set(countryStarts.filter { i in
            w0.map { $0.places[i].k != "country" && $0.places[i].n.townFolded != typedFold } ?? false
        })
        let countryOthers = hits.filter { !countryStarts.contains($0) }
        let wholeCountry = countryStarts.first { i in w0.map { $0.places[i].n.townFolded == typedFold || $0.aliases[typedFold] == $0.places[i].id } ?? false }
        let countryCities = Self.timed("cities") { countriesSearch && typed ? wholeCountry.flatMap { i in w0.map { Self.citiesOf($0.places[i].id) } } ?? [] : [] }
        let exactNamed = namedRegions.filter { $0.name.townFolded == typedFold }
        let exactRegions = exactNamed + ofTyped
        // (a small region that only starts with it comes after a country found by a near spelling: "rome" listed
        // Romelândia and Romeas Haek before Romania)
        let small = countryOthers.isEmpty || !TownIndex.shared.ready ? Set<RegionIndex.Hit>()
            : Set(namedRegions.filter { RegionIndex.shared.people($0) < 100_000 })
        let namedRest = namedRegions.filter { $0.name.townFolded != typedFold && !small.contains($0) }
        let smallRest = namedRegions.filter { $0.name.townFolded != typedFold && small.contains($0) }
        // (a town leads only by its own name, typed whole or a big town's start; one found by another name, Luzern
        // for, comes after the sights: Bari's other name "Bali" never put it before Bali. A town that is also a
        // region of that name in its country, Paris, is shown once, as the region)
        // (the cities of 100,000 and more found, as name and country: a region of one's name is never a small one)
        let cityNamed = Dictionary(townHits.filter { $0.people >= 100_000 }.map { ($0.name.townFolded + "|" + $0.file.lowercased(), $0.people) }, uniquingKeysWith: max)
        // (only a region that is the town itself is the town: the Lisbon District, two million people in many towns, stood
        // alone for "lisbon" and the city of Lisbon was never listed, 3 Dec; Paris the département is Paris the city)
        let sameAsRegion = { (t: TownIndex.Hit) in anyRegionHits.contains { r in
            guard r.place.lowercased() == t.file.lowercased(), r.name.townFolded == t.name.townFolded else { return false }
            return Self.regionIsTown(r, t)
        } }
        let fullFold = Self.spelledOut(head.query).townFolded
        let sightNames = Set(thingSights.map { $0.name.townFolded + "|" + $0.file.lowercased() })
        // (the best known sights' own quarter too, up to 200,000 people and within 15 km of the sight: "sagrada" listed
        // the Sagrada Família and again, last, Barcelona's district of that name; a town of the name elsewhere stays)
        let bestSights = thingSights.filter { $0.fame >= 3 }
        let shadowed = { (t: TownIndex.Hit) -> Bool in
            let n = t.name.townFolded, f = t.file.lowercased()
            if t.people < 50_000 && sightNames.contains(n + "|" + f) { return true }
            guard t.people < 200_000 else { return false }
            return bestSights.contains { s in
                guard s.name.townFolded == n, s.file.lowercased() == f else { return false }
                let dy = (s.lat - t.lat) * 111, dx = (s.lon - t.lon) * 111 * cos(t.lat * .pi / 180)
                return dx * dx + dy * dy < 15 * 15
            }
        }
        // (one of a name in one division: had two rows)
        // (half typed, a big one or one people know, 24 Dec: "tole" had Ohio's Toledo and never Spain's)
        let knownTowns = Self.famousCityNames()
        var townSeen = Set<String>()
        let exactTowns = Array(rankedTowns.filter { !shadowed($0) }
            .filter { townSeen.insert($0.name.townFolded + "|" + $0.file.lowercased() + "|" + $0.region.townFolded).inserted }
            .filter { !sameAsRegion($0) && ($0.name.townFolded == typedFold || $0.name.townFolded == fullFold
            || (($0.people >= 200_000 || Self.isKnown($0, in: knownTowns)) && ($0.name.townFolded.hasPrefix(typedFold) || $0.name.townFolded.hasPrefix(fullFold)))) }.prefix(2))
        // (a "Canton of <it>" does not hold back a big town known by the name: Luzern for "lucerne")
        let otherTowns = exactNamed.isEmpty && countryStarts.isEmpty && exactTowns.allSatisfy({ $0.people < 50_000 })
            ? Array(bigTowns.filter { t in !sameAsRegion(t) && !exactTowns.contains { $0.id == t.id } && !shadowed(t) }.prefix(1)) : []
        let begins = { (s: String) -> Bool in let f = s.townFolded; return f.hasPrefix(typedFold) || f.contains(" " + typedFold) }
        let anyBegins = anyRegionHits.contains { begins($0.name) } || thingHits0.contains { begins($0.name) } || !setSights.isEmpty
            || townHits.contains { begins($0.name) }
        let guessLead: [ResultKey] = hits.isEmpty && !anyBegins ? guess.map { [ResultKey.place($0)] } ?? [] : []
        let mapKeys0: [ResultKey] = anyRegionHits.isEmpty && sights.isEmpty && thingNamed.isEmpty && bigTowns.isEmpty && countryCities.isEmpty ? baseKeys
            : !guessLead.isEmpty ? Array((guessLead + Self.countryKeys(typed: typedFold, starts: countryStarts, cities: countryCities, towns: exactTowns, exact: exactRegions,
                               named: namedRest, sights: sights, otherTowns: otherTowns,
                               others: Array(countryOthers.prefix(max(1, 8 - anyRegionHits.count - sights.count - bigTowns.count))),
                               small: smallRest, rest: otherRegions, named0: setNamed.map { ResultKey.item($0.key) } + thingNamed.map { ResultKey.thing($0.key) }, low: lowSights,
                               cityNamed: cityNamed, minor: minorStarts)).prefix(8))
            : Self.countryKeys(typed: typedFold, starts: countryStarts, cities: countryCities, towns: exactTowns, exact: exactRegions,
                               named: namedRest, sights: sights, otherTowns: otherTowns,
                               others: Array(countryOthers.prefix(max(1, 8 - anyRegionHits.count - sights.count - bigTowns.count))),
                               small: smallRest, rest: otherRegions, named0: setNamed.map { ResultKey.item($0.key) } + thingNamed.map { ResultKey.thing($0.key) }, low: lowSights,
                               cityNamed: cityNamed, minor: minorStarts)
        // A CITY PEOPLE KNOW, TYPED WHOLE AND LEADING: its two best known sights straight under it, as Apple's Maps
        // lists them (26 Nov: "paris" gave Paris, Notre-Dame and Disneyland, then Parisi in Brazil and a parish in
        // Dominica, and never the Eiffel Tower or the Louvre, whose names don't hold the word)
        let leadCity: TownIndex.Hit? = countriesSearch && typed ? townHits.first { t in
            let n = t.name.townFolded
            return (n == typedFold || n == townFold0 || n == typedFold + " city") && knownCities.contains(n + "|" + t.file.lowercased())
        } : nil
        let cityLeads: Bool = {
            guard let c = leadCity, let k = mapKeys0.first else { return false }
            switch k {
            case .town(let r): return r == c.key
            case .anyRegion(let r): return anyRegionHits.contains { $0.key == r && $0.place.lowercased() == c.file.lowercased() && $0.name.townFolded == c.name.townFolded }
            default: return false
            }
        }()
        // (its own best two, moved up from further down when already listed: Sydney's Opera House and bridge had
        // come below Sydney in Canada; a set's place of the same name stands for it)
        let shownItems = Set(mapKeys0.compactMap { k -> String? in if case .item(let r) = k { return r } else { return nil } })
        let setNames = Set(itemHits.filter { shownItems.contains($0.key) }.map { $0.item.name.townFolded })
        let citySights: [ThingIndex.Hit] = cityLeads ? leadCity.map { c in
            Array(ThingIndex.shared.best(lat: c.lat, lon: c.lon).filter { h in
                !setNames.contains(h.name.townFolded) && h.name.townFolded != c.name.townFolded
            }.prefix(2))
        } ?? [] : []
        let thingHits = thingHits0 + citySights.filter { h in !thingHits0.contains { $0.key == h.key } }
        // (a kind of place typed whole leads, as Places' search has it: its row opens those places on the map)
        let kindLead: [ResultKey] = countriesSearch && typed && wholeCountry == nil ? Self.typeWhole(head.query).map { [ResultKey.set(.collection($0))] } ?? [] : []
        var keySeen = Set<ResultKey>()
        let mapKeys1: [ResultKey] = !kindLead.isEmpty ? Array((kindLead + mapKeys0).prefix(8))
            : citySights.isEmpty ? mapKeys0
            : Array(([mapKeys0[0]] + citySights.map { ResultKey.thing($0.key) } + mapKeys0.dropFirst()).filter { keySeen.insert($0).inserted }.prefix(8))
        // A MOUNTAIN TYPED BY ITS NAME LEADS, as on Apple's Maps (kilimanjaro gave the region, the park, then the
        // mountain): Mount, Mt, Mont or Monte and the word typed whole; a country typed whole stays first
        let typedWhole = typedFold.trimmingCharacters(in: .whitespaces)
        // (from the peaks' set or the sights: Mount Kilimanjaro is the set's)
        let mountName = { (n: String) in ["mount ", "mt ", "mt. ", "mont ", "monte "].contains { n.townFolded == $0 + typedWhole } }
        let mountKey: ResultKey? = !(countriesSearch && typed && !typedWhole.isEmpty) ? nil
            : itemHits.first { mountName($0.item.name) }.map { ResultKey.item($0.key) }
            ?? thingHits.first { mountName($0.name) }.map { ResultKey.thing($0.key) }
        let mapKeys2: [ResultKey] = {
            guard let m = mountKey, mapKeys1.first != m else { return mapKeys1 }
            if case .place(let i) = mapKeys1.first, map.world?.places[i].n.townFolded == typedWhole { return mapKeys1 }
            return [m] + mapKeys1.filter { $0 != m }
        }()
        // (one place once: a set's place and a sight of the same Wikidata id, Mount Fuji and Mount Everest, were two rows)
        let setIDs = Set(mapKeys2.compactMap { k -> String? in if case .item(let r) = k { return r.split(separator: "|").last.map(String.init) } else { return nil } })
        let mapKeys: [ResultKey] = Array(mapKeys2.filter { k in
            if case .thing(let r) = k { return !setIDs.contains(String(r.dropFirst(5))) } else { return true }
        }.prefix(8))
        #if DEBUG
        let _ = NSLog("wya searchcity %@ leads %@ sights %@", leadCity?.name ?? "-", cityLeads ? "yes" : "no", citySights.map(\.name).joined(separator: ","))
        #endif
        let _ = Self.logKeys(mapKeys, townHits)
        // PINS (8.2's head): your pins first (by their name or place, names starting with what was typed first), then
        // the countries, which Apple's map frames
        let pinsSearch = map.pinsMode && !head.settingsOpen
        let pinHits = pinsSearch && typed ? Self.pinMatches(head.query) : []
        // the places found, in Places' order (Pins: after your pins, and without the types of place, which are Places')
        let spots: () -> [ResultKey] = {
                // a country typed by a name people use for it ("UK",) or by its own whole name leads; then the towns;
                // then the other countries found
                let q = head.query.trimmingCharacters(in: .whitespaces).lowercased()
                // (and a country that is also a town of its name in it leads it, as when typed whole)
                let lead = hits.filter { i in
                    guard let w = map.world else { return false }
                    let p = w.places[i], n = p.n.townFolded
                    return w.aliases[q].flatMap { w.placeIndex[$0] } == i || p.n.lowercased() == q
                        || townHits.prefix(3).contains { $0.name.townFolded == n && $0.file.lowercased() == p.id.lowercased() }
                }
                let rest = hits.filter { !lead.contains($0) }
                // a thing found by its code ("JFK") leads too; then the towns, the things, the other countries
                // (only when no big town starts with it: a code that is also the start of a city's name waits)
                let coded = (thingHits.first.map { ThingIndex.shared.byCode($0, head.query) } ?? false)
                    && !townHits.contains { $0.people >= 300_000 && $0.name.townFolded.hasPrefix(head.query.trimmingCharacters(in: .whitespaces).townFolded) }
                // (a thing that is a set's place found too is that place, once)
                // (and a set's place that is a country found too, by name and country, is that country's row, 3 Dec:
                // a search for Greenland listed Greenland the territory and Greenland the island, one under the other)
                let placeKeys = Set(hits.compactMap { i in map.world.map { $0.places[i].n.townFolded + "|" + $0.places[i].id.lowercased() } })
                // (or a town found of its name there, its territory's sovereign counted as there)
                let twin = { (f: CollectionStore.Found) in
                    let n = f.item.name.townFolded, cc = f.item.cc.lowercased()
                    return placeKeys.contains(n + "|" + cc) || townHits.contains { t in
                        let tf = t.file.lowercased()
                        return t.name.townFolded == n && (tf == cc || Territories.sovereign[tf] == cc)
                    }
                }
                let items = itemHits.prefix(3).filter { !twin($0) }.map { ResultKey.item($0.key) }
                let inSets = Set(itemHits.prefix(3).map(\.item.id))
                let things = thingHits.filter { !inSets.contains($0.id) }.map { ResultKey.thing($0.key) }
                // (a town found only by another name of its own, Kirkop for "krka", comes after the things: it stood
                // above Krka National Park. And the best known things, in 40 and more Wikipedias, lead the towns:
                // Yellowstone before West Yellowstone)
                let folded = head.query.trimmingCharacters(in: .whitespaces).townFolded
                let cut = Array(townHits.prefix(max(3, 8 - lead.count - things.count)))
                // (and one that has it only in the middle of a word, Reiffton for "eiff", comes after them too)
                let starts = { (s: String) -> Bool in
                    s.hasPrefix(folded) || s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0.hasPrefix(folded) }
                }
                let towns = cut.filter { starts($0.name.townFolded) }.map { ResultKey.town($0.key) }
                let others = cut.filter { !starts($0.name.townFolded) }.map { ResultKey.town($0.key) }
                // (a thing that has it only inside a word goes with those towns too, 2 Dec: typing andes listed the
                // Rheinisches Landesmuseum, Atocha-Almudena Grandes and an airport named for Henk Fernandes above San
                // Martín de los Andes)
                let thingStarts = { (k: ResultKey) -> Bool in
                    guard case .thing(let r) = k, let t = thingHits.first(where: { $0.key == r }) else { return true }
                    return starts(t.name.townFolded)
                }
                let known = thingHits.filter { $0.fame >= 3 && !inSets.contains($0.id) && starts($0.name.townFolded) }.prefix(2).map { ResultKey.thing($0.key) }
                // the types of place it names first ("lakes",, "f1"), then the places themselves
                let sets = map.pinsMode ? [] : Self.typeMatches(head.query).prefix(2).map { ResultKey.set(.collection($0)) }
                // (but a big one known so goes before small towns of the name, when nothing is named so itself, 26 Nov:
                // three American villages had come before Luzern; Bali keeps the island before Bari)
                let ownNamed = cut.filter { $0.name.townFolded == folded }
                // (none where a town of 50,000 and more bears the name itself, 3 Dec: "porto" in Portugal listed Bordeaux,
                // Santana and Nehe, each called Porto somewhere in GeoNames, under Porto)
                let ownBigNamed = ownNamed.contains { $0.people >= 50_000 }
                let otherNamed = ownBigNamed ? [] : cut.filter { $0.name.townFolded != folded && TownIndex.shared.otherNames($0.id).contains(folded) }
                let otherFirst = ownNamed.allSatisfy { $0.people < 50_000 } && !itemHits.prefix(3).contains { $0.item.name.townFolded == folded }
                // (a small town known so only by another name stays with the rest, 2 Dec: a search for lakes put Uniontown,
                // 3,309 people, one of whose other names is Lake, above Lakewood and its 155,984)
                // (three letters that are only another name of a town, its airport's code or a name in another tongue, wait
                // with the small towns behind the big towns whose own name starts with them)
                let codeStart = folded.count <= 3 && cut.contains { $0.people >= 300_000 && $0.name.townFolded.hasPrefix(folded) && $0.name.townFolded != folded }
                let codeOnly = codeStart ? otherNamed.filter { $0.people >= 50_000 } : []
                let bigOther = otherNamed.filter { $0.people >= 50_000 && !codeOnly.contains($0) }
                let named = otherFirst ? bigOther + ownNamed : ownNamed + bigOther
                let knownLeads = thingHits.contains { $0.fame >= 3 && !inSets.contains($0.id) && starts($0.name.townFolded) }
                // (and behind the big towns that start with it)
                let bigStart = cut.contains { $0.people >= 300_000 && $0.name.townFolded.hasPrefix(folded) && $0.name.townFolded != folded }
                let knownNames = Self.famousCityNames()
                let smallLater = named.filter { t in
                    knownLeads && t.people < 50_000
                        || bigStart && t.people < 300_000 && !knownNames.contains(t.name.townFolded + "|" + t.file.lowercased())
                }
                let whole = named.filter { $0.people >= 500_000 }.map { ResultKey.town($0.key) }
                    + itemHits.prefix(3).filter { $0.item.name.townFolded == folded && !twin($0) }.map { ResultKey.item($0.key) }
                    + thingHits.filter { $0.fame >= 2 && $0.name.townFolded == folded && !inSets.contains($0.id) }.prefix(1).map { ResultKey.thing($0.key) }
                    + named.filter { t in !smallLater.contains(t) }.map { ResultKey.town($0.key) }
                let big = cut.filter { $0.people >= 300_000 && $0.name.townFolded.hasPrefix(folded) }.prefix(2).map { ResultKey.town($0.key) }
                let lands = rest.filter { i in map.world.map { $0.places[i].n.townFolded.hasPrefix(folded) } ?? false }.prefix(2)
                let k = Array(sets) + lead.map { ResultKey.place($0) } + (coded && !things.isEmpty ? [things[0]] : []) + whole + Array(big)
                    + lands.map { ResultKey.place($0) } + Array(items) + Array(known) + (codeOnly + smallLater).map { ResultKey.town($0.key) }
                    + towns + things.filter(thingStarts) + others + things.filter { !thingStarts($0) }
                    + rest.prefix(max(2, 8 - cut.count - things.count - lead.count)).map { ResultKey.place($0) }
                // nothing found: the nearest town by spelling first, else the nearest country
                if let g = townGuess { return [.town(g.key)] + k }
                // (each once before the eight are counted: 's three towns of that name, listed twice, took the eight
                // rows' room and Luzern itself was cut)
                var once = Set<ResultKey>()
                var each = k.filter { once.insert($0).inserted }
                // (a city people know, leading: its own two best sights under it, as on the map, 26 Nov: New York had
                // a university and a marathon first, Dubai its business parks and no Burj Khalifa)
                if let first = each.first, case .town(let r) = first, let c = TownIndex.shared.hit(String(r.dropFirst(2))),
                   c.name.townFolded == folded || c.name.townFolded == folded + " city",
                   Self.famousCityNames().contains(c.name.townFolded + "|" + c.file.lowercased()) {
                    // (one listed as a set's place, Sydney's Opera House, is that row, moved up)
                    let listed = Dictionary(itemHits.filter { each.contains(.item($0.key)) }.map { ($0.item.name.townFolded, ResultKey.item($0.key)) },
                                            uniquingKeysWith: { a, _ in a })
                    let best = ThingIndex.shared.best(lat: c.lat, lon: c.lon)
                        .filter { $0.name.townFolded != c.name.townFolded }.prefix(2)
                        .map { listed[$0.name.townFolded] ?? ResultKey.thing($0.key) }
                    var again = Set<ResultKey>()
                    each = ([first] + best + each.dropFirst()).filter { again.insert($0).inserted }
                }
                return each.isEmpty ? [guess.map { .place($0) } ?? .miss] : Array(each.prefix(8))
        }
        let found: [ResultKey] = pinsSearch && typed
            ? { () -> [ResultKey] in
                // (your pins, four at most, then the places; only when there is neither)
                let pins = pinHits.prefix(4).map { ResultKey.pin($0.id) }
                let rest = spots()
                return Array((pins + (pins.isEmpty || rest != [.miss] ? rest : [])).prefix(8))
            }()
            : !placesSearch ? (townGuess.map { [.town($0.key)] + mapKeys.filter { $0 != .miss } } ?? mapKeys)
            : !typed ? []
            : typed ? spots() : baseKeys
        // A CONTINENT BY ITS NAME (critic 17 Dec: "europe" found nothing while the caption says Europe; Apple's Maps finds
        // it): on the Countries map, first, from three letters; its tap opens it as the caption's menu does
        let contFold: String = head.query.trimmingCharacters(in: .whitespaces).townFolded
        let contOn: Bool = onCountries && typed && contFold.count >= 3 && !map.appleChosen
        let contNames: [String] = contOn ? Self.continentNames.filter { (c: String) -> Bool in c.townFolded.hasPrefix(contFold) && map.world?.contViews[c] != nil } : []
        let continents: [ResultKey] = contNames.map { ResultKey.continent($0) }
        // (after the countries whose names it begins, the closer and more particular match, as Apple's Maps ranks: "nor"
        // put North America above Norway and the Search key opened the continent, and at "norw" its row went and every
        // row under it jumped up, critic 19 Dec; first where no country starts so, or the name is typed whole)
        let foundOn: [ResultKey] = found.filter { $0 != .miss }
        let leadN: Int = foundOn.prefix { k in
            guard case .place(let i) = k, let w = map.world, i < w.places.count else { return false }
            return w.places[i].n.townFolded.hasPrefix(contFold)
        }.count
        let whole: Bool = contNames.contains { $0.townFolded == contFold }
        let found2: [ResultKey] = continents.isEmpty ? found
            : whole || leadN == 0 ? continents + foundOn
            : Array(foundOn.prefix(leadN)) + continents + foundOn.dropFirst(leadN)
        // each result once: a region or a thing found by two of its names is one key, and a key twice in the rows drew
        // one of them blank (8 Nov)
        var seen = Set<ResultKey>()
        let keys = found2.filter { seen.insert($0).inserted }
        // each row's name (folded) and its country, for knowing the same place found again under another key (the
        // name alone let a "Victoria · Australia" row turn into "Victoria · Seychelles" in place, 18 Dec critic)
        let keyNames: [ResultKey: String] = Dictionary(keys.compactMap { k -> (ResultKey, String)? in
            let n: (String, String)?
            switch k {
            case .place(let i): n = map.world.flatMap { i < $0.places.count ? ($0.places[i].n, $0.places[i].id) : nil }
            case .town(let r): n = (townHits.first { $0.key == r } ?? countryCities.first { $0.key == r }).map { ($0.name, $0.file) }
            case .thing(let r): n = (thingHits.first { $0.key == r } ?? ThingIndex.shared.hit(String(r.dropFirst(5)))).map { ($0.name, $0.file) }
            case .anyRegion(let r): n = anyRegionHits.first { $0.key == r }.map { ($0.name, $0.place) }
            case .region(let r): n = regionHits.first { $0.key == r }.map { ($0.name, map.regionScene?.id ?? "") }
            case .item(let r): n = itemHits.first { $0.key == r }.map { ($0.item.name, $0.item.cc) }
            default: n = nil
            }
            return n.map { (k, $0.0.townFolded + "|" + $0.1.lowercased()) }
        }, uniquingKeysWith: { a, _ in a })
        // (Places' and Pins' lists logged too, as the map's are, in test builds)
        let _ = placesSearch && typed ? Self.logKeys(keys, townHits) : ()
        let w = width > 0 ? width : fullWidth
        // a stack that is always there (an empty Group is no view, so its onChange never ran and the first list never
        // came)
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: 0, height: 0)
            if !shown.isEmpty && reveal > 0.001 {
                TimelineView(.animation(paused: Date().timeIntervalSinceReferenceDate > until)) { ctx in
                    // (never a time older than now: drawn again after its pause with new rows, the timeline's date was
                    // the paused one, and rows already closed stood open again for four frames, "santo" showing the
                    // empty field's suggestions, 18 Dec film)
                    let t = max(ctx.date.timeIntervalSinceReferenceDate, Date().timeIntervalSinceReferenceDate)
                    // a row whose result is no longer there (its index changed under it: the towns cut to four as the
                    // things came in) has nothing to show: its slot is shut at once, never a blank row
                    let has = { (k: ResultKey) -> Bool in
                        switch k {
                        case .place, .miss, .continent: return true
                        case .setting(let id): return settingHits.contains { $0.id == id }
                        case .region(let r): return regionHits.contains { $0.key == r }
                        case .thing(let r): return thingHits.contains { $0.key == r } || ThingIndex.shared.hit(String(r.dropFirst(5))) != nil
                        // (a row on its way out keeps the words it was found with: a town from its index, an item or a
                        // region as last found; shut at once, Shanghai's row left a whole row's jump as "s" became "sa")
                        case .item(let r): return itemHits.contains { $0.key == r } || keptItems[r] != nil
                        case .town(let r): return townHits.contains { $0.key == r } || townGuess?.key == r || countryCities.contains { $0.key == r }
                            || TownIndex.shared.hit(String(r.dropFirst(2))) != nil
                        case .anyRegion(let r): return anyRegionHits.contains { $0.key == r } || keptRegions[r] != nil
                        case .pin(let id): return PinStore.shared.pin(id) != nil
                        case .set: return true
                        }
                    }
                    let open = shown.map { has($0) ? CGFloat(min(1, max(0, slots[$0]?.at(t).x ?? 1))) : 0 }
                    let full = SearchResults.rowH * open.reduce(0, +) + 8
                    // ROWS THAT COME OR GO TOGETHER MOVE AS ONE BLOCK: a run of neighbours on their way in (or out) is
                    // uncovered (or covered) from its bottom edge like one tall row, each row at its full height inside
                    // it, so only the last one showing is ever cut. (Each in its own slot, four regions found at once
                    // showed four top halves of names stacked a few points apart, 12 Dec film)
                    // A SWAP ROLLS AS ONE STRIP: rows going out with rows coming in straight under them (or coming in
                    // over rows going out) move as one strip through the place, as a counter's figures roll: the ones
                    // going out slide up (or the ones coming in slide down) whole, never two names cut in half in one
                    // row's room ("Switzerland" over "Santiago" as "sant" was typed, 18 Dec film)
                    let (rowY, rowVis, rowOff): ([CGFloat], [CGFloat], [CGFloat]) = {
                        let H = SearchResults.rowH
                        var ys = [CGFloat](repeating: 0, count: open.count), vs = ys, os = ys
                        let goal = { (i: Int) -> Double? in
                            guard has(shown[i]), let s = slots[shown[i]] else { return nil }
                            return abs(Double(open[i]) - s.to) > 0.001 ? s.to : nil
                        }
                        var runs: [(Int, Int, Double?)] = []
                        var n = 0
                        while n < open.count {
                            guard let g = goal(n) else { runs.append((n, n + 1, nil)); n += 1; continue }
                            var m = n
                            while m < open.count, goal(m) == g { m += 1 }
                            runs.append((n, m, g)); n = m
                        }
                        var y: CGFloat = 0
                        for (r, run) in runs.enumerated() {
                            let (n, m, g) = run
                            guard let g else { ys[n] = y; vs[n] = H * open[n]; y += vs[n]; continue }
                            let runH = H * open[n..<m].reduce(0, +)
                            let next = r + 1 < runs.count ? runs[r + 1].2 : nil
                            // (its bottom shown, the run's top slid out of sight, when the run under it moves the other way)
                            let cut = next != nil && next != g ? max(0, H * CGFloat(m - n) - runH) : 0
                            for j in n..<m {
                                let top = y + H * CGFloat(j - n) - cut
                                let lo = max(top, y), hi = min(top + H, y + runH)
                                ys[j] = lo; vs[j] = max(0, hi - lo); os[j] = top - lo
                            }
                            y += runH
                        }
                        return (ys, vs, os)
                    }()
                    // (no taller than the room above the keys, in whole rows, never under two; past it the rows scroll: the
                    // box ended wherever the room did and cut its last row's words, 25 Dec)
                    let most = min(keysTop ?? .greatestFiniteMagnitude, floor) - boxTop - 12
                    let room = SearchResults.rowH * max(2, ((most - 8) / SearchResults.rowH).rounded(.down)) + 8
                    let shownH = min(max(full, 8), room)
                    // from the circle (44 by 44, in the circle's place) to the full box
                    let h = 44 + (max(44, shownH + gap) - 44) * reveal - gap * reveal
                    // a row coming or going opens or closes its own slot from its bottom edge (uncovered or covered,
                    // the rows under it moving with it), never a fade (A1.13)
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(shown.enumerated()), id: \.element) { n, k in
                            Group {
                                switch k {
                                // (the empty field's reason said once, on the first row of its run: the same word on all
                                // five rows read as filler; the rows under it are the same kind)
                                // (each suggestion says why it is there, on its own line under its name, as every row
                                // has one: said once, the four rows under "Germany Recent" said nothing)
                                // (a suggestion closing as letters come keeps the words it was shown with: it read
                                // "Japan Country" for its last frames under "sa", 18 Dec film)
                                case .place(let i): row(i, note: i == guess ? "Did you mean?" : typed ? (keys.contains(k) ? nil : whyShown[i])
                                                        : Self.why(map: map, i))
                                case .miss: missRow()
                                case .setting(let id): settingRow(settingHits.first { $0.id == id })
                                case .continent(let c): continentRow(c)
                                case .region(let k): regionRow(regionHits.first { $0.key == k })
                                case .thing(let k): thingRow(thingHits.first { $0.key == k } ?? ThingIndex.shared.hit(String(k.dropFirst(5))), twin: Self.twin(thing: k, in: thingHits))
                                case .item(let k): itemRow(itemHits.first { $0.key == k } ?? keptItems[k])
                                case .town(let k): townRow(townHits.first { $0.key == k } ?? (townGuess?.key == k ? townGuess : nil)
                                                           ?? countryCities.first { $0.key == k }
                                                           ?? TownIndex.shared.hit(String(k.dropFirst(2))),
                                                           note: townGuess?.key == k ? "Did you mean?" : nil,
                                                           twin: Self.twin(town: k, in: townHits))
                                case .anyRegion(let k):
                                    let hit = anyRegionHits.first { $0.key == k } ?? keptRegions[k]
                                    anyRegionRow(hit, twin: Self.twin(k, in: anyRegionHits),
                                                 // (the region that is a city of its name, the finest of its name there)
                                                 // (and only one that is the city itself: the Lisbon District is no city, 3 Dec)
                                                 city: hit.map { r in townHits.contains { t in
                                                     t.people >= 100_000 && t.file.lowercased() == r.place.lowercased()
                                                         && t.name.townFolded == r.name.townFolded
                                                         && Self.regionIsTown(r, t) }
                                                     && !anyRegionHits.contains { $0.place == r.place && $0.row > r.row
                                                         && $0.name.townFolded == r.name.townFolded } } ?? false,
                                                 // (only a town that is one of the rows shown: a region beside no town
                                                 // of its name says no level)
                                                 near: hit.map { r in townHits.contains {
                                                     shown.contains(.town($0.key))
                                                         && $0.file.lowercased() == r.place.lowercased()
                                                         && Self.fold($0.name).prefix(4) == Self.fold(r.name).prefix(4) }
                                                     // (or beside a region of its country of the same name at another
                                                     // level, 3 Dec: "porto" listed Porto · Portugal and Oporto ·
                                                     // Portugal, the city's municipality and its district, as one place
                                                     // twice; the district is Oporto by its English name)
                                                     || anyRegionHits.contains { o in
                                                         o.key != r.key && o.place == r.place && o.row != r.row
                                                             && o.name.townFolded == r.name.townFolded && shown.contains(.anyRegion(o.key)) }
                                                     // (or found by more than the row shows: its kind said, so a
                                                     // region shown by a shorter English name is not read as the city)
                                                     || Self.typedPast(head.query, r) } ?? false)
                                case .pin(let id): pinRow(PinStore.shared.pin(id), twin: Self.twin(pin: id, in: pinHits))
                                case .set(let p): setRow(p)
                                }
                            }
                            .offset(y: rowOff[n])
                            .frame(height: rowVis[n], alignment: .top)
                            .clipped()
                            .padding(.top, rowY[n])
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 4)
                    .frame(width: fullWidth > 0 ? fullWidth : nil, height: max(full, 8), alignment: .top)
                    .wrapScroll(full > room)
                    .frame(width: fullWidth > 0 ? fullWidth : nil, height: shownH, alignment: .top)
                    .offset(y: gap * (1 - reveal))
                    // the box's own size grows with the opening, its rows uncovered from the top left (never scaled,
                    // never faded); its bottom edge is the slots' sum, so a change of rows grows or shrinks it with them
                    .frame(width: fullWidth > 0 ? w : nil, height: h, alignment: .topLeading)
                    .clipShape(RoundedRectangle(cornerRadius: min(22, h / 2, w / 2), style: .continuous))
                    // the sheet's own glass (the system's regular glass), the same frost all through: no fade from
                    // glass to frost, nothing white laid on it
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: min(22, h / 2, w / 2), style: .continuous))
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { boxTop = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let screenH = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.height ?? f.maxY
            // KEYS GOING DOWN LEAVE THE BOX AS IT IS (critic 18 Dec: the first drag on the rows dropped the keys, the box
            // jumped to its full height in one frame, the scroll back at its top and turned off under the finger): it
            // keeps the room it had, its rows still scrolling, as Apple Maps' list stays where you left it; the keys
            // coming up (or moving) take the box with them, on the keyboard's own time. A new search starts afresh
            guard f.minY < screenH - 1 else { return }
            let t = (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
            withAnimation(Motion.reduce || t <= 0 ? nil : .smooth(duration: t)) { keysTop = f.minY }
        }
        .onChange(of: head.searching) { _, on in if !on { keysTop = nil } }
        // (the rows stay as they were while search closes: a sight picked turns the map to Places, whose search found
        // more, and the closing list grew new rows on its way out; it opens again on what is found then)
        .onChange(of: keys, initial: true) { old, new in
            if !typed { whyShown = Dictionary(new.compactMap { k in if case .place(let i) = k { return Self.why(map: map, i).map { (i, $0) } }; return nil }, uniquingKeysWith: { a, _ in a }) }
            if head.searching || old == new { update(to: new, first: old == new, names: keyNames, items: itemHits, regions: anyRegionHits) }
        }
        .onChange(of: head.searching) { _, on in if on { update(to: keys, first: true, names: keyNames, items: itemHits, regions: anyRegionHits) } }
        // THE KEYBOARD'S SEARCH KEY: what the first row shown would do (its own rules had it open a town over the
        // country leading the list, a country with settings open, and nothing for a region or a)
        .onChange(of: head.submitAsked) { _, _ in
            switch keys.first {
            case .place(let i): pick(i)
            case .setting(let id): settingAct(settingHits.first { $0.id == id })
            case .continent(let c): continentAct(c)
            case .region(let k): regionAct(regionHits.first { $0.key == k })
            case .thing(let k): thingAct(thingHits.first { $0.key == k } ?? ThingIndex.shared.hit(String(k.dropFirst(5))))
            case .item(let k): itemAct(itemHits.first { $0.key == k })
            case .town(let k): townAct(townHits.first { $0.key == k } ?? (townGuess?.key == k ? townGuess : nil) ?? countryCities.first { $0.key == k })
            case .anyRegion(let k): anyRegionAct(anyRegionHits.first { $0.key == k })
            case .pin(let id): pinAct(PinStore.shared.pin(id))
            case .set(let p): setAct(p)
            case .miss, nil: Feel.refuse()
            }
        }
        .task(id: head.query) { await askModel() }
    }

    /// , STEP 2 (1.10): when the index finds nothing, Apple Intelligence on the phone picks one of the 20 nearest
    /// names; the row shows only once it has answered (nothing turns while waiting); without Apple Intelligence, or
    /// past 1.5 s, the index alone
    @State private var smart: (q: String, i: Int)?
    private func askModel() async {
        let q = head.query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3, q.count <= 60, !head.settingsOpen, Self.matches(map: map, query: q).isEmpty,
              Self.nearest(map: map, query: q) == nil, let w = map.world else { return }
        // a short wait so a word still being typed asks nothing
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let names = Self.closest(map: map, query: q, count: 20)
        guard !names.isEmpty, let pick = await SmartGuess.pick(typed: q, among: names.map { w.places[$0].n }) else { return }
        guard !Task.isCancelled, head.query.trimmingCharacters(in: .whitespaces) == q,
              let i = names.first(where: { w.places[$0].n == pick }) else { return }
        // (only a pick that is still near what was typed: was offered Cameroon)
        let typed = Array(Self.fold(q)), name = Array(Self.fold(w.places[i].n))
        guard min(Self.distance(typed, name), Self.distance(typed, Array(name.prefix(typed.count)))) <= max(2, typed.count / 2) else { return }
        smart = (head.query, i)
    }

    /// the rows on screen: the new rows in their order, each leaving row kept just after the row it followed, its slot
    /// closing; a row whose slot has shut is dropped at the next change or when all have settled (at no height, so
    /// nothing is seen to go). A row that comes back while closing opens again from where it is.
    @State private var shown: [ResultKey] = []
    @State private var slots: [ResultKey: ResultSlot] = [:]
    @State private var until: Double = 0
    @State private var run = 0
    /// each shown row's name, kept from when it was found (a row on its way out may no longer be among the hits)
    @State private var named: [ResultKey: String] = [:]
    /// the suggestions' words as last shown with the field empty ("Recent", "Wishlist"), kept for their way out
    @State private var whyShown: [Int: String] = [:]
    /// the items and regions of the rows shown, as last found (a row closing after its hit left the list keeps its words)
    @State private var keptItems: [String: CollectionStore.Found] = [:]
    @State private var keptRegions: [String: RegionIndex.Hit] = [:]
    private func update(to new: [ResultKey], first: Bool, names: [ResultKey: String],
                        items: [CollectionStore.Found], regions: [RegionIndex.Hit]) {
        let t = Date().timeIntervalSinceReferenceDate
        if first || shown.isEmpty { named = names; keptItems = [:]; keptRegions = [:] }
        for h in items where new.contains(.item(h.key)) { keptItems[h.key] = h }
        for h in regions where new.contains(.anyRegion(h.key)) { keptRegions[h.key] = h }
        // the first list (search opening) is there at once: the box itself opens over it
        if first || shown.isEmpty {
            shown = new
            slots = Dictionary(uniqueKeysWithValues: new.map { ($0, ResultSlot(x0: 1, v0: 0, t0: t, to: 1)) })
            return
        }
        for k in new where named[k] == nil { if let n = names[k] { named[k] = n } }
        // shut rows go first, so the list never grows while letters come fast
        var live = shown.filter { k in
            guard let s = slots[k], s.to == 0 else { return true }
            return s.at(t).x > 0.002
        }
        // THE SAME PLACE FOUND AGAIN under another key (as the later hits land): the new key takes the old row's slot,
        // its words changing in place. (Santorini found first one way and then another went out of its slot while a
        // second Santorini opened two rows lower, the two read as one row doubled for three frames, 12 Dec film)
        for (i, k) in live.enumerated() where !new.contains(k) {
            guard let n = named[k], let c = new.first(where: { named[$0] == n && !live.contains($0) }) else { continue }
            live[i] = c
            slots[c] = slots[k]
        }
        var merged: [ResultKey] = [], next = 0
        for k in live {
            if let j = new.firstIndex(of: k) {
                if j >= next { merged += new[next ... j]; next = j + 1 }
            } else {
                merged.append(k)
            }
        }
        if next < new.count { merged += new[next...] }
        var s2: [ResultKey: ResultSlot] = [:]
        for k in merged {
            let to: Double = new.contains(k) ? 1 : 0
            if let s = slots[k] {
                let (x, v) = s.at(t)
                s2[k] = ResultSlot(x0: x, v0: v, t0: t, to: to)
            } else {
                s2[k] = ResultSlot(x0: 0, v0: 0, t0: t, to: to)
            }
        }
        shown = merged
        slots = s2
        keptItems = keptItems.filter { merged.contains(.item($0.key)) }
        keptRegions = keptRegions.filter { merged.contains(.anyRegion($0.key)) }
        until = t + 0.6
        run += 1
        let me = run
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            guard me == run else { return }
            shown.removeAll { slots[$0]?.to == 0 }
            until = 0   // the clock stops (a new value makes the view look again and pause its timeline)
        }
    }

    /// a setting found (settings open): its name and where it is or what matched; a tap opens it in the sheet
    /// the continents by name, as the caption's menu lists them
    static let continentNames = ["Africa", "Antarctica", "Asia", "Europe", "North America", "Oceania", "South America"]
    private func continentAct(_ c: String) {
        Feel.tap()
        head.searching = false
        map.pick(continent: c)
    }
    private func continentRow(_ c: String) -> some View {
        Button { continentAct(c) } label: {
            HStack(spacing: 12) {
                // (the flag's place kept, so its name starts where every row's does; empty, as no glyph of the set means a
                // continent: the Countries map's half disc read as a moon beside "Europe")
                Color.clear.frame(width: 22, height: 22)
                ResultWords(name: c, notes: ["Continent"])
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(c), continent")
    }
    private func settingAct(_ h: SettingsSearch.Hit?) {
        Feel.tap()
        if let h { SettingsSearch.go(h.id) }
        head.searching = false
    }
    private func settingRow(_ h: SettingsSearch.Hit?) -> some View {
        Button { settingAct(h) } label: {
            HStack(spacing: 12) {
                ResultWords(name: h?.name ?? "", notes: [h?.note ?? ""])
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
    }

    /// one row: the flag, the name, and what it is in the one low-opacity black (BUILD-BOOK 1.10), in the borders
    /// view: on the ground a breakaway held on its own is a country; a guess says so in that place instead
    private func row(_ i: Int, note: String?) -> some View {
        let pl = map.world?.places[i]
        return Button {
            pick(i)
        } label: {
            HStack(spacing: 12) {
                FlagSquare(id: pl?.id, side: 22)
                // found by another of its names (Mexico as United Mexican States): that name says why it is here;
                // its kind when that does not fit
                ResultWords(name: pl?.n ?? "", notes: [note ?? map.world.flatMap { Self.otherName($0, i, head.query) } ?? "",
                                                       note ?? pl.map { p in map.world?.positions?.kindName(p.id) ?? Self.kind(p.k) } ?? "",
                                                       // (the row's second line is never empty: "Country", as Apple's Maps)
                                                       pl?.k == "country" ? "Country" : ""])
                    .contentTransition(.identity)
                    .animation(Motion.quick, value: note)
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            // Apple's text styles up to the largest standard size: the rows are 44 pt; the AX sizes need growing rows
            // and a scrolling box (Part 1.10's AX note), not built yet
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
        // A RESULT HELD (11.5): the menu of what it is, the country's own (the same rows as a hold on the map);
        // a row that goes somewhere closes search first, Stamp, Wish and Share are done where you are
        // (its own view, made when the menu is: built in the row, the whole menu was made again for every row on
        // every frame of search opening and of each letter typed, 19 Dec trace)
        .contextMenu { ResultMenu(i: i, id: pl?.id, map: map, head: head) }
    }

    /// a region found on a region map: its name and what it is; a tap closes search and shows it there
    private func regionAct(_ h: RegionSearch.Hit?) {
        Feel.tap()
        head.searching = false
        // a page up goes first (the region is shown on the map under it)
        PlacePageState.shared.closeAll()
        if let h, let sc = map.regionScene { map.openRegions(sc.place, row: h.row, focus: h.id, card: true) }
    }
    /// the Countries map's rows in their order, eight at most (made in steps: one long sum of them took the compiler
    /// minutes) the cities people know (Places' famous cities), as folded name and country, kept while the set is the
    /// same
    private static var famousCache: (count: Int, names: Set<String>) = (0, [])
    /// (DEBUG: what a search's rows are, for the test driver's checks)
    static func logKeys(_ keys: [ResultKey], _ towns: [TownIndex.Hit]) {
        #if DEBUG
        NSLog("wya searchkeys %@ | towns %@", keys.map { "\($0)" }.joined(separator: " ; "), towns.map { "\($0.name)/\($0.file)/\($0.people)" }.joined(separator: ","))
        // (the rows by name too, to read many searches at once)
        let names: [String] = keys.map { k in
            switch k {
            case .place(let i): return TestDriver.shared.map?.world?.places[i].n ?? "place"
            case .town(let r): return TownIndex.shared.hit(String(r.dropFirst(2))).map { "\($0.name) (\($0.file))" } ?? r
            case .thing(let r): return ThingIndex.shared.hit(String(r.dropFirst(5))).map { "\($0.name) (\($0.file))" } ?? r
            case .anyRegion(let r): return "region " + r
            case .item(let r): return "set " + r
            default: return "\(k)"
            }
        }
        NSLog("wya searchnames %@", names.joined(separator: " ; "))
        #endif
    }
    /// what the regions found named as a big town of their country hold, asked for now (RegionAreas): read in the
    /// background while the name is being typed
    static func readOutlines(_ hits: [RegionIndex.Hit], query: String) -> Bool {
        if query != townCalls.query { townCalls = (query, [:]) }
        for r in hits.prefix(6) {
            guard let t = TownIndex.shared.named(r.name, in: r.place), t.people >= 300_000 else { continue }
            _ = RegionAreas.shared.facts(r.place, row: r.row, id: r.id, around: t)
        }
        return true
    }
    /// A REGION OF A TOWN'S NAME IS THAT TOWN: below the first level (a municipality, a département, a city
    /// region); at the first level only where hardly anyone in it lives beyond 25 km of the town (Prague, Berlin, Seoul
    /// are their regions; the Lisbon District and Madrid's Comunidad are not, 3 Dec)
    /// (and, its outline read, at any level: never one far too small to hold the town's people, more than 60,000 to the
    /// km², 3 Dec: "sydney" led with the City of Sydney, the council of 25 km² at its heart, for the city of 5.4 million;
    /// Paris is 20,000 to the km², Manila 44,000, each its own region. Nor one where 15% as many again live more than
    /// 25 km out: "madrid" led with the province, 8,000 km² of towns)
    /// THE LIST HOLDS STILL (3 Dec): what was decided for each region while these words stay typed. The first search of
    /// a city decided before its region's outline had come, and a second later the list moved under the finger ("sydney":
    /// the City of Sydney first, then the city above it); what comes in after is used from the next letter typed, or the
    /// next time search opens
    static var townCalls: (query: String, made: [String: Bool]) = ("", [:])
    static func regionIsTown(_ r: RegionIndex.Hit, _ t: TownIndex.Hit) -> Bool {
        let k = "\(r.place.lowercased())-\(r.row)|\(r.id)|\(t.id)"
        if let made = townCalls.made[k] { return made }
        let made = regionIsTownNow(r, t)
        townCalls.made[k] = made
        return made
    }
    private static func regionIsTownNow(_ r: RegionIndex.Hit, _ t: TownIndex.Hit) -> Bool {
        // (never one that calls itself a province or other kind of the town's name: such a province with few people
        // far from its city counted as the city, and the city had no row of its own; now the town has its row, first)
        if namedFor(RegionNames.english(r.place, r.name), town: t.name) { return false }
        if t.people >= 300_000, let f = RegionAreas.shared.facts(r.place, row: r.row, id: r.id, around: t), f.km2 > 0 {
            return Double(t.people) / f.km2 <= 60_000 && Double(f.beyond) < 0.15 * Double(t.people)
        }
        guard r.row == RegionCatalog.shared.first(r.place.lowercased())?.row else {
            // (nor a province or a county round a small city of its name, 24 Dec: "toledo", "cuenca" and "avila" led with
            // the province, thousands of km², and never listed the city; a municipality is its town)
            if t.people < 300_000, let l = RegionCatalog.shared.levels[r.place.lowercased()], r.row >= 1, r.row <= l.count {
                let word = l[r.row - 1].one.lowercased()
                return !["province", "county", "department", "prefecture", "governorate", "state"].contains { word.contains($0) }
            }
            return true
        }
        return TownIndex.shared.isItsDivision(t)
    }
    /// whether a region's name is a town's name and words for its kind only (province, prefecture, region), so the
    /// region is named for the town
    static func namedFor(_ region: String, town: String) -> Bool {
        let words = { (s: String) in s.townFolded.split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let r = words(region), t = words(town)
        guard !t.isEmpty, r.count > t.count else { return false }
        let rest = r.filter { !t.contains($0) }
        return r.count - rest.count == t.count && rest.allSatisfy { regionKinds.contains($0) }
    }
    private static let regionKinds: Set<String> = ["province", "provincia", "provincie", "region", "regione", "prefecture",
        "governorate", "oblast", "krai", "district", "county", "department", "state", "municipality", "il", "ili", "of",
        "the", "metropolitan", "capital", "city",
        // (a canton too: "zur" listed the Canton of Zurich as the city, "City · Switzerland", and never Zürich, 9 Dec critic)
        "canton", "kanton", "cantone", "voivodeship", "parish"]
    static func famousCityNames() -> Set<String> {
        guard let c = CollectionStore.shared.collection(CollectionStore.famousCities) else { return [] }
        if famousCache.count == c.items.count { return famousCache.names }
        let names = Set(c.items.map { $0.name.townFolded + "|" + $0.cc.lowercased() } + heritageTowns().map { $0.name + "|" + $0.cc })
        famousCache = (c.items.count, names)
        return names
    }
    /// a town people know: of a famous city's name in its country, and where World Heritage is named for it, the very
    /// town the site stands in (Salamanca, not Madrid's district of the name, which has more people)
    static func isKnown(_ t: TownIndex.Hit, in known: Set<String>) -> Bool {
        let n = t.name.townFolded, cc = t.file.lowercased()
        guard known.contains(n + "|" + cc) else { return false }
        guard let h = heritageTowns().first(where: { $0.name == n && $0.cc == cc }) else { return true }
        return TownIndex.shared.own(n, cc, near: h.at)?.id == t.id
    }
    /// THE TOWNS WORLD HERITAGE IS NAMED FOR, folded ("Historic City of Toledo", "Old City of Salamanca", "Historic
    /// Centre of the City of Salzburg"): known as well as the famous cities (24 Dec: "toledo" listed Ohio's, the
    /// Philippines' and two in Brazil, and never Spain's). A name that is no town of its country finds nothing
    static func heritageTowns() -> [(name: String, cc: String, at: SIMD2<Float>)] {
        if !heritageKept.isEmpty { return heritageKept }
        guard let c = CollectionStore.shared.collection("world-heritage") else { return [] }
        let rule = /\b(?:Historic|Historical|Old|Medieval|Walled|Colonial)\b[^,:]*? of (?:the )?(?:(?:Seaport |Old )?(?:City|Town) of )?(\p{Lu}[^,:(]*)/
        var out: [(name: String, cc: String, at: SIMD2<Float>)] = []
        for i in c.items {
            guard let m = i.name.firstMatch(of: rule) else { continue }
            var n = String(m.1)
            for stop in [" and ", " with ", " in "] { if let r = n.range(of: stop) { n = String(n[..<r.lowerBound]) } }
            var all = [n]
            // (Santa Ana de los Ríos de Cuenca is Cuenca, Salvador da Bahia Salvador)
            if let r = n.range(of: " de ", options: .backwards) { all.append(String(n[r.upperBound...])) }
            if let r = n.range(of: " da ") { all.append(String(n[..<r.lowerBound])) }
            for a in all { out.append((a.trimmingCharacters(in: .whitespaces).townFolded, i.cc.lowercased(), i.at)) }
        }
        heritageKept = out
        return out
    }
    private static var heritageKept: [(name: String, cc: String, at: SIMD2<Float>)] = []
    /// A COUNTRY'S CITIES, typed whole (26 Nov: the three biggest left out Kyoto): the cities people know in it first, in the famous cities set's own order (Tokyo, Kyoto, Osaka; Rome,
    /// Venice, Milan), then its biggest towns to make three
    static func citiesOf(_ cc: String) -> [TownIndex.Hit] {
        let c = cc.lowercased()
        let known = (CollectionStore.shared.collection(CollectionStore.famousCities)?.items ?? [])
            .filter { $0.cc.lowercased() == c }
            .compactMap { it -> TownIndex.Hit? in
                guard let k = it.own ?? (it.id.hasPrefix("t:") ? it.id : nil), k.hasPrefix("t:") else { return nil }
                return TownIndex.shared.hit(String(k.dropFirst(2)))
            }
        var out = Array(known.prefix(3))
        for b in TownIndex.shared.biggest(in: c, count: 3) where out.count < 3 && !out.contains(where: { $0.id == b.id }) { out.append(b) }
        return out
    }
    private static let featureWords: Set<String> = ["mount", "mt", "mountain", "lake", "cape", "isle", "island", "gulf",
        "bay", "river", "sea", "desert", "falls", "volcano", "glacier", "peak", "valley", "canyon"]
    private static func countryKeys(typed: String, starts: [Int], cities: [TownIndex.Hit], towns: [TownIndex.Hit], exact: [RegionIndex.Hit],
                                    named: [RegionIndex.Hit], sights: [ResultKey], otherTowns: [TownIndex.Hit], others: [Int],
                                    small: [RegionIndex.Hit], rest: [RegionIndex.Hit], named0: [ResultKey] = [], low: Set<ResultKey> = [],
                                    cityNamed: [String: Int] = [:], minor: Set<Int> = []) -> [ResultKey] {
        let town = { (t: TownIndex.Hit) -> ResultKey in ResultKey.town(t.key) }
        let region = { (r: RegionIndex.Hit) -> ResultKey in ResultKey.anyRegion(r.key) }
        // (a word for a kind of land typed alone, "mount", "lake", "cape": the best known sights of it before a territory
        // that only starts with it, critic 9 Dec: Mount Athos and a governorate of Lebanon above Mount Everest; a country
        // still leads, and "new" keeps New Caledonia over New York University)
        let lead = Array(starts.prefix(3)), famous = featureWords.contains(typed) ? sights.filter { !low.contains($0) } : []
        let wait = famous.isEmpty ? [] : lead.filter { minor.contains($0) }
        var out: [ResultKey] = lead.filter { !wait.contains($0) }.map { (i: Int) -> ResultKey in ResultKey.place(i) }
        if !wait.isEmpty { out += famous + wait.map { ResultKey.place($0) } }
        out += cities.map(town)
        // (a big town found by its other name, when every town named as typed is small, goes first; only one whose
        // other name is exactly what was typed, so a town found loosely never leads)
        let fullTyped = spelledOut(typed).townFolded
        out += otherTowns.filter { t in
            t.people >= 50_000 && TownIndex.shared.otherNames(t.id).contains { $0 == typed || $0 == fullTyped }
        }.map(town)
        let full = spelledOut(typed).townFolded
        let known = famousCityNames()
        let isKnown = { (t: TownIndex.Hit) in Self.isKnown(t, in: known) }
        // (a city named as typed plus City is named as typed, 26 Nov: New York State had led over New York City)
        let isWhole = { (t: TownIndex.Hit) in
            let n = t.name.townFolded
            return n == typed || n == full || n == typed + " city"
        }
        let whole = towns.filter(isWhole)
            .sorted { isKnown($0) != isKnown($1) ? isKnown($0) : $0.people > $1.people }
        let begun = towns.filter { !isWhole($0) }
        // (the best known sights of the name before a town of it under 100,000, 25 Nov: "st peters" listed Saint Peters
        // in England and in Missouri, and a parish in Jamaica, before St. Peter's Basilica; a city of it still leads)
        // (a region that is a city people know, named as typed, first: the city shown as its region)
        let cityKey = { (r: RegionIndex.Hit) in r.name.townFolded + "|" + r.place.lowercased() }
        // (of two regions of a city's name, the finer is the city: the state led over the city, 3 Dec)
        let finest = Dictionary(exact.map { (cityKey($0), $0.row) }, uniquingKeysWith: max)
        // (and only one that is the city itself, 3 Dec: the Lisbon District, two million people in many towns, led as
        // "Lisbon · City" over the city itself)
        let isCity = { (r: RegionIndex.Hit) in
            guard finest[cityKey(r)] == r.row else { return false }
            guard let t = (cities + towns + otherTowns).first(where: { $0.file.lowercased() == r.place.lowercased() && $0.name.townFolded == r.name.townFolded })
            else { return true }
            return regionIsTown(r, t)
        }
        let knownRegions = exact.filter { known.contains(cityKey($0)) && isCity($0) }
        out += knownRegions.map(region)
        // (the big towns of the name and the regions that stand for a big city of it, together by people)
        let bigCityRegions = exact.filter { !knownRegions.contains($0) && cityNamed[cityKey($0)] != nil && isCity($0) }
        // (a city people know counts as big whatever its own count, 26 Nov: the Lido had led over Venice, whose
        // historic city counts 51,000; known first, then by people)
        let big = { (t: TownIndex.Hit) in t.people >= 100_000 || isKnown(t) }
        out += (whole.filter(big).map { ((isKnown($0) ? 1_000_000_000 : 0) + $0.people, town($0)) }
                + bigCityRegions.map { (cityNamed[cityKey($0)] ?? 0, region($0)) })
            .enumerated().sorted { a, b in a.element.0 != b.element.0 ? a.element.0 > b.element.0 : a.offset < b.offset }.map(\.element.1)
        if whole.contains(where: { $0.people >= 50_000 && !big($0) }) { out += sights.filter { !low.contains($0) } }
        out += whole.filter { $0.people >= 50_000 && !big($0) }.map(town)
        // (never a region named for a city of 100,000 and more in its own country, 25 Nov: "porto" put a set's place in
        // France first, Porto's district and municipality counted small, having no people of their own in the index,
        // and the city itself is shown as them)
        let smallExact = named0.isEmpty ? [] : exact.filter {
            RegionIndex.shared.people($0) < 100_000 && cityNamed[$0.name.townFolded + "|" + $0.place.lowercased()] == nil
        }
        // (a region named for a city of 100,000 and more before the other regions of the name)
        out += exact.filter { !smallExact.contains($0) }.enumerated().sorted { a, b in
            let x = cityNamed[cityKey(a.element)] != nil, y = cityNamed[cityKey(b.element)] != nil
            return x != y ? x : a.offset < b.offset
        }.map { region($0.element) }
        out += named0
        out += smallExact.map(region)
        // (a name typed whole and found: its sights before the other regions that only start with it) (in the order
        // they came, the known one first: Santorini's Oía before Oiã)
        let wholeSmall = towns.filter { ($0.name.townFolded == typed || $0.name.townFolded == full) && $0.people < 50_000 }
        if exact.isEmpty && whole.allSatisfy({ $0.people < 50_000 }) {
            // (a region of under 100,000 people stays after the sights, as before: it never pushes them off the rows)
            // (a region standing for a big town of its name, the town shown as it, counts that town's people, 26 Nov:
            // Rio de Janeiro had come last, its state having no people of its own in the index)
            let peopled = named.map { ($0, max(RegionIndex.shared.people($0), cityNamed[cityKey($0)] ?? 0)) }
            // (the regions keep their own order, the best known first: "par" is Paris before Paraná; each town goes
            // in before the first of them with fewer people than it)
            let famous = famousCityNames()
            let known = { (r: RegionIndex.Hit) in famous.contains(r.name.townFolded + "|" + r.place.lowercased()) }
            let big = peopled.filter { $0.1 >= 100_000 }
            var weighed = (big.filter { known($0.0) } + big.filter { !known($0.0) }).map { ($0.1, region($0.0)) }
            // (and a big town before a region of its country named for it, by its name alone or with words for its
            // kind: a typed start must order them as the whole name does, the city first)
            // (and a city named "<region> City" before that region, as when typed whole)
            let hitOf = Dictionary(peopled.map { (region($0.0), $0.0) }, uniquingKeysWith: { a, _ in a })
            for t in begun {
                let byPeople = weighed.firstIndex { $0.0 < t.people } ?? weighed.count
                let named = t.people < 100_000 ? nil : weighed.firstIndex { w in
                    hitOf[w.1].map { r in r.place.lowercased() == t.file.lowercased()
                        && (r.name.townFolded == t.name.townFolded || r.name.townFolded + " city" == t.name.townFolded
                            || Self.namedFor(r.name, town: t.name)) } ?? false
                }
                weighed.insert((t.people, town(t)), at: min(byPeople, named ?? byPeople))
            }
            out += weighed.map(\.1)
            // (a small town of the name after the best known sights and before the less known: the bridge before the
            // town in Florida, the village before its World Heritage site, "oia" Oía before Oiapoque)
            out += sights.filter { !low.contains($0) }
            out += wholeSmall.map(town)
            out += sights.filter { low.contains($0) }
            out += peopled.filter { $0.1 < 100_000 }.map { region($0.0) }
        } else {
            out += begun.map(town); out += sights.filter { !low.contains($0) }
            out += towns.filter { ($0.name.townFolded == typed || $0.name.townFolded == full) && $0.people < 50_000 }.map(town)
            out += sights.filter { low.contains($0) }
            out += named.map(region)
        }
        out += otherTowns.map(town)
        out += others.map { (i: Int) -> ResultKey in ResultKey.place(i) }
        out += small.map(region)
        out += rest.map(region)
        // (each once: a best known sight brought up before the small towns is not listed again in its usual place)
        var seen = Set<ResultKey>()
        return Array(out.filter { seen.insert($0).inserted }.prefix(8))
    }
    /// the towns for what was typed, as typed and with its short words in full, the group with the bigger town first
    static func townsFor(_ q: String, open: String?, limit: Int = 6) -> [TownIndex.Hit] {
        // (the last answers kept: the results drew several times for each letter typed, and each time looked through
        // every town again, 26 Nov; kept only once the index has come, and a few at a time)
        let k = "\(q)|\(open ?? "")|\(limit)"
        if TownIndex.shared.ready, let known = townsKept[k] { return known }
        let found = townsLookUp(q, open: open, limit: limit)
        if TownIndex.shared.ready, CollectionStore.shared.ready {
            if townsKept.count > 40 { townsKept = [:] }
            townsKept[k] = found
        }
        return found
    }
    private static var townsKept: [String: [TownIndex.Hit]] = [:]
    private static func townsLookUp(_ q: String, open: String?, limit: Int) -> [TownIndex.Hit] {
        var found = townsByName(q, open: open, limit: limit)
        // A CITY'S OWN DISTRICT goes where the city itself is found: "Zürich (Kreis 11)" beside Zürich (9 Dec critic: a
        // district in, the city out); the name before its bracket the same as a town of the same country found
        let bare = { (n: String) in n.range(of: " (").map { String(n[..<$0.lowerBound]) } }
        let whole = Set(found.filter { !$0.name.contains(" (") }.map { $0.name.townFolded + "|" + $0.file.lowercased() })
        found.removeAll { h in bare(h.name).map { whole.contains($0.townFolded + "|" + h.file.lowercased()) } ?? false }
        // THE CITIES PEOPLE KNOW THAT START WITH IT, three at most, before the rest (the index hands over only its
        // biggest); from three letters, and in the open country only when one is open
        let f = q.trimmingCharacters(in: .whitespaces).townFolded
        guard f.count >= 3 else { return found }
        let known = (CollectionStore.shared.collection(CollectionStore.famousCities)?.items ?? [])
            .filter { $0.name.townFolded.hasPrefix(f) && (open == nil || $0.cc.lowercased() == open!.lowercased()) }
            .compactMap { it -> TownIndex.Hit? in
                guard let k = it.own ?? (it.id.hasPrefix("t:") ? it.id : nil), k.hasPrefix("t:") else { return nil }
                return TownIndex.shared.hit(String(k.dropFirst(2)))
            }
            .prefix(3)
        // (and a town World Heritage is named for, from four letters: the index hands over only the biggest of a name)
        var kept: [TownIndex.Hit] = []
        for t in heritageTowns() where kept.count < 3 && (t.name == f || (f.count >= 4 && t.name.hasPrefix(f))) && (open == nil || t.cc == open!.lowercased()) {
            if let h = TownIndex.shared.own(t.name, t.cc, near: t.at), !(Array(known) + kept).contains(where: { $0.id == h.id }) { kept.append(h) }
        }
        guard !known.isEmpty || !kept.isEmpty else { return found }
        let all = Array(known) + kept
        return all + found.filter { h in !all.contains { $0.id == h.id } }
    }
    private static func townsByName(_ q: String, open: String?, limit: Int) -> [TownIndex.Hit] {
        let a = TownIndex.shared.hits(q, open: open, limit: limit)
        let full = spelledOut(q)
        guard full != q else { return a }
        let b = TownIndex.shared.hits(full, open: open, limit: limit).filter { h in !a.contains { $0.id == h.id } }
        let top = { (x: [TownIndex.Hit]) in x.map(\.people).max() ?? 0 }
        return top(b) > top(a) ? b + a : a + b
    }
    /// a typed name with its short words in full: is,
    static func spelledOut(_ q: String) -> String {
        var w = q.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let full = ["mt": "mount", "mt.": "mount", "st": "saint", "st.": "saint", "ft": "fort", "ft.": "fort"]
        for i in w.indices where i < w.count - 1 {
            if let f = full[w[i].lowercased()] { w[i] = f }
        }
        return w.joined(separator: " ")
    }
    /// the sights found, by the name as typed and by its short words in full (: as well as), the typed ones first;
    /// one letter off only when neither finds anything
    static func thingHits(_ q: String, spelled: String, open: String?, near: Bool) -> [ThingIndex.Hit] {
        if spelled == q { return ThingIndex.shared.hits(q, open: open, near: near) }
        let typed = ThingIndex.shared.hits(q, open: open, near: false)
        let full = ThingIndex.shared.hits(spelled, open: open, near: false)
        let both = Array((typed + full.filter { f in !typed.contains { $0.key == f.key } }).prefix(4))
        return both.isEmpty && near ? ThingIndex.shared.hits(q, open: open, near: true) : both
    }
    /// a row's country words: its whole name, and the name people shorten it to only where the whole does not fit
    /// (a short name is a last resort, never the first choice)
    private func countryNotes(_ id: String?) -> [String] {
        guard let id, let w = map.world, let i = w.placeIndex[id] ?? w.placeIndex[id.lowercased()] ?? w.placeIndex[id.uppercased()] else { return [] }
        let whole = w.places[i].n
        guard let short = Self.shortCountry[id.lowercased()], short != whole else { return [whole] }
        return [whole, short]
    }
    /// two or three countries' whole names first, then the shorter forms (manyNotes) where they do not fit
    static func manyNotes(whole: [String], short: [String]) -> [String] {
        let w = whole.count >= 2 && whole.count <= 3 && whole != short ? [whole.joined(separator: ", ")] : []
        return w + manyNotes(short)
    }
    /// a row's words for a place in two countries or more, longest first, each a shorter form for a longer name: up to
    /// three named, past that the first two and how many more, then the first and how many more, then only how many.
    /// Never a count of one: two countries go from both named straight to "2 countries" (3 Dec: Rome's centre, Italy's
    /// and the Vatican's, had nothing beside its name, both names a few points too long and no shorter form)
    static func manyNotes(_ names: [String]) -> [String] {
        guard names.count >= 2 else { return names }
        let n = names.count
        let all = n >= 4 ? names.prefix(2).joined(separator: ", ") + " and \(n - 2) more" : names.joined(separator: ", ")
        return [all] + (n >= 3 ? [names[0] + " and \(n - 1) more"] : []) + ["\(n) countries"]
    }
    /// a result row's height: two lines, the name and what and where (Apple's Maps' rows), 6 pt above and below them;
    /// 56 at the default type (at the largest its lines filled a fixed 56 and each row's "City · Chile" stood on the
    /// next one's name, 12 Dec). The rows' type stops at the largest standard size, so this does too
    static var rowH: CGFloat {
        // (worked out once per text size: it was two font look-ups on every use, about 14 a frame while rows move,
        // critic 18 Dec)
        let size = UIApplication.shared.preferredContentSizeCategory
        if let k = rowHKept, k.size == size { return k.h }
        let tc = UITraitCollection(preferredContentSizeCategory: min(size, .extraExtraExtraLarge))
        let a = UIFont.preferredFont(forTextStyle: .body, compatibleWith: tc).lineHeight
        let b = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: tc).lineHeight
        let h = max(56, ceil(a + b + 1 + 12))
        rowHKept = (size, h)
        return h
    }
    @MainActor private static var rowHKept: (size: UIContentSizeCategory, h: CGFloat)?
    static let shortCountry: [String: String] = [
        "us": "USA", "gb": "UK", "ae": "UAE", "cd": "DR Congo", "ba": "Bosnia", "va": "Vatican",
    ]
    /// a row's leading flag (22 pt, square, as the country rows'), or its empty place
    /// two countries' flags in one flag's place, halved down the middle: each one's hoist half, the first's on the left,
    /// with a hairline of the row's white between (a diagonal cut read as Tanzania's own flag beside Kenya's)
    private func rowFlagPair(_ ids: [String]) -> some View {
        FlagPair(ids: ids, side: 22).frame(width: 22, height: 22)
    }
    /// (the app's one flag, a rounded square: Flags.FlagSquare)
    private func rowFlag(_ id: String?) -> some View {
        FlagSquare(id: id, side: 22).frame(width: 22, height: 22)
        // (14 Nov: at 12% Japan's white flag on the white row read as a bare red dot: the hairline keeps its edge)
    }
    private func regionRow(_ h: RegionSearch.Hit?) -> some View {
        Button { regionAct(h) } label: {
            HStack(spacing: 12) {
                // its country's flag in the flag's place: every row's name starts on one line (a town under a country
                // started 34 pt further left)
                rowFlag(map.regionScene.flatMap { sc in map.world.map { $0.places[sc.place].id } })
                // (its kind with a capital, as the countries' and)
                ResultWords(name: h?.name ?? "", notes: [(h?.word ?? "").prefix(1).uppercased() + (h?.word ?? "").dropFirst()])
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
    }

    /// a region found from Countries: its name and its country; a tap closes search and opens its country's region map
    /// on it (A6.14's straight route, then the region shown as on a region map)
    /// your pins whose name or place holds what was typed: those starting with it first, newest first in each
    static func pinMatches(_ query: String) -> [Pin] {
        let q = query.trimmingCharacters(in: .whitespaces).townFolded
        guard !q.isEmpty else { return [] }
        let fold = { (s: String) in s.townFolded }
        var starts: [Pin] = [], holds: [Pin] = []
        for p in PinStore.shared.pins.reversed() {
            let words = [p.title, p.place, p.note ?? ""].map(fold)
            if words.contains(where: { $0.hasPrefix(q) || $0.contains(" " + q) }) { starts.append(p) }
            else if words.contains(where: { w in SearchResults.words(w).contains { $0.hasPrefix(q) } }) { holds.append(p) }
        }
        return starts + holds
    }

    /// a pin found in Pins: the pin in its colour, its name, its place; a tap closes search, chooses the pin and Apple's
    /// map goes to it (as a row of the pins' list)
    private func pinAct(_ p: Pin?) {
        guard let p else { return }
        head.searching = false
        // a page up goes first (the pin is shown on the map under it)
        PlacePageState.shared.closeAll()
        // the Route row waiting for an end: the pin found fills it (8.6)
        if PinRoutes.shared.pinTapped(p.id) { return }
        Feel.tap()
        PinStore.shared.selected = p.id
        PinsMapState.shared.go(to: p)
        if let w = head.water, w.stop != .quarter { w.go(.quarter) }
    }
    /// another of your pins found under the same name and place (each then says the day it was made)
    static func twin(pin id: UUID, in all: [Pin]) -> Bool {
        guard let p = all.first(where: { $0.id == id }) else { return false }
        return all.contains { $0.id != id && $0.title == p.title && $0.place == p.place }
    }
    private func pinRow(_ p: Pin?, twin: Bool = false) -> some View {
        Button { pinAct(p) } label: {
            HStack(spacing: 12) {
                Group {
                    if let p {
                        PinMarker(colour: p.colour.map { SIMD3($0[0], $0[1], $0[2]) } ?? PinColours.standard, p3: p.colour != nil)
                            .scaleEffect(0.66)
                    }
                }
                .frame(width: 22, height: 22)
                // (a pin named by its place,, says its country once: "Paris" and)
                let country = p.map { $0.place.components(separatedBy: ", ").last ?? "" } ?? ""
                let title = p?.title ?? ""
                let day = p.map { $0.made.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Dates.locale)) } ?? ""
                ResultWords(name: !country.isEmpty && title.hasSuffix(", " + country) ? String(title.dropLast(country.count + 2)) : title,
                            notes: twin && !day.isEmpty ? [country.isEmpty ? day : day + " · " + country, day] : [country])
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(p.map { "\($0.title), pin" } ?? "")
    }

    private func anyRegionAct(_ h: RegionIndex.Hit?) {
        let place = h.flatMap { h in map.world?.placeIndex[h.place] }
        Feel.tap()
        head.searching = false
        PlacePageState.shared.closeAll()
        if let h, let i = place { ContentView.openRegionMap(i, head: head, row: h.row, focus: h.id, map: map, card: true) }
    }
    /// whether another region found has the same name in the same country (: the state and the city)
    static func twin(_ k: String, in hits: [RegionIndex.Hit]) -> Bool {
        guard let h = hits.first(where: { $0.key == k }) else { return false }
        // (by the names the rows show: a first-level region shown by its English name can match a town-level one)
        let shown = shownName(h)
        return hits.contains { $0.key != k && $0.place == h.place && ($0.row != h.row || !h.parent.isEmpty) && shownName($0) == shown }
    }
    /// the regions found, and with none, a region named as typed with its kind after it, where the index has its bare
    /// name only: the kind's word, whole or
    /// begun, taken off, and only a region of the very name before it kept
    static func regionHits(_ query: String) -> [RegionIndex.Hit] {
        let found = RegionIndex.shared.hits(query)
        guard found.isEmpty else { return found }
        let words = query.trimmingCharacters(in: .whitespaces).townFolded.split(separator: " ").map(String.init)
        guard words.count >= 2, let last = words.last, last.count >= 2,
              kindWords.contains(where: { $0.hasPrefix(last) }) else { return [] }
        let rest = words.dropLast().joined(separator: " ")
        return RegionIndex.shared.hits(rest).filter { $0.name.townFolded == rest }
    }
    private static let kindWords = ["state", "province", "prefecture", "region", "district", "department", "county",
                                    "governorate", "oblast", "canton", "municipality", "territory"]
    /// whether what was typed runs on past the name the row shows (a kind word typed after a shorter English name)
    static func typedPast(_ query: String, _ h: RegionIndex.Hit) -> Bool {
        let t = query.trimmingCharacters(in: .whitespaces).townFolded, shown = shownName(h)
        return t.count > shown.count + 1 && t.hasPrefix(shown + " ")
    }
    /// a region's name as its row shows it, folded: a first-level region by its English name
    private static func shownName(_ h: RegionIndex.Hit) -> String {
        let first = RegionCatalog.shared.first(h.place.lowercased())?.row
        return (h.row == first && RegionIndex.shared.ownName(h) ? RegionNames.english(h.place, h.name) : h.name).townFolded
    }
    private func anyRegionRow(_ h: RegionIndex.Hit?, twin: Bool = false, city: Bool = false, near: Bool = false) -> some View {
        var country: [String] = countryNotes(h?.place)
        // (a first-level region in English, as its card says it: Andalusia, not Andalucía; its parent the same, 3 Dec)
        let first = h.flatMap { RegionCatalog.shared.first($0.place.lowercased())?.row }
        let name = h.map { $0.row == first && RegionIndex.shared.ownName($0) ? RegionNames.englishSoon($0.place, $0.name) : $0.name } ?? ""
        let parent = h.map { $0.parent.isEmpty ? "" : RegionNames.englishSoon($0.place, $0.parent) } ?? ""
        let named = twin && !parent.isEmpty ? name + ", " + parent : name
        // (and a region beside a town of its country with a name that starts the same says it is a region, 2 Dec: the
        // district of Lisboa over the city of Lisbon, each beside its country alone, read as one place twice)
        // (every region row says what it is, not only one beside a town: New South Wales read "Australia" alone under
        // US states reading "State · United States")
        if let h, twin ? h.parent.isEmpty : true, let l = RegionCatalog.shared.levels[h.place.lowercased()], h.row >= 1, h.row <= l.count {
            // (one region is one of the two its level names: "State or territory" read beside New York; Northern
            // Territory, by its name, is a territory, the rest the first word, 3 Dec)
            let either = RegionsMenuModel.label(l[h.row - 1].one).components(separatedBy: " or ")
            // (a region that is the city of its name is called a city: "Kyoto · Municipality" read as an office beside
            // the prefecture, 3 Dec)
            let one = city ? "City" : either.count == 2 && h.name.lowercased().contains(either[1].lowercased()) ? either[1].prefix(1).uppercased() + either[1].dropFirst()
                : either[0]
            // (a name that already says its kind, "San José Province", keeps its country: it read "Province" alone, 3 Dec)
            if !named.townFolded.contains(one.townFolded) { country = country.map { one + " · " + $0 } + [one] }
        }
        return Button { anyRegionAct(h) } label: {
            HStack(spacing: 12) {
                // its country's flag in the flag's place: every row's name starts on one line (a town under a country
                // started 34 pt further left)
                rowFlag(h?.place)
                ResultWords(name: named, notes: country)
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
    }

    /// a town found in Places: its name and where it is (its region inside the open country, else its country); a tap
    /// closes search and shows it (its country opened)
    private func townAct(_ h: TownIndex.Hit?) {
        Feel.tap()
        head.searching = false
        PlacePageState.shared.closeAll()
        guard let h else { return }
        if map.pinsMode { pinsGo(lat: h.lat, lon: h.lon, metres: h.people >= 1_000_000 ? 60_000 : 25_000, name: h.name) }
        else if !map.placesMode { ContentView.openTown(file: h.file, id: h.id, head: head, map: map) }
        else { map.showTown(file: h.file, id: h.id) }
    }
    /// A PLACE FOUND IN PINS: Apple's map goes to it, the spot in the middle of the map's room (where Add pin drops a
    /// pin, so found and pinned is two taps); with the Route row waiting for an end, the spot fills it
    private func pinsGo(lat: Double, lon: Double, metres: Double, name: String) {
        let c = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        if PinRoutes.shared.landTapped(c, country: name) { return }
        // (Add pin there names its pin after what was found, at the place's own point)
        PinsMapState.shared.found = (name, lat, lon)
        if PinStore.shared.selected != nil { PinStore.shared.selected = nil }
        if let w = head.water, w.stop != .quarter { w.go(.quarter) }
        PinsMapState.shared.show(lat: lat, lon: lon, metres: metres)
    }
    private func setAct(_ p: MapController.PlacesPick) {
        Feel.tap()
        head.searching = false
        PlacePageState.shared.closeAll()
        CardState.shared.close(map: map); RegionCardState.shared.close(map: map)
        // (from the Countries map's search: to Places first, the set shown there once it is the mode)
        if case .collection(let id) = p, !map.placesMode, !map.pinsMode {
            ContentView.directSet = id
            head.quickStamp = false
            head.mode = .places
            Feel.notch()
            return
        }
        if case .collection(let id) = p {
            // (a kind of a set,: the set, cut down to it)
            let parts = id.split(separator: "|").map(String.init)
            map.showPlacesSet(parts[0])
            if parts.count > 1 { map.showPlacesType(parts[1]) }
            // (as Places' menu does: every set at 50%, its places listed under its caption, kinds or not)
            head.water?.go(.half)
        } else { map.showPlacesMap(p); head.water?.go(.half) }
    }
    /// a type of place: its name alone, where a flag would be nothing (every row's name starts on one line); a tap
    /// shows its places on the map with the menu at 50%
    private func setRow(_ p: MapController.PlacesPick) -> some View {
        let name: String = {
            guard case .collection(let id) = p else { return p.title }
            let parts = id.split(separator: "|").map(String.init)
            if parts.count > 1 { return CollectionStore.shared.types(parts[0]).first { $0.first == parts[1] }?.last ?? "" }
            return CollectionStore.shared.title(id)
        }()
        return Button { setAct(p) } label: {
            HStack(spacing: 12) {
                rowFlag(nil)
                ResultWords(name: name, notes: [])
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
    }

    /// THE SMART PART OF PLACES' SEARCH: the sets a word typed names, by the set's own name or what people call it (
    /// finds World Heritage, the towns, "f1" and Formula 1)
    static let setWords: [String: [String]] = [
        "towns": ["town", "city", "cities", "village"],
        "capitals": ["capital"],
        "landmarks": ["landmark", "monument", "sight", "building", "tower", "castle", "palace", "temple", "church", "cathedral", "mosque", "museum", "bridge", "ruin"],
        "parks": ["national park", "park"],
        "peaks": ["mountain", "peak", "summit", "volcano", "highest", "tallest"],
        "ranges": ["mountain range", "range", "mountains"],
        "seas": ["sea", "ocean", "gulf", "bay", "strait"],
        "famouslakes": ["lake"],
        "famousislands": ["island", "isle"],
        "world-heritage": ["unesco", "heritage", "world heritage site", "whs"],
        "f1-2026": ["f1", "grand prix", "formula one", "circuit", "race"],
    ]
    /// THE KIND OF PLACE TYPED WHOLE, on the countries' map (26 Nov: "museum" led with a region in Singapore,
    /// "beach" with a town called Beach): a set or a set's kind whose own word is exactly what was typed (or its
    /// singular), never a word only started ("par", "bal")
    static func typeWhole(_ query: String) -> String? {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard q.count >= 3 else { return nil }
        let stem = q.hasSuffix("es") && q.count > 4 && !q.hasSuffix("ies") ? [String(q.dropLast()), String(q.dropLast(2))]
            : q.hasSuffix("s") && q.count > 3 ? [String(q.dropLast())] : []
        let is_ = { (w: String) in w == q || stem.contains(w) || w + "s" == q }
        return typeMatches(query).first { id in
            let parts = id.split(separator: "|").map(String.init)
            let store = CollectionStore.shared
            if parts.count > 1 {
                let name = store.types(parts[0]).first { $0.count == 2 && $0[0] == parts[1] }.map { fold($0[1]) } ?? ""
                return is_(name) || is_(parts[1]) || words(name).count == 1 && is_(String(words(name)[0]))
            }
            let t = fold(store.title(parts[0]))
            return is_(t) || (setWords[parts[0]] ?? []).contains(where: is_)
        }
    }
    static func typeMatches(_ query: String) -> [String] {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard q.count >= 2 else { return [] }
        // (a plural typed finds the word: "towns",)
        let stem = q.hasSuffix("s") && q.count > 3 ? String(q.dropLast()) : q
        let hit = { (w: String) in w.hasPrefix(q) || w.hasPrefix(stem) }
        let store = CollectionStore.shared
        // (the menu's sets, the lists with no row of their own (a season), and a set's kinds: finds Seas cut down to
        // its oceans,)
        let sets = (store.menu + store.all.filter { $0.menu == nil && $0.id != CollectionStore.capitals && $0.id != CollectionStore.famousCities }.map(\.id)).filter { id in
            let t = fold(store.title(id))
            return ([t] + words(t).map(String.init) + (setWords[id] ?? [])).contains(where: hit)
        }
        let kinds: [String] = store.menu.flatMap { id in
            store.types(id).filter { $0.count == 2 }.filter { k in
                let t = fold(k[1])
                return ([t] + words(t).map(String.init) + (setWords[k[0]] ?? [])).contains(where: hit)
            }.map { id + "|" + $0[0] }
        }
        return kinds + sets
    }

    private func townRow(_ h: TownIndex.Hit?, note: String? = nil, twin: Bool = false) -> some View {
        var country: [String] = []
        if let note { country = [note] }
        // (its region in English, as a set's place's row says it)
        let region = h.map { TownIndex.shared.regionName($0.region, cc: $0.file) } ?? ""
        if note == nil, let h { country = h.file == map.placeOpenID && !region.isEmpty ? [region] : countryNotes(h.file) }
        if note == nil, twin, let h, !region.isEmpty, h.file != map.placeOpenID {
            country = country.map { "\(region), \($0)" } + [region]
        }
        // (a town named as its country says what it is, as the country's row says Territory)
        if note == nil, let h, !country.isEmpty, country.allSatisfy({ $0.townFolded == h.name.townFolded }) {
            country = [h.people >= 100_000 ? "City" : "Town"]
        } else if note == nil, let h, !country.isEmpty {
            // (its kind and where, as a region's row: Paris the city read City · France, Paris in Tennessee only where it
            // is, four shapes in one list, critic 11 Dec; where alone when the line has no room)
            let kind = h.people >= 100_000 ? "City" : "Town"
            country = country.map { "\(kind) · \($0)" } + country
        }
        return Button { townAct(h) } label: {
            HStack(spacing: 12) {
                // its country's flag in the flag's place: every row's name starts on one line (a town under a country
                // started 34 pt further left)
                rowFlag(h?.file)
                ResultWords(name: h?.name ?? "", notes: country)
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
    }

    /// a thing found in Places: its name and its kind and country; a tap closes search and shows it (its country opened)
    private func thingAct(_ h: ThingIndex.Hit?) {
        Feel.tap()
        head.searching = false
        PlacePageState.shared.closeAll()
        CardState.shared.close(map: map); RegionCardState.shared.close(map: map)
        guard let h else { return }
        // (found by the name people know it by: called so from now on)
        if let own = ThingIndex.shared.hit(h.id)?.name, own != h.name { ThingStore.shared.call(h.id, h.name) }
        if map.pinsMode { pinsGo(lat: h.lat, lon: h.lon, metres: 4_000, name: h.name) }
        else if !map.placesMode { ContentView.openThing(file: h.file, id: h.id, head: head, map: map) }
        else { map.showThing(file: h.file, id: h.id) }
    }
    /// the countries a set's place lies in, by its Wikidata id (made once the sets have come)
    private static var setCountries: [String: [String]]?
    /// the country a thing is in (TownIndex.country(of:)): its file's unless it lies in another
    static func whereThing(_ h: ThingIndex.Hit) -> String {
        TownIndex.shared.country(of: h.id, lat: h.lat, lon: h.lon, file: h.file)
    }
    /// an area set's places with no country of their own (a sea, a range: the Alps, the Sahara)
    private static var areaPlaces: Set<String> = []
    private static func sharedBy(_ q: String) -> [String] {
        if setCountries == nil, CollectionStore.shared.ready {
            var d: [String: [String]] = [:]
            var a = Set<String>()
            for c in CollectionStore.shared.all {
                for i in c.items where i.ccs.count > 1 { d[i.id] = i.ccs }
                if c.shapes != nil { for i in c.items where i.cc.isEmpty && i.ccs.allSatisfy(\.isEmpty) { a.insert(i.id) } }
            }
            setCountries = d; areaPlaces = a
        }
        return setCountries?[q] ?? []
    }
    /// a thing that is a sea's or a range's place says no country, as its set's row (2 Dec: in Countries the Alps read
    /// Switzerland with its flag, the Sahara Libya, the Himalayas Nepal, each the one country its thing is filed under)
    private static func isArea(_ q: String) -> Bool { _ = sharedBy(q); return areaPlaces.contains(q) }

    /// another found of the same name in the same country (each then says where it is)
    static func twin(town k: String, in all: [TownIndex.Hit]) -> Bool {
        guard let h = all.first(where: { $0.key == k }) else { return false }
        return all.contains { $0.key != k && $0.file == h.file && $0.name == h.name }
    }
    static func twin(thing k: String, in all: [ThingIndex.Hit]) -> Bool {
        guard let h = all.first(where: { $0.key == k }) else { return false }
        return all.contains { $0.key != k && $0.file == h.file && $0.name == h.name }
    }
    /// the town a thing stands in or by (within 30 km) with its region, found once per thing
    private static var townsOf: [String: TownIndex.Hit?] = [:]
    private static func townOf(_ h: ThingIndex.Hit) -> String? {
        guard TownIndex.shared.ready else { return nil }
        // (the town is kept, its region named each time: in English once the country's outlines are read, as a town's
        // own row says it; Frauenkirche read "Dresden, Sachsen" beside towns saying Saxony, 3 Dec)
        let town: TownIndex.Hit?
        if let t = townsOf[h.id] { town = t } else { town = TownIndex.shared.nearest(lat: h.lat, lon: h.lon, km: 30); townsOf[h.id] = town }
        guard let town else { return nil }
        // (with its region: two of them stand in Paris, Texas and Paris, Tennessee)
        let region = TownIndex.shared.regionName(town.region, cc: town.file)
        return region.isEmpty ? town.name : "\(town.name), \(region)"
    }

    private func thingRow(_ h: ThingIndex.Hit?, twin: Bool = false) -> some View {
        let named = { (cc: String) -> String? in map.world.flatMap { w in (w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()]).map { w.places[$0].n } } }
        let shared = h.map { Self.sharedBy($0.id) } ?? []
        let many = shared.compactMap { cc in Self.shortCountry[cc.lowercased()] ?? named(cc) }.sorted()
        let manyWhole = shared.compactMap { named($0) }.sorted()
        // (and a shorter form where the whole does not fit beside a long name:)
        // (a thing filed under a country it is not in says where it is: the Alps, filed under Hungary, read "Alps,
        // Hungary" with its flag, 26 Nov walk; only when none of its file's towns is within 60 km of it)
        let file = h.flatMap { Self.isArea($0.id) ? nil : Self.whereThing($0) }
        var country: [String] = many.count >= 2 ? Self.manyNotes(whole: manyWhole, short: many) : countryNotes(file)
        // (a thing that is a country of the map itself, by its name, says whose it is, as the set's row does: the island
        // Greenland's row said nothing under the territory's)
        if many.count < 2, let h, let f = file, country.first == h.name, let s = Territories.sovereign[f.lowercased()] { country = countryNotes(s) }
        if many.count < 2, twin, let h, h.file != map.placeOpenID, let town = Self.townOf(h) {
            // (the town and its region; the flag says the country)
            country = [town] + [String(town.split(separator: ",").first ?? "")]
        }
        // (a thing's note is where it is, never our own kind's word; but a thing a set lists says the set's, as the
        // set's own row does: the Eiffel Tower read France alone among City · France and Town · Canada)
        if let h, let kind = Self.setKind(of: h.id) {
            country = country.isEmpty ? [kind] : country.map { "\(kind) · \($0)" } + country
        }
        return Button { thingAct(h) } label: {
            HStack(spacing: 12) {
                // its country's flag in the flag's place: every row's name starts on one line (a town under a country
                // started 34 pt further left)
                // (on two countries and more: the first two flags halved, as a set's place's row; Mount Everest found
                // as a sight stood flagless among flagged rows)
                if many.count >= 2 {
                    rowFlagPair(shared.map { $0.lowercased() }.filter { named($0) != nil }.sorted { (named($0) ?? $0) < (named($1) ?? $1) })
                } else {
                    rowFlag(file)
                }
                // (in its own country opened, its region, as a town's row says: a search for Yellowstone in the United
                // States gave West Yellowstone Montana and the lake, the falls and the park nothing)
                ResultWords(name: h?.name ?? "", notes: many.count < 2 && file == map.placeOpenID
                            ? h.flatMap { h in file.map { PlacesSheet.region(key: "t:" + h.id, name: h.name, cc: $0.lowercased(), lat: h.lat, lon: h.lon) } }.map { $0.isEmpty ? [] : [$0] } ?? []
                            : country)
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
    }

    /// a set's place found in Places (a park, a peak, a lake): its name and its country; a tap closes search and
    /// shows it on its set's map with its card
    private func itemAct(_ h: CollectionStore.Found?) {
        Feel.tap()
        head.searching = false
        PlacePageState.shared.closeAll()
        CardState.shared.close(map: map); RegionCardState.shared.close(map: map)
        guard let h else { return }
        if map.pinsMode {
            // (as far across as its shape, its set's or another set's, read first if they have not come; else some 150
            // km: the Caspian, read nowhere yet, was framed as 150 km of water, 3 Dec)
            let at = EqualEarth.unproject(SIMD2(Double(h.item.at.x), Double(h.item.at.y)))
            let m = map, id = h.item.id, list = h.list, name = h.item.name
            let holders = [list] + CollectionStore.shared.all.filter { $0.id != list && $0.shapes != nil && $0.items.contains { $0.id == id } }.map(\.id)
            let found = { holders.lazy.compactMap { m.setScenes[$0]?.across(id) }.first }
            Task { @MainActor in
                if found() == nil, let first = holders.first(where: { CollectionStore.shared.collection($0)?.shapes != nil }) {
                    m.loadSetShapes(first)
                    if let other = holders.first(where: { $0 != first && CollectionStore.shared.collection($0)?.shapes != nil }) { m.loadSetShapes(other) }
                    for _ in 0 ..< 30 where found() == nil && holders.contains(where: { m.setScenes[$0] == nil && CollectionStore.shared.collection($0)?.shapes != nil }) {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
                // (a map unit is a thousandth of the world round, some 40 km; counted as a degree, 111 km, every place was
                // framed nearly three times too wide: the Caspian from Moscow to Arabia)
                let across = found().map { Double($0) * 40_000 * 1.6 }
                self.pinsGo(lat: at.lat, lon: at.lon, metres: min(4_000_000, max(20_000, across ?? 150_000)), name: name)
            }
            return
        }
        if !map.placesMode {
            head.quickStamp = false
            head.mode = .places
            Feel.notch()
            let m = map, list = h.list, id = h.item.id
            Task { @MainActor in
                for _ in 0 ..< 40 where !m.placesMode { try? await Task.sleep(for: .milliseconds(50)) }
                m.showSetPlace(list, id: id)
            }
            return
        }
        head.water?.go(.quarter)
        map.showSetPlace(h.list, id: h.item.id)
    }
    private func itemRow(_ h: CollectionStore.Found?) -> some View {
        // (one country's place says its country, as a thing does; one on the border of two or more says them, with no flag;
        // a sea or a range has none to say. Its name as the map says it: a list's long official name is cut short)
        // (by the countries the map has: Rome's centre, Italy's and the Holy See's, says Italy)
        let named = { (cc: String) -> String? in map.world.flatMap { w in (w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()]).map { w.places[$0].n } } }
        let ccs = (h?.item.ccs ?? []).filter { named($0) != nil }
        var cc = ccs.count == 1 ? ccs[0] : nil
        // (a place filed under a sovereign that lies in its territory is the territory's)
        if let c = cc?.lowercased(), Territories.sovereign.values.contains(c), let it = h?.item, let w = map.world,
           let i = w.place(at: it.at, reach: 0.3, tiny: 1), Territories.sovereign[w.places[i].id.lowercased()] == c {
            cc = w.places[i].id
        }
        let two = ccs.count >= 2 ? ccs.compactMap { cc in Self.shortCountry[cc.lowercased()] ?? named(cc) }.sorted() : []
        let twoWhole = ccs.count >= 2 ? ccs.compactMap { named($0) }.sorted() : []
        let country = two.count >= 4 ? two.prefix(2).joined(separator: ", ") + " and \(two.count - 2) more"
            : two.count >= 2 ? two.joined(separator: ", ") : cc.flatMap(named) ?? ""
        var itemNotes: [String] = []
        if let cc, cc == map.placeOpenID, let it = h?.item {
            // (in its own country opened, its region, as its row in the set says)
            let r = PlacesSheet.region(it, cc: cc.lowercased())
            if !r.isEmpty { itemNotes = [r] }
        } else if !country.isEmpty {
            // (and, shortest, how many: the Struve Geodetic Arc's ten had no room beside its name and said nothing, 3 Dec)
            itemNotes = cc != nil ? countryNotes(cc) : Self.manyNotes(whole: twoWhole, short: two)
        }
        // (a place that is a country of the map itself says whose it is, as its row in the set: the island Greenland's row
        // said nothing under the territory's, 3 Dec)
        if let cc, itemNotes.first == h?.item.short, let s = Territories.sovereign[cc.lowercased()] { itemNotes = countryNotes(s) }
        // (its kind first, as a town's and a region's row: the Eiffel Tower read France alone among City · France and
        // Town · Canada, the one row of another shape; where alone when the line has no room)
        if let h, let kind = Self.itemKind(h) {
            itemNotes = itemNotes.isEmpty ? [kind] : itemNotes.map { "\(kind) · \($0)" } + itemNotes
        }
        return Button { itemAct(h) } label: {
            HStack(spacing: 12) {
                // (on two or more countries: the first two flags halved, one flag's place, not a gap;
                // Mount Everest's row stood without one beside every flagged row)
                if cc == nil, ccs.count >= 2 {
                    rowFlagPair(ccs.map { $0.lowercased() }.sorted { (named($0) ?? $0) < (named($1) ?? $1) })
                } else {
                    rowFlag(cc)
                }
                ResultWords(name: h?.item.short ?? "", notes: itemNotes)
            }
            .padding(.horizontal, 16)
            .frame(height: SearchResults.rowH)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
    }

    /// the kind of the set a thing is in, by its Wikidata id (the first set of these that lists it), or nil
    private static var setOf: [String: String] = [:]
    static func setKind(of id: String) -> String? {
        let store = CollectionStore.shared
        if setOf.isEmpty, store.ready {
            for l in ["landmarks", "peaks", "famouslakes", "famousislands", "ranges", "seas", "parks", "world-heritage"] {
                for it in store.collection(l)?.items ?? [] where setOf[it.id] == nil { setOf[it.id] = l }
            }
        }
        guard let l = setOf[id], let it = store.collection(l)?.items.first(where: { $0.id == id }) else { return nil }
        return itemKind(CollectionStore.Found(list: l, item: it))
    }
    /// what a set's place is, in one word or two, as a town says Town: its kind within the set where it has one (a sea:
    /// Ocean, Sea, Gulf), else the set's
    static func itemKind(_ h: CollectionStore.Found) -> String? {
        switch h.item.type {
        case "ocean": return "Ocean"
        case "sea": return "Sea"
        case "gulf": return "Gulf"
        case "strait": return "Strait"
        default: break
        }
        switch h.list {
        case "landmarks": return "Landmark"
        case "parks": return "National park"
        case "world-heritage": return "World Heritage"
        case "peaks": return "Peak"
        case "ranges": return "Mountains"
        case "famouslakes": return "Lake"
        case "famousislands": return "Island"
        case "seas": return "Sea"
        default: return CollectionStore.shared.collection(h.list)?.event == true ? "Race" : nil
        }
    }

    /// no match and no near name:, in the name's place
    private func missRow() -> some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 22, height: 22)
            Text("No results")
                .font(.body)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .frame(height: SearchResults.rowH)
    }

    /// the name closest to what was typed, by edit distance against each name's start of the same length (so still
    /// finds a longer name); at most a third of the letters wrong, never for under 3 letters
    static func nearest(map: MapController, query: String) -> Int? {
        guard let w = map.world else { return nil }
        let q = Array(fold(query.trimmingCharacters(in: .whitespaces)))
        // (longer than any place's name give or take a few: nothing near, and the pass held the screen)
        guard q.count >= 3, q.count <= 60 else { return nil }
        var best: (Int, Int)?
        let names = w.searchNames
        for (pi, p) in w.places.enumerated() where !p.junk {
            for name in names[pi] {
                let n = Array(name)
                let d = min(distance(q, n), distance(q, Array(n.prefix(q.count))))
                if d < (best?.1 ?? Int.max) { best = (pi, d) }
            }
        }
        guard let b = best, b.1 > 0, b.1 <= max(1, q.count / 3) else { return nil }
        return b.0
    }

    /// the `count` places whose names are nearest to what was typed (the same measure as `nearest`), nearest first
    static func closest(map: MapController, query: String, count: Int) -> [Int] {
        guard let w = map.world else { return [] }
        let q = Array(fold(query.trimmingCharacters(in: .whitespaces)))
        var best: [(Int, Int)] = []
        let names = w.searchNames
        for (pi, p) in w.places.enumerated() where !p.junk {
            var d = Int.max
            for name in names[pi] {
                let n = Array(name)
                d = min(d, distance(q, n), distance(q, Array(n.prefix(q.count))))
            }
            best.append((pi, d))
        }
        return best.sorted { $0.1 < $1.1 }.prefix(count).map(\.0)
    }

    /// a name as search compares it: no case, no accents ( finds Curaçao)
    static func fold(_ s: String) -> String { s.townFolded }

    /// edits between two names, two letters swapped counting as one
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var before = [Int](repeating: 0, count: b.count + 1)
        var prev = Array(0 ... b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1 ... a.count {
            cur[0] = i
            for j in 1 ... b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { cur[j] = min(cur[j], before[j - 2] + 1) }
            }
            before = prev
            prev = cur
        }
        return prev[b.count]
    }

    // MARK: suggestions on the empty field (BUILD-BOOK 1.10): up to five, all real, never filler: the places you last
    // opened from search, newest first; then your wishes not yet stamped; then the unstamped neighbours (D19) of your
    // nationalities' countries (Profile), or of the phone's region before Profile has any. Never the phone's own
    // country, and never your nationalities' own countries, as a suggestion.
    /// the last 12 searches live in map-settings.json (19.2); the five kept in UserDefaults by older builds are read once
    private static let recentKey = "wya.search.recent"
    static var recent: [String] {
        let r = MapSettingsStore.shared.value.recent
        return r.isEmpty ? ((UserDefaults.standard.array(forKey: recentKey) as? [String]) ?? []) : r
    }
    static func remember(_ id: String) {
        var r = recent
        r.removeAll { $0 == id }
        r.insert(id, at: 0)
        MapSettingsStore.shared.change { $0.recent = Array(r.prefix(12)) }
        UserDefaults.standard.removeObject(forKey: recentKey)
    }
    /// WHY A SUGGESTION IS THERE, in its grey words (26 Nov critic: five countries on the empty field and nothing said
    /// they were your wishes): searched before, on your wishlist, or next to your country
    static func why(map: MapController, _ i: Int) -> String? {
        guard let w = map.world, i < w.places.count else { return nil }
        // (your wish before your search: wished Russia, searched once, read "Recent", what you did, over what it is to
        // you)
        if map.wished.contains(i) { return "Wishlist" }
        if recent.contains(where: { w.placeIndex[$0] == i }) { return "Recent" }
        let phone = Locale.current.region.flatMap { w.placeIndex[$0.identifier.lowercased()] }
        let nats = (UserDefaults.standard.stringArray(forKey: MapController.nationalitiesKey) ?? []).compactMap { w.placeIndex[$0] }
        let homes = nats.isEmpty ? (phone.map { [$0] } ?? []) : nats
        let nb = w.neighboursIfReady ?? []
        if let h = homes.first(where: { $0 < nb.count && nb[$0].contains(i) }) { return "Next to " + w.places[h].n }
        if let h = homes.first { return "Near " + w.places[h].n }
        return nil
    }
    /// the reason, only where it changes from the row above
    static func whyOnce(map: MapController, _ i: Int, after k: ResultKey?) -> String? {
        let w = why(map: map, i)
        if case .place(let j)? = k, why(map: map, j) == w { return nil }
        return w
    }
    static func suggestions(map: MapController, recentToo: Bool = true) -> [Int] {
        guard let w = map.world else { return [] }
        let stamped = map.stamped
        let phone = Locale.current.region.flatMap { w.placeIndex[$0.identifier.lowercased()] }
        let nats = (UserDefaults.standard.stringArray(forKey: MapController.nationalitiesKey) ?? []).compactMap { w.placeIndex[$0] }
        let homes = nats.isEmpty ? (phone.map { [$0] } ?? []) : nats
        var out = recentToo ? Array(recent.compactMap { w.placeIndex[$0] }.prefix(5)) : []
        func add(_ xs: [Int]) {
            for x in xs where out.count < 5 && !out.contains(x) && x != phone && !homes.contains(x) && !w.places[x].junk {
                out.append(x)
            }
        }
        // nearest a home first
        func near(_ h: Int?) -> (Int, Int) -> Bool {
            guard let h else { return { w.places[$0].n < w.places[$1].n } }
            let hc = w.places[h].c
            return { hypot(w.places[$0].c[0] - hc[0], w.places[$0].c[1] - hc[1]) < hypot(w.places[$1].c[0] - hc[0], w.places[$1].c[1] - hc[1]) }
        }
        add(map.wished.subtracting(stamped).sorted(by: near(homes.first)))
        // read only once worked out (in the background after the world loads): the main thread never waits for them
        let nb = w.neighboursIfReady ?? []
        for h in homes where h < nb.count { add(nb[h].subtracting(stamped).sorted(by: near(h))) }
        // still short (an island home has no neighbours, or they are not worked out yet): the unstamped places nearest
        // the first home
        if out.count < 5, let h = homes.first {
            add(w.places.indices.filter { !stamped.contains($0) && $0 != h }.sorted(by: near(h)))
        }
        return out
    }

    /// the name of place `i` that what was typed matched, when it is not its own name (nil when its own name did)
    static func otherName(_ w: World, _ i: Int, _ query: String) -> String? {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty, i < w.places.count else { return nil }
        let n = w.searchNames[i]
        if n[0].hasPrefix(q) || Self.words(n[0]).contains(where: { $0.hasPrefix(q) }) { return nil }
        let p = w.places[i]
        let originals = ([p.official ?? ""] + p.alt).filter { !$0.isEmpty }
        for (k, f) in n.dropFirst().enumerated() where k < originals.count {
            if f.hasPrefix(q) || Self.words(f).contains(where: { $0.hasPrefix(q) }) { return originals[k] }
        }
        // FOUND BY A NAME IN ANOTHER LANGUAGE OR AN OLD ONE: that name, as written, so the row says why it is there
        // ("cote" listed Djibouti with no word, found by "Côte Française des Somalis", 3 Dec). The same rule as the
        // match itself: four letters, or a name in another script; never for a name people type for it (UK)
        if q.count >= 4 || q.unicodeScalars.contains(where: { $0.value > 0x24F }),
           w.aliases[q].flatMap({ w.placeIndex[$0] }) != i,
           let more = w.otherLanguageNamesIfReady, let raw = w.otherLanguageNamesAsWrittenIfReady,
           i < more.count, i < raw.count,
           let k = more[i].firstIndex(where: { $0.hasPrefix(q) }), k < raw[i].count {
            return raw[i][k]
        }
        return nil
    }

    static func kind(_ k: String?) -> String {
        switch k {
        case "country": ""
        case "territory": "Territory"
        case "antarctica": "Continent"
        default: ""
        }
    }

    /// a name's words (split at spaces, hyphens, apostrophes and the like)
    static func words(_ s: String) -> [Substring] { s.split { !$0.isLetter && !$0.isNumber } }
    static func matches(map: MapController, query: String) -> [Int] {
        guard let w = map.world else { return [] }
        // (the last answers kept, by the world they were found in and whether its other languages had come: the results
        // drew several times for each letter, each time going through every country's names word by word, 26 Nov)
        // (a new world, other borders: its places are other rows, so what was kept goes)
        if matchesWorld !== w { matchesKept = [:]; matchesWorld = w }
        let k = "\(w.otherLanguageNamesIfReady != nil)|\(query)"
        if let known = matchesKept[k] { return known }
        let found = matchesLookUp(w, query: query)
        if matchesKept.count > 40 { matchesKept = [:] }
        matchesKept[k] = found
        return found
    }
    private static var matchesKept: [String: [Int]] = [:]
    private static weak var matchesWorld: World?
    private static func matchesLookUp(_ w: World, query: String) -> [Int] {
        let typedLower = query.lowercased().trimmingCharacters(in: .whitespaces)
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return [] }
        // in order: a name people type for it (UK, Britain), its own name starting with what was typed, another of
        // its names starting with it ( is Mexico, after the United States for), then a later word of any of its names
        // starting with it
        var alias: [Int] = [], own: [Int] = [], other: [Int] = [], contains: [Int] = []
        if let a = w.aliases[typedLower] ?? w.aliases[q], let i = w.placeIndex[a] { alias.append(i) }
        let names = w.searchNames
        for (i, p) in w.places.enumerated() where !p.junk && !alias.contains(i) {
            let n = names[i]
            if n[0].hasPrefix(q) { own.append(i) }
            else if n.dropFirst().contains(where: { $0.hasPrefix(q) }) { other.append(i) }
            // (a later word of another of its names from three letters: "on" listed Pitcairn Islands alone over a region
            // map, by the Oeno of "Pitcairn, Henderson, Ducie and Oeno Islands" folded to "ono", 11 Dec)
            else if n.enumerated().contains(where: { k, name in (k == 0 || q.count >= 3) && Self.words(name).contains { $0.hasPrefix(q) } }) { contains.append(i) }
        }
        // its names in other languages (, "ドイツ") last, so they never push an English match down
        var language: [Int] = []
        let picked = Set(alias + own + other + contains)
        if q.count >= 4 || q.unicodeScalars.contains(where: { $0.value > 0x24F }), let more = w.otherLanguageNamesIfReady {
            for (i, p) in w.places.enumerated() where !p.junk && !picked.contains(i) && more[i].contains(where: { $0.hasPrefix(q) }) {
                language.append(i)
            }
        }
        return Array((alias + own + other + contains + language).prefix(6))
    }
}

#if DEBUG
/// the test driver's way into the head's own actions
@MainActor enum HeadTest { static var pick: ((Int) -> Void)? }
#endif

/// the tools button's three dots (drawn: three 4.5 pt discs, 4.5 pt apart, on the icon's middle line)
struct ToolDots: View {
    let ink: Color
    var body: some View {
        HStack(spacing: 4.5) {
            ForEach(0 ..< 3, id: \.self) { _ in Circle().fill(ink).frame(width: 4.5, height: 4.5) }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}


/// A RESULT'S WORDS: its name in body, one line, at one size in every row; then the grey words, as many as fit whole
/// (the longest of `notes` that fits, else a shorter one, else none), never cut to an ellipsis beside the name. A name
/// too long for the row on its own is the only thing ever cut.
private struct ResultWords: View {
    let name: String
    /// the grey words, longest first ("Station · Germany", "Station")
    let notes: [String]

    /// EVERY ROW ALIKE (critic 9 Dec: rows of every height and shape, the country beside the name on one, under it on
    /// the next, on none on a third): the name, and under it the longest of its words that fits, as Apple's Maps writes
    /// a result: its kind and where. One height for all (SearchResults.rowH).
    var body: some View {
        // (never the name again: "Berlin  Berlin", a pin "Ed Al Fursan  Ed Al Fursan", 8 Nov)
        let n = notes.filter { !$0.isEmpty && $0.caseInsensitiveCompare(name) != .orderedSame }
        VStack(alignment: .leading, spacing: 1) {
            Text(PlacePageState.curled(name)).font(.body).foregroundStyle(Palette.ink).lineLimit(1)
            if !n.isEmpty {
                ViewThatFits(in: .horizontal) {
                    ForEach(n.indices, id: \.self) { i in
                        Text(PlacePageState.curled(n[i])).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                            .lineLimit(1).fixedSize()
                    }
                    Text(PlacePageState.curled(n[n.count - 1])).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


private extension View {
    /// the search rows in a scroll that moves only when they are more than the room: one view all the time, so the rows
    /// keep their place and their motion as the keys come and go
    func wrapScroll(_ on: Bool) -> some View {
        ScrollView(.vertical) { self }
            .scrollDisabled(!on)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.immediately)
            .scrollTargetBehavior(RowSnap(row: SearchResults.rowH))
            .scrollBlur()
    }
}
