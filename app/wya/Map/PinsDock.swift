import SwiftUI
import MapKit

/// PINS' TOOLS: three glass circles where every map's caption sits, Add pin, Route, Draw, with one line of words
/// under them (Design/WaterTools.swift). No bar:. Saved is the water itself (pulled up, your pins, routes and
/// drawings are under the circles); Apple's three looks are the map's settings (Settings/MapSettingsSheet.swift,
/// Pins' rows). - Add pin: a pin in the middle of the map on screen, chosen, so its name is up and it can be dragged
/// into place (a hold on the map still drops one where the finger is). - Route: fills black; a tap on a pin or on
/// land is where it starts, the next where it ends; the route is made and kept; the next tap starts another. The
/// circle again (or the water's mode) ends it. - Draw: the one draw tool (Map/DrawTool.swift); its Undo, Cancel, Done
/// take the circles' place.
@MainActor @Observable
final class PinsDockState {
    static let shared = PinsDockState()
    /// MEASURE: what the last line measured came to (shown under the tools until another tool is used)
    var measured = ""
    /// the file picker for Files' Import is up
    var importing = false
    /// the tool chosen in the first row (0 Pin, waiting for a tap; 1 Route, 2 Draw, 3 Measure, 4 Files); the options of
    /// Route to Files are the second row
    var chosen: Int?
    /// how new routes go: straight | drive | walk
    var routeWay = "straight"
    /// the look of what is drawn next: thickness in points, dashed
    var drawWidth: Double = 4
    var drawDash = false
    /// Measure: a line's length or a shape's area
    var measureArea = false

    /// MEASURE: the draw tool's line, its length under the circles as it grows; Done leaves the length there and keeps
    /// nothing on the map
    func measure(water: Water) {
        guard let v = PinsMapState.shared.view else { Feel.refuse(); return }
        measured = ""
        if water.stop != .quarter { water.go(.quarter) }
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
            finish: { [weak self] kind, pts in
                if kind == .shape { self?.measured = DrawTool.words(km2: DrawTool.area(pts)); return }
                var t = 0.0
                for i in 1 ..< max(1, pts.count) { t += DrawTool.km(pts[i - 1], pts[i]) }
                self?.measured = DrawTool.words(km: t)
            })
    }
    /// ADD PIN: a pin where the middle of the map on screen is (between the head and the water), as a hold there would
    /// drop it: chosen, named once the phone knows the place, one undo step
    /// Pins' tools put away: a line half drawn given up, no tool chosen, no measure shown (leaving Pins or the tab,
    /// Quick route starting, another map shown)
    func reset() {
        if DrawTool.shared.on { DrawTool.shared.cancel() }
        chosen = nil
        measured = ""
    }

    /// THE PIN TOOL: the Pin chip waits for a tap on the map, the pin falls there and the tool lets go. A tap on a
    /// place found in search (within a finger's width) pins that place, at its own point and with its name.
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
    @Environment(\.dynamicTypeSize) private var typeSize

    /// the first row's middle from the dock's top (the draw tool's own controls sit here too)
    static func rowY(_ top: CGFloat) -> CGFloat { top + 74 }
    /// the map's name: its own line at the sheet's top, centred, with room under it
    static func titleY(_ top: CGFloat) -> CGFloat { top + 30 }
    /// where what is under the dock starts (your maps' rows): under the second row when a tool is chosen
    @MainActor static func bottom(_ top: CGFloat) -> CGFloat {
        top + ((PinsDockState.shared.chosen ?? 0) == 0 && !DrawTool.shared.on ? 112 : 168)
    }

    #if DEBUG
    static var press: ((Int) -> Void)?
    static var option: ((Int) -> Void)?
    #endif
    var body: some View {
        let L = water.layout
        // (the rows' own inset: the outer chips' edges on the maps' pictures' edge, 16 pt inside the water, 25 Nov)
        let w = L.W - 2 * (L.sheetInset + 16)
        // THE TOOLS: the five tools as words, the one out a black chip with white words (as every chosen thing in the
        // app); under it, that tool's choices shown as what they make (a line's weight, a dashed line, the colour, a
        // line or an area), words only where a word is the thing (Straight, Drive, Walk; Import, Export). Drawing or
        // measuring: a cross and a tick in glass circles at the title's two ends, Undo beside the tick.
        let tools: [ChipRow.Item] = [
                .init(on: dock.chosen == 0, act: {
                    if dock.chosen == 0 { close(); return }
                    guard PinsMapState.shared.map?.locked != true else { Feel.refuse(); return }
                    close(); dock.chosen = 0; water.go(.quarter)
                }) { _ in Text("Pin") },
                .init(on: dock.chosen == 1, act: {
                    if dock.chosen == 1 { close(); return }
                    guard let v = PinsMapState.shared.view, PinsMapState.shared.map?.locked != true else { Feel.refuse(); return }
                    close(); dock.chosen = 1
                    routes.draw(on: v, water: water, way: dock.routeWay)
                }) { _ in Text("Route") },
                .init(on: dock.chosen == 2, act: {
                    if dock.chosen == 2 { close(); return }
                    guard let v = PinsMapState.shared.view, PinsMapState.shared.map?.locked != true else { Feel.refuse(); return }
                    close(); dock.chosen = 2
                    PinDrawings.shared.start(on: v, water: water)
                }) { _ in Text("Draw") },
                .init(on: dock.chosen == 3, act: {
                    if dock.chosen == 3 { close(); return }
                    close(); dock.chosen = 3
                    dock.measure(water: water)
                }) { _ in Text("Measure") },
                .init(on: dock.chosen == 4, act: {
                    if dock.chosen == 4 { close() } else { close(); dock.chosen = 4 }
                }) { _ in Text("Files") },
            ]
        VStack(spacing: 0) {
            // (each tool in the middle of its own fifth of the row, so where it sits never depends on its word: with even
            // gaps the words' middles stood 71, 79 and 89 pt apart, 3 Dec critic; at the big type sizes, where the words
            // outgrow a fifth, the even gaps again)
            ChipRow(width: w, items: tools, part: typeSize <= .xLarge ? w / CGFloat(tools.count) : nil)
            // A TOOL'S CHOICES OPEN AS A DRAWER under the tools (26 Nov: nothing fades): they slide down out from under the
            // row, cut at its foot, and back up under it
            VStack(spacing: 0) {
                if let c = dock.chosen, c != 0 {
                    // (three choices, as Route's: each over a tab's icon, as Places' sets stand, 2 Dec: they sat
                    // 20 pt apart in the middle, a few points off the icons under them)
                    let o = options(c)
                    ChipRow(width: w, items: o, columns: true, part: o.count == 3 ? (water.layout.capsule.width - 8) / 3 : nil)
                        .transition(.move(edge: .top))
                }
            }
            .clipped()
        }
        #if DEBUG
        // (the test driver presses a tool or one of its choices by number: `action pins.tool<n>`, `action pins.opt<n>`)
        .onAppear { Self.press = { i in if i < tools.count { tools[i].act() } }
                    Self.option = { i in if let c = dock.chosen, c != 0 { let o = options(c); if i < o.count { o[i].act() } } } }
        .onDisappear { Self.press = nil; Self.option = nil }
        #endif
        .font(.body.weight(.semibold))
        .animation(Motion.quick, value: dock.chosen)
        .frame(width: w)
        .frame(width: L.W, height: L.H, alignment: .top)
        .offset(y: Self.rowY(top) - 22)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // a drawing kept or given up: the draw tool lets go (a measure keeps its tool out, so what it came to stays as
        // the title until Measure is tapped again)
        .onChange(of: DrawTool.shared.on) { _, on in if !on, dock.chosen == 1 || dock.chosen == 2 { dock.chosen = nil } }
        .onChange(of: routes.open) { _, open in if !open, dock.chosen == 1 { dock.chosen = nil } }
        .fileImporter(isPresented: $dock.importing, allowedContentTypes: PinFiles.types, allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r, let map = PinsMapState.shared.map else { return }
            Task {
                var n = 0
                for u in urls { n += await PinFiles.bring(u, country: { PinsMapView.Coordinator.country(map, $0) }) }
                if n == 0 { Feel.refuse() } else { Feel.tap(); PinsMapState.shared.frameShownMap() }
            }
        }
        // THE TITLE LINE: the map's name centred (or what a measure or a route came to while its tool is out); inside a
        // map's list at 50%, back at its left; drawing or measuring, the cross at its left, Undo and the tick at its right
        .overlay(alignment: .topLeading) {
            let maps = PinMaps.shared
            let t = DrawTool.shared
            let result = dock.chosen != nil && !words.isEmpty
            ZStack {
                Text(result ? words : maps.map(maps.shown)?.name ?? "All pins")
                    .font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(Motion.quick, value: maps.shown)
                    .lineLimit(1)
                    .frame(width: L.W - 2 * L.sheetInset - (t.on ? 200 : 120))
                    .allowsHitTesting(false)
                if t.on {
                    HStack(spacing: 10) {
                        GlassCircle(icon: "cross", label: "Cancel") { t.cancel() }
                        Spacer(minLength: 0)
                        GlassCircle(icon: "undo", label: "Undo", dim: t.marks.isEmpty) { t.undo() }
                        GlassCircle(icon: "done", label: "Done", dim: !t.canFinish, filled: t.canFinish) { t.done() }
                    }
                    // (they roll up into the title line from below it and back down, never fading)
                    .transition(.move(edge: .bottom))
                } else if maps.inside, water.stop != .quarter {
                    HStack {
                        Button { Feel.tap(); maps.inside = false } label: {
                            Icon5(key: "back", ink: Palette.ink, size: 22).frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Your maps")
                        Spacer(minLength: 0)
                    }
                }
            }
            .animation(Motion.quick, value: t.on)
            .frame(width: L.W - 2 * L.sheetInset - 24, height: 44)
            // (the title line cuts what rolls into it; a little room above and below for the circles' glass edge)
            .clipShape(Rectangle().inset(by: -4))
            .position(x: L.W / 2, y: Self.titleY(top))
            .frame(width: L.W, height: L.H)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    /// whatever tool was out is put away
    private func close() {
        if routes.open { routes.close() }
        if DrawTool.shared.on { DrawTool.shared.cancel() }
        dock.measured = ""
        dock.chosen = nil
    }

    /// the second row: the chosen tool's options, the current value black
    private func options(_ c: Int) -> [ChipRow.Item] {
        switch c {
        case 1:
            // (the route as drawn, or Apple's way by road or on foot between its two ends)
            return [("Drawn", "straight"), ("Drive", "drive"), ("Walk", "walk")].map { w, k in
                ChipRow.Item(on: dock.routeWay == k, act: { dock.routeWay = k }) { _ in Text(w).font(.subheadline.weight(.semibold)) }
            }
        case 2:
            let drawing = DrawTool.shared.on && !DrawTool.shared.points.isEmpty
            let last = drawing ? nil : PinDrawings.shared.all.last { PinMaps.shared.draws(extra: $0.map, layer: $0.layer) }
            let widths: [ChipRow.Item] = [("Thin", 2.0), ("Medium", 4.0), ("Thick", 7.0)].map { name, v in
                ChipRow.Item(on: dock.drawWidth == v, label: name, act: { dock.drawWidth = v }) { on in
                    LineSample(width: v, dash: dock.drawDash, ink: on ? Palette.white : Palette.ink)
                }
            }
            return widths + [
                ChipRow.Item(on: dock.drawDash, label: "Dashed", act: { dock.drawDash.toggle() }) { on in
                    LineSample(width: 3, dash: true, ink: on ? Palette.white : Palette.ink)
                },
                // the newest drawing's colour, as a swatch; a tap opens the colour wheel for it
                ChipRow.Item(on: false, dim: last == nil, label: "Colour", act: {
                    guard let d = last else { return }
                    if DrawTool.shared.on { DrawTool.shared.cancel() }   // (nothing drawn yet: only the tool closes)
                    dock.chosen = nil
                    PinDrawings.shared.colouring = d.id
                    water.go(.half)
                }) { _ in
                    // (Apple's colour well: the colour inside a ring of every hue)
                    ZStack {
                        Circle().strokeBorder(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center), lineWidth: 3)
                        Circle().fill(last.map { Color(uiColor: $0.ink) } ?? Palette.ink).padding(5)
                    }
                    .frame(width: 24, height: 24)
                },
            ]
        case 3:
            return [ChipRow.Item(on: !dock.measureArea, label: "Line", act: { dock.measureArea = false; dock.measure(water: water) }) { on in
                        LineSample(width: 3, dash: false, ink: on ? Palette.white : Palette.ink)
                    },
                    ChipRow.Item(on: dock.measureArea, label: "Area", act: { dock.measureArea = true; dock.measure(water: water) }) { on in
                        AreaSample(ink: on ? Palette.white : Palette.ink)
                    }]
        default:
            return [ChipRow.Item(on: false, act: { dock.importing = true }) { _ in Text("Import").font(.subheadline.weight(.semibold)) },
                    ChipRow.Item(on: false, act: { PinFiles.export() }) { _ in Text("Export").font(.subheadline.weight(.semibold)) }]
        }
    }

    /// under the rows: only what a route or a measure came to; never a count, never how to use a tool
    private var words: String {
        if DrawTool.shared.on, dock.chosen == 3 || dock.chosen == 1 { return DrawBar.caption(DrawTool.shared) }
        guard routes.open else { return dock.measured }
        // (read first, so the words change when the route is kept: the route made is not itself observed)
        let kept = routes.routes
        if routes.noRoute { return "No route by road" }
        if routes.waiting == .from || routes.waiting == .to { return "" }
        if let id = routes.currentID, let r = kept.first(where: { $0.id == id }) { return r.words }
        return "Finding the way"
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
        // every word sits in a fifth of the width, so a row of two or three words stays in the middle under the five
        // tools instead of spreading to the edges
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
                        // THE CHOSEN ONE JUST APPEARS: under the row's animation the black chip faded in over ten
                        // frames, grey on the glass, its word lost in the grey half-way ("Draw" unreadable for four
                        // frames); now chip and ink change at once
                        .animation(nil, value: it.on)
                        // (a chip that can't act yet at the one grey, 50%)
                        .opacity(it.dim ? 0.5 : 1)
                        .frame(height: 44)
                        .frame(width: spread ? part : nil)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                // (a chip that is its word is read by its word: an empty label left VoiceOver saying only)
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
