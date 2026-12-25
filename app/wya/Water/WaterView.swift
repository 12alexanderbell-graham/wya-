import SwiftUI

/// The water on screen: clear glass on the droplet outline, what rides inside it, and the tab capsule with its three
/// tabs, which is its own glass the whole time. The sheet's glass and the capsule's glass are in one container, so
/// out of the capsule they are one body of water and at rest they are the capsule.
struct WaterView: View {
    let water: Water
    let map: MapController
    @Binding var tab: Int

    /// TEST ONLY (-wyaFrostTrial): the water frosted while it holds a text list (Settings, Details, Verify, the Stamped
    /// and Regions lists, Upload), to compare clear and frosted side by side; never in a phone build
    /// (11 Dec: no longer a trial. Frost only where text needs it: a list of rows over the map, Settings' values over the
    /// Congo's lime and relief, could not be read on clear glass. The count and the passport keep the clear water)
    static func frostTrial(_ w: Water) -> Bool {
        // (Regions' list keeps it while its rows leave: taken away at the pick, the whole screen's frost went in one
        // frame while the list still stood over the map, filmed 11 Dec)
        w.settings || w.details || w.stampedList || w.regions || w.menuLeaving || w.upload
    }

    /// PLACES' AND PINS' ROWS UP (11 Dec): a set's places, or Pins' pins, routes and drawings, as rows at half or full, over a map that is Apple's busy one once a
    /// country is open; their grey second lines and the count were lost among its labels
    private var placesRows: Bool { Self.placesRows(map, water) }
    /// (`words`: whether the sheet still reads as frosted for its words)
    private static func placesRows(_ map: MapController, _ water: Water, words: Bool = false) -> Bool {
        // (Pins' at every stop: its tools' words are there at a quarter too, black over Apple's night)
        // (Places' while a row has room under the count, PlacesSheet's own rule: by the stop asked for, the frost went as the
        // water set off down and the rows sank black on the bare photo, and came before any row on the way up, 24 Dec)
        // On its way down to a quarter the frost clears from the last row's going, and the words turn white 30 pt on, when it
        // has (both at once with Reduce Motion); on the way up, and under a finger, both come at once, those 30 pt before the
        // first row
        let early: CGFloat = (words && !Motion.reduce) || water.held || water.stop != .quarter ? 30 : 0
        return (map.placesMode && map.placesPicked && water.form().top <= water.layout.capsule.minY - 190 + early || water.head?.mode == .pins)
            && water.stop != .closed && !map.regionUp
            && !water.settings && !water.details && !water.upload && !PlacePageState.shared.isOpen
    }

    /// the sheet's words are white: over Apple's photo while its glass is clear, never on the light frosted sheet (24 Dec: in
    /// Pins the tabs, and over a set's rows in Places the heading, were white on pale grey with black words beside them)
    static func whiteWords(_ map: MapController, _ water: Water, _ page: CGFloat) -> Bool {
        map.chromeNight(page, water) && !(water.pageSheet || frostTrial(water) || placesRows(map, water, words: true))
    }

    var body: some View {
        let f = water.form()
        let L = water.layout
        let shape = WaterShape(form: f)
        ZStack(alignment: .topLeading) {
            // THE FROST: one shape, its frost under the clear glass, at the water's own width between capsule and
            // sheet; none in the capsule, all of it once it is the sheet, frame by frame with the water (never a
            // switch, never a second shape)
            if false, !Perf.shared.off.contains("sheetglass"), f.sheet > 0.001 {
                shape.fill(.thinMaterial)
                    .opacity(Double(f.sheet))
                    .frame(width: L.W, height: L.H)
                    .allowsHitTesting(false)
            }
            // the sheet's glass
            // the sheet's glass and the undo drop in one container: the drop is the water's own glass rising out of
            // its edge (Part 3.10), never glass on glass
            GlassEffectContainer(spacing: 20) {
                ZStack(alignment: .topLeading) {
                    if !Perf.shared.off.contains("sheetglass") {
                        Color.clear
                            .frame(width: L.W, height: L.H)
                            // over a place's page, the page's frosted glass like the head's (16.3)
                            // (clear Liquid Glass always: in the capsule it is the system's minimized tab bar; the
                            // frost under it says how much of a sheet it is)
                            // (clear, 25 Nov evening: the frosted water read as a yellow-grey slab over the map)
                            // The page's own sheet takes the regular frost: its words lie over the page's words.
                            // (the Profile's own sheets stay clear glass when they land, as while they move: frost
                            // there was taken back; the Profile's lines under them are the Profile's own work)
                            .glassEffect(water.pageSheet || Self.frostTrial(water) || placesRows ? PageGlass.surface : Glass.see, in: shape)
                            // (at once with Reduce Motion: the water is down before it has cleared, and the words stood
                            // white on the pale frost, 24 Dec)
                            .animation(placesRows || Motion.reduce ? nil : Motion.quick, value: placesRows)
                            .allowsHitTesting(false)
                    }
                    UndoDrop(water: water, form: f, frosted: placesRows, white: Self.whiteWords(map, water, f.page))
                }
                .frame(width: L.W, height: L.H, alignment: .topLeading)
            }

            // what rides inside it, cut only by the water's own curved outline (never a straight mask)
            if water.profile {
                // (the Profile's own water: its three numbers, in place of everything the map's water holds)
                ProfileWater(water: water, form: f, map: map, openMap: {
                    water.onTabChange?()
                    if let h = water.head, h.mode != .countries { h.mode = .countries }
                    tab = 0
                    Feel.tap()
                })
                    // (up to the size the map's caption stops at: at the accessibility sizes its numbers ran to dots
                    // and their words under the tabs)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: L.W, height: L.H, alignment: .topLeading)
                    .mask(shape)
            } else if water.lists {
                // (the Lists tab's page is under the water now, ContentView: the water holds nothing but the tabs)
            } else if !Perf.shared.off.contains("sheet") {
                SheetContent(water: water, map: map, form: f)
                    .frame(width: L.W, height: L.H, alignment: .topLeading)
                    .mask(shape)
                    .allowsHitTesting(f.sheet > 0.5)
            }

            // the OpenStreetMap credit, on the map just above the water (outside the water's own outline)
            // (not over Apple's map in Pins: Apple's own credit is on it)
            if !map.pinsMode, !water.profile, !water.lists { StartCredit(water: water, map: map, form: f) }

            // the tabs sit on the water itself, one glass with the sheet, on every tab and at every height: never a
            // capsule of glass of their own laid over the water (that was glass on glass)
            if !Perf.shared.off.contains("tabs") { tabs(L) }
            // THE CAPSULE'S GREY (GreyUnder): drawn in to the tabs, the water is a glass control over the map; over
            // Algeria it bent the lime of a stamped place into itself, a capsule that looked on (11 Dec). Only at the
            // capsule (and the circle it draws in to): a sheet holds the map's meaning and never gets a grey patch of
            // its own, so the grey goes as the water's top rises out of the capsule, gone 12 pt up (a fade on a clock
            // left a capsule of grey inside the growing sheet)
            let cap = L.capsule(mini: water.mini)
            let rise = cap.minY - f.top
            Color.clear
                .frame(width: cap.width, height: cap.height)
                .greysMap("water.capsule", on: rise < 12 && !water.lists && !water.profile,
                          strength: 1 - min(1, max(0, rise) / 12))
                .offset(x: cap.minX, y: cap.minY)
                .allowsHitTesting(false)
        }
        .frame(width: L.W, height: L.H, alignment: .topLeading)
        // the lists in the water hand a pull down from their top to the water (Water/WaterHandoff)
        .environment(\.handoffWater, water)
        .contentShape(WaterTouchShape(form: f, drop: dropSpot.rect(water, f)))
        // at Regions' menu stop a drag scrolls the list and never moves the water (6.3): the water's own drag is off
        // there, the list's scroll and the tabs keep theirs
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .updating($dragLive) { _, live, _ in live = true }
                .onChanged { g in
                    if !dragging { dragging = true; water.onTouch?(); water.begin(at: g.startLocation) }
                    water.move(to: g.location)
                }
                .onEnded { g in
                    dragging = false
                    water.end(velocity: g.velocity.height)
                },
            including: water.menuShown || water.lists ? .subviews : .all
        )
        // a drag cancelled with no end (a hold menu on the caption or a tab took the touch): the water lets go there
        .onChange(of: dragLive) { _, live in
            if !live, dragging { dragging = false; water.end(velocity: 0) }
        }
    }

    @State private var dragging = false
    @State private var dropSpot = UndoDropSpot.shared
    @GestureState private var dragLive = false

    /// the Map tab tapped again (the tab and the test driver run this one function)
    static func mapAgain(water: Water, map: MapController) {
        water.go(.quarter)
        map.goHome()
        water.onMapAgain?()
    }
    /// the logical Lists and Profile icons were a test; back to the square and the triangle; a new key, so a phone
    /// that stored the test's choice forgets it
    @AppStorage("tabIconsLogical2") private var logicalTabs = false

    /// a tab tapped (or picked in the Large Content Viewer)
    private func pick(_ i: Int) {
        // (drawn in: a tap opens the capsule again, nothing else)
        if water.mini > 0.5 { Feel.tap(); water.setMini(0); return }
        if i == tab && i == 0 {
            // the Map tab again resets, in one tap: the water to 25% and the map home, and what a reset
            // closes (search, the tools, settings)
            Self.mapAgain(water: water, map: map)
        }
        if i != tab { water.arriveFresh = AppSettings.tabsReset; water.onTabChange?() }
        tab = i
        Feel.tap()
    }

    private func tabs(_ L: Layout) -> some View {
        // the logical icons while they are tried (TabIconsTest.swift); off = the circle, square and triangle
        let keys = logicalTabs ? ["tab-map", "tab-lists-b", "tab-profile-b"] : ["tab-map", "tab-lists", "tab-profile"]
        let names = ["Map", "Lists", "Profile"]
        let spacing: CGFloat = (L.capsule.width - 8) / 3
        // the dark ink; white on clear glass over Apple's photo
        let ink: Color = Self.whiteWords(map, water, water.form().page) ? Palette.white : Palette.ink
        return ZStack(alignment: .topLeading) {
            ForEach(0 ..< 3, id: \.self) { i in
                Button { pick(i) } label: {
                    Icon5(key: keys[i], on: i == tab, ink: i == tab ? ink : ink.opacity(0.5), size: 24)
                        .frame(width: spacing, height: 54)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // THE MAP TAB'S HOLD MENU (11.5): the four modes, from any tab. From another tab the mode is set unseen,
                // then the tab changes; on the Map tab, once Apple's menu has closed, the wheel turns to it
                .contextMenu {
                    if i == 0 {
                        let cur = water.currentMode?() ?? 0
                        ForEach(Array(["Countries", "Regions", "Places", "Pins"].enumerated()), id: \.offset) { m, name in
                            Button(name) {
                                if tab != 0 {
                                    water.onModePick?(m)
                                    water.onTabChange?()
                                    tab = 0
                                } else {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { water.onModePick?(m) }
                                }
                            }
                            .disabled(m == cur && tab == 0)
                        }
                    }
                }
                .accessibilityLabel(names[i])
                .accessibilityAddTraits(i == tab ? .isSelected : [])
                // (glyphs that never grow: at the accessibility sizes a hold shows the tab's name in Apple's Large
                // Content Viewer, as a tab bar's, and lifting there picks it. Not the Map tab: its hold is the modes'
                // menu, whose words grow; with both, the viewer showed "Map" and the menu took it over)
                .largeWords("tab.\(i)", names[i], on: i != 0 && (i == tab || water.mini < 0.5)) { pick(i) }
                // (drawn in: the three slide as one strip until the tab you are on is at the circle's middle, the
                // others cut by the capsule's own edge as it draws in; critic 17 Dec: they faded)
                .allowsHitTesting(i == tab || water.mini < 0.5)
                .position(x: L.W / 2 + CGFloat(i - 1) * spacing - CGFloat(tab - 1) * spacing * water.mini, y: L.capsule.midY)
            }
        }
        // (after the first open they come up into the sheet with its words)
        .offset(y: Onboarding.shared.done ? 0 : 80)
        .animation(Motion.chrome, value: Onboarding.shared.done)
        .mask(alignment: .topLeading) {
            let cap = L.capsule(mini: water.mini)
            Capsule().frame(width: cap.width, height: cap.height).offset(x: cap.minX, y: cap.minY)
        }
    }
}

/// THE FULL VIEW: at full the water is clear glass to the top with the map behind it, the solar system in the middle,
/// the head and the tabs staying black, a light mist and stars. `light` is the switch the build book asks for (2.6:):
/// false brings back the dark night.
enum FullView {
    static let light = true
    /// whether the chrome turns white for the night at this point of the move to full
    static func night(_ page: CGFloat) -> Bool { !light && page > 0.55 }
}

/// What the water holds: at 25% the name and number; at 50% the system; at full the light space (BUILD-BOOK 2.6).
/// Everything in it moves with the water's top edge; nothing fades in or out. Closing, it all goes down with the
/// edge into the capsule and on under it; at full the words have gone up and off with the edge.
struct SheetContent: View {
    let water: Water
    let map: MapController
    let form: Water.Form
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let L = water.layout
        let (count, total) = map.count
        ZStack(alignment: .topLeading) {
            // the full view's space: the mist and the stars over the map (light), or the old night; either leaves the
            // capsule's place as the water's own clear glass
            Group {
                // no stars under Regions' list (the whole screen is the list there) nor in Places or Pins nor over a
                // place's page and its sheet (the page is the screen there), nor behind Details, Map settings or
                // Upload risen to full (they are the screen there too: the stars stood behind their words as specks)
                if Perf.shared.off.contains("stars") || water.regions || water.menuLeaving || map.placesMode || map.pinsMode || water.pageSheet
                    || water.details || water.settings || water.upload
                    // nor behind the Stamped list: its rows over a field of specks, black and white, the frost's whole
                    // top peppered ; they are the places you have LEFT, and the list is the ones you have been
                    || water.stampedList
                    // nor on a country's region map (the solar system is the Countries world's; it stood in France's sheet)
                    || map.regionUp {
                    Color.clear
                } else {
                    PlasmaStars(page: form.page, top: form.top, stars: map.placesLeft, sun: CGPoint(x: L.W / 2, y: L.H / 2), map: map,
                                size: CGSize(width: L.W, height: L.H))
                }
            }
            .frame(width: L.W, height: L.H)
            .mask(CapsuleHole(capsule: L.capsule).fill(style: FillStyle(eoFill: true)))

            // THE SOLAR SYSTEM in the water (50%), the water's own content when nothing else is
            if !Perf.shared.off.contains("cosmos") {
                CosmosView(water: water, map: map, form: form)
                    // something else the water's content (settings, a list, Details, upload): the system is simply
                    // not there, and simply there again when it goes; no sliding down out of the water and no rising
                    // back up through its frosted bottom
                    .opacity(cosmosHidden ? 0 : 1)
                    .animation(nil, value: cosmosHidden)
                    .offset(y: cosmosSunk ? 1.7 * (water.layout.top(.quarter) - water.layout.top(.half)) + 60 : 0)

            }
            if water.settings { MapSettingsSheet(water: water, map: map, form: form) }
            // THE SHELF (7.5): Places' maps for where you look, one sideways row under the caption, riding the edge
            // HISTORY'S RANGE BAR (13.4) on the water, its centre at the water's top + 156 (84 pt under the caption's
            // middle, so at full it stays under the caption, never in the head's row; and not under settings, Details
            // or the upload, which take the water) (and only once the water is at history height: switched on from
            // 25%, the bar was drawn in the still short sheet on top of the tab icons for the frames the water took
            // to rise its 56 pt)
            if water.historyUp, map.historyInfo != nil, !water.stampedList, !water.listLeaving, !water.settings, !water.details, !water.upload, !water.regions,
               form.top <= water.restTop(.quarter) + 6 {
                HistoryBar(map: map, width: L.W - 2 * L.sheetInset - 32)
                    .position(x: L.W / 2, y: max(L.headBottom + 12 + 52, form.top + 72) + 30)
            }
            // THE PAGE'S OWN SHEET (16.6) over a place's page, in the water at 50%
            if water.pageSheet { PageSheet(water: water, map: map, form: form).transition(.identity) }
            // (never under a place's page: the water there is only the tab capsule or the page's sheet) THE DRAW BAR
            // (Map/DrawTool.swift) in the caption's place while a shape or line is drawn (in Pins its controls are
            // the tools' own circles, changing in place: PinsDock)
            if DrawTool.shared.on, !water.settings, !map.pinsMode { DrawBar(water: water).transition(.move(edge: .bottom).animation(Motion.quick)) }
            if map.placesMode, !water.settings, !water.details, !water.stampedList, !water.upload, !water.pageSheet,
               !water.historyUp, !PlacePageState.shared.isOpen, !map.regionUp, !DrawTool.shared.on {
                PlacesSheet(water: water, map: map, captionY: max(L.headBottom + 12 + 52, form.top + 72), top: form.top, captionUp: captionShown)
            }
            // REGIONS' SELECTION MENU (6.3), riding the water's top; kept while its rows leave
            if water.menuShown || water.menuLeaving, let head = water.head {
                RegionsMenu(water: water, map: map, head: head, form: form).transition(.identity)
            }
            // THE UPLOAD SHEET (Part 9.3) at 25%, the caption's words out while it is up
            // (settings take the water over it, as everywhere; the upload is there again when they close)
            if water.upload, !water.settings { UploadSheet(water: water, form: form).transition(.identity) }
            // DETAILS (Part 4.4): the same place in the water as settings, the Cosmos out of the way the same way
            // (its contents are there in one frame once the water has risen; no fade, no words rolling yet)
            if water.details && water.detailsWords {
                // (never cut by the water's sides, 10 Dec 07:24: pulled down past the World card's height, the water
                // draws in toward the tab capsule, and the rows riding its edge were cut on both sides, Times read
                // as mes for as long as the finger held it there. The rows go as the sides start in, with the
                // water's place, not a timer: gone before the sides reach the words (9 pt in, the words are 24 pt in),
                // and back the same way if it is pulled up again; kept alive, so typing and the scroll survive it)
                let room = Flow.clamp01((form.sheet - 0.9) / 0.1)
                Group {
                    // the same place in the water holds Verify (4.5) when that is what opened it
                    if VerifyState.shared.inWater { VerifySheet(water: water, map: map, form: form).transition(.identity) }
                    else { DetailsSheet(water: water, map: map).transition(.identity) }
                }
                // (their greys go as the sheet starts down: left to fade once its words had, they stood on the map beside
                // the sheet and in the water after its rows were gone, 23 Dec)
                .environment(\.greyAway, !DetailsState.shared.isOpen && !VerifyState.shared.isOpen)
                .opacity(room)
                .allowsHitTesting(room > 0.99)
            }
            // THE STAMPED LIST (Part 4.6) under the caption, which stays; hidden while Details from a row is up
            let captionY = max(L.headBottom + 12 + 52, form.top + 72)
            // (settings take the water over it; the list is there again when they close)
            if (water.stampedList || water.listLeaving) && !water.details && !water.pageSheet && !water.settings {
                // (its first row as far under "of 263" at every type size: at the largest it stood 10 pt under it, 21 at the
                // default, 12 Dec)
                StampedList(water: water, map: map, form: form, top: captionY + 56 + Caption.footGrowth(typeSize)).transition(.identity)
            }

            // the name and number: at full they stay under the head THE REGION MAP'S LINE fills the 25% water from
            // the top where the Countries caption's name sits (its first line 28 pt under the water's edge), not a
            // small block in its middle
            if !Perf.shared.off.contains("caption"), !(water.historyUp && map.historyInfo != nil),
               captionShown || form.top <= L.capsule.minY - 134,
               let rl = regionLevels(width: L.W - 2 * L.sheetInset - 32) {
                // (its words stay written and the line rolls up out of the water's top edge as the caption's words go,
                // the Pins words' roll; the words went blank in one frame as the water was sent into the capsule)
                let slot = max(60, L.capsule.minY - 2 - max(form.top, L.headBottom + 8))
                rl
                    // (at full under the head, as every caption: never in the head's row)
                    .padding(.top, max(L.headBottom + 10, form.top + 18))
                    .frame(width: L.W, height: L.H, alignment: .top)
                    // (coming, it rises from below as the caption's letters and everything else coming into the water do; it
                    // fell in from above the water's top, the levels in first and the country's name over them after,
                    // 11 Dec film; leaving, it still goes up out of the top edge)
                    .modifier(RollThrough(phase: captionShown ? 0 : lineFrom, slot: slot, cutY: L.capsule.minY - 2))
                    .clipShape(WaterShape(form: form))
                    .softAboveTabs(L)
                    .allowsHitTesting(captionShown)
                    .accessibilityHidden(!captionShown)
            }
            // PINS (Part 8): its own words where the caption sits: the count, or the chosen pin's name and place
            // (settings, details and the upload take the water as they do in every mode: Pins' words step out)
            // (and only where every map's caption fits: never inside the closed capsule over the tabs)
            // (sent into the capsule: the words roll up out of the water's top edge in the 0.15 s the water waits for
            // them, as the caption's do, and stay out while it goes down; they were taken away in one frame)
            if map.pinsMode, waterFitsOpen, !water.pageSheet {
                let cy = max(L.headBottom + 12 + 52, form.top + 72)
                // (the water's three contents, the tools, a pin, a colour, give way to each other by rolling through the
                // water: the one leaving up out of its top edge, the one coming up from below, cut by the water's own
                // shape, as the first open's card words do; never faded, 26 Nov; at once, a pin chosen swapped the tools
                // for its name in one frame, 17:46)
                let kind = PinRoutes.shared.colouring != nil || PinDrawings.shared.colouring != nil ? 0
                    : PinStore.shared.selected == nil || PinRoutes.shared.open || DrawTool.shared.on ? 1 : 2
                // (how far each moves: the water's open part, its top edge to the capsule's top)
                let slot = max(60, L.capsule.minY - 2 - max(form.top, L.headBottom + 8))
                ZStack {
                // a route's colour being picked takes the water (its name where the pins' caption sits)
                if kind == 0 {
                    RouteColourSheet(water: water, captionY: cy).transition(.rollThrough(slot: slot, cutY: L.capsule.minY - 2, water: water))
                } else if kind == 1 {
                    // (one piece, as the pin's below: a group gives each of its parts a way out of its own)
                    ZStack {
                    // THE DOCK (8.5): the tools in glass circles at the water's top, what you have under them (a route
                    // being made: what it wants next); your saved pins, routes and drawings under it from 50%
                    let dockTop = max(form.top, L.headBottom + 8)
                    PinsDock(water: water, top: dockTop)
                    // (a route or a drawing begun: the list stays and sinks with the water to 25%, going as the water
                    // reaches it, as when the water is pulled down; it was taken away in one frame, leaving bare water)
                    if (!PinRoutes.shared.open && !DrawTool.shared.on) || form.top < L.top(.quarter) - 1,
                       !PinStore.shared.pins.isEmpty || !PinRoutes.shared.routes.isEmpty || !PinDrawings.shared.all.isEmpty {
                        // (how far the water is from 25% towards 50%: at 25% no row shows at all, 17:52; by a third
                        // of the way they are whole)
                        let up = (L.top(.quarter) - form.top) / max(1, L.top(.quarter) - L.top(.half))
                        PinsList(water: water, captionY: cy, top: PinsDock.bottom(dockTop), rest: abs(form.top - L.top(.half)) < 1.5)
                            .opacity(min(1, max(0, Double(up) * 3)))
                    }
                    }
                    .transition(.rollThrough(slot: slot, cutY: L.capsule.minY - 2, water: water))
                } else {
                    // (one piece: put away, the pin's name stood while its rows rolled up through it, 24 Dec)
                    ZStack {
                    PinsWater(water: water, form: form, captionY: cy)
                    // the pin's sheet under its name, once the water is above 25% (8.8)
                    // (and until it is down there again: sent down, the rows were gone in one frame with the water still up,
                    // 24 Dec)
                    if (water.stop != .quarter && water.stop != .closed) || form.top < L.top(.quarter) - 1 {
                        // (the name sits on the caption's name line, about 42 pt over the caption's middle, its place line
                        // under it; the sheet's rows 10 pt under the place line; Share is a row of the sheet at full, and in the pin's menu)
                        // (a name on two rows: the sheet's rows one row lower, so its place line never sits on them)
                        let extra = PinStore.shared.pin(PinStore.shared.selected).map {
                            PinsWater.nameExtra(PinsWater.nameShown($0, editable: true), width: PinsWater.nameWidth(L))
                                + PinsWater.lineExtra($0.line, width: PinsWater.nameWidth(L)) } ?? 0
                        // (how far the water is from 25% towards 50%: whole by a third of the way, as the pins' list)
                        let up = (L.top(.quarter) - form.top) / max(1, L.top(.quarter) - L.top(.half))
                        PinSheet(water: water, top: cy + 6 + extra, up: min(1, max(0, up * 3)))
                    }
                    }
                    .transition(.rollThrough(slot: slot, cutY: L.capsule.minY - 2, water: water))
                }
                }
                // (coming, they roll up from below as the caption's do; they stood there all at once in the opened water,
                // 24 Dec; at once with a change of mode or tab, or as settings give the water back)
                .modifier(RollsUpInto(fits: waterFits, slot: slot, cutY: L.capsule.minY - 2,
                                      atOnce: water.modeSwitching || water.tabSwitching || takenWas || Motion.reduce))
                .clipShape(WaterShape(form: form))
                .animation(Motion.quick, value: kind)
            }
            let _ = { water.captionDrawn = { [weak map, weak water] in
                guard let map, let water else { return false }
                // (and only on the Map tab: Lists and the Profile draw no caption, and a refusal said there went into the
                // hidden caption, a buzz with no words, 18 Dec)
                return !water.lists && !water.profile
                    && (!map.regionUp || (water.historyUp && map.historyInfo != nil)) && !water.pageSheet && !map.pinsMode && !water.menuShown
            } }()
            if !Perf.shared.off.contains("caption"), !map.regionUp || (water.historyUp && map.historyInfo != nil), !water.pageSheet, !map.pinsMode, !water.menuShown {
                    // 7.4: the Places caption: Everywhere's (every town you marked anywhere, no "of N"), or the open
                    // country's (its towns you marked, of its towns)
                    // (history up: the journey's range, its places and its length, 13.4)
                    let hc = water.historyUp ? map.historyInfo?.caption : nil
                    let vw = map.placesMode || hc != nil ? nil : map.viewing
                    Caption(name: hc?.name ?? vw.map { "Viewing " + $0.name } ?? (map.placesMode ? (placesCaption?.name ?? "") : map.moonHeld ? CosmosView.stops[map.filter] : map.sunPicked ? "Streak" : (map.continent ?? "World")),
                            count: hc?.count ?? vw?.been ?? (map.placesMode ? (placesCaption?.count ?? map.stampedTowns(on: .everywhere)) : map.sunPicked ? map.streakWeeks : count),
                            tail: water.refusal ?? hc.map { "\($0.count.formatted()) \($0.tail)" } ?? vw.map { "of \($0.places.count)" } ?? (map.placesMode ? (placesCaption?.tail ?? (map.stampedTowns(on: .everywhere) == 1 ? "place" : "places")) : map.sunPicked ? (map.streakWeeks == 1 ? "week" : "weeks") : "of \(total)"),
                            night: WaterView.whiteWords(map, water, form.page), visible: captionShown && !(map.placesMode && hc == nil && placesCaption == nil),
                            // (Places with its swipe: read as the set element's value instead; a page up: not read under it)
                            spoken: !(map.placesMode && map.placesPicked && PlacesSheet.swipeCaption && hc == nil) && !PlacePageState.shared.isOpen,
                            quiet: water.modeSwitching,
                            // (Places: the name keeps clear of the back arrow on its line)
                            maxNameWidth: water.layout.W - 2 * (water.layout.sheetInset + (map.placesMode ? 60 : 24)),
                            compact: hc != nil)
                // (capped here, outside it, so its own scaled number is capped too: inside, the cap reached the words but
                // not the 64 pt number, which at the accessibility sizes grew and pushed the name and its second line off)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .transaction(value: map.placesPicked) { $0.animation = nil; $0.disablesAnimations = true }
                // always 72 pt under the top edge; its words are there only when the whole caption fits in the water
                // above the capsule, and roll in and out by the text roll as the edge crosses that line (A2.5), so
                // the edge never cuts a word and no word passes over the tabs. Past half it rides the edge up at its
                // full size and stops under the head, where it stays at full.
                // (moves as one with the water: letters rolling out stood where they had been on the screen while the
                // sheet fell, the number crossing the old words under it, 24 Dec)
                // (in the whole width: a longer name widens the caption at once, and the old letters jumped left with its edge)
                .frame(width: L.W)
                .geometryGroup()
                .position(x: L.W / 2, y: max(L.headBottom + 12 + 52, form.top + 72) - (hc != nil ? 31 : 0))
                // never drawn over the tabs: the water going down to the capsule moves faster than a roll, so the
                // last of a roll out is under the capsule's top (author's call, A2.5)
                .frame(width: L.W, height: L.H, alignment: .topLeading)
                .softAboveTabs(L) }
            // PLACES, THE CAPTION AS THE MENU: swiped sideways, the caption goes to the next set or the one before,
            // and the map shows it at once; no list, no menu
            if captionShown, map.placesMode, map.placesPicked, PlacesSheet.swipeCaption, !water.historyUp {
                Color.clear
                    .frame(width: water.layout.W - 2 * water.layout.sheetInset, height: 110)
                    .contentShape(Rectangle())
                    // (sideways is the set; up or down is the water's, handed to it as its own drag does: the swipe
                    // took every drag over the caption, and at 25%, where the caption is the sheet, Places could not
                    // be pulled up again, 12 Dec)
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                        .onChanged { g in
                            if captionAxis == nil {
                                let dx = abs(g.translation.width), dy = abs(g.translation.height)
                                guard max(dx, dy) > 8 else { return }
                                captionAxis = dy > dx ? .vertical : .horizontal
                                if captionAxis == .vertical { water.onTouch?(); water.begin(at: g.startLocation) }
                            }
                            if captionAxis == .vertical { water.move(to: g.location) }
                        }
                        .onEnded { g in
                            defer { captionAxis = nil }
                            if captionAxis == .vertical { water.end(velocity: g.velocity.height); return }
                            guard abs(g.translation.width) > 50, abs(g.translation.width) > abs(g.translation.height) else { return }
                            PlacesSheet.step(g.translation.width < 0 ? 1 : -1, map: map)
                        })
                    .position(x: L.W / 2, y: captionY)
                    .accessibilityElement()
                    .accessibilityLabel("Places set")
                    // (the set's caption read here, once, as this element's value: the caption itself is hidden under it)
                    .accessibilityValue(placesCaption.map { $0.tail.isEmpty ? "\($0.name), \($0.count)" : "\($0.name), \($0.count) \($0.tail)" } ?? "")
                    .accessibilityAdjustableAction { d in PlacesSheet.step(d == .increment ? 1 : -1, map: map) }
            }
            // A LIST VIEWED ON THE MAP: a tap on its caption puts it away (the map's own colours come back)
            if captionShown, map.viewing != nil, !map.pinsMode, !map.placesMode, !water.historyUp {
                Color.clear
                    .frame(width: 260, height: 76)
                    .contentShape(Rectangle())
                    .onTapGesture { Feel.tap(); map.viewing = nil }
                    .position(x: L.W / 2, y: captionY - 16)
                    .accessibilityElement()
                    .accessibilityLabel("Stop viewing \(map.viewing?.name ?? "the list")")
                    .accessibilityAddTraits(.isButton)
            }
            // THE NUMBER OPENS THE STAMPED LIST (4.6.2): at 25%, 50% or full while it shows your count; above 0 only
            // (at 0 it refuses); with the list up the same tap closes it
            // (not in Pins: its caption is its own, and its number is not your stamps)
            // (the journey's caption over a picked sun: its count opens the journey's list)
            // (only where the caption is your stamped count: not over Places' menu, where it was a blank square on the
            // buttons, nor the journey's caption, whose number is not that count)
            if captionShown, map.viewing == nil, !map.pinsMode, !map.placesMode, !water.historyUp, !map.sunPicked, !map.moonHeld, !water.settings, !water.details, !water.upload, !water.pageSheet, region == nil {
                Color.clear
                    .frame(width: 180, height: 76)
                    .contentShape(Rectangle())
                    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 22))
                    // THE NUMBER'S HOLD MENU (11.5): count by Stamps or Countries (Map settings' Count row), Copy. Share
                    // waits for its picture
                    .contextMenu {
                        let by = MapSettingsStore.shared.value.count
                        Section("Count by") {
                            Button("Stamps") { Task { await MapSettingsRows.set("count", "stamps", map: map) } }
                                .disabled(by == "stamps")
                            Button("Countries") { Task { await MapSettingsRows.set("count", "countries", map: map) } }
                                .disabled(by == "countries")
                        }
                        // (with what it counts and where: "34 of 195" alone said nothing once pasted, critic 17 Dec)
                        Button("Copy") { UIPasteboard.general.string = "\(map.continent ?? "World"): \(count) of \(total) \(by == "countries" ? "countries" : "places")" }
                    }
                    .position(x: L.W / 2, y: captionY + 4)
            }
            // THE CAPTION'S NAME (11.5): the menu of the planet it names: on the world, Earth's (a continent by name); on
            // a continent, that planet's (Open it, here unavailable, · Its stamped list). The ring follows
            // (only on the world now: on a continent and in Places its one row was the Stamped list, which is gone,
            // and the continent's own row was always unavailable)
            if captionShown, !map.pinsMode, !map.appleChosen, !map.placesMode, map.continent == nil, !map.sunPicked, !map.moonHeld, !water.settings, !water.details,
               !water.upload, !water.stampedList, !water.pageSheet, region == nil {
                Color.clear
                    .frame(width: 180, height: 26)
                    .contentShape(Rectangle())
                    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 13))
                    .contextMenu {
                        ForEach(["Africa", "Antarctica", "Asia", "Europe", "North America", "Oceania", "South America"], id: \.self) { k in
                            Button(k) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { map.pick(continent: k) } }
                        }
                    }
                    .position(x: L.W / 2, y: captionY - 44)
                    .accessibilityHidden(true)
            }
        }
        // (the caption as the menu: Places opens straight on a set, the last one looked at, else the first)
        .onChange(of: map.placesMode, initial: true) { _, on in
            guard on, PlacesSheet.swipeCaption, !map.placesPicked else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { PlacesSheet.step(0, map: map) }
        }
        .onChange(of: water.settings || water.details || water.upload) { _, v in DispatchQueue.main.async { takenWas = v } }
        .onChange(of: cosmosHidden, initial: true) { _, h in cosmosWas = !h }
        .onChange(of: water.settings || water.details) { _, taken in
            let resting = water.stop == .half && !water.held && form.page < 0.001
                && abs(form.top - water.layout.top(.half)) < 2
            // (on show a moment ago: nothing else had the water; the remembered flag has already flipped by now)
            let shown = !(water.stampedList || water.listLeaving || water.regions || water.menuLeaving || water.pageSheet
                || water.historyUp || water.upload || map.placesMode || map.pinsMode || map.regionUp
                || (water.settings && water.details))
            if taken, resting, shown {
                cosmosLeaving = true
                cosmosJob += 1
                let me = cosmosJob
                // (begun a moment later: the frame the rows are built in stalls, and a curve begun before it had run
                // most of its way unseen, so the system stood four frames and then dropped in two)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    guard me == cosmosJob else { return }
                    withAnimation(Motion.chrome) { cosmosSunk = true }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.56) { if me == cosmosJob { cosmosLeaving = false } }
            } else if !taken, resting, !cosmosTaken {
                // (from under the screen, where it went)
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { cosmosSunk = true }
                cosmosJob += 1
                DispatchQueue.main.async { withAnimation(Motion.chrome) { cosmosSunk = false } }
            } else if !taken {
                cosmosJob += 1
                cosmosLeaving = false
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { cosmosSunk = false }
            }
        }
        .onChange(of: water.upload) { _, v in DispatchQueue.main.async { uploadWas = v } }
        // PINS AT FULL is a name or note being typed, or a route's colour: when the pin or the colour goes (deleted,
        // done, put away) the water comes back to 50%, where the toolkit and the list are
        .onChange(of: PinStore.shared.selected == nil && PinRoutes.shared.colouring == nil && PinDrawings.shared.colouring == nil) { _, none in
            if none, map.pinsMode, water.stop == .full, !water.settings, !water.details, !water.upload, !water.pageSheet { water.go(.half) }
        }
        .onChange(of: captionFits, initial: true) { _, fits in
            // in on the quick curve; out faster (0.15 s), so it has gone before the edge comes down to the tabs
            // (a mode change swaps the caption with no roll)
            if captionShown != fits {
                // (a page coming or going: rolled with the water as it goes down to the tab capsule or comes back up)
                // (and a tab coming back: the map's caption is there with the map)
                let taken = water.settings || water.details || water.upload
                let still = (StampedList.backFromDetails && water.stop == .full)
                    || (!taken && water.stop == .quarter && abs(form.top - L.top(.quarter)) < 1)
                    || (water.upload && water.stop == .quarter && uploadRest)
                    || (fits && uploadWas && !water.upload)
                    || (fits && takenWas && !taken && water.stop == .half && abs(form.top - L.top(.half)) < 2)
                    // (and out as they take it there: rolled, not cut, as the system now sinks away under their rows)
                    || (!fits && taken && !takenWas && (water.settings || water.details) && water.stop == .half
                        && abs(form.top - L.top(.half)) < 2)
                    // (and out as Details take the water from the caption: it waits for them, film 193)
                    || (!fits && water.details && !takenWas && !water.settings && !water.upload
                        && (water.stop == .quarter || water.stop == .closed) && DetailsState.shared.rollingOut)
                // (the region line leaves upward; once out, it waits below for its next coming)
                if !fits {
                    lineFrom = -1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        if !captionShown { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { lineFrom = 1 } }
                    }
                }
                if water.modeSwitching || water.tabSwitching || (taken != takenWas && !still) { captionShown = fits }
                else { withAnimation(fits ? Motion.quick : .smooth(duration: Motion.reduce ? 0.1 : 0.15)) { captionShown = fits } }
            }
        }
    }

    /// THE REGION MAP'S LINE (6.6, the old app's band row): the country's name and its levels, in the caption's place
    private func regionLevels(width: CGFloat) -> AnyView? {
        guard let w = map.world, let place = map.regionScene?.place ?? map.regionComing, place < w.places.count else { return nil }
        let scID = map.regionScene?.id ?? w.places[place].id.lowercased()
        // (as labels, capitalised like every other label: Regions, Departments, Towns)
        var levels = RegionCatalog.shared.used(scID).map { RegionLevels.Level(row: $0.row, word: RegionsMenuModel.label($0.level.many)) }
        // the last word: towns (6.6), for a country with towns in the data
        levels.append(RegionLevels.Level(row: Self.townsRow, word: "Towns"))
        // while another level loads, the one asked for is already the bold one
        let current = map.regionTowns ? Self.townsRow : map.regionRow > 0 && map.regionNotReady == nil ? map.regionRow : map.regionScene?.row ?? map.regionRow
        return AnyView(RegionLevels(name: w.places[place].n, levels: levels, current: current, notReady: map.regionNotReady,
                                    failed: map.regionFailed, loading: map.regionLoading, night: WaterView.whiteWords(map, water, form.page),
                                    width: width, visible: true) { row in
            // the card of a region of the old level goes (its region is no longer drawn)
            RegionCardState.shared.close(map: map); DetailsState.shared.close(water: water); VerifyState.shared.close(water: water)
            if row == Self.townsRow { map.showRegionTowns() } else { map.leaveRegionTowns(); map.openRegions(place, row: row) }
        })
    }

    /// the towns level's row in the level line (no region level uses it)
    static let townsRow = 99

    /// PLACES' CAPTION: the set looked at, your places of it, of how many it lists; narrowed to a country, of how
    /// many it has there. The towns' set says its total only in a country (the world's towns are not a list anyone
    /// holds:).
    private var placesCaption: (name: String, count: Int, tail: String)? {
        _ = map.townsVersion; _ = MarkStore.shared.version; _ = CollectionStore.shared.ready; _ = map.continent
        let place: String? = map.placeOpen.flatMap { i in map.world.map { $0.places[i].n } }
        // (no set picked yet: the menu's rows, and how many places are yours in all)
        guard map.placesPicked else { return nil }
        if let c = map.setCollection {
            let n = c.items.filter { MarkStore.shared.state($0.key).stamped }.count
            // (the set's own name whatever kind it is cut down to: the lime bar under it says the kind) (a continent
            // picked: of how many it has there,)
            let area = place ?? (MapController.continents.contains(c.scope) ? c.scope : nil)
            return (CollectionStore.shared.title(map.placesSet), n, "of " + Self.number(c.total) + (area.map { " in " + $0 } ?? ""))
        }
        let n = map.stampedTowns(on: map.placesPick)
        let cities = "Cities"
        if let cc = map.placeOpenID, let place {
            let total = map.townScenes[cc]?.towns.count ?? 0
            return (cities, n, total > 0 ? "of " + Self.number(total) + " in " + place : "in " + place)
        }
        // (a continent picked from the zoom column's menu: your cities there, as a set counts its own there)
        if let a = map.placesArea ?? map.continent.flatMap({ MapController.continents.contains($0) ? $0 : nil }) {
            return (cities, map.placesArea == nil ? map.stampedTowns(on: .continent(a)) : n, "in " + a)
        }
        // (the world's cities: where, as a continent's say it; an empty third line left the caption two lines where
        // every other has three)
        return (cities, n, "in the world")
    }

    /// a count as people read it
    static func number(_ n: Int) -> String {
        let nf = NumberFormatter(); nf.numberStyle = .decimal; nf.locale = Dates.locale
        return nf.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// is a region map up (the caption's own taps stand down for it)
    private var region: Bool? { map.regionUp ? true : nil }

    /// A2.5: the top at or above the capsule's top less 134 pt (PM 739, 17e 627: 10 pt under the 25% stop); and not
    /// on its way into the capsule (sent there, not held), so the words go as the water starts down, not after
    private var captionFits: Bool { waterFits && !DrawTool.shared.on }
    /// the water has room for what sits where the caption does (Pins' tools stay while drawing: they become its controls)
    private var waterFits: Bool { waterFitsOpen && !(water.stop == .closed && !water.held) }
    /// the same, but true still while the water, sent into the capsule, has not yet left the caption's line
    private var waterFitsOpen: Bool {
        form.top <= water.layout.capsule.minY - 134 && !water.settings && !water.details && Onboarding.shared.done
            && !(water.upload && (water.stop != .quarter || uploadRest)) && !water.regions && !water.menuLeaving && !water.pageUp
            // (never while the upload's own caption is in: a find shown from the review at 50% sent the water down
            // with World 9 of 263 coming in under World 4 found, the two numbers over each other for 0.4 s)
            && !(water.upload && UploadState.shared.captionIn)
    }
    /// the solar system shown or not: out, unless it was on show and the water is only sinking by itself (the upload's
    /// way down to 25%, the Map tab), when it goes down with the edge and under the screen
    private var cosmosHidden: Bool {
        guard cosmosOut else { return false }
        if cosmosLeaving { return false }
        let sinking = !water.held && (water.stop == .quarter || water.stop == .closed) && !cosmosTaken
            && form.top < water.layout.top(.quarter) - 20
        return !(cosmosWas && sinking)
    }
    /// the solar system is down out of the water while something else is the water's content
    private var cosmosOut: Bool {
        cosmosTaken || water.upload
            // and the water on its way down to 25% by itself (settings, a list or Details closed, the Map tab): the
            // system is not shown for a moment only to sink away under the caption; under a finger it rises and sinks
            // with the water as before
            || (!water.held && (water.stop == .quarter || water.stop == .closed))
    }
    /// something else is the water's content
    private var cosmosTaken: Bool {
        water.settings || water.details || water.stampedList || water.listLeaving || water.regions || water.menuLeaving
            || water.pageSheet
            // and history's
            || water.historyUp
            // Places' water holds your maps, and Pins' its pins
            || map.placesMode || map.pinsMode
            // and a region map's (the system is the Countries world's; it sat in France's sheet at 50%)
            || map.regionUp
    }
    /// the water near enough its 25% rest for the upload's pair (the spring's last points take long)
    private var uploadRest: Bool { abs(form.top - water.layout.top(.quarter)) < 8 }
    /// the solar system down under the screen (settings or Details over the water at rest at 50%), and still shown
    /// while it goes
    /// which way a drag over Places' caption went: sideways the sets, up or down the water
    @State private var captionAxis: Axis?
    @State private var cosmosSunk = false
    @State private var cosmosLeaving = false
    @State private var cosmosJob = 0
    /// whether the solar system was on show when it last looked
    @State private var cosmosWas = true
    @State private var captionShown = false
    /// where the region line comes from when the caption comes: below (1), or above (-1) while it is still leaving
    @State private var lineFrom: CGFloat = 1
    /// whether settings, Details or the upload had the water when the caption last looked
    @State private var takenWas = false
    /// whether the upload had the water when the caption last looked
    @State private var uploadWas = false
}

struct PlasmaStars: View {
    let page: CGFloat
    let top: CGFloat
    let stars: Int
    let sun: CGPoint
    let map: MapController
    let size: CGSize
    @State private var sprites: [Image] = []
    /// how dark each star is drawn (0 white light; more over light ground: MapController.groundDark), worked out once
    /// as the view heads for full, before any star shows, so a star never changes while it is seen
    @State private var dark: [Double] = []

    static let sprite: CGFloat = 30
    /// the plasma's own radius as a share of the picture (its light reaches about three times as far)
    static let disc: CGFloat = 0.22

    var body: some View {
        // past half the stars can come; each as the edge has gone 28 points above it
        let open = Flow.smooth(0.5, 0.8, page)
        ZStack {
            // below half nothing is drawn at all (not even an empty canvas each frame the sheet moves)
            if open > 0 && !sprites.isEmpty { canvas(open: open) }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .task { if sprites.isEmpty { sprites = Self.makeSprites(); Self.shared = sprites } }
        // WORKED OUT AHEAD, OFF THE MAIN THREAD (Step 1c found it: done all at once as the sheet headed for full it held
        // the screen 350 ms, 229 stars x 3 lookups; then done a few stars a frame on the main thread it still took a few
        // ms of every frame of the next pan or pinch): once each time the camera comes to rest or the marks change, a
        // quarter second later, every lookup on a background thread; the stars only show past half way to full, by
        // when it is long done
        .task(id: Key(stars: drawn, rest: map.restVersion, marks: map.stamped.count &* 4096 &+ map.wished.count,
                      w: Int(size.width), h: Int(size.height))) {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
            #if DEBUG
            let t0 = CACurrentMediaTime()
            #endif
            let stars = drawn
            var g = SeededRandom(seed: 987654)
            var pts: [CGPoint] = []
            pts.reserveCapacity(stars * 3)
            for _ in 0 ..< stars {
                let u = g.next(), v = g.next(); _ = g.next(); _ = g.next()
                let x = u * Double(size.width), y = v * Double(size.height)
                pts += [CGPoint(x: x, y: y), CGPoint(x: x - 4, y: y), CGPoint(x: x + 4, y: y)]
            }
            let d = await map.groundDark(at: pts)
            if Task.isCancelled { return }
            dark = (0 ..< stars).map { (d[3 * $0] + d[3 * $0 + 1] + d[3 * $0 + 2]) / 3 }
            Self.sharedDark = dark
            #if DEBUG
            NSLog("wya stars grounds %d stars over %.0f ms", stars, (CACurrentMediaTime() - t0) * 1000)
            #endif
        }
    }

    /// THE STARS IN ONE CANVAS DRAWN BY THE GPU (Step 1c: drawn by the CPU into a screen-sized picture, every frame of the
    /// move to full cost 8 ms and 14 late frames in 120; as 229 separate layers the render server fell to 20 frames a
    /// second). In a drawing group each star is one textured square on the GPU; each picture is resolved once a frame.
    private func canvas(open: CGFloat) -> some View {
        // the stars falling now are drawn by the Cosmos, which knows where their planets are (A2.20)
        let air = stars ..< stars + map.flying
        return Canvas { ctx, size in
            var g = SeededRandom(seed: 987654)
            var resolved: [Int: GraphicsContext.ResolvedImage] = [:]
            for i in 0 ..< drawn {
                let u = g.next(), v = g.next(), s = g.next(), k = g.next()
                if air.contains(i) { continue }
                let x = u * Double(size.width), y = v * Double(size.height)
                if hypot(x - Double(sun.x), y - Double(sun.y)) < 64 { continue }
                let grow = Double(open) * min(1, max(0, (y - Double(top)) / 28))
                guard grow > 0.01 else { continue }
                // most small, a few bigger, as real brightness goes: seen by being full white light, not by size
                let scale = Self.scale(s) * grow
                let w = Double(Self.sprite) * scale
                // the same plasma, its light darkened as much as the ground under it needs (white over the sea): one of
                // the pictures already darkened to the nearest level (a filter per star cost a layer per star, every
                // frame the sheet moved; Step 1c)
                let n = Self.picture(i, k: k, dark: dark, count: sprites.count)
                let r = resolved[n] ?? ctx.resolve(sprites[n])
                resolved[n] = r
                ctx.draw(r, in: CGRect(x: x - w / 2, y: y - w / 2, width: w, height: w))
            }
        }
        .drawingGroup()
    }

    private struct Key: Hashable { let stars: Int; let rest: Int; let marks: Int; let w: Int; let h: Int }

    /// the places left, and the stamped ones whose star has not fallen yet (they stay where they were until then)
    private var drawn: Int { stars + map.falls.count }
    /// a star's size for its third number (most small, a few bigger)
    static func scale(_ s: Double) -> Double { 0.3 + 0.4 * pow(s, 2.4) }
    /// which picture star i is drawn with: its darkness level, then one of that level's eight moments
    static func picture(_ i: Int, k: Double, dark: [Double], count: Int) -> Int {
        let d = i < dark.count ? dark[i] : 0
        let level = levels.indices.min { abs(levels[$0] - d) < abs(levels[$1] - d) } ?? 0
        let set = count / levels.count
        return level * set + Int(k * Double(set)) % set
    }
    /// star i where it sits in a view of this size (nil when it is never drawn: too close to the sun), its size and
    /// its picture, for the Cosmos to draw it as it falls
    @MainActor static func star(_ i: Int, size: CGSize, sun: CGPoint) -> (at: CGPoint, scale: Double, picture: Int)? {
        guard !shared.isEmpty else { return nil }
        var g = SeededRandom(seed: 987654)
        for _ in 0 ..< i { _ = g.next(); _ = g.next(); _ = g.next(); _ = g.next() }
        let u = g.next(), v = g.next(), s = g.next(), k = g.next()
        let x = u * Double(size.width), y = v * Double(size.height)
        if hypot(x - Double(sun.x), y - Double(sun.y)) < 64 { return nil }
        return (CGPoint(x: x, y: y), scale(s), picture(i, k: k, dark: sharedDark, count: shared.count))
    }
    /// the pictures and darknesses the stars were last drawn with, for the falling ones
    @MainActor static var shared: [Image] = []
    @MainActor static var sharedDark: [Double] = []

    /// the darkness levels a star is drawn at (the grounds' values and their means: sea, wished, stamped, land)
    static let levels: [Double] = [0, 0.15, 0.3, 0.45, 0.6, 0.8]

    /// eight moments of the white plasma at each darkness level, drawn once (no disc, no rim, no shadow)
    @MainActor static func makeSprites() -> [Image] {
        levels.flatMap { d in (0 ..< 8).compactMap { i -> Image? in
            let content = Rectangle()
                .frame(width: sprite, height: sprite)
                .colorEffect(ShaderLibrary.starPlasma(.float2(Float(sprite), Float(sprite)), .float(Float(i) * 7.3 + 1),
                                                      .float(Float(disc)), .float(1.0)))
                .colorMultiply(Color(white: 1 - d))
            .frame(width: sprite, height: sprite)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 3
            renderer.isOpaque = false
            return renderer.uiImage.map { Image(uiImage: $0) }
        } }
    }
}

/// Everything except the tab capsule's place.
nonisolated struct CapsuleHole: Shape {
    var capsule: CGRect
    func path(in rect: CGRect) -> Path {
        var p = Path(rect.insetBy(dx: -200, dy: -200))
        p.addRoundedRect(in: capsule, cornerSize: CGSize(width: capsule.height / 2, height: capsule.height / 2), style: .continuous)
        return p
    }
}

/// The name and the count (Apple's way, as in Weather and Fitness): the name in SF semibold, the number big in SF
/// Rounded, the total at body size in the secondary ink, set tight on one centre line.
struct Caption: View {
    var name: String
    var count: Int
    var tail: String
    var night: Bool
    /// A2.5: the words there (rolled in) or not (each line a placeholder of spaces of about its width, never an empty
    /// string, which SwiftUI would insert with a blur and a fade); in rises, out goes down
    var visible = true
    /// read by VoiceOver (false where another element reads it, or a page stands over it)
    var spoken = true
    /// a mode change: the new name, number and tail are simply there (no roll)
    var quiet = false
    /// the widest the name may be (inside the sheet's margins): a long one  never runs off the sheet and never gets
    /// smaller type
    var maxNameWidth: CGFloat = 360
    /// history: the name and one plain line, no big number
    var compact = false
    /// (one size at every text size: grown to 75 at the largest, it pushed "of 263" into the fade over the tabs, 23 Dec;
    /// the words round it grow)
    private let big: CGFloat = 64
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let ink: Color = night ? Palette.white : Palette.ink
        let way = visible ? 1.0 : 0.0
        VStack(spacing: 0) {
            // a new name rolls in letter by letter, the way the number does, never swapped in place
            Text(visible ? name : Self.blank(name, "\u{2002}"))
                .font(.title2.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .contentTransition(.rolling(way))
                .animation(quiet ? nil : Motion.quick, value: name)
                .frame(width: min(Self.nameWidth(name, typeSize), maxNameWidth))
            // with its thousands mark, as its tail is written ( over, never "15229")
            if !compact {
            Text(visible ? count.formatted() : Self.blank(count.formatted(), "\u{2007}"))
                .font(.system(size: big, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(ink)
                .contentTransition(.rolling(visible ? Double(count) : -1))
                .animation(quiet ? nil : Motion.quick, value: count)
                .padding(.top, -6)
                .transition(.identity)
            }
            // an empty tail (Everywhere) keeps its line as a space, so the caption keeps its place and sizes
            Text(visible && !tail.isEmpty ? tail : Self.blank(tail, "\u{2002}"))
                .font(.body.weight(.semibold))
                .foregroundStyle(ink.opacity(0.5))
                .contentTransition(.rolling(way))
                .animation(quiet ? nil : Motion.quick, value: tail)
                .padding(.top, compact ? 2 : -8)
                // (history on or off: the line goes with the number and its own is there with the dates. It rolled out in
                // its old low place, under the range bar that had already come there, 25 Dec)
                .id(compact)
                .transition(.identity)
        }
        .multilineTextAlignment(.center)
        .fixedSize()
        // Apple's text styles (Part 0.8: title2 22, headline 17, the number 64), up to the
        // largest standard size: past it the caption would not fit above the capsule at 25% (the AX sizes are Part 19)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tail.isEmpty ? "\(name), \(count)" : "\(name), \(count) \(tail)")
        .accessibilityHidden(!visible || !spoken)
    }

    /// how much lower the caption's foot is than at the default type size (it is set on its middle, so half of what its
    /// words grew, the number having one size; capped at the largest standard size as the caption is): what is laid under it moves down by
    /// this (at the largest size Places' first row stood on its count line with no gap)
    static func footGrowth(_ type: DynamicTypeSize) -> CGFloat {
        func height(_ t: DynamicTypeSize) -> CGFloat {
            let tc = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(t, .xxxLarge)))
            let name = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: tc).lineHeight
            let tail = UIFont.preferredFont(forTextStyle: .body, compatibleWith: tc).lineHeight
            return name + tail
        }
        return max(0, (height(type) - height(.large)) / 2)
    }

    /// a line's placeholder: one space per character (en spaces for words, figure spaces for digits)
    /// the name's own width at title2 semibold for the type size in use (the caption is as wide as its words)
    static func nameWidth(_ s: String, _ size: DynamicTypeSize) -> CGFloat {
        let base = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size)))
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        return ceil((s as NSString).size(withAttributes: [.font: font]).width) + 2
    }
    static func blank(_ s: String, _ space: String) -> String { String(repeating: space, count: max(1, s.count)) }
}

/// THE START CREDIT: plain words on the map just above the water's top edge, at the sheet's inner left, no box of its
/// own; in and out by the text roll like every word; at each cold launch until 5 s or the first touch on the map,
/// while the water is low enough for its caption.
struct StartCredit: View {
    static func ink(_ plain: Color) -> Color { plain == Palette.white ? Palette.white : Palette.ink.opacity(0.5) }
    let water: Water
    let map: MapController
    let form: Water.Form
    @State private var shown = false
    var body: some View {
        let L = water.layout
        // (and not above 50%: higher, the water's top is under the head and the words would sit over the status bar)
        let fits = form.top <= L.capsule.minY - 134 && form.top >= L.top(.half) - 2 && !(water.stop == .closed && !water.held)
        Text(shown ? "© OpenStreetMap" : "\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}\u{2002}")
            .font(.subheadline)
            // (a credit, not reading matter: at the largest text sizes it grew to some 60 pt across the World
            // capsule, 10 Dec 06:13)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            // (plain words on the map: white over its night, as every plain word on it, critic 17 Dec; plain white
            // there, the one 50% black by day: white at 50% was a second translucent ink, critic 19 Dec)
            .foregroundStyle(Self.ink(map.plainInk(at: CGPoint(x: L.sheetInset + 70, y: form.top - 12))))
            .contentTransition(.identity)
            .fixedSize()
            .padding(.leading, L.sheetInset + 16)
            .padding(.top, form.top - 22)
            .frame(width: L.W, height: L.H, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(!shown)
            .accessibilityLabel("Map data from OpenStreetMap")
            // (and away while a card is up: opened in its first seconds, the words sat on the card's Details button)
            // (and the passport: opened in the first seconds, the words stood by its Details and over the World
            // capsule, 10 Dec 06:13)
            .onChange(of: water.credit && fits && !CardState.shared.shown && !RegionCardState.shared.shown
                      && !Passport.shared.isOpen) { _, on in
                withAnimation(on ? Motion.quick : .smooth(duration: 0.15)) { shown = on }
            }
    }
}

extension View {
    /// NEVER OVER THE TABS, AND NEVER A STRAIGHT CUT (3 Dec): words rolling down past the tabs' top went out at a hard
    /// line there; they now go out through the same 16 pt soft edge the Lists pages and the Map's sheets end in
    func softAboveTabs(_ L: Layout) -> some View {
        mask(alignment: .top) {
            VStack(spacing: 0) {
                Rectangle().frame(height: max(0, L.capsule.minY - 18))
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                Spacer(minLength: 0)
            }
            .frame(width: L.W, height: L.H, alignment: .top)
        }
    }
}
