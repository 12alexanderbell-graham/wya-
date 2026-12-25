import SwiftUI

/// THE ZOOM COLUMN: plus, minus, reset, lock, full screen; five black glyphs on one glass capsule, 16 from the edge on the
/// plus's own line. It stays centred in the open map between the head and the water, and rides the water's own spring
/// as the sheet moves.
struct ZoomColumn: View {
    let map: MapController
    let water: Water
    let head: HeadState
    /// the sideways mark's action (1.11)
    var sideways: () -> Void = {}
    /// slid off the right edge (a card, the book, Regions' menu, sideways): not there for VoiceOver either
    var away = false
    @State private var lockIn = false

    var body: some View {
        let f = water.form()
        let L = water.layout
        let W = L.W
        let minTop = L.headBottom + 8
        // past half the column stays at its height and the rising sheet takes its buttons one by one from the bottom:
        // each slides off the right edge, at its own size, as the edge comes from 60 to 10 pt below its centre, and
        // is fully past the screen's edge before the glass reaches it. Nothing shrinks to nothing. It follows the
        // finger, so it reverses exactly. centred in the room for the sheet's top, or its 50% top above that
        // (Layout.room)
        let room = L.room(sheetTop: max(f.top, L.top(.half)))
        let centre = (room.lowerBound + room.upperBound) / 2
        let top = max(minTop, centre - 110)
        // (each mark by what lies under it: over Apple's photo the capsule can stand half on a stamped country's lime)
        let marks = (0 ..< 5).map { CGPoint(x: W - L.side - 22, y: top + 22 + 44 * CGFloat($0)) }
        let inkOf = { (i: Int) -> Color in
            map.chromeNight(f.page, water, .at(marks[i], with: marks)) ? Palette.white : Palette.ink
        }
        /// how far a button has slid right (0 at rest, 60 pt fully past the edge): straight with the edge's distance
        let slide = { (i: Int) -> CGFloat in
            let y = top + 22 + 44 * CGFloat(i)
            return 60 * (1 - Flow.clamp01((f.top - y - 10) / 50))
        }
        // ON GLASS (10 Dec): each mark on the head's own glass circle, the five in one container so at rest they run
        // together into one capsule, the way the search and the menu sit on glass; a mark the sheet takes slides off as
        // its own drop. Black on bare map went under on the night and on Apple's dark map
        // (one capsule behind the marks still in place, its bottom rising as the sheet takes them: circles alone ran
        // together as beads with waists between them)
        let still = (0 ..< 5).reduce(CGFloat(0)) { $0 + 1 - Flow.clamp01(slide($1) / 44) }
        GlassEffectContainer(spacing: 10) {
        ZStack(alignment: .top) {
        Color.clear
            .frame(width: 44, height: max(0, 44 * still))
            .glassEffect(PageGlass.head, in: .capsule)
            .opacity(still > 0.05 ? 1 : 0)
            .greysMap(on: still > 0.05)
            .allowsHitTesting(false)
        VStack(spacing: 0) {
            // at a limit a button dims to the one low-opacity black (50%) and can't be pressed
            // (gone for VoiceOver once off the edge: past the card it still read the five buttons, 9 Dec. On the cell
            // itself, under the limit's overlay: a hidden(false) over that overlay would undo its own hidden)
            holdCell("plus", dir: 1, label: "Zoom in", ink: inkOf(0), dim: map.atMax) { map.zoomIn() }
                .accessibilityHidden(away || slide(0) >= 30)
                .disabled(map.atMax)
                // a press on a mark at its limit: `refuse` (Part 0.3; 1.9's table)
                .overlay { if map.atMax { Color.clear.contentShape(Rectangle()).onTapGesture { Feel.refuse() }.accessibilityHidden(true) } }
                .offset(x: slide(0))
                .allowsHitTesting(slide(0) < 30)
            holdCell("minus", dir: -1, label: "Zoom out", ink: inkOf(1), dim: map.atHome) { map.zoomOut() }
                .accessibilityHidden(away || slide(1) >= 30)
                .disabled(map.atHome)
                // a press on a mark at its limit: `refuse` (Part 0.3; 1.9's table)
                .overlay { if map.atHome { Color.clear.contentShape(Rectangle()).onTapGesture { Feel.refuse() }.accessibilityHidden(true) } }
                .offset(x: slide(1))
                .allowsHitTesting(slide(1) < 30)
            // on a region map: back to the country's frame (6.5)
            let rest = map.regionScene == nil && (map.onApple ? map.appleRest : map.atRest)
            cell("reset", label: map.regionScene != nil ? "Back to the country" : "Back to the world", ink: inkOf(2),
                 dim: rest) {
                // Places with a country open: back to the world, the towns going (7.4)
                // (Apple's map: a region map's Reset frames its country on it, as the label says)
                if map.onApple {
                    if let sc = map.regionScene { map.frameRegion(sc.place) } else { map.appleHome() }
                }
                else if let sc = map.regionScene { map.frameRegion(sc.place) } else { map.closePlace(); map.goHome() }
            }
                .accessibilityHidden(away || slide(2) >= 30)
                .disabled(rest)
                // a press on a mark at its limit: `refuse` (Part 0.3; 1.9's table)
                .overlay { if rest { Color.clear.contentShape(Rectangle()).onTapGesture { Feel.refuse() }.accessibilityHidden(true) } }
                // RESET'S HOLD MENU (11.5): The world · Around you · each continent (Apple's map in Pins has no
                // continents of ours: the world and around you only)
                .contextMenu { resetMenu }
                .offset(x: slide(2))
                .allowsHitTesting(slide(2) < 30)
            cell("lock", on: map.locked, label: map.locked ? "Unlock the map" : "Lock the map", ink: inkOf(3), feel: .notch) { map.locked.toggle() }
                // A1.9: a press on the locked map presses the padlock in once about its centre (0.88, no overshoot)
                .scaleEffect(lockIn ? 0.88 : 1)
                .onChange(of: map.lockedPresses) { _, _ in
                    withAnimation(.smooth(duration: 0.13)) { lockIn = true } completion: {
                        withAnimation(.smooth(duration: 0.13)) { lockIn = false }
                    }
                }
                .accessibilityAddTraits(map.locked ? .isSelected : [])
                .accessibilityHidden(away || slide(3) >= 30)
                .offset(x: slide(3))
                .allowsHitTesting(slide(3) < 30)
            // (refused while an upload has the water: drawn at 50% then, so it never looks live and does nothing, UP9)
            cell("fullscreen", label: "Full screen", ink: inkOf(4), dim: water.upload, silent: true) { sideways() }
                .accessibilityHidden(away || slide(4) >= 30)
                .offset(x: slide(4))
                .allowsHitTesting(slide(4) < 30)
        }
        }
        }
        .frame(width: 44, height: 220, alignment: .top)
        .position(x: W - L.side - 22, y: top + 110)
    }

    /// (none on a region map, where Reset is Back to the country)
    @ViewBuilder private var resetMenu: some View {
        let after = { (f: @escaping @MainActor () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f) }
        if map.regionScene == nil {
            Button("World") {
                after {
                    if map.onApple { map.appleHome() } else { map.closePlace(); map.goHome() }
                }
            }
            // asks for your location at the press (only then), as Apple Maps' own button does
            Button("Around you") {
                Task {
                    // (refused, the drop says why, in Upload's words for the same two cases: a tick alone read as a
                    // dead menu item; Allow Location's drop opens Settings)
                    // (the first fix can take seconds: said meanwhile, never a tap that seems to do nothing)
                    let slow = DispatchWorkItem { water.dropSay("Finding you", refused: false) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: slow)
                    let r = await OneFix.shared.get()
                    slow.cancel()
                    water.endWaiting("Finding you")
                    guard case .fix(let l) = r else {
                        if case .refused = r {
                            water.dropSay("Allow Location in Settings", refused: true) {
                                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                            }
                        } else { water.dropSay("Can’t find you", refused: true) }
                        return
                    }
                    if map.onApple { PinsMapState.shared.around(l.coordinate) }
                    else { map.closePlace(); map.showAround(lon: l.coordinate.longitude, lat: l.coordinate.latitude) }
                }
            }
            // (no continents on Apple's map: it has only Earth)
            if !map.pinsMode, !map.appleChosen {
                Section {
                    // (no Antarctica in Places: its round map has no towns or things of Places' on it, 18 Dec)
                    ForEach(["Africa", "Antarctica", "Asia", "Europe", "North America", "Oceania", "South America"]
                        .filter { !(map.placesMode && $0 == "Antarctica") }, id: \.self) { k in
                        Button(k) {
                            after {
                                // (Apple's map under the world: the continent framed on it)
                                if map.appleWorld { map.pick(continent: k) }
                                else { map.closePlace(); map.pick(continent: k) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// plus and minus: a tap is one step; held past a third of a second the zoom keeps going until the finger lifts
    private func holdCell(_ key: String, dir: Int, label: String, ink: Color, dim: Bool, _ tap: @escaping () -> Void) -> some View {
        HoldButton(onTap: { Feel.tap(); tap() },
                   onHold: { held in
                       if held { Feel.tap() }
                       map.holdZoom = held ? dir : 0
                   }) {
            LimitIcon(key: key, ink: ink, dim: dim)
                .frame(width: 44, height: 44)
                .glassEffect(PageGlass.head, in: .circle)
                .greysMap()
                .contentShape(Rectangle())
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { Feel.tap(); tap() }
    }

    /// a two-state switch landing is a `notch` (the lock); any other mark a `tap` (Part 0.3)
    enum CellFeel { case tap, notch }
    private func cell(_ key: String, on: Bool = false, label: String, ink: Color, dim: Bool = false, feel: CellFeel = .tap,
                      silent: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button {
            // a silent cell plays its own feel (the sideways mark refuses during an upload)
            if !silent { if feel == .notch { Feel.notch() } else { Feel.tap() } }
            action()
        } label: {
            LimitIcon(key: key, on: on, ink: ink, dim: dim)
                .frame(width: 44, height: 44)
                .glassEffect(PageGlass.head, in: .circle)
                .greysMap()
                .contentShape(Rectangle())
        }
        .buttonStyle(BareButton())
        .accessibilityLabel(label)
    }
}

/// a button that draws only its label: `.plain` fades a disabled label on its own, in one frame, over A1.8's circle
struct BareButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// A control that is tapped or held: a tap when the finger lifts within a third of a second, otherwise a hold from
/// that moment until it lifts (or slides off). Nothing fires twice.
struct HoldButton<Label: View>: View {
    var onTap: () -> Void
    var onHold: (Bool) -> Void
    @ViewBuilder var label: () -> Label
    @State private var down = false
    @State private var holding = false
    @State private var timer: Task<Void, Never>?
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        label()
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard enabled else { return }
                        if !down {
                            down = true
                            timer = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(330))
                                guard !Task.isCancelled, down else { return }
                                holding = true
                                onHold(true)
                            }
                        }
                        // a finger that slides well off lets go
                        if hypot(g.translation.width, g.translation.height) > 44, holding { holding = false; onHold(false) }
                    }
                    .onEnded { g in
                        timer?.cancel(); timer = nil
                        defer { down = false }
                        // a hold that ran into the limit ends here too
                        if holding { holding = false; onHold(false); return }
                        guard enabled else { return }
                        if hypot(g.translation.width, g.translation.height) < 22 { onTap() }
                    }
            )
            // turned off under the finger (the limit reached): whatever the gesture does next, nothing is left held
            .onChange(of: enabled) { _, on in
                if !on { timer?.cancel(); timer = nil; if holding { holding = false; onHold(false) }; down = false }
            }
    }
}

/// A MARK REACHING A LIMIT (A1.8): its ink turns 50% black the moment the limit is reached and back the moment it is
/// left, in the same frame as the zoom's own landing, the way an iOS control's state changes. No circle.
struct LimitIcon: View {
    let key: String
    var on = false
    let ink: Color
    let dim: Bool
    var body: some View {
        // (its own ink at 50%: black by day, white over the night at full, where 50% black was a dark smudge)
        Icon5(key: key, on: on, ink: dim ? ink.opacity(0.5) : ink, size: 22)
            // (no halo behind them, 2 Dec; still no glass)
            // (black to white over Apple's photo goes with the photo's own fade: at once, the marks were white on the still
            // pale map for 0.15 s, the capsule empty. Its own animation, as the column takes none; the limit's is at once)
            .animation(MapController.wordsFade ? .easeInOut(duration: 0.21) : nil, value: ink)
            .transaction(value: dim) { $0.animation = nil }
    }
}

