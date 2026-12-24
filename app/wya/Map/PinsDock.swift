import SwiftUI
import MapKit

/// PINS' TOOLS (rebuilt 9 Dec): one row, Pin · Route · Draw · Measure, the chosen one under a black
/// pill that slides from tool to tool and follows the finger across the row (a swipe picks where it lets go, as Apple's
/// segmented controls). No title over it ("All pins" said nothing). The chosen tool's own row slides down out from under
/// it: its choices at the left, Undo and Done at the right, all inside the water, never on its rounded corners.
/// Import and Export are in the plus menu's Upload while Pins is up (Chrome/Head.swift), not a tool.
/// - Pin: waits for a tap on the map; the pin is there at once and the tool lets go.
/// - Route: taps on the map are its corners; Drawn, Drive or Walk; Done makes it.
/// - Draw: freehand, every stroke its own line in the pen's look at that moment (solid or dashed, a colour); one width.
/// - Measure: taps or strokes make a line (Distance) or a shape (Area); what it comes to stands in its row.
@MainActor @Observable
final class PinsDockState {
    static let shared = PinsDockState()
    /// MEASURE: what the last line measured came to
    var measured = ""
    /// the file picker for Import is up (asked for from the plus menu)
    var importing = false
    /// the tool chosen: 0 Pin, 1 Route, 2 Draw, 3 Measure; nil none
    var chosen: Int?
    /// how new routes go: straight | drive | walk
    var routeWay = "straight"
    /// DRAW'S PEN: dashed or solid, and its colour (nil black); every line is one width (MapLines.width)
    var penDash = false
    var penPick: ColourPick?
    /// the pen's colours stand in Draw's row in place of its choices
    var penColours = false
    /// Measure: a line's length or a shape's area
    var measureArea = false

    /// the pen's colours: black, then five that read on every map look (OKLCH hues, full strength)
    static let colours: [ColourPick?] = [nil,
        ColourPick(hue: 27, light: 0.6, strength: 1), ColourPick(hue: 62, light: 0.74, strength: 1),
        ColourPick(hue: 148, light: 0.62, strength: 1), ColourPick(hue: 255, light: 0.55, strength: 1),
        ColourPick(hue: 310, light: 0.52, strength: 1)]

    /// MEASURE: the draw tool's line or shape; what it comes to stands in Measure's row as it grows; nothing is kept
    func measure(water: Water) {
        guard let v = PinsMapState.shared.view else { Feel.refuse(); return }
        measured = ""
        if water.stop != .quarter { water.go(.quarter) }
        startMeasure(on: v, water: water)
    }
    private func startMeasure(on v: MKMapView, water: Water) {
        DrawTool.shared.start(measureArea ? .shape : .line,
            toGeo: { [weak v] p in
                guard let v else { return nil }
                let c = v.convert(p, toCoordinateFrom: v)
                return CLLocationCoordinate2DIsValid(c) ? DrawTool.Geo(lat: c.latitude, lon: c.longitude) : nil
            },
            toScreen: { [weak v] g in
                guard let v else { return nil }
                return v.convert(CLLocationCoordinate2D(latitude: g.lat, longitude: g.lon), toPointTo: v)
            },
            finish: { [weak self, weak v] kind, pts in
                // (a shape closed: its area stays with it drawn, and the tool is ready for the next shape at once; critic
                // 17 Dec: Area put itself away after one shape and a tap on Area did nothing)
                if kind == .shape {
                    self?.measured = DrawTool.words(km2: DrawTool.area(pts))
                    if let self, let v, self.chosen == 3, self.measureArea {
                        self.startMeasure(on: v, water: water)
                        DrawTool.shared.hold(pts)
                    }
                    return
                }
                var t = 0.0
                for i in 1 ..< max(1, pts.count) { t += DrawTool.km(pts[i - 1], pts[i]) }
                self?.measured = DrawTool.words(km: t)
            }, geodesic: true)
    }
    /// Pins' tools put away: a line half drawn given up (Draw's strokes are kept), no tool chosen (leaving Pins or the
    /// tab, Quick route starting, another map shown)
    func reset() {
        if DrawTool.shared.on { DrawTool.shared.cancel() }
        chosen = nil
        measured = ""
        penColours = false
    }

    /// THE PIN TOOL (15 Nov: a pin where you tap, never dropped in the middle of the map): the Pin tool waits for a tap
    /// on the map, the pin is there at once (no fall, 8 Nov) and the tool lets go. A tap on a place found in search (within a finger's
    /// width) pins that place, at its own point and with its name.
    func place(at p: CGPoint, in v: MKMapView) {
        // (refused, the tool lets go too: it never stays waiting and buzzing on every tap)
        guard let map = PinsMapState.shared.map, !map.locked else { chosen = nil; Feel.refuse(); return }
        var c = v.convert(p, toCoordinateFrom: v)
        guard CLLocationCoordinate2DIsValid(c) else { chosen = nil; Feel.refuse(); return }
        var known: String?
        if let f = PinsMapState.shared.found {
            let at = CLLocationCoordinate2D(latitude: f.lat, longitude: f.lon)
            let q = v.convert(at, toPointTo: v)
            if hypot(q.x - p.x, q.y - p.y) < 24 { c = at; known = f.name }
            PinsMapState.shared.found = nil
        }
        PinStore.shared.drop(at: c, country: PinsMapView.Coordinator.country(map, c), known: known)
        chosen = nil
    }
}

struct PinsDock: View {
    let water: Water
    /// the dock's top (the water's top, never under the head)
    let top: CGFloat
    var store = PinStore.shared
    @State private var dock = PinsDockState.shared
    @State private var routes = PinRoutes.shared
    /// a tool's row is out (what comes next takes its place)
    @State private var rowOut = false
    /// the tool out: the one chosen, or Route while a pin's quick route is being made (Route from here; until 24 Dec nothing
    /// on the screen said the map was waiting for the other end, and the way could not be picked)
    @MainActor static var out: Int? { PinRoutes.shared.open ? 1 : PinsDockState.shared.chosen }

    static let names = ["Pin", "Route", "Draw", "Measure"]
    /// a row's height, and the gap between the two rows
    static let rowH: CGFloat = 44, gap: CGFloat = 8
    /// the tools' row's middle from the water's top (16 pt under its edge, clear of its rounded corners)
    static func rowY(_ top: CGFloat) -> CGFloat { top + 16 + rowH / 2 }
    /// where what is under the dock starts (your maps' rows): under the tool's own row when one is out
    @MainActor static func bottom(_ top: CGFloat) -> CGFloat {
        let one = top + 16 + rowH + gap
        return (out ?? 0) == 0 ? one : one + rowH + gap
    }

    #if DEBUG
    static var press: ((Int) -> Void)?
    static var option: ((Int) -> Void)?
    #endif
    var body: some View {
        let L = water.layout
        // (the rows' own inset: 16 pt inside the water, as every row of the app)
        let w = L.W - 2 * (L.sheetInset + 16)
        VStack(spacing: Self.gap) {
            // (Pin, Route and Draw change the map: dimmed while it is locked, as the zoom column's limits are; a tap on one
            // was a tick alone and read as a dead word)
            ToolSwitch(names: Self.names, chosen: Self.out, width: w,
                       dimmed: PinsMapState.shared.map?.locked == true ? [0, 1, 2] : []) { select($0) }
            // THE TOOL'S OWN ROW slides down out from under the tools and back up under them, cut at their foot
            // (nothing fades, 26 Nov); another row in its place comes up from under it as it goes up, the two never on top of
            // each other (24 Dec)
            ZStack {
                if let c = Self.out, c != 0 {
                    optionRow(c, width: w)
                        .id(c * 10 + (routes.open ? (routes.waiting != nil || routes.noRoute ? 2 : 3) : dock.penColours ? 1 : 0))
                        .transition(.asymmetric(insertion: .move(edge: rowOut ? .bottom : .top), removal: .move(edge: .top)))
                }
            }
            .frame(width: w, height: Self.rowH)
            .clipped()
            .onChange(of: (Self.out ?? 0) != 0, initial: true) { _, on in rowOut = on }
        }
        // (the map locked with Pin, Route or Draw out: the tool goes, as its name dims; it kept changing the locked
        // map, critic 18 Dec. A route with its corners is made first, as its Done would; Draw's strokes are already
        // kept; Measure changes nothing and stays)
        .onChange(of: PinsMapState.shared.map?.locked == true) { _, now in
            guard now, let c = Self.out, c != 3 else { return }
            if c == 1, DrawTool.shared.canFinish { DrawTool.shared.done() }
            close()
        }
        #if DEBUG
        .onAppear { Self.press = { i in select(i < Self.names.count ? i : nil) } }
        .onDisappear { Self.press = nil; Self.option = nil }
        #endif
        .font(.body.weight(.semibold))
        .animation(Motion.quick, value: Self.out)
        .animation(Motion.quick, value: dock.penColours)
        .animation(Motion.quick, value: routes.waiting != nil || routes.noRoute)
        .frame(width: w)
        .frame(width: L.W, height: L.H, alignment: .top)
        .offset(y: Self.rowY(top) - Self.rowH / 2)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // the draw tool let go of (Done, or a route made): its tool lets go too
        .onChange(of: DrawTool.shared.on) { _, on in if !on, dock.chosen == 1 || dock.chosen == 2 { dock.chosen = nil } }
        .onChange(of: routes.open) { _, open in
            // (never Route just picked while a pin's quick route was out: that one closing took the new tool's row with it,
            // the line being drawn with no Done, 24 Dec)
            if !open, dock.chosen == 1, !DrawTool.shared.on { dock.chosen = nil }
        }
        .onChange(of: dock.chosen) { _, c in if c != 2 { dock.penColours = false } }
        .fileImporter(isPresented: $dock.importing, allowedContentTypes: PinFiles.types, allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r, let map = PinsMapState.shared.map else { return }
            Task {
                var n = 0
                for u in urls { n += await PinFiles.bring(u, country: { PinsMapView.Coordinator.country(map, $0) }) }
                // (a file with nothing in it to bring in says so, not a buzz alone, critic 17 Dec)
                if n == 0 { water.refuse(urls.count == 1 ? "No places or lines in this file" : "No places or lines in these files") }
                else { Feel.tap(); PinsMapState.shared.frameShownMap() }
            }
        }
    }

    /// a tool picked (from the row, a tap or the end of a swipe): whatever was out is put away first; nil, or the tool
    /// that is out, puts it away
    private func select(_ i: Int?) {
        guard let i, i != Self.out else { close(); return }
        // (Pin, Route and Draw change the map: refused while it is locked; Measure keeps nothing)
        if i != 3, PinsMapState.shared.map?.locked == true { Feel.refuse(); return }
        close()
        switch i {
        case 0:
            dock.chosen = 0
            water.go(.quarter)
        case 1:
            guard let v = PinsMapState.shared.view else { Feel.refuse(); return }
            dock.chosen = 1
            routes.draw(on: v, water: water, way: dock.routeWay)
        case 2:
            guard let v = PinsMapState.shared.view else { Feel.refuse(); return }
            dock.chosen = 2
            PinDrawings.shared.start(on: v, water: water)
        default:
            dock.chosen = 3
            dock.measure(water: water)
        }
    }

    /// whatever tool was out is put away (Draw's strokes stay: they were kept as drawn)
    private func close() {
        if routes.open { routes.close() }
        if DrawTool.shared.on { DrawTool.shared.cancel() }
        dock.measured = ""
        dock.penColours = false
        dock.chosen = nil
    }

    /// THE CHOSEN TOOL'S ROW: its choices at the left (the one in use under the black pill), Undo and Done at the right
    @ViewBuilder private func optionRow(_ c: Int, width w: CGFloat) -> some View {
        let t = DrawTool.shared
        HStack(spacing: 0) {
            switch c {
            case 1 where routes.open:
                // THE QUICK ROUTE: what the map waits for, then how the route goes
                if routes.waiting != nil || routes.noRoute {
                    Text(routes.noRoute ? (dock.routeWay == "walk" ? "No walking route" : "No route")
                         : routes.waiting == .from ? "Tap where it starts" : "Tap where it ends")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.leading, 12)
                } else {
                    Choices(items: [("Straight", "straight"), ("Drive", "drive"), ("Walk", "walk")].map { name, k in
                        Choices.Item(word: name, on: dock.routeWay == k) { routes.go(by: k) }
                    })
                }
            case 1:
                Choices(items: [("Drawn", "straight"), ("Drive", "drive"), ("Walk", "walk")].map { name, k in
                    Choices.Item(word: name, on: dock.routeWay == k) { dock.routeWay = k }
                })
            case 2:
                if dock.penColours {
                    penColours
                } else {
                    Choices(items: [Choices.Item(word: "Solid", on: !dock.penDash) { dock.penDash = false },
                                    Choices.Item(word: "Dashed", on: dock.penDash) { dock.penDash = true }])
                    // the pen's colour: a dot of it; a tap shows the colours in this row
                    Button { Feel.tap(); dock.penColours = true } label: {
                        Circle().fill(dock.penPick?.color ?? Palette.ink)
                            .frame(width: 22, height: 22)
                            .frame(width: Self.rowH, height: Self.rowH)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Colour")
                    .accessibilityValue(dock.penPick.map { ColourNames.name($0) } ?? "Black")
                }
            default:
                Choices(items: [Choices.Item(word: "Distance", on: !dock.measureArea) { dock.measureArea = false; dock.measure(water: water) },
                                Choices.Item(word: "Area", on: dock.measureArea) { dock.measureArea = true; dock.measure(water: water) }])
                // what it comes to, as it grows
                Text(t.on && t.held.isEmpty ? DrawBar.caption(t) : dock.measured)
                    .foregroundStyle(Palette.ink)
                    .monospacedDigit()
                    .contentTransition(.rolling())
                    .animation(Motion.quick, value: DrawBar.caption(t))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, 8)
            }
            Spacer(minLength: 8)
            if c == 1, routes.open {
                RowIcon(key: "done", label: "Done", filled: true) { close() }
            } else if !(c == 2 && dock.penColours) {
                RowIcon(key: "undo", label: "Undo", dim: !t.canUndo) { t.undo() }
                // (Route: Done makes the route, once it has two corners; Draw and Measure: Done puts the tool away)
                RowIcon(key: "done", label: "Done", dim: c == 1 && !t.canFinish, filled: c != 1 || t.canFinish) {
                    if c == 1 { t.done() } else { close() }
                }
            }
        }
        .frame(width: w, height: Self.rowH)
        // (moves as one: the black pill, measured once the row is there, stood in its place before the row had come, 24 Dec)
        .geometryGroup()
    }

    /// the pen's colours in Draw's row: a tap picks one and the row is Draw's choices again
    private var penColours: some View {
        HStack(spacing: 0) {
            ForEach(Array(PinsDockState.colours.enumerated()), id: \.offset) { _, c in
                let on = c == dock.penPick
                Button { Feel.tap(); dock.penPick = c; dock.penColours = false } label: {
                    ZStack {
                        // (the one in use ringed in ink, a clear gap between ring and dot)
                        Circle().strokeBorder(Palette.ink, lineWidth: 2).frame(width: 34, height: 34).opacity(on ? 1 : 0)
                        Circle().fill(c?.color ?? Palette.ink).frame(width: 24, height: 24)
                    }
                    .frame(width: Self.rowH, height: Self.rowH)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(c.map { ColourNames.name($0) } ?? "Black")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// THE TOOLS' ROW: the tools in equal parts of the row, the chosen one under a black pill with its word white. The pill
/// slides to a tool tapped; a finger drawn along the row carries the pill with it (the words turning white exactly where
/// the pill is over them), a notch as it passes into each tool's part, and the tool under it when the finger lifts is
/// picked. The pill just appears and just goes when a tool is first chosen or put away (21 Nov: no fade, no growing).
struct ToolSwitch: View {
    let names: [String]
    let chosen: Int?
    let width: CGFloat
    /// the tools that cannot act now: their words at the zoom column's dim ink (50%)
    var dimmed: Set<Int> = []
    let pick: (Int?) -> Void
    /// the pill's middle while a finger carries it
    @State private var finger: CGFloat?
    @State private var over: Int?

    var body: some View {
        let part = width / CGFloat(names.count)
        let pillW = part - 4
        let at: CGFloat? = finger ?? chosen.map { part * (CGFloat($0) + 0.5) }
        let pill = Capsule().frame(width: pillW, height: 34)
        ZStack(alignment: .leading) {
            words(Palette.ink, part)
            if let x = at {
                // (the pill and its white words come and go together, in one frame: a filled thing changes in one
                // frame, never a fade and never a growing, as this struct's header says; an 18 Dec fade and shrink
                // broke that and was taken back, restudy 18 Dec)
                ZStack(alignment: .leading) {
                    pill.foregroundStyle(Palette.ink).offset(x: x - pillW / 2)
                    words(Palette.white, part)
                        .mask(alignment: .leading) { pill.offset(x: x - pillW / 2) }
                }
                .accessibilityHidden(true)
                .transition(.identity)
            }
        }
        .frame(width: width, height: PinsDock.rowH)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard finger != nil || abs(v.translation.width) > 8 else { return }
                // (a drag begun on a dimmed tool takes nothing: it was held to the live ones, so the pill stood on Measure in
                // one frame and lifting picked it, critic 18 Dec)
                if finger == nil, dimmed.contains(min(names.count - 1, max(0, Int(v.startLocation.x / part)))) { return }
                // (only over the tools that can act: the pill ran onto a dimmed tool, ticked and sprang back, critic
                // 18 Dec; a disabled control in Apple's apps does not take the finger)
                let live = names.indices.filter { !dimmed.contains($0) }
                guard let lo = live.first, let hi = live.last else { return }
                let x = min(part * (CGFloat(hi) + 0.5), max(part * (CGFloat(lo) + 0.5), v.location.x))
                finger = x
                let k = min(names.count - 1, max(0, Int(x / part)))
                if k != over { if over != nil { Feel.tick() }; over = k }
            }
            .onEnded { v in
                defer { over = nil }
                guard let x = finger else {
                    // (a finger that went up or down off the row is no tap: a swipe up from the row, to raise the water,
                    // picked the tool under it, 18 Dec; as a button lets go once the finger leaves it)
                    guard abs(v.translation.height) < 24 else { return }
                    // a tap: that tool, or the one out put away
                    let k = min(names.count - 1, max(0, Int(v.location.x / part)))
                    // (a dimmed tool: nothing, its 50% words already say it can't act now; it was a double buzz)
                    guard !dimmed.contains(k) else { return }
                    pick(k == chosen ? nil : k)
                    return
                }
                let k = min(names.count - 1, max(0, Int((x / part).rounded(.down))))
                withAnimation(Motion.quick) {
                    finger = nil
                    if k != chosen { pick(k) }
                }
            })
        .animation(finger == nil ? Motion.quick : nil, value: chosen)
        .accessibilityElement(children: .contain)
    }

    private func words(_ ink: Color, _ part: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(names.indices, id: \.self) { i in
                Text(names[i]).foregroundStyle(dimmed.contains(i) ? ink.opacity(0.5) : ink).lineLimit(1).fixedSize()
                    .frame(width: part, height: PinsDock.rowH)
                    // (each word its own button where it stands: made as a representation of the row, VoiceOver found none of
                    // them on the screen, 24 Dec)
                    .contentShape(.accessibility, Rectangle())
                    .accessibilityElement()
                    .accessibilityLabel(names[i])
                    .accessibilityAddTraits(i == chosen ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { if !dimmed.contains(i) { pick(i == chosen ? nil : i) } }
                    .disabled(dimmed.contains(i))
            }
        }
        // (dimmed and back over the quick curve, as the first tool's dim: never a jump)
        .animation(Motion.quick, value: dimmed)
    }
}

/// A TOOL'S CHOICES: words side by side, the one in use under a black pill with its word white (as the tools' row).
/// The pill slides from word to word and a finger can run along the row, as on the tools' row over it (it jumped in one
/// frame and took taps only, critic 19 Dec); it comes and goes in one frame, as a fill does
struct Choices: View {
    struct Item {
        let word: String
        let on: Bool
        let act: () -> Void
    }
    let items: [Item]
    /// where each word's pill sits, in the row
    @State private var frames: [Int: CGRect] = [:]
    /// the word under a running finger
    @State private var over: Int?
    private static let space = "choices"

    var body: some View {
        let chosen = items.firstIndex { $0.on }
        let at = over ?? chosen
        ZStack(alignment: .topLeading) {
            words(Palette.ink, measure: true)
            if let at, let r = frames[at] {
                ZStack(alignment: .topLeading) {
                    pill(r).foregroundStyle(Palette.ink)
                    words(Palette.white, measure: false)
                        .mask(alignment: .topLeading) { pill(r) }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.identity)
                .animation(Motion.quick, value: at)
            }
        }
        .coordinateSpace(.named(Self.space))
        .onPreferenceChange(ChoiceFrames.self) { frames = $0 }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard over != nil || abs(v.translation.width) > 8 else { return }
                let k = index(at: v.location.x)
                if k != over { if over != nil || k != chosen { Feel.tick() }; over = k }
            }
            .onEnded { v in
                let k = over ?? index(at: v.location.x)
                let ran = over != nil
                over = nil
                // (a finger that went up or down off the row is no tap, as on the tools' row)
                guard ran || abs(v.translation.height) < 24, let k, !items[k].on else { return }
                if !ran { Feel.tap() }
                items[k].act()
            })
        .accessibilityElement(children: .contain)
    }

    private func pill(_ r: CGRect) -> some View {
        Capsule().frame(width: r.width, height: 30).offset(x: r.minX, y: (PinsDock.rowH - 30) / 2)
    }

    private func words(_ ink: Color, measure: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                Text(it.word)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 12)
                    .frame(height: PinsDock.rowH)
                    .contentShape(.accessibility, Rectangle())
                    .accessibilityElement()
                    .accessibilityLabel(it.word)
                    .accessibilityAddTraits(it.on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { if !it.on { it.act() } }
                    .background {
                        if measure {
                            GeometryReader { g in
                                Color.clear.preference(key: ChoiceFrames.self, value: [i: g.frame(in: .named(Self.space))])
                            }
                        }
                    }
            }
        }
    }

    /// the word under x: the one it is in, else the nearest
    private func index(at x: CGFloat) -> Int? {
        if let hit = frames.first(where: { $0.value.minX <= x && x <= $0.value.maxX })?.key { return hit }
        return frames.min { abs($0.value.midX - x) < abs($1.value.midX - x) }?.key
    }
}

private struct ChoiceFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// Undo or Done at the end of a tool's row: our own mark, 44 pt to press; Done that can finish a black disc with the
/// mark white; one that can't act yet at 50%
struct RowIcon: View {
    let key: String
    let label: String
    var dim = false
    var filled = false
    let act: () -> Void
    var body: some View {
        Button { if dim { Feel.refuse() } else { Feel.tap(); act() } } label: {
            ZStack {
                Circle().fill(Palette.ink).frame(width: 34, height: 34).opacity(filled && !dim ? 1 : 0)
                Icon5(key: key, ink: filled && !dim ? Palette.white : Palette.ink, size: 17)
            }
            .opacity(dim ? 0.5 : 1)
            .frame(width: PinsDock.rowH, height: PinsDock.rowH)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(label)
    }
}


/// A ROW OF WORDS (Pins' tools and their options): plain words sharing the row evenly, no box, no icon. One chosen:
/// it black, the others black 50%; one that can't be used yet, black 30%.
struct WordRow: View {
    struct Item {
        let word: String
        var on = false
        var dim = false
        let act: () -> Void
    }
    let items: [Item]
    let width: CGFloat
    var small = false
    /// a tool is chosen in this row (the others fade)
    var anyOn = true
    /// the words sit in the five tools' columns (two words under the second and fourth, three under the middle
    /// three), so the options line up with the tools over them
    var columns = false

    /// which of the five columns each of n words takes
    static func slots(_ n: Int) -> [Int] {
        switch n {
        case 1: return [2]
        case 2: return [1, 3]
        case 3: return [1, 2, 3]
        case 4: return [0, 1, 3, 4]
        default: return Array(0 ..< n)
        }
    }

    var body: some View {
        if columns, items.count <= 5 {
            let col = width / 5
            let at = Self.slots(items.count)
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.offset) { k, it in
                    word(it).position(x: col * (CGFloat(at[k]) + 0.5), y: (small ? 36 : 44) / 2)
                }
            }
            .frame(width: width, height: small ? 36 : 44)
            .animation(Motion.quick, value: items.map(\.on))
        } else {
            plain
        }
    }

    private func word(_ it: Item) -> some View {
        Button {
            if it.dim { Feel.refuse(); return }
            Feel.tap()
            it.act()
        } label: {
            Text(it.word)
                .font(small ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                .foregroundStyle(Palette.ink.opacity(it.on || !anyOn ? (it.dim ? 0.5 : 1) : 0.5))
                .lineLimit(1)
                .frame(width: width / 5, height: small ? 36 : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(it.on ? [.isButton, .isSelected] : .isButton)
    }

    private var plain: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                Button {
                    if it.dim { Feel.refuse(); return }
                    Feel.tap()
                    it.act()
                } label: {
                    Text(it.word)
                        .font(small ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                        .foregroundStyle(Palette.ink.opacity(it.on || !anyOn ? (it.dim ? 0.5 : 1) : 0.5))
                        .lineLimit(1)
                        .frame(width: width / CGFloat(max(5, items.count)), height: small ? 36 : 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(it.on ? [.isButton, .isSelected] : .isButton)
            }
        }
        // every word sits in a fifth of the width, so a row of two or three words stays in the middle under the
        // five tools instead of spreading to the edges (14 Nov)
        .frame(width: width)
        .animation(Motion.quick, value: items.map(\.on))
    }
}


/// a word on the sheet's title line (Cancel, Undo, Done): 44 pt high, Done in the heavier weight as Apple's sheets have it
struct SheetWord: View {
    let word: String
    var strong = false
    var dim = false
    var body: some View {
        Text(word)
            .font(.body.weight(strong ? .semibold : .regular))
            .foregroundStyle(Palette.ink.opacity(dim ? 0.5 : 1))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 44)
            .contentShape(Rectangle())
    }
}


/// A ROW OF CHIPS (Pins' tools and their choices): the tools spread with even gaps from end to end of the row; the one chosen a black chip
/// with its content white, the rest plain ink on the glass; one that can't be used yet at 30%
struct ChipRow: View {
    struct Item {
        var on: Bool
        var dim = false
        var label: String? = nil
        let act: () -> Void
        let content: (Bool) -> AnyView
        init<V: View>(on: Bool, dim: Bool = false, label: String? = nil, act: @escaping () -> Void, @ViewBuilder content: @escaping (Bool) -> V) {
            self.on = on; self.dim = dim; self.label = label; self.act = act
            self.content = { AnyView(content($0)) }
        }
    }
    let width: CGFloat
    let items: [Item]
    /// a tool's choices: together in the middle, 20 pt apart
    var columns = false
    /// a tool's three choices: each in the middle of a part this wide (a tab's), the parts together in the middle
    var part: CGFloat? = nil

    var body: some View {
        // (every word at its own size, never squeezed: the tools in equal parts of the sheet's width, each word in the
        // middle of its part, so where a tool sits never depends on how long its word is (19 Oct, 14 Nov: they read
        // as spaced by their words); a tool's choices sit together in the middle under them; words too wide for the
        // sheet at a big type size slide sideways instead of running off it, 15 Nov)
        // (the first fits when its words at their own width fit: then it spreads to the sheet's width)
        ViewThatFits(in: .horizontal) {
            chips(spread: true)
            ScrollView(.horizontal) { chips(spread: false).padding(.horizontal, 4) }
                .scrollIndicators(.hidden)
        }
        .frame(width: width, height: 44)
        .animation(Motion.quick, value: items.map(\.on))
    }

    private func chips(spread: Bool) -> some View {
        // (spread: EvenRow, the gaps between the chips all one size and the outer chips on the row's ends; an HStack
        // of infinite frames gave the longest word the most room, so the gaps ran 44, 36, 32, 33 pt, 25 Nov)
        let row = spread && !columns && part == nil ? AnyLayout(EvenRow()) : AnyLayout(HStackLayout(spacing: part != nil && spread ? 0 : 20))
        return row {
            ForEach(Array(items.enumerated()), id: \.offset) { k, it in
                Button {
                    if it.dim { Feel.refuse(); return }
                    Feel.tap()
                    it.act()
                } label: {
                    it.content(it.on)
                        .foregroundStyle(it.on ? Palette.white : Palette.ink)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background { if it.on { Capsule().fill(Palette.ink) } }
                        // THE CHOSEN ONE JUST APPEARS (21 Nov, the rule for the current choice): under the
                        // row's animation the black chip faded in over ten frames, grey on the glass, its word lost
                        // in the grey half-way ("Draw" unreadable for four frames); now chip and ink change at once
                        .animation(nil, value: it.on)
                        // (a chip that can't act yet at the one grey, 50%)
                        .opacity(it.dim ? 0.5 : 1)
                        .frame(height: 44)
                        .frame(width: spread ? part : nil)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                // (a chip that is its word is read by its word: an empty label left VoiceOver saying only "Button")
                .accessibilityLabelIfGiven(it.label)
                .accessibilityAddTraits(it.on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .fixedSize(horizontal: !spread, vertical: false)
    }
}

/// A ROW WITH EVEN GAPS: each child at its own width, the first at the row's start, the last at its end, the gaps
/// between them equal. Asked for its own width it says what it needs (the children and 8 pt between each), so a
/// ViewThatFits around it gives up on it when the words are too long for the sheet
struct EvenRow: SwiftUI.Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let total: CGFloat = sizes.reduce(0) { $0 + $1.width }
        let need = total + 8 * CGFloat(max(0, sizes.count - 1))
        let h: CGFloat = sizes.map { $0.height }.max() ?? 0
        guard let w = proposal.width, w.isFinite else { return CGSize(width: need, height: h) }
        return CGSize(width: max(w, need), height: proposal.height ?? h)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let total: CGFloat = sizes.reduce(0) { $0 + $1.width }
        let gap: CGFloat = subviews.count > 1 ? (b.width - total) / CGFloat(subviews.count - 1) : 0
        var x: CGFloat = subviews.count > 1 ? b.minX : b.midX - (sizes.first?.width ?? 0) / 2
        for (v, s) in zip(subviews, sizes) {
            v.place(at: CGPoint(x: x, y: b.midY), anchor: .leading, proposal: ProposedViewSize(s))
            x += s.width + gap
        }
    }
}

/// a line as it will be drawn: its weight, solid or dashed
struct LineSample: View {
    let width: Double
    let dash: Bool
    let ink: Color
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            let w = CGFloat(width)
            p.move(to: CGPoint(x: w / 2 + 1, y: size.height / 2))
            p.addLine(to: CGPoint(x: size.width - w / 2 - 1, y: size.height / 2))
            ctx.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: w, lineCap: .round, dash: dash ? [w * 2.5, w * 2] : []))
        }
        .frame(width: 30, height: 14)
    }
}

/// an area: a closed shape, its inside at a quarter of its colour
struct AreaSample: View {
    let ink: Color
    var body: some View {
        let shape = Path { p in
            p.move(to: CGPoint(x: 3, y: 12)); p.addLine(to: CGPoint(x: 10, y: 2)); p.addLine(to: CGPoint(x: 25, y: 4))
            p.addLine(to: CGPoint(x: 27, y: 13)); p.closeSubpath()
        }
        return ZStack {
            shape.fill(ink.opacity(0.25))
            shape.stroke(ink, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .frame(width: 30, height: 15)
    }
}

/// a glass circle on a sheet's title line (Cancel, Undo, Done): 44 pt; `filled`: the one that finishes, ink with a white mark
struct GlassCircle: View {
    let icon: String
    let label: String
    var dim = false
    var filled = false
    let act: () -> Void
    var body: some View {
        Button { if dim { Feel.refuse() } else { Feel.tap(); act() } } label: {
            Icon5(key: icon, ink: filled ? Palette.white : Palette.ink, size: 22)
                .frame(width: 44, height: 44)
                .background { if filled { Circle().fill(Palette.ink) } }
                .contentShape(Circle())
                .opacity(dim ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .glassEffect(filled ? .identity : PageGlass.head, in: .circle)
        .accessibilityLabel(label)
    }
}

extension View {
    /// the label given, or the view's own words when none is
    @ViewBuilder func accessibilityLabelIfGiven(_ s: String?) -> some View {
        if let s { accessibilityLabel(s) } else { self }
    }
}
