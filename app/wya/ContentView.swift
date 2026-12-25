import SwiftUI
import AppIntents
import MapKit
import PhotosUI
import UniformTypeIdentifiers

/// The Map tab: the world edge to edge under everything, the head on top, the zoom column on the right, and the
/// water (the tab capsule and its sheet) at the bottom. Everything is placed from this phone's own screen (Layout).
struct ContentView: View {
    @State private var map = MapController()
    @State private var water = Water()
    @State private var head = HeadState()
    @State private var tab = 0
    /// where the map's water stood when the Profile took the screen
    @State private var mapStop: Water.Stop = .quarter
    @State private var launch = Launch.shared
    @State private var side = Sideways.shared
    @State private var pageStack = PlacePageState.shared
    @State private var uploadState = UploadState.shared
    @State private var onboarding = Onboarding.shared
    /// when the first open ended (the zoom column slides in from the right edge over the next 0.38 s, by the clock)
    @State private var columnSince: Date?
    /// when the zoom column last began to go off the right edge or come back (a card, the book, search)
    @State private var columnFlip: Date?
    /// where it was (0 in place, 1 off the edge) when that began, so a quick change of mind turns it round where it is
    @State private var columnFrom: CGFloat = 0
    /// THE SESSION (19.2), for when the system ends the app in the background (Apple's scene storage: discarded when
    /// the person quits the app, so a cold launch opens fresh): the tab, the mode, the continent, the camera, the sheet
    /// stop, the lock
    @SceneStorage("wya.map.session") private var session = ""
    @State private var sessionWrite: Task<Void, Never>?

    var body: some View {
        // THE SCREEN, pinned to its top left: everything inside is sized from the window (Layout), never from the
        // room SwiftUI offers. With the keyboard up that room is shorter; a full-height ZStack in it was centred and
        // the whole app slid up by half the keyboard. Laid over a Color.clear at its top left, it stays where it is
        // and the keyboard simply covers the bottom.
        Color.clear.overlay(alignment: .topLeading) { screen }
            .ignoresSafeArea()
            .ignoresSafeArea(.keyboard)
            // THE MAP: APPLE (Map/AppleWorld.swift): Apple's map under Countries when the Map setting is Apple's
            .onChange(of: appleWanted, initial: true) { _, on in map.appleWorld = on }
    }

    /// Apple's map is asked for here and now (the Map setting, outside Pins, which has its own)
    private var appleWanted: Bool {
        // (Places has its own row in Settings' advanced part: Same as Map, Native, or one of Apple's three looks)
        let s = MapSettingsStore.shared.value
        let places = head.mode == .places
        let own = places && s.placesMap != "same"
        // (or close up on Countries' or Places' map, where ours has nothing left to show; a country's region map keeps
        // its own)
        return ((own ? s.placesMap.hasPrefix("apple") : s.map == "apple" && !MapSettingsRows.notYet.contains("map"))
            || map.closeUp && (head.mode == .countries || head.mode == .places) && map.regionScene == nil)
            // (every map but Pins, which is always Apple's; a region map's towns level too, as the Map setting says)
            && head.mode != .pins
    }

    private var screen: some View {
        ZStack(alignment: .topLeading) {
            if water.layout.model.isEmpty {
                // the very first frame, before the layout is known: just the sea, nothing in a wrong place
                Palette.sea
            } else {
                if !Perf.shared.off.contains("map") { sidewaysMap }
                // PINS (Part 8): Apple's map over ours while Pins is the mode; it takes our camera when it comes (in
                // full screen it turns with ours: the same frame and the same quarter turn about the centre)
                if head.mode == .pins { sideways(PinsMapView(map: map, water: water).modifier(AppleLens(searching: head.searching))) }
                // (wanted, and not only once it is set: from Pins our own map came between the two for a fifth of a second)
                else if map.appleWorld || appleWanted { sideways(AppleWorldView(map: map, water: water).modifier(AppleLens(searching: head.searching))) }
                // ANTARCTICA picked: its own south-polar map over the world's (Map/AntarcticaPolar.swift)
                // (in full screen it turns with ours, as Apple's maps do: a polar map is never swapped for the world's flat strip)
                ZStack {
                    if map.continent == "Antarctica", head.mode != .pins {
                        sideways(AntarcticaPolar(map: map, water: water, size: sidewaysSize))
                            // (appearing in place as the world's land washes away, until the projection morph (A1.18)
                            // is built; slid up from the bottom it was a box over the world, its top edge cutting Europe and
                            // Africa straight across and the world left in a corner past its round sea, 11 Dec film)
                            .transition(.opacity)
                    }
                }
                .animation(Motion.chrome, value: map.continent == "Antarctica")
                // THE DRAWING over whichever map is drawn on (Map/DrawTool.swift); takes no touches
                DrawLayer()

                // sideways (1.11) the head goes up past the top edge, the column off the right edge, the water down past
                // the bottom edge
                if !Perf.shared.off.contains("zoom") {
                    // THE FIRST OPEN OVER: the column comes in from the right edge as the head comes down, moved by the
                    // clock frame by frame (an animated offset never showed: it simply appeared, a jump, seen in a screen
                    // recording at 30 fps while the head slid); at rest the clock is stopped
                    TimelineView(.animation(paused: (columnSince.map { Date().timeIntervalSince($0) > 0.5 } ?? true) && columnFlip == nil)) { tl in
                    let p = columnSince.map { min(1, max(0, tl.date.timeIntervalSince($0) / 0.38)) } ?? (onboarding.done ? 1 : 0)
                    let ease = p * p * (3 - 2 * p)
                    // (off the right edge and back over the same 0.38 s, by the clock: its marks take no animation)
                    let q = columnFlip.map { min(1, max(0, tl.date.timeIntervalSince($0) / 0.38)) } ?? 1
                    let qe = q * q * (3 - 2 * q)
                    let off = columnFrom + ((columnOff ? 1 : 0) - columnFrom) * qe
                    // GONE, NOT ONLY OFF THE EDGE, while full screen is at rest (18 Dec film: the system's glass leaves a
                    // flat grey copy of its shape in the map behind it, which shows once that map is turned; the column
                    // parked past the right edge lay across the turned map as a grey bar). It is out of sight by then,
                    // and back, still past the edge, as the way out begins
                    if !side.landscape {
                    ZoomColumn(map: map, water: water, head: head, sideways: { enterSideways() },
                               away: columnOff || water.regions || pageStack.isOpen)
                        // (its grey goes as it sets off for a card and is back once it stands: it trailed a step behind the
                        // column, a strip on the sea, each time a card opened, 23 Dec film)
                        .environment(\.greyAway, columnOff || off > 0.01)
                        .offset(x: 90 * (1 - ease))
                        // no zoom column under Regions' menu (6.3): off the right edge while the menu is up (no slide on a
                        // mode change; with the water's own move otherwise)
                        .offset(x: water.regions ? 90 : 0)
                        .animation(water.modeSwitching ? nil : Motion.chrome, value: water.regions)
                        // a card or the passport book up: the column is not drawn over its page (it sat on the card's right
                        // edge); it goes off the right edge as the card comes and back when they go (it was simply not
                        // there from one frame to the next, the Andes' card filmed 2 Dec: nothing teleports)
                        // (Reduce Motion: it fades where it stands, and is past the edge only once it cannot be seen)
                        .opacity(Motion.reduce ? 1 - off : 1)
                        .offset(x: Motion.reduce ? (off > 0.99 ? 90 : 0) : 90 * off)
                        .allowsHitTesting(!columnOff)
                        .transaction { $0.animation = nil }
                    }
                    }
                }

                // under the water: the space's shaders set up once, unseen (Prewarm.swift)
                ShaderPrewarm()
                    .position(x: water.layout.W / 2, y: water.layout.capsule.midY)

                // What's here? (A11.4): over the map, under the cards, the water and the head
                WhatsHereView(layout: water.layout)
                // the tutorial's box (Part 5): under the head, once, after the first open
                // (gone while full screen is at rest: its glass, though put away, left a grey copy across the turned map)
                if !side.landscape {
                TutorialBox(layout: water.layout,
                            on: tab == 0 && onboarding.done && !head.searching && !head.settingsOpen
                                // (nor at half: the map's tools stand right under the head there, and a line of two rows
                                // covered the plus, 23 Dec; it waits for the water to go down)
                                && water.stop != .full && water.stop != .half
                                && !pageStack.isOpen && !water.upload
                                // (Regions' list of countries fills the screen: the box waits for the map)
                                && !water.menuShown,
                            regionMap: map.regionScene != nil || map.regionComing != nil,
                            tapOpens: head.mode == .countries || head.mode == .regions)
                    // (full screen is the map alone: the box goes up past the top edge with the head, in the same move;
                    // folded back under a head that was itself leaving, its rim stayed as a white line, 18 Dec film)
                    .environment(\.greyAway, side.chromeOut)
                    .offset(y: side.chromeOut ? -(water.layout.headBottom + 24 + 60) : 0)
                }
                // the stamping card: over the map, under the sheet's glass and the head (Part 4.2)
                StampCard(map: map, water: water)
                    // (its words up to the size its 44 pt buttons still hold on one line)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // YOUR PASSPORT (rebuild page 1, Rebuild/Stamping): the stamping card's replacement
                PassportOverMap(map: map, water: water)
                    // (the stamps read at launch, not on the first touch: it opened on page 1 for a page-2 country, 10 Dec)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // the region card (6.7): over the map, standing on the 25% water
                RegionCard(map: map, water: water)

                // a place's page (Part 16): over the map, under the water (closed to its tab capsule while the page is up:
                // the capsule stays at the bottom as on every pushed page in iOS, 16.3) and under the head (A16.1)
                PlacePageView(map: map, water: water)

                ZStack(alignment: .topLeading) {
                    // THE PROFILE (the triangle): its own screen over the map, under the water (which holds its numbers)
                    if tab == 2 { ProfileView(water: water) }
                    // THE LISTS (the square): its own screen in the same way, the water resting in the capsule over it
                    if tab == 1 { ListsWater(water: water, map: map) }

                    WaterView(water: water, map: map, tab: $tab)
                        .environment(\.greyAway, side.chromeOut)
                        .offset(y: side.chromeOut ? water.layout.H - water.restTop(water.stop) + 24 : 0)
                        // (the first open's pages over the map hold its card in the sheet's very place; the sheet is
                        // there the moment they are over, no fade)
                        .opacity(onboarding.done ? 1 : 0)
                        .animation(nil, value: onboarding.done)
                        .allowsHitTesting(onboarding.done)
                }
                // (the Lists or the Profile up, VoiceOver stays on them and the tabs: it read the zoom column and every
                // country of the map under the shelf. Modal, not hidden: a hidden(false) over the map's layers undid
                // their own hidden parts, 9 Dec)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(tab != 0 ? .isModal : [])
                // (on the map the group, a whole screen from the top corner, would be read before the head: after it)
                .accessibilitySortPriority(tab == 0 ? -1 : 0)

                // (the Profile's top is empty: no head on it)
                if !Perf.shared.off.contains("head"), tab == 0 {
                    HeadView(map: map, water: water, head: head)
                        // THE UPLOAD MENU'S SOURCES (25 Nov evening): Photos is Apple's own Photos picker, Location
                        // history the Files picker; what they hand back goes straight into finding
                        .photosPicker(isPresented: $uploadState.pickerUp, selection: $uploadState.pickerItems, maxSelectionCount: 0,
                                      selectionBehavior: .ordered, matching: .any(of: [.images, .livePhotos, .videos]),
                                      photoLibrary: .shared())
                        .onChange(of: uploadState.pickerItems) { _, items in
                            guard !items.isEmpty else { return }
                            UploadState.shared.beginPicked(items, water: water, map: map)
                            uploadState.pickerItems = []
                        }
                        .fileImporter(isPresented: $uploadState.importerUp, allowedContentTypes: [.json], allowsMultipleSelection: true) { r in
                            if case .success(let urls) = r { UploadState.shared.beginFile(urls, water: water, map: map) }
                        }
                        // (and while a badge's moment is up: its glass never lies over the head's circles)
                        .environment(\.greyAway, side.chromeOut || !onboarding.done || BadgeMoment.shared.showing != nil)
                        .offset(y: side.chromeOut || !onboarding.done || BadgeMoment.shared.showing != nil ? -(water.layout.headBottom + 24) : 0)
                        .animation(Motion.chrome, value: BadgeMoment.shared.showing != nil)
                        .onChange(of: head.searching, initial: true) { _, s in BadgeMoment.shared.searchOpen = s }
                        .onChange(of: !water.lists && !water.profile && (water.stop == .half || water.stop == .full), initial: true) { _, r in
                            BadgeMoment.shared.raised = r
                        }
                        // (put down: the moment rises once the tool's row has rolled away, not through it)
                        .onChange(of: head.quickStamp || PinsDockState.shared.chosen != nil, initial: true) { _, b in
                            if b { BadgeMoment.shared.busy = true; return }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                if !(head.quickStamp || PinsDockState.shared.chosen != nil) { BadgeMoment.shared.busy = false }
                            }
                        }
                }
                if side.on { SidewaysMarks(map: map, L: water.layout) }
                // a badge earned: its moment over everything
                BadgeMomentView(L: water.layout) { p in water.lists || water.profile ? Palette.ink : map.plainInk(at: p) }
                #if DEBUG
                // the colour picker's test host (Part 15; its real hosts come with Pins)
                PickerTestHost(L: water.layout)
                // two badges' art in the five levels, for a look (action review.badges)
                BadgeDraftView(world: map.world, L: water.layout)
                // the badges as solids, Apple's Fitness way (action review.badges3d)
                Badge3DView(world: map.world, L: water.layout)
                // the pins review (8.3), over the map or Apple's
                PinReviewHost(L: water.layout)
                #endif
                // the sheet's top read in a view of its own, so its every frame re-runs only this, not the whole screen
                SheetWatch(water: water, map: map)
                // the open region map's country and level written into the session as they change
                Color.clear.frame(width: 0, height: 0).allowsHitTesting(false)
                    .onChange(of: regionKey) { _, _ in
                        saveSession(after: 0)
                        // a region map opened, or its level changed: the line runs through its regions (13.3)
                        if head.history, !map.historyOn() { head.history = false }
                    }
                    // HISTORY (Part 13): the tool on draws the journey (Countries for now); nothing dated, it refuses
                    .onChange(of: head.history) { _, on in
                        // Pins: the line through your pins on Apple's map (no range bar: pins have one day each)
                        if map.pinsMode {
                            // (said, as Countries' "No dated stamps yet": a buzz alone with fewer than two pins, 19 Dec)
                            if !PinsMapState.shared.history(on) { water.refuse("Needs two pins or more"); head.history = false }
                            return
                        }
                        if on {
                            // over Regions' list there is no map to draw the journey on: refused, as with no stops
                            if water.regions { Feel.refuse(); head.history = false; return }
                            if !map.historyOn() { water.refuse(map.placesMode ? "No dated places yet" : "No dated stamps yet"); head.history = false; return }
                            // the water to history height from wherever it is (13.4)
                            water.historyUp = true
                            water.go(.quarter)
                        } else {
                            map.historyOff(fast: head.searching, instant: head.settingsOpen)
                            if water.historyUp { water.historyUp = false; if water.stop == .quarter { water.go(.quarter) } }
                        }
                    }
                    // a continent picked: the line runs through its stops only (13.4's states); in Places, the current map's
                    .onChange(of: map.continent) { _, _ in
                        if head.history, !map.historyOn() { head.history = false }
                    }
                    .onChange(of: map.placeOpen) { _, _ in
                        if head.history, map.placesMode, !map.historyOn() { head.history = false }
                    }
                    // a dated stamp made or undone while the journey is up joins or leaves the line (A13.6)
                    .onChange(of: MarkStore.shared.version) { _, _ in
                        if head.history { map.refreshHistory() }
                        map.needsFrame = true
                    }
                    // the upload from Regions: once finding starts the wheel turns to Countries by itself, because the
                    // review always opens on the Countries map (6.3's connections, A6.4)
                    .onChange(of: UploadState.shared.phase) { _, ph in
                        // (and from Places: its map draws no finds)
                        if ph == .finding, head.mode != .countries { head.quickStamp = false; head.mode = .countries; Feel.notch() }
                        // the review is the world's: its caption counts the world, and a continent's map flattens the
                        // finds outside it (a tap on one there was a sea tap that left the review)
                        if ph == .finding, map.continent != nil { map.goHome() }
                    }

            }
            // THE LOADING SCREEN (12.3) over everything until the map is ready; then it lifts away in one piece, the
            // map and all its chrome already in place under it; touches wait until it has gone
            if !launch.done {
                LoadingScreen(reveal: launch.reveal)
            }
            if !launch.settled {
                Color.clear.contentShape(Rectangle()).ignoresSafeArea()
            }
            // THE FIRST OPEN, over the held loading screen (its first page is that screen); the screen lifts unseen
            // behind its second page, and the pages after that are over the map
            if !onboarding.gone {
                OnboardingView(water: water, map: map)
                    .allowsHitTesting(!onboarding.done)
                    .transition(.identity)
            }
        }
        .frame(width: water.layout.model.isEmpty ? nil : water.layout.W, height: water.layout.model.isEmpty ? nil : water.layout.H,
               alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.sea)
        // the screen and its safe areas, read from the full-screen frame: this phone's own numbers
        .background(GeometryReader { g in
            Color.clear.onChange(of: g.frame(in: .global), initial: true) { _, f in
                #if DEBUG
                TestDriver.shared.contentFrame = f
                #endif
            }
            .onChange(of: Layout.current(size: g.size, insets: g.safeAreaInsets), initial: true) { _, l in
                water.layout = l
                map.layout = l
                // the map's size from the layout too, so a session restored before the map view's first layout frames
                // on this phone's size, not the placeholder's (the map view sets it again from its own bounds)
                if !Sideways.shared.on { map.view = CGSize(width: l.W, height: l.H) }
                #if DEBUG
                NSLog("wya layout %@ %.0fx%.0f safe top %.0f bottom %.0f", l.model, l.W, l.H, l.safeTop, l.safeBottom)
                #endif
            }
        })
        .ignoresSafeArea()
        // the keyboard comes up over the map; nothing moves out of its way (the results sit under the head)
        .ignoresSafeArea(.keyboard)
        // (the top edge is not deferred any more: the first pull down goes straight to Siri, which asks wya)
        // sideways: no status bar, no home indicator
        .statusBarHidden(side.on)
        .persistentSystemOverlays(side.on ? .hidden : .automatic)
        // LINKS INTO THE MAP (19.6): whatever is out goes back first (keeping its changes), then the flight WHAT IS
        // ON SCREEN, FOR SIRI (SiriIntents): with a country's card or page up, it is the country Siri means by "this"
        .userActivity("com.alexanderbell.wya.country", isActive: shownCountry != nil) { act in
            guard let c = shownCountry else { return }
            act.title = c.name
            act.appEntityIdentifier = EntityIdentifier(for: c)
        }
        .onOpenURL { url in
            Task { await DeepLink.follow(url, map: map) { putAwayForLink() } }
        }
        // (the test driver's openurl: a link as iOS hands one over, without iOS's "Open in" question)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("wyaTestLink"))) { n in
            guard let url = n.object as? URL else { return }
            Task { await DeepLink.follow(url, map: map) { putAwayForLink() } }
        }
        .onAppear {
            water.head = head
            head.water = water
            // (the passport knows its map and water from launch: the tools and Siri open it before any country is touched;
            // its own view is empty while it is put away, so its onAppear never ran, 10 Dec)
            Passport.shared.attach(map: map, water: water)
            AIContext.map = map
            AIContext.head = head
            RegionsMenuModel.shared.onPick = { r in openRegion(r.place) }
            RegionsMenuModel.shared.openDirect = { i in closeCard(); openRegion(i) }
            #if DEBUG
            TestDriver.shared.start(map: map, water: water, head: head)
            TestDriver.shared.restoreSession = { restoreSession() }
            TestDriver.shared.coldStart = { restoreSession(cold: true) }
            #endif
            // the Map's actions, by stable id (Part 20.12): the AI, Siri, links and hold menus call these
            Actions.shared.registerMap(map: map, water: water, head: head)
            MapSettingsRows.registerActions(map: map)
            // a finger on the map or the sheet puts settings and the AI away (and goes on doing what it does)
            // with Details up, a touch on the map closes Details only (back to the card); the next one closes the card
            map.onTouch = { [head, water, map] in
                Hints.shared.touched()
                // What's here? goes back into its point; the touch goes on
                WhatsHere.shared.close()
                // search open: the touch closes it only (a drag still pans), keeping the typed text 10 s (1.10)
                if head.searching { head.closeSearchFromMap(); map.touchClosedAt = CACurrentMediaTime(); return }
                // anything this touch closes: that press opens no hold menu
                if head.settingsOpen || DetailsState.shared.isOpen || VerifyState.shared.isOpen
                    || CardState.shared.isOpen || RegionCardState.shared.isOpen || (water.upload && [.choosing, .words].contains(UploadState.shared.phase)) {
                    map.touchClosedAt = CACurrentMediaTime()
                }
                head.putAway(); water.hideCredit()
                // the upload sheet while choosing closes (and that touch does nothing else, 9.3); while finding or at the
                // review the touch is the map's (a pan, or a tap that drops or keeps a find)
                if water.upload, !UploadState.shared.closing {
                    let ph = UploadState.shared.phase
                    if ph == .choosing || ph == .words { UploadState.shared.close() }
                    return
                }
                // (the passport, looked through, stays out: a country touched makes it that country's, the sea puts it
                // away, as when it is a country's; the old book went at any touch of the map, 10 Dec)
                if DetailsState.shared.isOpen { DetailsState.shared.close(water: water) }
                else if VerifyState.shared.isOpen { VerifyState.shared.close(water: water) }
                else { CardState.shared.close(map: map); RegionCardState.shared.close(map: map) }
            }
            // a name on the map tapped (its page): the place tap's own guards (below), so a name never opens a page
            // sideways, over the upload sheet, or with the tap that closed search or put the book away
            map.namePageAllowed = { [head, water, map] in
                (!water.upload || UploadState.shared.closing) && !Sideways.shared.on && !map.locked
                    && CACurrentMediaTime() - head.mapClosedSearchAt > 0.6
            }
            // a tap on the sea at the review leaves it, the finds waiting (9.5)
            RegionCardState.shared.water = water
            map.onThingFound = { [map] id in
                guard map.placesMode, let (cc, t) = ThingStore.shared.thing(id), let w = map.world,
                      let place = w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()] else { return }
                let line = t.cardLine(w.places[place].n)
                RegionCardState.shared.open(t.key, name: t.name, parents: line, place: place, map: map)
            }
            map.onTownFound = { [map] cc, i in
                guard map.placesMode, let sc = map.townScenes[cc], i < sc.towns.count, let w = map.world,
                      let place = w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()] else { return }
                let town = sc.towns[i], country = w.places[place].n
                let region = TownIndex.shared.regionName(town.region, cc: cc)
                RegionCardState.shared.open(town.key, name: town.name, parents: region.isEmpty ? country : "\(region), \(country)",
                                            place: place, map: map)
            }
            map.onSeaTap = { [water, map] in
                if water.upload { UploadState.shared.leaveReview(); return }
                // the sea touched: the passport goes back into the tools circle (Details up: Details goes first)
                if Passport.shared.isOpen {
                    if DetailsState.shared.isOpen || VerifyState.shared.isOpen { return }
                    Passport.shared.close(); return
                }
                // (an area set's place, a sea, a range, is no country's: its tap comes here)
                if map.placesMode, !map.locked, map.thingPressed != nil, map.markCollection != nil { thingTapped() }
            }
            // a finger in the water is using Details or Verify when they are up; otherwise it closes the card
            water.regionMapUp = { [map] in map.regionScene != nil }
            map.leaveCard = { closeCard() }
            water.placesMenuUp = { [map] in map.placesMode && !map.placesPicked && !DrawTool.shared.on && !RegionCardState.shared.isOpen }
            water.onTouch = { [head, map] in
                Hints.shared.touched()
                WhatsHere.shared.close()
                head.putAwayAI()
                BookState.shared.close()
                if !DetailsState.shared.isOpen && !VerifyState.shared.isOpen { CardState.shared.close(map: map); RegionCardState.shared.close(map: map); Passport.shared.close() }
            }
            // a confirmed tap on a place opens its stamping card (Part 4.2.1)
            map.onPlaceTap = { [head, map, water] i, p in
                map.lastTap = (p, CACurrentMediaTime())
                // the upload sheet up: finding owns the map's presses, a tap while choosing has closed it (9.3, 9.4), and
                // at the review a found country's tap drops or keeps it (9.5)
                // (the second round's rows are regions: a tap on the map leaves it, its regions waiting, 9.5)
                if water.upload, !UploadState.shared.closing {
                    if UploadState.shared.inRound { UploadState.shared.leaveReview() } else { _ = UploadState.shared.tap(i) }
                    return
                }
                guard !map.locked else { return }
                // the tap that closed search opens nothing (one press, one job)
                guard CACurrentMediaTime() - head.mapClosedSearchAt > 0.6 else { return }
                // the region map: its regions answer (6.5); while the list is up or a country is still loading, nothing
                if map.regionTowns { if map.townPressed != nil { townTapped() }; return }
                if map.regionScene != nil { regionTapped(); return }
                if head.mode == .regions { return }
                // the Places map (7.4, the old app's system): a town of the open country answers; any other country opens
                if map.placesMode {
                    if map.ownPressed != nil { ownTapped() }
                    else if map.thingPressed != nil { thingTapped() }
                    else if map.townPressed != nil { townTapped() }
                    // (an area set, seas, ranges, is no country's yet: a country under it opens nothing)
                    else if map.setScene?.water == true { return }
                    else if map.placeOpen != i { closeCard(); map.openPlace(i) }
                    // quick add on the open country's empty land: your own place there (7.8, A7.11), drawn round from where the
                    // finger tapped (a place is a shape, never a dropped point), stamped as it is made
                    else if head.quickStamp {
                        Self.startOwnPlace(at: p, place: i, country: map.world.map { $0.places[i].n } ?? "", map: map, water: water, stamp: true)
                    }
                    return
                }
                // sideways (1.11) a tap opens nothing; quick stamping still stamps
                if Sideways.shared.on {
                    if head.quickStamp { Self.quickStamp(i, map: map) } else { Feel.refuse() }
                    return
                }
                // a waiting find (9.6), quick stamping off: its review opens instead of the card
                if !head.quickStamp, UploadState.shared.waits(i) { UploadState.shared.openReview(water: water, map: map); return }
                // QUICK STAMPING (Part 4.7): the tap toggles the stamp at once, no card
                // (a waiting find is kept with its found trips, 9.6)
                if head.quickStamp { if !UploadState.shared.stampWaiting(i) { Self.quickStamp(i, map: map) }; return }
                // history on: a tap on a country opens nothing
                if head.history { return }
                // YOUR PASSPORT: out of the tools circle, or (open) turned to this country's page
                Passport.shared.touch(i, map: map, water: water)
            }
            // APPLE'S HOLD MENU ON A COUNTRY (Part 11.5)
            map.menuFor = { [map, water, head] i, p in Self.countryMenu(i, at: p, map: map, water: water, head: head) }
            map.menuForUnit = { [map, water, head] u in
                guard let sc = map.regionScene, u < sc.unitIDs.count, let b = sc.unitBox(u) else { return nil }
                let r = map.screenRect(b)
                return Self.regionMenu(u, in: sc, at: CGPoint(x: r.midX, y: r.midY), map: map, water: water, head: head)
            }
            map.menuForTown = { [map, water, head] cc, i, p in
                guard let sc = map.townScenes[cc], i < sc.towns.count, let w = map.world,
                      let pi = w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()] else { return nil }
                return Self.townMenu(sc.towns[i], cc: cc, place: pi, at: p, map: map, water: water, head: head)
            }
            map.menuForThing = { [map, water] id in
                guard let (cc, t) = ThingStore.shared.thing(id), let pi = map.world?.placeIndex[cc] ?? map.world?.placeIndex[cc.uppercased()]
                else { return nil }
                return Self.thingMenu(t, cc: cc, place: pi, map: map, water: water)
            }
            map.menuForOwn = { [map] id in
                guard let o = OwnPlaces.shared.place(id), let pi = map.world?.placeIndex[o.cc] ?? map.world?.placeIndex[o.cc.uppercased()]
                else { return nil }
                return Self.ownMenu(o, place: pi, map: map, water: water)
            }
            map.menuForPlace = { [map, water, head] i in
                let r = map.screenRect(of: i)
                return Self.countryMenu(i, at: CGPoint(x: r.midX, y: r.midY), map: map, water: water, head: head, fromSearch: true)
            }
            // LEAVING THE TAB (3.6, 13.4:): what is open on the map closes, its changes kept: quick stamping, search,
            // the tools and history, settings, a card, a page, the Stamped list, the route row and a chosen pin,
            // What's here?, full screen
            water.onTabChange = { [head, water, map] in
                head.quickStamp = false
                head.searching = false
                head.toolsOpen = false
                head.history = false
                head.closeSettings()
                BookState.shared.close()
                DetailsState.shared.close(water: water)
                VerifyState.shared.close(water: water)
                CardState.shared.close(map: map)
                RegionCardState.shared.close(map: map)
                Passport.shared.close(instant: true)
                // (a pushed place page stays in the Map's stack, there when you come back (Settings' Tabs: Keep place);
                // on Start over it closes with the rest)
                if AppSettings.tabsReset { PlacePageState.shared.closeAll() }
                water.closeList(back: false, instant: true)
                PinRoutes.shared.close()
                PinStore.shared.selected = nil
                PinStore.shared.colourAsked = false
                PinsDockState.shared.reset()
                WhatsHere.shared.close()
                if Sideways.shared.on { Sideways.shared.leave() }
            }
            water.currentMode = { [head] in head.mode.rawValue }
            water.onModePick = { [head] m in
                guard m != head.mode.rawValue, let mode = HeadState.Mode(rawValue: m) else { return }
                // a new mode starts fresh, quick stamping off (3.1a, 4.7), as the wheel does
                head.quickStamp = false
                head.mode = mode
                Feel.notch()
            }
            water.onMapAgain = { [head] in
                // a page up goes first (the Map tab again is, as leaving the tab is)
                PlacePageState.shared.closeAll()
                // a card goes back into the water with the rest (the camera is leaving it); the sun let go (back to Earth)
                closeCard()
                map.sunPicked = false
                if head.mode == .regions { backToRegionsList() }
                // Places: back to Everywhere (no country, collection or continent left open under the world)
                if head.mode == .places { map.showPlacesMap(.everywhere) }
                UploadState.shared.close()
                head.searching = false
                head.toolsOpen = false
                head.putAway()
            }
            // the text input system set up now, not on the first search (Prewarm)
            DispatchQueue.main.async { Prewarm.textInput() }
        }
        .task {
            // (the Profile's gradient shader made ready under the loading screen, not on the tab's first frame)
            FieldView.prewarm()
            await map.load()
            // (the store would not open: said, and left said, never a map that looks as if every stamp were gone)
            if MarkStore.shared.unopened { water.standStoreShut() }
            // (Details left open when iOS ended the app: written now, as closing it would have)
            await DetailsState.keepDraft()
            // a tutorial begun at an earlier open and left before its end: again, once the map has settled
            if onboarding.done {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { Tutorial.shared.resume() }
            }
            // finds left waiting at the last review are darkened again (9.6)
            UploadState.shared.restoreWaiting(map: map)
            // the stamp's and the page's sounds made ready in the background once the map is up, not as the first card opens
            Task {
                try? await Task.sleep(for: .seconds(2))
                Sound.prepare()
            }
            // the Profile's numbers counted once your marks are read, so they are there when its tab opens
            Task {
                for _ in 0 ..< 100 where !MarkStore.shared.loaded { try? await Task.sleep(for: .milliseconds(100)) }
                await ProfileNumbers.shared.count(map: map)
                // and again once the badges' pack has come (the first count has only the first ninety: the Profile's
                // first look went 21 then 127 levels)
                for _ in 0 ..< 150 where !BadgeStore.shared.ready { try? await Task.sleep(for: .milliseconds(100)) }
                if BadgeStore.shared.ready { await ProfileNumbers.shared.count(map: map) }
            }
            // counted again after your marks change, wherever you are, so a badge earned shows then
            Task { await BadgeMoment.watch(map: map) }
            // the time zones' shapes read once in the background, so the first upload's days don't wait for them (D13)
            Task.detached(priority: .utility) { _ = ZoneShapes.shared.zone(lat: 0, lon: 0) }
            // the flags of the places you have stamped or wished, drawn ahead for the rows that show them (D14)
            if let w = map.world { Flags.prewarmRows(map.stamped.union(map.wished).map { w.places[$0].id.lowercased() }) }
            #if DEBUG
            // (launched by a link, for tests: -wyaLink wya://plan/ID)
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-wyaLink"), i + 1 < args.count, let u = URL(string: args[i + 1]) { DeepLink.waiting = u }
            #endif
            // the system ended the app in the background: everything back as it was, under the loading screen
            // (a test's launch with -wyaCold opens as a cold launch does, whatever session iOS kept)
            if DeepLink.waiting == nil { restoreSession(cold: ProcessInfo.processInfo.arguments.contains("-wyaCold")) }
            // a link that opened the app: its flight runs under the loading screen, which lifts once it has landed
            if let url = DeepLink.waiting {
                DeepLink.waiting = nil
                if await DeepLink.open(url, map: map, close: {}) { try? await Task.sleep(for: .milliseconds(850)) } else { DeepLink.missed = url }
            }
            // (the first open, if this is one: the loading screen holds as its first page until it is over)
            await Onboarding.shared.wait()
            // the map's first frame drawn under the loading screen, then the screen fades away (0.5 s, eased both ends)
            try? await Task.sleep(for: .milliseconds(80))
            #if DEBUG
            NSLog("wya launch: map ready, lifting at %.3f s", CACurrentMediaTime() - Launch.startTime)
            #endif
            // (with the Cosmos showing, the sphere goes to the Earth on the chrome's spring while the page goes, and the
            // screen is gone once the sphere has landed; without, the whole screen fades away as before)
            let landing = launch.earth != nil
            launch.lands = landing
            let settled = {
                launch.done = true
                launch.settled = true
                Task {
                    // (after the first open, if this is one)
                    await Onboarding.shared.over()
                    // the start credit once all is at rest (A1.20)
                    water.showCredit()
                    if let u = DeepLink.missed { DeepLink.missed = nil; DeepLink.say(u) }
                    // the first-time hints, once nothing has been touched for 1.2 s (A3.15)
                    Hints.shared.start(water: water, head: head)
                    // the keyboard made ready unseen, at the first still moment
                    KeysWarm.soon()
                }
            }
            withAnimation(.easeInOut(duration: landing ? 0.38 : 0.5)) { launch.reveal = 1 } completion: {
                if !landing { settled() }
            }
            if landing { withAnimation(Motion.chrome) { launch.landing = 1 } completion: { settled() } }
        }
        // MAP SETTINGS ARE THE WATER (Part 5.2): the gear out opens them in the water; the gear back closes them; a pull
        // that leaves the water below 50% closes them (A5.2)
        .onChange(of: head.settingsOpen) { _, open in
            // (the tools close first, and history and quick stamping with them: the book's)
            if open { closeCard(); WhatsHere.shared.close(); PinRoutes.shared.colouring = nil; PinDrawings.shared.colouring = nil; head.toolsOpen = false; head.history = false; head.quickStamp = false; water.openSettings() } else { water.closeSettings() }
        }
        // any control of the head closes the card first (and Details over it), keeping their changes (Part 4.2.3)
        // (What's here? goes back into its point too: its name no longer stands under the search or settings)
        .onChange(of: columnOff) { _, now in
            // (from where it stands: off the edge, in place, or part way if it was still going)
            let q = columnFlip.map { CGFloat(min(1, max(0, Date().timeIntervalSince($0) / 0.38))) } ?? 1
            let was = columnFrom + ((now ? 0 : 1) - columnFrom) * q * q * (3 - 2 * q)
            columnFrom = was
            let t = Date(); columnFlip = t
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if columnFlip == t { columnFlip = nil; columnFrom = now ? 1 : 0 } }
        }
        .onChange(of: head.searching, initial: true) { _, v in
            // (not under a page: there the field only narrows the page's own lists, and the card the page grew from
            // must still be there for the page to shrink back into; it went, and closing Austria's page after a search
            // in it left the bare map, 2 Dec walk)
            if v, !PlacePageState.shared.isOpen { closeCard(); WhatsHere.shared.close() }
            // (no blur behind search: the map stays sharp under its results, 25 Nov; no blur
            // on the search screen unless it is scrolled)
            map.lensAsked = false
        }
        // a shake undoes the store's last step (Part 3.10)
        .modifier(ShakeToUndo())
        // a continent follows the sheet (A1.16)
        // the session written as it changes; the camera 0.5 s after it last moved (19.2)
        .onChange(of: map.restVersion) { _, _ in saveSession(after: 0.5) }
        .onChange(of: water.stop) { _, _ in saveSession(after: 0) }
        .onChange(of: (water.stop == .full || water.menuShown) && !water.held, initial: true) { _, c in MapLayer.cover(c) }
        .onChange(of: map.locked) { _, _ in saveSession(after: 0) }
        .onChange(of: head.mode) { _, _ in saveSession(after: 0) }
        // (a tab asked for by the app itself: a list's place or "view on the map" to the Map, a link to Lists, Map
        // settings' All settings to the Profile; in every build, not only the test builds)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("wyaTestTab"))) { n in if let t = n.object as? Int { tab = t } }
        // Map settings' All settings: the map's settings put away, the Profile's tab, its Settings page pushed once the
        // tab has changed (the water settles at the Profile's 25% first, as the Profile's settings circle finds it)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("wyaAppSettings"))) { _ in
            head.closeSettings()
            tab = 2
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ProfileEdit.shared.open(.settings, water: water) }
        }
        // THE MODES (6.1): Regions always restarts at its selection menu, the camera flying to the world home under
        // it; leaving it, the water goes to 25%
        .onChange(of: head.mode) { old, new in modeChanged(from: old, to: new) }
        // the drawing or the card gone with Places' menu still to pick from: the water back up to it
        .onChange(of: DrawTool.shared.on || RegionCardState.shared.isOpen) { _, busy in
            if !busy, map.placesMode, !map.placesPicked, water.stop == .quarter { water.go(.half) }
        }
        .onChange(of: water.menuShown, initial: true) { _, v in head.filtersMenu = v }
        .onChange(of: map.continent) { _, _ in saveSession(after: 0.5) }
        .onChange(of: tab) { _, _ in saveSession(after: 0) }
        .onChange(of: tab, initial: true) { _, t in TabNow.value = t }
        // THE PROFILE'S WATER: at 25% with its numbers, simply there (a tab is a change of screen, nothing moves); back
        // on the Map the water is where the map left it
        .onChange(of: tab, initial: true) { was, t in
            water.tabSwitchedAt = CACurrentMediaTime()
            // (a tab button tapped with Tabs on Start over: the tab as it is when the app opens; a cut, nothing flies)
            let fresh = water.arriveFresh && was != t
            water.arriveFresh = false
            if fresh, t == 0 {
                water.onMapAgain?()
                if head.mode == .pins { map.appleHome() } else { map.goHome(animated: false) }
                mapStop = .quarter
            }
            if fresh, t == 1 {
                ListsState.shared.searching = false
                ListsState.shared.query = ""
                ListsState.shared.close()
            }
            // (the map's own stop kept when the Map tab is left, given back when it comes again)
            if was == 0, t != 0 { mapStop = water.stop }
            if t == 2 {
                water.lists = false
                if !water.profile { water.profile = true; water.jump(.quarter) }
            } else if t == 1 {
                // THE LISTS TAB: its page, the water in the capsule over it
                water.profile = false
                if !water.lists { water.lists = true; water.jump(.closed) }
            } else if water.profile || water.lists {
                water.profile = false
                water.lists = false
                // (Tabs on Keep place: the open list is there when you come back)
                if AppSettings.tabsReset { ListsState.shared.close() }
                // (a place page kept open comes back at the stop it was left at)
                water.jump(mapStop == .full && !PlacePageState.shared.isOpen ? .quarter : mapStop)
            }
        }
        // another tab leaves the review, the finds waiting (9.5; the tab changes at once, so A9.13 ends unseen)
        .onChange(of: tab) { _, t in if t != 0, water.upload { UploadState.shared.leaveReview() } }
        // (the map rests while Lists or the Profile covers it, once the tab has changed; back on the Map at once)
        .onChange(of: tab) { _, t in
            if t == 0 { MapLayer.rest(false); return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                if tab != 0 { MapLayer.rest(true) }
            }
        }
        // (a list viewed on the map is put away when you leave the Map tab)
        .onChange(of: tab) { _, t in if t != 0, map.viewing != nil { map.viewing = nil } }
        // (the tutorial's last line, the other two tabs: going to one is having got it)
        .onChange(of: tab) { _, t in if t != 0 { Tutorial.shared.did(.tabs) } }
        // (Pins: the tools close an open tool first, 8.5: the Route row goes, its route kept)
        // A PAGE OPENING (from a hold menu, the passport, a name on the map, the journey): it takes the screen, so the
        // tools (and quick stamping and history with them), settings and What's here? go first, as for a card
        .onChange(of: pageStack.isOpen) { _, open in
            if open { head.toolsOpen = false; head.closeSettings(); WhatsHere.shared.close() }
        }
        // the Stamped list rising (its caption tapped): the passport book goes back into its tool, never left open
        // squeezed to nothing under the list
        .onChange(of: water.stampedList) { _, v in if v { BookState.shared.close() } }
        .onChange(of: onboarding.done) { _, d in
            guard d else { return }
            columnSince = Date()
            // (the slide over: the clock stopped, the column at rest where it always is)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { columnSince = nil }
            // the tutorial's first line once the map has settled
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { Tutorial.shared.begin() }
        }
        // (the tools closed by a page opening over the book leave the book: Open its page from a stamp grows the page
        // out of the stamp with the passport open under it, and the passport was gone when the page closed, 10 Dec 03:07)
        .onChange(of: head.toolsOpen) { _, v in if v { closeCard(); WhatsHere.shared.close(); PinRoutes.shared.close() } else if !pageStack.isOpen { BookState.shared.close() } }
        .onChange(of: water.stop) { _, s in
            if head.settingsOpen, s == .quarter || s == .closed { head.closeSettings() }
            // the water raised over a card (no Details or Verify from it): the card goes, its changes kept, rather than
            // squeezed into what is left of the map
            if CardState.shared.isOpen, s == .half || s == .full, !DetailsState.shared.isOpen, !VerifyState.shared.isOpen {
                CardState.shared.close(map: map)
            }
            if Passport.shared.isOpen, s == .half || s == .full, !DetailsState.shared.isOpen, !VerifyState.shared.isOpen {
                Passport.shared.close()
            }
            // (a region's card the same: it stood on the 25% water and was left under the risen water, seen through it)
            if RegionCardState.shared.isOpen, s == .half || s == .full, !DetailsState.shared.isOpen, !VerifyState.shared.isOpen {
                RegionCardState.shared.close(map: map)
            }
            if DetailsState.shared.isOpen || VerifyState.shared.isOpen, water.stampedList {
                // Details or Verify opened from the list: a pull down closes them, back to the list at full (A4.21
                // reversed)
                if s != .full {
                    DetailsState.shared.close(water: water); VerifyState.shared.close(water: water); water.go(.full)
                }
            } else if water.stampedList, s != .full, !water.pageUp {
                // the list pulled down: it goes, the water stays where the pull left it (4.6.3)
                // (not under a page opened from it: the list goes down with the water and is back when the page closes)
                water.closeList(back: false)
            } else if DetailsState.shared.isOpen, s == .quarter || s == .closed {
                // Details pulled down below 50% close and keep (4.4.1)
                DetailsState.shared.close(water: water)
            } else if VerifyState.shared.isOpen, s == .quarter || s == .closed {
                // Verify pulled down: back to the card (4.5.1)
                VerifyState.shared.close(water: water)
            }
        }
    }

    /// A6.5 entering Regions' menu (Regions always restarts there), and leaving Regions for another mode: the regions
    /// go, the camera stays where it is (6.1 rule 4)
    private func modeChanged(from old: HeadState.Mode, to new: HeadState.Mode) {
        water.modeSwitchedAt = CACurrentMediaTime()
        if old != new { water.fitHalf = nil }
        // the sun picked (Streak) is the Countries world's: another map starts on its own caption
        map.sunPicked = false
        // Pins' tools are Pins' own: leaving Pins puts them away (the Pin tool waiting would drop a pin on the next tap
        // back there; a line half drawn is given up)
        if old == .pins, old != new { PinsDockState.shared.reset() }
        // (the towns' index, for a town's page and search: read as the maps that show towns come up)
        if new != .countries { TownIndex.shared.load() }
        // the wheel leaves the review, the finds waiting, and the mode changes (9.5: it never blocks the wheel)
        if water.upload { UploadState.shared.leaveReview(); UploadState.shared.close() }
        // mid-finding the wheel stops the read (leaving the review and closing do nothing then; the review would have
        // opened on Places' or Pins' map, where finds are not drawn)
        if new != .countries, UploadState.shared.phase == .finding { UploadState.shared.cancel() }
        // the Stamped list is the Countries map's: a mode change takes it at once (never two lists, one over the other)
        if old != new { water.closeList(back: false, instant: true) }
        WhatsHere.shared.close()
        // a page up goes with the old mode (the capsule's hold can change the mode under a page)
        PlacePageState.shared.closeAll()
        // 7.4: the Places map's towns come and go with the mode (Regions' towns level is left first, while Places is
        // still off, so its open country goes with it)
        if old == .regions { map.leaveRegionTowns() }
        map.pinsDrained = new == .pins && old == .places
        map.placesMode = new == .places
        map.pinsMode = new == .pins
        // (Places opens on its menu, which stands at 50%: the water is there at once, a mode change moves nothing;
        // out of the capsule it stays in the capsule)
        // (never for a sight or a town picked in the Countries map's search: its card stands on the 25% water, and the
        // water went up to the menu and back down before the card came)
        let direct = new == .places && (Self.directThing != nil || Self.directTown != nil)
        if new == .places, water.stop == .quarter, !direct { water.jump(.half) }
        if new != .pins { PinStore.shared.selected = nil; PinStore.shared.colourAsked = false; PinRoutes.shared.close() }
        // turning the wheel closes the tools, and with them history (13.4:); the journey belongs to the map it was
        // drawn on
        head.toolsOpen = false
        head.quickStamp = false
        if Sideways.shared.on { Sideways.shared.leave() }
        if head.history, old != new {
            // (the line goes at once: a mode change moves nothing, and the old map's line never draws back over the new)
            if old == .pins { PinsMapState.shared.history(false) } else { map.historyOff(instant: true) }
            // the water back from history height at once (a mode change moves nothing)
            if water.historyUp { water.historyUp = false; if water.stop == .quarter { water.jump(.quarter) } }
            head.history = false
        }
        // (a card, Details or the book over the map goes with the map it was on: Places' and Pins' maps are their own)
        if new == .places || old == .places || new == .pins || old == .pins { closeCard(instant: true) }
        if new == .regions {
            closeCard(instant: true)
            water.closeList(back: false)
            map.closeRegions(instant: true)
            map.regionsMenu = true
            // A6.14: straight into a country (a country's), never through the list or the world
            if let i = Self.directRegion {
                let row = Self.directRow, focus = Self.directFocus, card = Self.directCard
                Self.directRegion = nil; Self.directRow = nil; Self.directFocus = nil; Self.directCard = false
                openRegion(i, row: row, focus: focus, card: card)
                return
            }
            // the list and the world under it are simply there: a mode change swaps the content, it moves nothing
            water.openMenu(instant: true)
            map.goHome(animated: false)
        } else if old == .regions {
            closeCard(instant: true)
            map.regionsMenu = false
            map.closeRegions(instant: true)
            // (to Places: its menu, which stands at 50%; from the regions' list at full it was left at 25%, empty)
            water.closeMenu(to: new == .places && !direct ? .half : .quarter, instant: true)
        }
        // a hold menu's Its places: that map, once the mode is Places
        if new == .places, let pick = Self.directPlaces {
            Self.directPlaces = nil
            map.showPlacesMap(pick)
        }
        // a sight picked in the Countries map's search: shown in Places, its card on the 25% water
        if new == .places, let t = Self.directThing {
            Self.directThing = nil
            // (the thing first: Places' menu stands at 50%, and the water sent to 25% before it was picked went to 50%)
            map.showThing(file: t.file, id: t.id)
            water.go(.quarter)
        }
        // a kind of place picked in the Countries map's search: that set in Places, at 50% as Places' menu has every set
        if new == .places, let id = Self.directSet {
            Self.directSet = nil
            let parts = id.split(separator: "|").map(String.init)
            map.showPlacesSet(parts[0])
            if parts.count > 1 { map.showPlacesType(parts[1]) }
            water.go(.half)
        }
        // a town picked in the Countries map's search: shown in Places too
        if new == .places, let t = Self.directTown {
            Self.directTown = nil
            map.showTown(file: t.file, id: t.id)
            water.go(.quarter)
        }
    }
    /// A6.7 A COUNTRY PICKED FROM THE LIST: the list goes down with the water to 25% while the camera flies into the
    /// country and its regions draw in
    private func openRegion(_ i: Int, row: Int? = nil, focus: String? = nil, card: Bool = false) {
        head.searching = false
        head.toolsOpen = false
        // straight in from another mode with the water up (search at 50% or full): the region map's room is 25%'s
        if !water.regions, water.stop != .quarter { water.jump(.quarter) }
        water.closeMenu(to: .quarter)
        map.openRegions(i, row: row, focus: focus, card: card)
    }
    /// THE MAP TAB IN REGIONS: back to the list, the regions folding away, the world under it
    private func backToRegionsList() {
        closeCard()
        map.closeRegions()
        water.openMenu()
        if map.onApple { map.appleHome() } else { map.goHome() }
    }
    /// YOUR OWN PLACE TAPPED (7.8): quick add toggles its stamp; otherwise its card
    private func ownTapped() {
        guard let id = map.ownPressed, let o = OwnPlaces.shared.place(id), let w = map.world, let place = w.placeIndex[o.cc] else { return }
        guard head.quickStamp else {
            RegionCardState.shared.open(o.key, name: o.name, parents: "Your place in \(w.places[place].n)", place: place, map: map)
            return
        }
        let stamped = MarkStore.shared.state(o.key).stamped
        if stamped { Feel.lift() } else { Feel.stamp() }
        Task {
            if stamped { await MarkStore.shared.unstamp(o.key, name: o.name) }
            else { await MarkStore.shared.stamp(o.key, name: o.name, cc: o.cc, source: .quick) }
        }
    }

    /// A THING TAPPED (7.4, 7.7): quick add stamps it with its region chain and country (or unstamps it); otherwise its
    /// card from the water
    private func thingTapped() {
        // a collection's place (its map up): the card with its stop's line, or quick add
        if let c = map.markCollection, let id = map.thingPressed,
           let it = c.items.first(where: { $0.id == id }), let w = map.world {
            // (its country, when it is one country's: a sea or a range has none, and stamps no country; a place shared
            // by countries is the open country's when that is one of them: the Matterhorn in Switzerland is Switzerland's)
            let place = map.placeOpenID.flatMap { it.ccs.contains($0) ? w.placeIndex[$0] : nil } ?? w.placeIndex[it.cc]
            // (its card says the countries it is in as its row in the list does; more than three, the
            // first two and how many more; the Caspian's card said Russia alone under a row of five)
            // (one country's: its region before it, as a town's card says "Lazio, Italy", 3 Dec: Pisa's Piazza del Duomo
            // read Tuscany in the list and Italy alone on its card)
            let country = place.map { w.places[$0].n } ?? ""
            let region = it.ccs.count <= 1 && !country.isEmpty ? PlacesSheet.region(it, cc: it.cc.lowercased()) : ""
            let lands = it.ccs.count > 1 || country == it.name ? PlacesSheet.country(it, map: map)
                : region.isEmpty ? country : "\(region), \(country)"
            // (darkened while its card is up; with no card, quick add, let go after the press)
            defer { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if map.thingPressed == id, RegionCardState.shared.key != it.key { map.thingPressed = nil; map.needsFrame = true } } }
            let line = CollectionStore.line(it)
            guard head.quickStamp else {
                RegionCardState.shared.open(it.key, name: it.name, parents: line.isEmpty ? lands : line,
                                            place: place, map: map, day: it.date)
                return
            }
            guard let place else {
                let st = MarkStore.shared.state(it.key)
                if st.stamped { Feel.lift() } else { Feel.stamp() }
                Task {
                    if st.stamped { await MarkStore.shared.unstamp(it.key, name: it.name) }
                    else { await MarkStore.shared.stamp(it.key, name: it.name, source: .quick) }
                    map.needsFrame = true
                }
                return
            }
            // quick add (D7): a stop that has been is stamped with its day as a visit; one still to come is wished with
            // its day (a second tap takes either back)
            let st = MarkStore.shared.state(it.key)
            let upcoming = CollectionStore.upcoming(it.date)
            if st.stamped || (upcoming && st.wished) { Feel.lift() } else if upcoming { Feel.tap() } else { Feel.stamp() }
            Task {
                if st.stamped { await TownStamps.unstamp(it.key, name: it.name, cc: it.cc) }
                else if upcoming {
                    if st.wished { await MarkStore.shared.unwish(it.key, name: it.name) }
                    else { await MarkStore.shared.wish(it.key, name: it.name, cc: it.cc, source: .quick, when: it.date) }
                } else {
                    await TownStamps.stamp(it.key, name: it.name, cc: it.cc, source: .quick, place: place, at: it.at,
                                           day: CollectionStore.pastDay(it.date))
                }
            }
            return
        }
        // (the open country's thing, or one of the countries in view close in)
        guard let id = map.thingPressed, let (cc, t) = ThingStore.shared.thing(id),
              let w = map.world, let place = w.placeIndex[cc] else { return }
        defer { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if map.thingPressed == id { map.thingPressed = nil } } }
        guard head.quickStamp else {
            let line = t.cardLine(w.places[place].n)
            RegionCardState.shared.open(t.key, name: t.name, parents: line, place: place, map: map)
            return
        }
        let stamped = MarkStore.shared.state(t.key).stamped
        if stamped { Feel.lift() } else { Feel.stamp() }
        Task {
            if stamped { await TownStamps.unstamp(t.key, name: t.name, cc: cc) }
            else { await TownStamps.stamp(t.key, name: t.name, cc: cc, source: .quick, place: place, at: t.at) }
            UIAccessibility.post(notification: .announcement, argument: "\(t.name) \(stamped ? "unstamped" : "stamped")")
        }
    }

    /// A TOWN TAPPED (7.4): quick add stamps it with its country (or unstamps it); otherwise its card from the water
    private func townTapped() {
        guard let t = map.townPressed, let sc = map.townScenes[t.cc], t.i < sc.towns.count,
              let w = map.world, let place = w.placeIndex[t.cc] ?? w.placeIndex[t.cc.uppercased()] else { return }
        let town = sc.towns[t.i]
        guard head.quickStamp else {
            let country = w.places[place].n
            // (its region in English, as a set's place's card says it, 3 Dec)
            let region = TownIndex.shared.regionName(town.region, cc: t.cc)
            RegionCardState.shared.open(town.key, name: town.name, parents: region.isEmpty ? country : "\(region), \(country)",
                                        place: place, map: map)
            return
        }
        let stamped = MarkStore.shared.state(town.key).stamped
        if stamped { Feel.lift() } else { Feel.stamp() }
        Task {
            if stamped { await TownStamps.unstamp(town.key, name: town.name, cc: t.cc) }
            else { await TownStamps.stamp(town.key, name: town.name, cc: t.cc, source: .quick, place: place, at: sc.at[t.i]) }
            UIAccessibility.post(notification: .announcement, argument: "\(town.name) \(stamped ? "unstamped" : "stamped")")
        }
    }

    /// A REGION TAPPED (6.5): with quick stamping on it is stamped or unstamped at once; otherwise its card (6.7)
    private func regionTapped() {
        guard let sc = map.regionScene, let u = map.regionPressed, u < sc.unitIDs.count else { return }
        let key = PlaceKey(.region, sc.unitIDs[u])
        let name = RegionNames.english(map.world?.places[sc.place].id ?? "", sc.unitNames[u])
        guard head.quickStamp else {
            // the card from the water (6.7); its parents' line: the country at the first level, below it the region
            // it is in, then the country ( under Cher, as a town's card)
            let country = map.world.map { $0.places[sc.place].n } ?? ""
            guard sc.unitParents[u] != nil else {
                RegionCardState.shared.open(key, name: name, parents: country, place: sc.place, map: map)
                return
            }
            Task { @MainActor in
                let up = await RegionStamps.parents(of: u, in: sc).first?.1
                guard map.regionScene === sc, map.regionPressed == u else { return }
                // (its region in English too: under Barcelona's province)
                let cc = map.world?.places[sc.place].id ?? ""
                // a parent that already names its country stands alone
                let line = up.map { u -> String in
                    let e = RegionNames.english(cc, u)
                    return e.townFolded.hasSuffix(" " + country.townFolded) ? e : "\(e), \(country)"
                }
                RegionCardState.shared.open(key, name: name, parents: line ?? country, place: sc.place, map: map)
            }
            return
        }
        let stamped = MarkStore.shared.state(key).stamped
        if stamped { Feel.lift() } else { Feel.stamp() }
        Task {
            // stamped with every parent above it (A6.12); unstamped with the parents stamped only through it
            if stamped { await RegionStamps.unstamp(u, in: sc) }
            else { await RegionStamps.stamp(u, in: sc, source: .quick) }
            UIAccessibility.post(notification: .announcement, argument: "\(name) \(stamped ? "unstamped" : "stamped")")
        }
    }

    private var regionKey: Int { (map.regionScene?.place ?? -1) * 64 + (map.regionScene?.row ?? 0) }

    /// a country to open in Regions without the list (A6.14), set just before the wheel turns there
    @MainActor static var directRegion: Int?
    @MainActor static var directRow: Int?
    /// and the region to show there (a region found by search outside Regions)
    @MainActor static var directFocus: String?
    /// the region asked for comes with its card (found by search)
    @MainActor static var directCard = false
    /// A6.14 from anywhere: the wheel turns to Regions and the country opens; already in Regions, it opens from there
    @MainActor static func openRegionMap(_ i: Int, head: HeadState, row: Int? = nil, focus: String? = nil, map: MapController? = nil, card: Bool = false) {
        if head.mode == .regions {
            RegionsMenuModel.shared.openDirect?(i)
            if let focus, let map { map.openRegions(i, row: row, focus: focus, card: card) }
            return
        }
        directRegion = i; directRow = row; directFocus = focus; directCard = card
        head.quickStamp = false
        head.mode = .regions
        Feel.notch()
    }

    /// ITS PLACES (11.5): Places with that map current, straight from the mode change (A11.2), never through the world
    @MainActor static var directPlaces: MapController.PlacesPick?
    @MainActor static func openPlaces(_ pick: MapController.PlacesPick, head: HeadState, map: MapController) {
        if head.mode == .places { map.showPlacesMap(pick); return }
        directPlaces = pick
        head.quickStamp = false
        head.mode = .places
        Feel.notch()
    }

    /// A SIGHT FROM THE COUNTRIES MAP'S SEARCH: Places, with the sight shown, straight from the mode change
    @MainActor static var directThing: (file: String, id: String)?
    /// a kind of place picked in the Countries map's search, shown once the mode is Places
    @MainActor static var directSet: String?
    @MainActor static var directTown: (file: String, id: String)?
    @MainActor static func openTown(file: String, id: String, head: HeadState, map: MapController) {
        if head.mode == .places { map.showTown(file: file, id: id); return }
        directTown = (file, id)
        head.quickStamp = false
        head.mode = .places
        Feel.notch()
    }
    @MainActor static func openThing(file: String, id: String, head: HeadState, map: MapController) {
        if head.mode == .places { map.showThing(file: file, id: id); return }
        directThing = (file, id)
        head.quickStamp = false
        head.mode = .places
        Feel.notch()
    }

    /// a link closes everything transient as a tab change does (the AI in use stays)
    private func putAwayForLink() {
        // (a place's link, a page's, Siri's "Show ...": the Map's, so the Map comes up; a list's link goes on to Lists.
        // They acted under Lists or the Profile, unseen, 17 Dec critic)
        tab = 0
        Sideways.shared.leave(feel: false)
        closeCard()
        head.searching = false
        head.toolsOpen = false
        head.closeSettings()
        water.closeList(back: false)
    }

    /// THE MAP, turned sideways about the screen's centre (1.11): portrait size at rest, the diagonal's square while it
    /// turns (no corner ever empty), landscape size at rest sideways; the camera's centre stays the screen's centre,
    /// so a size change shows the same picture
    private var sidewaysMap: some View { sideways(MapLayer(controller: map)) }

    /// the map's frame: the screen upright, the diagonal square while it turns, landscape at rest sideways
    private var sidewaysSize: CGSize {
        let L = water.layout
        if side.square, let a = side.apple { return a.size }
        let D = (L.W * L.W + L.H * L.H).squareRoot().rounded(.up)
        return CGSize(width: side.square ? D : (side.landscape ? L.H : L.W), height: side.square ? D : (side.landscape ? L.W : L.H))
    }

    private func sideways(_ v: some View) -> some View {
        let L = water.layout
        let s = sidewaysSize
        return v
            .frame(width: s.width, height: s.height)
            // (Apple's map starts its turn no larger than it stood: AppleTurn)
            .scaleEffect(side.square ? side.apple?.scale(side.angle) ?? 1 : 1)
            .offset(y: side.square ? side.apple?.shift(side.angle) ?? 0 : 0)
            .rotationEffect(.degrees(side.angle))
            .position(x: L.W / 2, y: L.H / 2)
    }

    private struct Session: Codable {
        var tab: Int; var mode: Int; var cont: String?; var x: Double; var y: Double; var k: Double; var stop: Int; var lock: Bool
        /// Regions: the open country (its id) and its level's row (6.1.1 rule 5: a cold launch opens it again)
        var rp: String? = nil; var rr: Int? = nil
    }
    private func saveSession(after d: Double) {
        sessionWrite?.cancel()
        sessionWrite = Task { @MainActor in
            if d > 0 { try? await Task.sleep(for: .seconds(d)) }
            guard !Task.isCancelled, map.ready, !side.on else { return }
            // a stop the sheet only passes through for a moment (the upload, a list) is kept as where it rests
            var s = Session(tab: tab, mode: head.mode.rawValue, cont: map.continent, x: map.c.x, y: map.c.y, k: map.k,
                            stop: water.stop.rawValue, lock: map.locked)
            if let sc = map.regionScene, let w = map.world { s.rp = w.places[sc.place].id; s.rr = sc.row }
            if let d = try? JSONEncoder().encode(s), let t = String(data: d, encoding: .utf8) { session = t }
        }
    }
    private func restoreSession(cold: Bool = false) {
        guard !cold, !session.isEmpty, let s = try? JSONDecoder().decode(Session.self, from: Data(session.utf8)) else {
            // A COLD LAUNCH (no session kept by iOS) OPENS AT THE START SETTING: the world, or a continent framed as
            // its planet frames it
            let start = MapSettingsStore.shared.value.start
            if start != "world", map.world?.contViews[start] != nil { map.show(continent: start) }
            // (a test's launch with -wyaHalf: the water at 50%, as a session left there opens)
            if ProcessInfo.processInfo.arguments.contains("-wyaHalf"), water.stop != .half { water.jump(.half) }
            return
        }
        tab = s.tab
        // Regions with a country open: the mode opens that country at its level straight (6.1.1), not the list
        if s.mode == HeadState.Mode.regions.rawValue, let rp = s.rp, let i = map.world?.placeIndex[rp] {
            Self.directRegion = i; Self.directRow = s.rr
        }
        head.mode = HeadState.Mode(rawValue: s.mode) ?? .countries
        map.locked = s.lock
        if let c = s.cont { map.show(continent: c) } else { map.restore(c: SIMD2(s.x, s.y), k: s.k) }
        // (under the loading screen at once, so the screen lifts onto the water as it was left, its Cosmos with it)
        if let st = SheetStop(rawValue: s.stop), st != water.stop { if Launch.shared.done { water.go(st) } else { water.jump(st) } }

        #if DEBUG
        NSLog("wya session restored: tab %d mode %d continent %@ k %.2f stop %d lock %d", s.tab, s.mode, s.cont ?? "none", s.k, s.stop, s.lock ? 1 : 0)
        #endif
    }

    private func enterSideways() {
        Sideways.shared.enter(water: water, head: head, map: map) { closeCard() }
    }

    /// `instant` for a mode change: the card, its region twin and the book are simply gone a stamping card, a
    /// region's card or the book over the map the country whose card or page is up, for Siri
    private var shownCountry: CountryEntity? {
        if let i = CardState.shared.place, let w = map.world, i < w.places.count { return CountryEntity(id: w.places[i].id) }
        if PlacePageState.shared.isOpen, let k = PlacePageState.shared.key, k.kind == .country { return CountryEntity(id: k.id) }
        return nil
    }

    private var cardsUp: Bool { CardState.shared.isOpen || RegionCardState.shared.isOpen || BookState.shared.isOpen }
    /// the zoom column away while a card is actually there: from the frame the stamping card starts to grow (it waits
    /// for the water first), not from the moment it is asked for; back once it has gone
    private var columnOff: Bool {
        // (and while searching: the results' panel reached the column, its minus and reset left half under the panel
        // and nothing for the column to do until a place is picked)
        // (and full screen, by the same clock: its own slide was cancelled with the marks' animations, so the column was
        // simply there again on top of the turned marks, two of everything for five frames, 24 Dec)
        CardState.shared.shown || RegionCardState.shared.shown || head.searching || side.chromeOut
    }

    private func closeCard(instant: Bool = false) {
        BookState.shared.close(instant: instant)
        DetailsState.shared.close(water: water)
        VerifyState.shared.close(water: water)
        CardState.shared.close(map: map, instant: instant)
        RegionCardState.shared.close(map: map, instant: instant)
        Passport.shared.close(instant: instant)
    }

    /// A COUNTRY'S HOLD MENU (11.5): Stamp or Unstamp, Wishlist or Remove from Wishlist, Lived here | Details, Verify | Open its page,
    /// Open its region map, Its places | Show in passport, Share. Rows that can't be used now are unavailable (Apple
    /// greys them in place). With a card, the book, Details or Verify up, or Map settings open, the hold only closes them
    /// (one press, one job; MapController.touchClosedAt). Add to a list and Add to a plan wait for Lists (20).
    /// the disputes that are whole places (Taiwan, Kosovo, Abkhazia, Western Sahara ...): the place's id -> the dispute's
    @MainActor static let placeDisputes: [String: String] = {
        struct D: Decodable { let id: String; let entity: String? }
        struct F: Decodable { let list: [D] }
        guard let u = Bundle.main.url(forResource: "disputes", withExtension: "json"), let d = try? Data(contentsOf: u),
              let f = try? JSONDecoder().decode(F.self, from: d) else { return [:] }
        var out: [String: String] = [:]
        for x in f.list { if let e = x.entity, out[e] == nil { out[e] = x.id } }
        return out
    }()

    /// Asked as the press starts, so it changes nothing itself (the press's own touch does the closing, onTouch).
    /// Sideways (1.11), with search open, or on the press that closed search: no menu.
    /// `fromSearch`: a search result's row held (11.5: a result's menu is the menu of what it is): always the country's
    /// own rows (no town, region or review under a point), open search no reason for none, and nothing pressed
    @MainActor static func countryMenu(_ i: Int, at p: CGPoint, map: MapController, water: Water, head: HeadState,
                                       fromSearch: Bool = false) -> UIMenu? {
        guard let w = map.world, i >= 0, i < w.places.count else { return nil }
        let now = CACurrentMediaTime()
        if !fromSearch, Sideways.shared.on || head.searching || now - head.mapClosedSearchAt < 0.6 || now - map.touchClosedAt < 0.6 { return nil }
        // PLACES with a country open (11.5's Places menu): a town held is that town's own menu, never its country's;
        // your own place its menu; empty land of the open country the land's menu Places close in with no country
        // open: a town or thing of the countries in view held is its own menu
        if !fromSearch, map.placesMode, map.placeOpen == nil, !map.nearbyTowns.isEmpty {
            if let t = map.thingHit(at: p), let cc = ThingStore.shared.thing(t.id)?.cc, let pi = w.placeIndex[cc] {
                map.townPressed = nil; map.thingPressed = t.id
                return thingMenu(t, cc: cc, place: pi, map: map, water: water)
            }
            if let t = map.townHit(at: p), let sc = map.townScenes[t.cc], t.i < sc.towns.count, let pi = w.placeIndex[t.cc] {
                map.townPressed = t
                return townMenu(sc.towns[t.i], cc: t.cc, place: pi, at: p, map: map, water: water, head: head)
            }
        }
        if !fromSearch, map.placesMode || map.regionTowns, let open = map.placeOpen {
            // your own place held: its own menu (its mark sits over the things and towns)
            if map.placesMode, let id = map.ownHit(at: p), let o = OwnPlaces.shared.place(id) {
                map.ownPressed = id; map.townPressed = nil; map.thingPressed = nil
                return ownMenu(o, place: open, map: map, water: water)
            }
            // a thing held: its own menu (its marks sit over the towns)
            if map.placesMode, let t = map.thingHit(at: p), let cc = map.placeOpenID {
                map.townPressed = nil
                map.thingPressed = t.id
                return thingMenu(t, cc: cc, place: open, map: map, water: water)
            }
            if let t = map.townHit(at: p), let sc = map.townScenes[t.cc], t.i < sc.towns.count {
                map.townPressed = t
                return townMenu(sc.towns[t.i], cc: t.cc, place: open, at: p, map: map, water: water, head: head)
            }
            map.townPressed = nil
            // the open country's own land: its menu; another country keeps its own menu
            if i == open, map.placesMode { return landMenu(at: p, place: open, map: map, water: water) }
            if i == open { return nil }
        }
        // the region map: the region's own menu (11.5's Regions menu)
        if !fromSearch, let sc = map.regionScene {
            guard let u = map.regionUnit(at: p), u < sc.unitIDs.count else { return nil }
            map.regionPressed = u
            return regionMenu(u, in: sc, at: p, map: map, water: water, head: head)
        }
        // still up (the press's touch may not have reached the map yet): this press only closes it
        if CardState.shared.isOpen || DetailsState.shared.isOpen || VerifyState.shared.isOpen
            || head.settingsOpen { return nil }
        // THE REVIEW (9.5): a found country's menu is Keep or Drop · Its dates · Show in the list; other places none
        if water.upload, !fromSearch {
            let u = UploadState.shared
            guard u.reviewing(i), let row = u.rows.first(where: { $0.place == i }) else { return nil }
            let keep = UIAction(title: row.dropped ? "Keep" : "Drop", attributes: row.dropped ? [] : .destructive) { _ in
                _ = u.tap(i)
            }
            let dates = UIAction(title: "Trip dates", attributes: row.trips.isEmpty ? .disabled : []) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { u.showInList(row.id) }
            }
            let list = UIAction(title: "Show in the list") { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { u.scrollToRow(row.id) }
            }
            return UIMenu(title: row.name, children: [UIMenu(options: .displayInline, children: [keep]),
                                                      UIMenu(options: .displayInline, children: [dates, list])])
        }
        let pl = w.places[i]
        let key = PlaceKey.country(pl.id)
        let st = MarkStore.shared.state(key)
        // anything that moves a big thing starts once Apple's menu has closed
        let after = { (f: @escaping @MainActor () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f) }
        let stamp = UIAction(title: st.stamped ? "Unstamp" : "Stamp", attributes: st.stamped ? .destructive : []) { _ in
            quickStamp(i, map: map)
        }
        let wish = UIAction(title: st.wished ? "Remove from Wishlist" : "Wishlist", attributes: st.stamped ? .disabled : []) { _ in
            Feel.tap()
            Task {
                if st.wished { await MarkStore.shared.unwish(key, name: pl.n) } else { await MarkStore.shared.wish(key, name: pl.n) }
            }
        }
        // LIVED HERE: the card from the place, then Details with Lived on (4.2, 4.4); stamped first when it is not
        let lived = UIAction(title: "Lived here") { _ in
            Task {
                if !st.stamped { Feel.stamp(); await MarkStore.shared.stamp(key, name: pl.n) }
                after {
                    Passport.shared.touch(i, map: map, water: water)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        DetailsState.shared.open(key, name: pl.n, water: water, lived: true)
                    }
                }
            }
        }
        let details = UIAction(title: "Details", attributes: st.stamped || st.wished ? [] : .disabled) { _ in
            after {
                Passport.shared.touch(i, map: map, water: water)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    DetailsState.shared.open(key, name: pl.n, water: water)
                }
            }
        }
        let verify = UIAction(title: "Verify", attributes: st.stamped ? [] : .disabled) { _ in
            after {
                Passport.shared.touch(i, map: map, water: water)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    VerifyState.shared.open(key, name: pl.n, place: i, water: water)
                }
            }
        }
        // OPEN ITS PAGE (11.5, Part 16): the page grows from the country's box on screen (A16.1)
        let page = UIAction(title: "Open page") { _ in
            after { PlacePageState.shared.open(key, name: pl.n, country: pl.id, from: map.screenRect(of: i)) }
        }
        // OPEN ITS REGION MAP (11.5, A6.14): unavailable where the place has no regions
        let regionMap = UIAction(title: "Open region map",
                                 attributes: RegionCatalog.shared.first(pl.id.lowercased()) == nil ? .disabled : []) { _ in
            after { Self.openRegionMap(i, head: head) }
        }
        // ITS PLACES: Places with this country's map current (A11.2, 7.2)
        let places = UIAction(title: "Places in " + pl.n) { _ in after { Self.openPlaces(.country(i), head: head, map: map) } }
        let passport = UIAction(title: "Show in passport", attributes: st.stamped ? [] : .disabled) { _ in
            after { BookState.shared.open(showing: pl.id) }
        }
        let share = UIAction(title: "Share") { _ in
            after {
                // its name and an Apple Maps link, which opens for anyone (11.7)
                var items: [Any] = [pl.n]
                if let u = PlaceShare.url(name: pl.n, key: .country(pl.id), cc: "") { items.append(u) }
                let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
                let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                var top = root
                while let next = top?.presentedViewController { top = next }
                top?.present(vc, animated: true)
            }
        }
        var sections: [UIMenuElement] = []
        // a waiting find (9.6, outside a review): its review first
        if UploadState.shared.waits(i) {
            sections.append(UIMenu(options: .displayInline, children: [UIAction(title: "Open the review") { _ in
                after { UploadState.shared.openReview(water: water, map: map) }
            }]))
        }
        sections += [
            UIMenu(options: .displayInline, children: [stamp, wish, lived]),
            UIMenu(options: .displayInline, children: [details, verify]),
            UIMenu(options: .displayInline, children: [page, regionMap, places]),
            UIMenu(options: .displayInline, children: [passport, ListsState.menu(name: pl.n, cc: pl.id), share]),
        ]
        // A DISPUTED PIECE (Crimea, the Kashmir pieces) or a disputed place (Taiwan, Kosovo): Whose borders here? opens Map settings at 50% on the Disputes
        // page at that piece's row; the map does not fly
        if let piece = map.piece(at: p) ?? Self.placeDisputes[pl.id] {
            sections.append(UIMenu(options: .displayInline, children: [UIAction(title: "Whose borders here?") { _ in
                after {
                    head.openSettings()
                    let nav = SettingsNav.shared
                    nav.path = ["disputes"]; nav.openDispute = piece; nav.show = "dispute:" + piece
                }
            }]))
        }
        return UIMenu(title: pl.n, children: sections)
    }

    /// A TOWN'S HOLD MENU (11.5, Places mode): Apple's menu with the town's own name, every row about the town: Stamp
    /// or Unstamp, Wish or Unwish | Details, Verify (its card, then that sheet) | Open its page, Directions (Apple
    /// Maps), Drop a pin here | Share, Report a wrong place. Add to a list and Add to a plan wait for Lists (20);
    /// they are left out rather than shown dead.
    @MainActor static func townMenu(_ town: Town, cc: String, place: Int, at p: CGPoint, map: MapController, water: Water,
                                    head: HeadState) -> UIMenu {
        let key = town.key
        let st = MarkStore.shared.state(key)
        let after = { (f: @escaping @MainActor () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f) }
        let country = map.world.map { $0.places[place].n } ?? ""
        let region = TownIndex.shared.regionName(town.region, cc: cc)
        let parents = region.isEmpty ? country : "\(region), \(country)"
        let stamp = UIAction(title: st.stamped ? "Unstamp" : "Stamp", attributes: st.stamped ? .destructive : []) { _ in
            if st.stamped { Feel.lift() } else { Feel.stamp() }
            Task {
                if st.stamped { await TownStamps.unstamp(key, name: town.name, cc: cc) }
                else {
                    await TownStamps.stamp(key, name: town.name, cc: cc, source: .hand, place: place,
                                           at: EqualEarth.project(lon: town.lon, lat: town.lat))
                }
            }
        }
        let wish = UIAction(title: st.wished ? "Remove from Wishlist" : "Wishlist", attributes: st.stamped ? .disabled : []) { _ in
            Feel.tap()
            Task {
                if st.wished { await MarkStore.shared.unwish(key, name: town.name) }
                else { await MarkStore.shared.wish(key, name: town.name, cc: cc) }
            }
        }
        let details = UIAction(title: "Details", attributes: st.stamped || st.wished ? [] : .disabled) { _ in
            after {
                RegionCardState.shared.open(key, name: town.name, parents: parents, place: place, map: map)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { DetailsState.shared.open(key, name: town.name, water: water) }
            }
        }
        let verify = UIAction(title: "Verify", attributes: st.stamped ? [] : .disabled) { _ in
            after {
                RegionCardState.shared.open(key, name: town.name, parents: parents, place: place, map: map)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    VerifyState.shared.open(key, name: town.name, place: place, water: water)
                }
            }
        }
        // OPEN ITS PAGE (16): the town's own page, growing from its shape on screen (A16.1)
        let page = UIAction(title: "Open page") { _ in
            let from = map.townScenes[cc].flatMap { s in s.index[key.id].map { map.screenRect(s.box($0)) } } ?? map.screenRect(of: place)
            after { PlacePageState.shared.open(key, name: town.name, what: "Town in \(parents)", country: cc, from: from) }
        }
        let directions = UIAction(title: "Directions") { _ in
            let item = MKMapItem(location: CLLocation(latitude: town.lat, longitude: town.lon), address: nil)
            item.name = town.name
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
        }
        // DROP A PIN HERE: a pin at the town's point, named after it (seen when Pins is opened)
        let pin = UIAction(title: "Drop a pin here") { _ in
            Feel.tick()
            PinStore.shared.drop(at: CLLocationCoordinate2D(latitude: town.lat, longitude: town.lon), named: town.name,
                                 country: (cc, country))
        }
        // REPORT A WRONG PLACE: its page, then the page's report already knowing the place (16.6)
        let report = UIAction(title: "Report a wrong place") { _ in
            let from = map.townScenes[cc].flatMap { s in s.index[key.id].map { map.screenRect(s.box($0)) } } ?? map.screenRect(of: place)
            after { PlacePageState.shared.openReporting(key, name: town.name, what: "Town in \(parents)", country: cc, from: from) }
        }
        let share = UIAction(title: "Share") { _ in
            after {
                let vc = UIActivityViewController(activityItems: PlaceShare.items("\(town.name), \(country)"), applicationActivities: nil)
                let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                var top = root
                while let n = top?.presentedViewController { top = n }
                top?.present(vc, animated: true)
            }
        }
        return UIMenu(title: town.name, children: [
            UIMenu(options: .displayInline, children: [stamp, wish]),
            UIMenu(options: .displayInline, children: [details, verify]),
            UIMenu(options: .displayInline, children: [page, directions, pin]),
            UIMenu(options: .displayInline, children: [ListsState.menu(name: town.name, cc: cc), share, report]),
        ])
    }

    /// YOUR OWN PLACE'S HOLD MENU (11.5): Kind (the twelve, inline; its own unavailable, as every menu's current
    /// row) | Rename, Draw its shape or Redraw | Share | Delete (at once, the undo drop). Open its page (a page for your
    /// own place, 16) and Add to a list or a plan (20) wait for their parts.
    @MainActor static func ownMenu(_ o: OwnPlaces.Place, place: Int, map: MapController, water: Water) -> UIMenu {
        let after = { (f: @escaping @MainActor () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f) }
        // ITS SHAPE: a point place drawn round; a drawn one drawn again: the draw tool from nothing, the new outline
        // kept on Done, the old one back with Cancel or the undo drop
        let shape = UIAction(title: o.ring == nil ? "Draw its shape" : "Redraw") { _ in after { redrawOwn(o, map: map, water: water) } }
        // RENAME: Apple's own small sheet with the name in a field; one undo step
        let rename = UIAction(title: "Rename") { _ in
            after {
                let a = UIAlertController(title: "Rename", message: nil, preferredStyle: .alert)
                a.addTextField { f in f.text = o.name; f.clearButtonMode = .whileEditing; f.autocapitalizationType = .words }
                a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                a.addAction(UIAlertAction(title: "Rename", style: .default) { _ in
                    let new = (a.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !new.isEmpty, new != o.name else { return }
                    OwnPlaces.shared.rename(o.id, to: new)
                    map.needsFrame = true
                    MarkStore.shared.did("Renamed \(new)", back: { OwnPlaces.shared.rename(o.id, to: o.name); map.needsFrame = true },
                                        forth: { OwnPlaces.shared.rename(o.id, to: new); map.needsFrame = true })
                })
                var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                while let n = top?.presentedViewController { top = n }
                top?.present(a, animated: true)
            }
        }
        let country = map.world.map { $0.places[place].n } ?? ""
        let kinds = OwnPlaces.kinds.map { k in
            UIAction(title: k.prefix(1).uppercased() + k.dropFirst(), attributes: k == o.kind ? .disabled : []) { _ in
                Feel.tap()
                OwnPlaces.shared.setKind(o.id, k)
            }
        }
        let share = UIAction(title: "Share") { _ in
            after {
                var items: [Any] = ["\(o.name), \(country)"]
                if let u = URL(string: "https://maps.apple.com/?ll=\(o.lat),\(o.lon)") { items.append(u) }
                let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
                var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                while let n = top?.presentedViewController { top = n }
                top?.present(vc, animated: true)
            }
        }
        let delete = UIAction(title: "Delete", attributes: .destructive) { _ in
            after {
                Feel.lift()
                let k = OwnPlaces.shared.all.firstIndex { $0.id == o.id } ?? 0
                OwnPlaces.shared.remove(o.id)
                map.needsFrame = true
                MarkStore.shared.did("\(o.name) deleted", made: false, back: { OwnPlaces.shared.restore(o, at: k); map.needsFrame = true },
                                    forth: { OwnPlaces.shared.remove(o.id); map.needsFrame = true })
            }
        }
        return UIMenu(title: o.name, children: [
            UIMenu(title: "Kind", children: kinds),
            UIMenu(options: .displayInline, children: [rename, shape]),
            UIMenu(options: .displayInline, children: [share]),
            UIMenu(options: .displayInline, children: [delete]),
        ])
    }

    /// A PLACE OF YOUR OWN DRAWN (AGAIN): the draw tool from nothing; Done keeps the new outline (its point moves to the
    /// outline's middle), Cancel leaves the old; one undo step
    @MainActor static func redrawOwn(_ o: OwnPlaces.Place, map: MapController, water: Water) {
        DispatchQueue.main.async { if water.stop != .quarter { water.go(.quarter) } }
        DrawTool.shared.start(.shape,
            toGeo: { s in let ll = EqualEarth.unproject(map.mapPoint(s)); return DrawTool.Geo(lat: ll.lat, lon: ll.lon) },
            toScreen: { g in let m = EqualEarth.project(lon: g.lon, lat: g.lat); return map.screenPoint(SIMD2(Double(m.x), Double(m.y))) },
            finish: { _, ring in
                let before = OwnPlaces.shared.place(o.id)?.ring
                let after = ring.map { [$0.lat, $0.lon] }
                OwnPlaces.shared.setRing(o.id, after)
                map.needsFrame = true
                MarkStore.shared.did("\(o.name) redrawn", back: { OwnPlaces.shared.setRing(o.id, before); map.needsFrame = true },
                                    forth: { OwnPlaces.shared.setRing(o.id, after); map.needsFrame = true })
            })
    }

    /// YOUR OWN PLACE, DRAWN: the draw tool on the Places map, its first corner at `p`; the place is made when the shape
    /// is done (unstamped, its card at once, 7.8); Cancel leaves nothing
    @MainActor static func startOwnPlace(at p: CGPoint, place: Int, country: String, map: MapController, water: Water, stamp: Bool = false) {
        let tool = DrawTool.shared
        // (the water down to a quarter: the map is where the drawing is, and the bar sits where the caption does;
        // Places' menu lets it while drawing)
        DispatchQueue.main.async { if water.stop != .quarter { water.go(.quarter) } }
        tool.start(.shape,
                   toGeo: { s in let ll = EqualEarth.unproject(map.mapPoint(s)); return DrawTool.Geo(lat: ll.lat, lon: ll.lon) },
                   toScreen: { g in let m = EqualEarth.project(lon: g.lon, lat: g.lat); return map.screenPoint(SIMD2(Double(m.x), Double(m.y))) },
                   finish: { _, ring in
                       guard let o = map.makeOwnPlace(at: p, stamp: stamp, ring: ring) else { return }
                       map.needsFrame = true
                       if !stamp { RegionCardState.shared.open(o.key, name: o.name, parents: "Your place in \(country)", place: place, map: map) }
                   })
        // the first corner where the finger held
        tool.touchBegan(p); tool.touchEnded(p)
    }

    /// THE OPEN COUNTRY'S EMPTY LAND HELD (11.5's empty-land menu): Add a place here (your own place made there,
    /// unstamped, its card at once, 7.8) · What's here? (the nearest three names, A11.4) · Copy coordinates
    @MainActor static func landMenu(at p: CGPoint, place: Int, map: MapController, water: Water) -> UIMenu {
        let ll = EqualEarth.unproject(map.mapPoint(p))
        let country = map.world.map { $0.places[place].n } ?? ""
        // (a place is a shape you draw round it, never a dropped point: the draw tool starts, its first corner where the
        // finger held; Done or closing the shape makes the place, its card at once)
        let add = UIAction(title: "Add a place here") { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { startOwnPlace(at: p, place: place, country: country, map: map, water: water) }
        }
        let held = map.mapPoint(p), reach = map.mapPoint(CGPoint(x: p.x, y: p.y + 44))
        let here = UIAction(title: "What’s here?") { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { WhatsHere.shared.show(held: held, reach: reach, map: map) }
        }
        let copy = UIAction(title: "Copy coordinates") { _ in
            UIPasteboard.general.string = String(format: "%.4f, %.4f", ll.lat, ll.lon)
        }
        // (named for the country, as every other hold menu is for its place)
        return UIMenu(title: map.world.map { $0.places[place].n } ?? "", children: [add, here, copy])
    }

    /// A THING'S HOLD MENU (11.5's town or thing menu): Stamp or Unstamp, Wishlist or Remove from Wishlist | Details, Verify | Open its
    /// page, Directions, Drop a pin here | Share, Report a wrong place
    @MainActor static func thingMenu(_ t: ThingStore.Thing, cc: String, place: Int, map: MapController, water: Water) -> UIMenu {
        let key = t.key
        let st = MarkStore.shared.state(key)
        let after = { (f: @escaping @MainActor () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f) }
        let country = map.world.map { $0.places[place].n } ?? ""
        let line = t.cardLine(country)
        let ll = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
        let stamp = UIAction(title: st.stamped ? "Unstamp" : "Stamp", attributes: st.stamped ? .destructive : []) { _ in
            if st.stamped { Feel.lift() } else { Feel.stamp() }
            Task {
                if st.stamped { await TownStamps.unstamp(key, name: t.name, cc: cc) }
                else { await TownStamps.stamp(key, name: t.name, cc: cc, source: .hand, place: place, at: t.at) }
            }
        }
        let wish = UIAction(title: st.wished ? "Remove from Wishlist" : "Wishlist", attributes: st.stamped ? .disabled : []) { _ in
            Feel.tap()
            Task {
                if st.wished { await MarkStore.shared.unwish(key, name: t.name) }
                else { await MarkStore.shared.wish(key, name: t.name, cc: cc) }
            }
        }
        let details = UIAction(title: "Details", attributes: st.stamped || st.wished ? [] : .disabled) { _ in
            after {
                RegionCardState.shared.open(key, name: t.name, parents: line, place: place, map: map)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { DetailsState.shared.open(key, name: t.name, water: water) }
            }
        }
        let verify = UIAction(title: "Verify", attributes: st.stamped ? [] : .disabled) { _ in
            after {
                RegionCardState.shared.open(key, name: t.name, parents: line, place: place, map: map)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { VerifyState.shared.open(key, name: t.name, place: place, water: water) }
            }
        }
        // OPEN ITS PAGE (16): the thing's own page, growing from its mark (A16.1)
        let page = UIAction(title: "Open page") { _ in
            let from = map.thingFrames[t.id].map { CGRect(x: $0.minX, y: $0.midY - 22, width: 44, height: 44) } ?? map.screenRect(of: place)
            after { PlacePageState.shared.open(key, name: t.name, what: line, country: cc, from: from) }
        }
        let directions = UIAction(title: "Directions") { _ in
            let item = MKMapItem(location: CLLocation(latitude: ll.lat, longitude: ll.lon), address: nil)
            item.name = t.name
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
        }
        let pin = UIAction(title: "Drop a pin here") { _ in
            Feel.tick()
            PinStore.shared.drop(at: CLLocationCoordinate2D(latitude: ll.lat, longitude: ll.lon), named: t.name, country: (cc, country))
        }
        let report = UIAction(title: "Report a wrong place") { _ in
            let from = map.thingFrames[t.id].map { CGRect(x: $0.minX, y: $0.midY - 22, width: 44, height: 44) } ?? map.screenRect(of: place)
            after { PlacePageState.shared.openReporting(key, name: t.name, what: line, country: cc, from: from) }
        }
        let share = UIAction(title: "Share") { _ in
            after {
                let vc = UIActivityViewController(activityItems: PlaceShare.items("\(t.name), \(country)"), applicationActivities: nil)
                let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                var top = root
                while let n = top?.presentedViewController { top = n }
                top?.present(vc, animated: true)
            }
        }
        return UIMenu(title: t.name, children: [
            UIMenu(options: .displayInline, children: [stamp, wish]),
            UIMenu(options: .displayInline, children: [details, verify]),
            UIMenu(options: .displayInline, children: [page, directions, pin]),
            UIMenu(options: .displayInline, children: [ListsState.menu(name: t.name, cc: cc), share, report]),
        ])
    }

    /// A REGION'S HOLD MENU (11.5, Regions mode): Stamp or Unstamp, Wish or Unwish, Lived here | Details, Verify | Go
    /// one level down, Its places | Open its page, Share. Stamping stamps its parents too (A6.12). Details and
    /// Verify: the region card rises, then that sheet (6.7). Add to a list and Add to a plan wait for Lists (20). a
    /// region's card with its parents' line as a tap gives it ( under Cher; the country alone at the first level),
    /// then `then` (the menu's Details, Verify, Lived here)
    @MainActor static func openRegionCard(_ u: Int, in sc: RegionScene, key: PlaceKey, name: String, country: String,
                                          map: MapController, then: (() -> Void)? = nil) {
        guard sc.unitParents[u] != nil else {
            RegionCardState.shared.open(key, name: name, parents: country, place: sc.place, map: map)
            then?()
            return
        }
        Task { @MainActor in
            let up = await RegionStamps.parents(of: u, in: sc).first?.1
            guard map.regionScene === sc else { return }
            RegionCardState.shared.open(key, name: name, parents: up.map { "\($0), \(country)" } ?? country, place: sc.place, map: map)
            then?()
        }
    }

    @MainActor static func regionMenu(_ u: Int, in sc: RegionScene, at p: CGPoint, map: MapController, water: Water,
                                      head: HeadState) -> UIMenu {
        let key = PlaceKey(.region, sc.unitIDs[u])
        let name = RegionNames.english(map.world?.places[sc.place].id ?? "", sc.unitNames[u])
        let st = MarkStore.shared.state(key)
        let after = { (f: @escaping @MainActor () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f) }
        let country = map.world.map { $0.places[sc.place].n } ?? ""
        let stamp = UIAction(title: st.stamped ? "Unstamp" : "Stamp", attributes: st.stamped ? .destructive : []) { _ in
            if st.stamped { Feel.lift() } else { Feel.stamp() }
            Task {
                if st.stamped { await RegionStamps.unstamp(u, in: sc) }
                else { await RegionStamps.stamp(u, in: sc, source: .hand) }
            }
        }
        let wish = UIAction(title: st.wished ? "Remove from Wishlist" : "Wishlist", attributes: st.stamped ? .disabled : []) { _ in
            Feel.tap()
            Task {
                if st.wished { await MarkStore.shared.unwish(key, name: name) }
                else { await MarkStore.shared.wish(key, name: name, cc: sc.id, level: sc.row) }
            }
        }
        let lived = UIAction(title: "Lived here") { _ in
            Task {
                if !st.stamped { Feel.stamp(); await RegionStamps.stamp(u, in: sc, source: .hand) }
                after {
                    openRegionCard(u, in: sc, key: key, name: name, country: country, map: map) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            DetailsState.shared.open(key, name: name, water: water, lived: true)
                        }
                    }
                }
            }
        }
        let details = UIAction(title: "Details", attributes: st.stamped || st.wished ? [] : .disabled) { _ in
            after {
                openRegionCard(u, in: sc, key: key, name: name, country: country, map: map) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { DetailsState.shared.open(key, name: name, water: water) }
                }
            }
        }
        let verify = UIAction(title: "Verify", attributes: st.stamped ? [] : .disabled) { _ in
            after {
                openRegionCard(u, in: sc, key: key, name: name, country: country, map: map) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        VerifyState.shared.open(key, name: name, place: sc.place, water: water)
                    }
                }
            }
        }
        // the next finer level in use, if there is one
        let used = RegionCatalog.shared.used(sc.id).map(\.row)
        let next = used.firstIndex(of: sc.row).flatMap { $0 + 1 < used.count ? used[$0 + 1] : nil }
        let down = UIAction(title: "Go one level down", attributes: next == nil ? .disabled : []) { _ in
            if let next { after { map.openRegions(sc.place, row: next) } }
        }
        // ITS PLACES: Places has no map of one region yet, so its country's (the region's own map waits for 7.2's areas)
        let places = UIAction(title: "Places in " + (map.world?.places[sc.place].n ?? "its country")) { _ in after { Self.openPlaces(.country(sc.place), head: head, map: map) } }
        // OPEN ITS PAGE (16): the region's own page, growing from its shape on screen
        let page = UIAction(title: "Open page") { _ in
            let from = sc.box(of: u).map { map.screenRect($0) } ?? map.screenRect(of: sc.place)
            let word = RegionCatalog.shared.used(sc.id).first { $0.row == sc.row }.map { RegionsMenuModel.word($0.level.one) } ?? "region"
            let code = RegionCatalog.shared.file(sc.id, row: sc.row)?.units.first { $0.id == key.id }?.code
            after {
                PlacePageState.shared.open(key, name: name, what: "\(word.prefix(1).uppercased() + word.dropFirst()) of \(country)",
                                           country: sc.id, code: code, from: from)
            }
        }
        let share = UIAction(title: "Share") { _ in
            after {
                let vc = UIActivityViewController(activityItems: PlaceShare.items("\(name), \(country)"), applicationActivities: nil)
                let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                var top = root
                while let n = top?.presentedViewController { top = n }
                top?.present(vc, animated: true)
            }
        }
        return UIMenu(title: name, children: [
            UIMenu(options: .displayInline, children: [stamp, wish, lived]),
            UIMenu(options: .displayInline, children: [details, verify]),
            UIMenu(options: .displayInline, children: [down, places]),
            UIMenu(options: .displayInline, children: [page, share]),
        ])
    }

    /// QUICK STAMPING (Part 4.7): a tap toggles the place's stamp at once (a wished place becomes stamped in one
    /// write); the colour changes in one frame as every colour does; stamp or lift haptic (no sound); the undo drop
    /// rises each time (one tap, one undo step); VoiceOver says what happened. The record's source is `quick`.
    @MainActor static func quickStamp(_ i: Int, map: MapController) {
        guard let w = map.world, i >= 0, i < w.places.count else { return }
        let p = w.places[i]
        let key = PlaceKey.country(p.id)
        let stamped = MarkStore.shared.state(key).stamped
        if stamped { Feel.lift() } else { Feel.stamp() }
        Task {
            if stamped { await MarkStore.shared.unstamp(key, name: p.n) }
            else { await MarkStore.shared.stamp(key, name: p.n, source: .quick) }
            UIAccessibility.post(notification: .announcement, argument: "\(p.n) \(stamped ? "unstamped" : "stamped")")
        }
    }
}

/// Hands the water's top to the map as the sheet moves (MapController.sheetMoved: a continent follows it). Its own view
/// so the per-frame read re-evaluates this body only.
private struct SheetWatch: View {
    let water: Water
    let map: MapController
    var body: some View {
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false)
            // (from the start: until the water first moved the map took its top for 0, and a continent picked then was
            // framed for the wrong room and jumped into place later)
            .onChange(of: water.form().top, initial: true) { _, t in if !Sideways.shared.on { map.sheetMoved(top: t, goal: water.goalTop) } }
    }
}


/// DEPTH OF FOCUS ON APPLE'S MAP: what ours does through its lens (a country's card, the passport in front: the map
/// behind goes softly out of focus), Apple's map does as a whole, its names and coasts going soft behind what is in
/// front, eased in and out with the card
struct AppleLens: ViewModifier {
    let searching: Bool
    func body(content: Content) -> some View {
        // (never behind a badge just earned, nor behind search; taken out 25 Nov)
        let on = !MapRenderer.lensOff && CardState.shared.shown
        content
            .blur(radius: on ? 7 : 0, opaque: true)
            .animation(.smooth(duration: 0.45), value: on)
    }
}
