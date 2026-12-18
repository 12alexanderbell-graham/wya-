import SwiftUI
import PhotosUI
import CoreLocation

/// EDITING YOUR PROFILE ON THE PROFILE ITSELF: no Edit button and no other screen. A tap on your name, handle or bio
/// makes that line its own text box where it stands (the keyboard's Done, or a tap anywhere else, keeps it); a tap on
/// the picture brings the picture sheet into the water at 50% (the colour picker, Upload, your flags); a tap on the
/// nationalities line brings your nationalities there. Pulling the water down puts a sheet away.
@MainActor
@Observable
final class ProfileEdit {
    static let shared = ProfileEdit()
    enum Field: Hashable { case name, handle, bio, home }
    enum Sheet {
        case picture, nationalities, home, ground, stats, badges, settings
        /// its own page pushed over the Profile (the water closed under it), not a sheet in the water
        var page: Bool { self == .stats || self == .badges || self == .settings }
    }
    /// the line being typed in
    var field: Field? {
        didSet {
            // the handle's typing begun and ended: what it was, and whether it changed (its window, W06)
            if field == .handle, oldValue != .handle { handleBefore = ProfileStore.shared.me.handle }
            if oldValue == .handle, field != .handle { ProfileStore.shared.handleEdited(from: handleBefore) }
        }
    }
    @ObservationIgnored private var handleBefore = ""
    /// the handle tapped while its window is shut: the line says when it opens, for a moment
    var handleLockedNote = false
    /// what the water holds instead of the three numbers
    private(set) var sheet: Sheet?
    /// the nationalities' search is being typed in (the water goes to full, clear of the keyboard)
    var searching = false
    /// your photos are open to choose the picture from
    var choosingPhoto = false
    /// what is typed in the nationalities' search
    var query = ""
    /// the badge shown alone in your badges (nil: all of them)
    var badge: String?
    /// a page pushed inside Settings ("sources"), nil for Settings' own list
    var settingsPage: String?

    /// when a page (Stats, Badges, Settings) last went or came back: the numbers it covers are simply there or gone, as
    /// on a tab's opening, never rolled out and in again (nothing changed while the page was up)
    @ObservationIgnored var pageMovedAt: CFTimeInterval = 0
    /// how far a swipe back has taken a page (0 at rest): the page and the Profile's words under it move together
    var pagePull: CGFloat = 0
    var pageMoving: Bool { CACurrentMediaTime() - pageMovedAt < 0.9 }

    func open(_ s: Sheet, water: Water) {
        field = nil
        searching = false
        if s.page {
            pageMovedAt = CACurrentMediaTime()
            withAnimation(Motion.chrome) { sheet = s }
            water.go(.closed)
            return
        }
        sheet = s
        water.go(.half)
        // (the water could not rise: no sheet left hidden under 25%)
        if water.stop != .half { sheet = nil }
    }
    /// the sheet put away; `move: false` when the water has already gone down by itself
    func close(water: Water, move: Bool = true) {
        guard let was = sheet else { return }
        if was.page { pageMovedAt = CACurrentMediaTime(); pagePull = 0 }
        sheet = nil
        searching = false
        query = ""
        badge = nil
        settingsPage = nil
        if move { water.go(.quarter) }
    }
    /// a tap off whatever is being edited: typing ends (kept), a sheet goes
    func end(water: Water) {
        field = nil
        close(water: water)
    }

    // MARK: your nationalities

    /// as place ids ("de", "us"), the first being the passport the app shows (Part 14): the map's home, search's
    /// suggestions and a place's visa line read the same list
    var nationalities: [String] = UserDefaults.standard.stringArray(forKey: MapController.nationalitiesKey) ?? []
    /// as many passports as the Profile's flags row shows side by side (26 wide, 8 apart, across the column between
    /// the head's circles): nobody holds more, so the row never runs out of room
    static func passportCap(_ L: Layout) -> Int { max(1, Int((L.W - 2 * L.circle + 8) / 34)) }

    func setNationalities(_ n: [String], map: MapController) {
        nationalities = n
        if n.isEmpty { UserDefaults.standard.removeObject(forKey: MapController.nationalitiesKey) }
        else { UserDefaults.standard.set(n, forKey: MapController.nationalitiesKey) }
        map.refreshHome()
        // a flag picture whose nationality went is your initial again
        if let p = ProfileStore.shared.me.picture, p.hasPrefix("flag:"), !n.contains(String(p.dropFirst(5))) {
            ProfileStore.shared.set { $0.picture = nil }
        }
    }
}

extension ColourPick {
    /// as sRGB, 0 to 1 (what the living gradient draws in)
    var srgb: SIMD3<Double> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3(min(1, max(0, Double(r))), min(1, max(0, Double(g))), min(1, max(0, Double(b))))
    }
    /// an sRGB colour (0 to 1) as the picker holds it (OKLab, Björn Ottosson's): where the picker's marker starts for
    /// one of the app's own colours
    static func from(srgb c: SIMD3<Double>) -> ColourPick {
        func lin(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let r = lin(c.x), g = lin(c.y), b = lin(c.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let h = (atan2(B, A) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        let light = min(lightTop, max(lightBottom, L))
        let most = OKLCH.maxChroma(light: light, hue: h)
        return ColourPick(hue: h, light: light, strength: most > 0 ? min(1, (A * A + B * B).squareRoot() / most) : 0)
    }
    /// the living gradient's own four (teal, lime, blue, cream) as picks
    @MainActor static let field: [ColourPick] = ["teal", "lime", "blue", "cream"].map { from(srgb: Palette.named[$0] ?? .one) }
}

/// THE BACKGROUND SHEET (water at 50%): the living gradient's colours, two to four, as circles, the one being changed
/// in the picker's own white ring, a plus for another while there are fewer than four, a hold on one to remove it while
/// there are more than two; under them the colour picker and the strength, the page behind following the finger
/// (its suggested colour your picture's)
struct ProfileGroundSheet: View {
    /// the words at the sliders' ends: one width, grown with the text size (a fixed 50 pt broke "Strong" into "Stron / g" at the largest sizes, 3 Dec)
    @ScaledMetric(relativeTo: .subheadline) private var endW: CGFloat = 50
    let width: CGFloat
    /// the height it has, from its top to 12 pt over the tab buttons
    var room: CGFloat = .infinity
    /// its height with the wheel at full size (measured); what of it the room cannot hold is taken off the wheel, so the
    /// last slider ends 12 pt over the tab buttons (at 50% its knob stood 4 pt from them, 11 Dec)
    @State private var natural: CGFloat = 0
    private var over: CGFloat { max(0, (natural - room).rounded(.up)) }
    @State private var store = ProfileStore.shared
    @State private var at = 0
    @State private var pick = (ProfileStore.shared.me.ground ?? ColourPick.field)[0]

    private var four: [ColourPick] { store.me.ground ?? ColourPick.field }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // THE BACKGROUND'S OWN COLOURS, one capsule each across the whole width as the picture sheet's row of three
            // (2 Dec: four circles parked at the left said nothing;
            // as the page's colours side by side, the one being changed ringed in black, they read as its parts)
            let slots = four.count + (four.count < 4 ? 1 : 0)
            let w = (width - 8 * CGFloat(slots - 1)) / CGFloat(slots)
            HStack(spacing: 8) {
                ForEach(0 ..< four.count, id: \.self) { k in
                    Button {
                        Feel.tap()
                        at = k
                        pick = four[k]
                    } label: {
                        Capsule().fill(four[k].color).frame(width: w, height: 44)
                            .overlay { if k == at { Capsule().strokeBorder(Palette.ink, lineWidth: 2) } }
                            .overlay { if k != at { Capsule().strokeBorder(Palette.ink.opacity(0.15), lineWidth: 0.5) } }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if four.count > 2 {
                            Button("Remove", role: .destructive) { remove(k) }
                        }
                    }
                    .accessibilityLabel("Background colour \(k + 1)")
                    .accessibilityValue(ColourNames.name(four[k]))
                    .accessibilityAddTraits(k == at ? .isSelected : [])
                    .accessibilityAction(named: "Remove") { if four.count > 2 { remove(k) } }
                }
                // another colour (four at most): the one being changed again, to be moved on the picker
                if four.count < 4 {
                    Button {
                        Feel.tap()
                        var g = four
                        g.append(pick)
                        store.set { $0.ground = g }
                        at = g.count - 1
                    } label: {
                        // (a glass capsule, never an empty outlined one, 12 Nov)
                        Icon5(key: "plus", ink: Palette.ink, size: 20)
                            .frame(width: w, height: 44)
                            .glassEffect(Glass.see.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a colour")
                }
            }
            .frame(width: width)
            ColourPicker(colour: Binding(get: { pick }, set: { c in
                pick = c
                set(c, keep: false)
            }), suggested: store.me.picture == nil ? store.me.colour : nil, width: width, wheel: wheel) { c in set(c, keep: true) }
            // THE STRENGTH, calm to strong; THE PACE, still to lively; THE SIZE of its colours, small to large. Each the
            // page behind following the finger, kept when it lifts; two plain words at the ends say what the drag does
            // (the three as one group, close together, so the sheet still ends above the tab buttons at 50%)
            VStack(spacing: 0) {
                dial(\.groundStrength, "Strength", "Calm", "Strong")
                dial(\.groundPace, "Pace", "Still", "Lively")
                dial(\.groundSize, "Size", "Small", "Large")
            }
        }
        .frame(width: width, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
            // (the wheel's own shrink added back: the same at every wheel size, so it settles at once)
            let n = (h + (ColourPicker.wheelD - wheel)).rounded()
            if n != natural { natural = n }
        }
    }
    /// the wheel's size: full, less what the room cannot hold, never under 112 (a sheet that small scrolls on the page)
    private var wheel: CGFloat { max(112, ColourPicker.wheelD - over) }
    /// one of the background's sliders over the Profile's own value at k (nil reads as the middle)
    private func dial(_ k: WritableKeyPath<ProfileStore.Me, Double?>, _ name: String, _ lo: String, _ hi: String) -> some View {
        Slider(value: Binding(get: { store.me[keyPath: k] ?? 0.5 }, set: { v in store.set({ $0[keyPath: k] = v }, keep: false) }),
               in: 0 ... 1) { Text(name) } minimumValueLabel: {
            // (the words at both ends one width, so the three tracks start and end on one line)
            Text(lo).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1).frame(width: endW, alignment: .leading)
        } maximumValueLabel: {
            Text(hi).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1).frame(width: endW, alignment: .trailing)
        } onEditingChanged: { on in
            if !on { store.set({ $0[keyPath: k] = store.me[keyPath: k] ?? 0.5 }, keep: true) }
        }
        .tint(Palette.ink)
        .controlSize(.small)
        .accessibilityValue("\(Int(((store.me[keyPath: k] ?? 0.5) * 100).rounded())) percent")
    }
    private func set(_ c: ColourPick, keep: Bool) {
        var g = four
        g[min(at, g.count - 1)] = c
        store.set({ $0.ground = g }, keep: keep)
    }
    private func remove(_ k: Int) {
        guard four.count > 2 else { return }
        Feel.lift()
        var g = four
        g.remove(at: k)
        store.set { $0.ground = g }
        at = min(at, g.count - 1)
        pick = g[at]
    }
}

/// YOUR STATS (the stats number's tap; the water at full): each group's title, then its rows, the name on the left
/// and the value on the right; in the "of 58" at 50%. A pull down puts it away.
struct ProfileStatsList: View {
    let width: CGFloat
    let room: CGFloat
    /// a pushed page's list running the screen's whole height: the room over where it starts (it scrolls on up under
    /// the head to the screen's top), under where it ends (on under the tab capsule to the screen's foot, the last row
    /// still coming up above the capsule) and at its sides (Apple's soft edge then runs side to side); 0: inside its room
    var top: CGFloat = 0
    var foot: CGFloat = 0
    var side: CGFloat = 0
    /// the page's name in the top row, its middle this far down: the list's own top bar, so Apple's soft edge runs
    /// under the whole row as the list goes up under it (nil: no bar)
    var title: String? = nil
    var titleY: CGFloat = 0
    @State private var numbers = ProfileNumbers.shared
    /// the gaps between the rows (EdgeRows): the list's visible height ends in one, whole rows only
    @State private var cuts: [CGFloat] = []
    /// the list is scrolled (its top goes out softly)
    @State private var scrolled = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let all = numbers.groups.map { ($0.title, $0.rows) } + numbers.sections.map { ($0.name, $0.rows) }
        // (running on under the capsule the list ends at the screen's foot, so it needs no whole-row end of its own)
        let h = foot > 0 ? room : EdgeRows.fit(room, cuts: cuts)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(all.enumerated()), id: \.offset) { i, g in
                    // (a size and a weight over its stats' bold names, so it still reads as their title)
                    Text(g.0).font(.title2.weight(.bold)).foregroundStyle(Palette.ink)
                        .padding(.top, i == 0 ? 8 : 36).padding(.bottom, 4)
                        .edgeRow()
                        .accessibilityAddTraits(.isHeader)
                    ForEach(g.1) { r in
                        // (at the accessibility text sizes the name over its value, the value to the right: side by side
                        // the value took the width and cut the name short)
                        let stacked = typeSize.isAccessibilitySize
                        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                        layout {
                            // (set as type: the stored name stays as the badges read it)
                            Text(PlacePageState.curled(r.label)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                                .lineLimit(stacked ? nil : 2).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: stacked ? 0 : 8)
                            // (a long value goes onto a second line, never cut off:)
                            value(r.value).lineLimit(stacked ? nil : 3).multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: stacked ? .infinity : nil, alignment: .trailing)
                                .layoutPriority(1)
                        }
                        .padding(.vertical, 6)
                        .frame(minHeight: 34)
                        .edgeRow()
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .padding(.bottom, 16)
            .coordinateSpace(name: EdgeRows.space)
            .onPreferenceChange(EdgeRows.self) { cuts = EdgeRows.cuts($0) }
        }
        .scrollTargetBehavior(GapSnap(cuts: cuts, off: foot > 0))
        .scrollBlur(underTabs: foot > 0)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > 1 }) { _, v in scrolled = v }
        // (the whole screen's height: its own room as the scroll's insets, and the page's own edge, not this mask)
        .modifier(TopBar(title: title, titleY: titleY, top: top))
        .modifier(FootBar(foot: foot)).safeAreaPadding(.horizontal, side)
        .mask(alignment: .top) {
            if top > 0 { Color.black } else {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: scrolled ? 20 : 0)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
            }
            }
        }
        .frame(width: width + 2 * side, height: h, alignment: .top)
        .frame(width: width + 2 * side, height: room, alignment: .top)
    }
    /// : the count in black, "of 58" at 50%; anything else as it is; never bold (the stat's name is)
    private func value(_ v: String) -> Text {
        // (a place's name set as type sets it: Saint-Symphorien-d’Ozon, not the typewriter's d'Ozon)
        let v = PlacePageState.curled(v)
        if let r = v.range(of: " of "), v[..<r.lowerBound].allSatisfy({ $0.isNumber || $0 == "," }) {
            return Text(v[..<r.lowerBound]).font(.body.monospacedDigit()).foregroundStyle(Palette.ink)
                + Text(" of " + v[r.upperBound...]).font(.body.monospacedDigit()).foregroundStyle(Palette.ink.opacity(0.5))
        }
        return Text(v).font(.body.monospacedDigit()).foregroundStyle(Palette.ink)
    }
}

/// A BADGE'S DISC: a full circle in its level's colour, no icon and no number on it. Lime, blue, silver (the palette's
/// grey), gold (its yellow), diamond (white under clear glass, the shine)
struct BadgeDisc: View {
    let level: Int
    let size: CGFloat
    static func colour(_ l: Int) -> Color { [Palette.lime, Palette.lime, Palette.blue, Palette.grey, Palette.yellow, Palette.white][min(max(l, 0), 5)] }
    var body: some View {
        Circle().fill(Self.colour(level))
            .overlay { if level >= 5 { Circle().fill(.clear).glassEffect(Glass.see, in: .circle) } }
            .overlay(Circle().inset(by: -0.25).stroke(Palette.ink.opacity(0.15), lineWidth: 0.5))
            .frame(width: size, height: size)
    }
}

/// YOUR BADGES (the badge levels' number; the water at full): three across, highest levels first, each its disc and
/// its name; a tap shows it alone (its level, what you have, what the next level needs, what it counts), the back
/// arrow returns to all of them
struct ProfileBadgesList: View {
    /// the badge page's count and its next level: sized as the app's big numbers, growing with the phone's text size
    @ScaledMetric(relativeTo: .largeTitle) private var haveBig: CGFloat = 44
    @ScaledMetric(relativeTo: .title2) private var nextBig: CGFloat = 22
    let width: CGFloat
    let room: CGFloat
    /// the room over, under and beside the grid when it runs the screen's whole height (as the Stats list's)
    var top: CGFloat = 0
    var foot: CGFloat = 0
    var side: CGFloat = 0
    /// the page's name in the top row, its middle this far down: the list's own top bar, so Apple's soft edge runs
    /// under the whole row as the list goes up under it (nil: no bar)
    var title: String? = nil
    var titleY: CGFloat = 0
    @State private var numbers = ProfileNumbers.shared
    @State private var edit = ProfileEdit.shared
    @State private var pos = ScrollPosition(edge: .top)
    /// more of the grid below the capsule's band (its foot fades out above it)
    @State private var moreBelow = true
    @Environment(\.dynamicTypeSize) private var typeSize
    private var open: String? {
        get { edit.badge }
        nonmutating set { edit.badge = newValue }
    }

    private var all: [Badge] { Self.order(numbers.earned) }
    static func order(_ earned: [Badge]) -> [Badge] {
        earned.sorted { $0.level != $1.level ? $0.level > $1.level : $0.name < $1.name }
    }
    /// THE FIRST SCREEN OF BADGE PICTURES MADE AHEAD: each is made on the main thread (its solid, the studio's light
    /// the first time, the render), 860 ms for the first and 40 to 80 ms for each after, so the Badges page froze for
    /// up to 2 s as it slid in. Made one at a time while the Profile sits still, they are there when it is tapped.
    @MainActor private static var warmed = false
    @MainActor static func prewarm(width: CGFloat, scale: CGFloat) async {
        guard !warmed else { return }
        let numbers = ProfileNumbers.shared
        for _ in 0 ..< 20 where !numbers.ready { try? await Task.sleep(for: .milliseconds(250)) }
        guard numbers.ready, !Task.isCancelled else { return }
        warmed = true
        let cell = (width - 2 * 12) / 3
        let px = Int((min(88, cell - 8) * scale).rounded())
        for b in order(numbers.earned).prefix(18) {
            guard !Task.isCancelled else { warmed = false; return }
            let form = BadgeArt.shared.form(b), level = BadgeLevel.of(b)
            if BadgeArt.shared.cached(form, level, px: px) == nil { _ = await BadgeArt.shared.image(form, level, px: px, scale: scale) }
            // (a breath between them, so a touch or a frame never waits behind more than one)
            try? await Task.sleep(for: .milliseconds(40))
        }
    }
    static func value(_ b: Badge, _ n: Int) -> String {
        switch b.unit {
        case .percent: return "\(n)%"
        case .km: return "\(n.formatted()) km"
        case .metres: return "\(n.formatted()) m"
        case .tenthDegrees: return String(format: "%.1f°", Double(n) / 10)
        case .count: return n.formatted()
        }
    }

    var body: some View {
        if let id = open, let b = all.first(where: { $0.id == id }) { one(b) } else { grid }
    }

    private var grid: some View {
        // (two to a row at the accessibility text sizes: in a third of the width the names broke inside words,
        // "Lan-guages", "Alpha-bets", and "Four hemisp…" was cut, 3 Dec)
        let cols = typeSize.isAccessibilitySize ? 2 : 3, gap: CGFloat = 12
        let cell = (width - CGFloat(cols - 1) * gap) / CGFloat(cols)
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: gap, alignment: .top), count: cols), spacing: 20) {
                ForEach(all) { b in
                    VStack(spacing: 8) {
                        BadgeArtView(badge: b, size: min(88, cell - 8), trim: true)
                        Text(PlacePageState.curled(b.name)).font(.subheadline).foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.center).lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                            // (a name may use half the gap on each side: "The Mediterranean" went onto two lines in
                            // its 128 pt cell while every other name was one; never smaller type, 25 Nov)
                            .frame(width: cell + gap)
                        // (its level in words, as the medal's colour alone said nothing: grey, blue and lime globes
                        // side by side with no key, critic 11 Dec)
                        Text(Badges.levelName[min(b.level, 5)]).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                            .lineLimit(1).padding(.top, -6)
                    }
                    .frame(width: cell)
                    .contentShape(Rectangle())
                    .onTapGesture { Feel.tap(); open = b.id }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(b.name), \(Badges.levelName[min(b.level, 5)])")
                    .accessibilityAddTraits(.isButton)
                }
            }
            .scrollTargetLayout()
            // (40 pt under the last row: at the end its names rest clear of the soft band over the capsule, where
            // they stood grey)
            .padding(.top, 8).padding(.bottom, foot > 0 ? 40 : 16)
        }
        .scrollTargetBehavior(.viewAligned)
        // (iOS's soft edge under the title cut the pictures at the bar's foot in a straight line while the names went
        // on under it: the page's own fade, TopBar's mask, takes both alike)
        .scrollBlur(underTabs: foot > 0, ownTop: title != nil)
        .scrollPosition($pos)
        #if DEBUG
        .onChange(of: ScrollTest.shared.y) { _, y in pos.scrollTo(y: y) }
        #endif
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self, of: {
            // (the rows snap to the top, so the scroll can stop short of its very end: within 24 pt of it is the end)
            $0.contentOffset.y + $0.containerSize.height - $0.contentInsets.bottom < $0.contentSize.height - 24
        }) { _, v in if v != moreBelow { withAnimation(Motion.quick) { moreBelow = v } } }
        .modifier(TopBar(title: title, titleY: titleY, top: top))
        .modifier(FootBar(foot: foot)).safeAreaPadding(.horizontal, side)
        .frame(width: width + 2 * side, height: room)
        // THE GRID'S FOOT (3 Dec): the badges' pictures take no part in Apple's soft edge under the capsule's band, so
        // a row stood cut by a straight line just over the capsule; while more is below
        // they fade out over the last 36 pt above the band, and the last row rests whole at the end
        .mask(alignment: .bottom) {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, moreBelow && foot > 0 ? .clear : .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 36)
                (foot > 0 && moreBelow ? Color.clear : Color.black).frame(height: foot)
            }
        }
    }

    /// A BADGE'S OWN PAGE: the badge as wide as the page lets it be, its name and level, what you have against the
    /// next level, the five levels with the one you are at, and, for a badge about a set of places, those places, the
    /// ones you have in black and the rest at 50%.
    private func one(_ b: Badge) -> some View {
        let next = b.steps.first { $0 > b.have }
        let ms = BadgeForm.members(b) ?? []
        let mine = ProfileNumbers.shared.mine
        let book = BadgeArt.shared.world.flatMap { BadgeStore.shared.book($0) }
        let names = ms.compactMap { cc in book?.world.places[cc].map { (cc, $0.n) } }.sorted { $0.1 < $1.1 }
        return ScrollView {
            VStack(spacing: 0) {
                BadgeLiveView(badge: b, size: min(width - 40, 300), hug: true)
                    .padding(.top, 4)
                Text(PlacePageState.curled(b.name)).font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center).padding(.top, 20)
                // its level, and the day it was reached where the app saw it
                Text(Badges.levelName[min(b.level, 5)] + (BadgeMoment.day(b.id, b.level).map { " on " + $0.formatted(.dateTime.day().month(.abbreviated).year().locale(Dates.locale)) } ?? ""))
                    .font(.body).foregroundStyle(Palette.ink.opacity(0.5)).padding(.top, 4)
                // what you have, and the next level's number at 50%
                (Text(Self.value(b, b.have)).font(.system(size: haveBig, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
                 + Text(next.map { " of " + Self.value(b, $0) + " for " + Badges.levelName[min(5, b.level + 1)] } ?? "")
                    .font(.system(size: nextBig, weight: .semibold, design: .rounded))
                    .foregroundStyle(Palette.ink.opacity(0.5)))
                    .monospacedDigit()
                    .padding(.top, 20)
                // THE FIVE LEVELS, each its number over its name: reached in black, still to come at 50%
                if b.steps.count == 5, typeSize.isAccessibilitySize {
                    // (at the accessibility text sizes one level a line, its name and its number: five across, a fifth
                    // of the width broke "10,000 km" inside its digits, 3 Dec)
                    VStack(spacing: 8) {
                        ForEach(0..<5, id: \.self) { i in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(Badges.levelName[i + 1]).font(.subheadline)
                                Spacer(minLength: 8)
                                Text(Self.value(b, b.steps[i])).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                            }
                            .foregroundStyle(Palette.ink.opacity(b.level > i ? 1 : 0.5))
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.top, 28)
                } else if b.steps.count == 5 {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<5, id: \.self) { i in
                            VStack(spacing: 2) {
                                Text(Self.value(b, b.steps[i])).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                                Text(Badges.levelName[i + 1]).font(.subheadline)
                            }
                            .foregroundStyle(Palette.ink.opacity(b.level > i ? 1 : 0.5))
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.top, 28)
                }
                // (a set's own sentence named every place again, with no word of which ones are yours)
                if names.isEmpty || b.family != "groups" {
                    Text(PlacePageState.curled(b.what)).font(.body).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center).padding(.top, 28)
                }
                // THE PLACES IT IS ABOUT: yours in black, the rest at 50%
                if !names.isEmpty, names.count <= 80 {
                    // (one column at the accessibility text sizes, so a name is never cut short)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: typeSize.isAccessibilitySize ? 1 : 2),
                              alignment: .leading, spacing: 12) {
                        ForEach(names, id: \.0) { cc, n in
                            Text(n).font(.body).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                                .foregroundStyle(Palette.ink.opacity(mine.contains(cc) ? 1 : 0.5))
                                .accessibilityLabel(n + (mine.contains(cc) ? ", stamped" : ", not yet"))
                        }
                    }
                    .padding(.top, 28)
                }
            }
            .frame(width: width)
            .padding(.bottom, 24)
        }
        .scrollBlur(underTabs: foot > 0)
        .scrollIndicators(.hidden)
        .modifier(TopBar(title: title, titleY: titleY, top: top))
        .modifier(FootBar(foot: foot)).safeAreaPadding(.horizontal, side)
        .frame(width: width + 2 * side, height: room, alignment: .top)
    }
}

/// a country's flag in a circle (the picture's and the sheets' own size); nothing when the flag is missing
/// A FLAG AS A FLAG (2 Dec): its own shape at 28 pt wide, never cut into
/// a circle, a hairline round it so a flag with white keeps its edge (on a black bar, a white one)
struct FlagRect: View {
    let cc: String
    var onBand = false
    var width: CGFloat = 28
    var body: some View {
        Group {
            if let f = Flags.row(cc.lowercased()) { f.resizable().interpolation(.high) } else { Color.clear }
        }
        .frame(width: width, height: width * 0.75)
        .overlay { if Flags.edged(cc) { Rectangle().strokeBorder((onBand ? Palette.white : Palette.ink).opacity(0.18), lineWidth: 0.5) } }
        .accessibilityHidden(true)
    }
}

struct FlagCircle: View {
    let cc: String
    let size: CGFloat
    var body: some View {
        Group {
            if let f = Flags.square(cc) { f.resizable().interpolation(.high).scaledToFill() } else { Palette.ink.opacity(0.5) }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().inset(by: -0.25).stroke(Palette.ink.opacity(0.15), lineWidth: 0.5))
    }
}

/// THE PICTURE SHEET (water at 50%): the colour picker, the picture above taking the colour as the finger moves; then
/// your nationalities' flags; a photo by tapping the picture itself while this is up (Apple's photo picker: no permission
/// asked, the photo's middle square kept).
/// No preset colours, no premium.
struct ProfilePictureSheet: View {
    let water: Water
    let width: CGFloat
    /// the height it has, from its top to 12 pt over the tab buttons
    var room: CGFloat = 0
    @State private var store = ProfileStore.shared
    @State private var edit = ProfileEdit.shared
    @State private var item: PhotosPickerItem?
    @State private var pick = ProfileStore.shared.me.colour ?? ProfilePictureSheet.start
    /// what the picker colours: the picture (false) or its letter (true)
    @State private var letter = false
    @State private var letterPick = ProfileStore.shared.me.letter ?? ColourPick(hue: 250, light: ColourPick.lightTop, strength: 0)

    /// THE SUGGESTED COLOUR, from what your profile already has: the strongest of your background's four
    private var suggested: ColourPick? {
        (store.me.ground ?? ColourPick.field).max { $0.strength * (1 - abs($0.light - 0.6)) < $1.strength * (1 - abs($1.light - 0.6)) }
    }
    /// the picker's spot before any colour is picked: the field at its full colour, the marker at its palest, where
    /// the picture is
    static let start = ColourPick(hue: 250, light: ColourPick.lightTop, strength: 1)

    /// the letter in the picture: the one typed, else your name's (or handle's) first
    private var shownLetter: String {
        let me = store.me
        let c = me.initial?.first ?? me.name.trimmingCharacters(in: .whitespaces).first ?? me.handle.first(where: { $0.isLetter })
        return c.map { String($0).uppercased() } ?? ""
    }

    var body: some View {
        // (2 Dec: one row of three across the whole width, Photo, Colour and Letter, the one in use
        // black; the wheel on the sheet's middle line with its lightness bar under it; your colours and flags spread
        // side to side; flags as flags; the letter itself can be changed)
        let mode = letter ? 2 : store.me.picture == "photo" ? 0 : 1
        // (the three parts stay at the top; the wheel and what is under it stand in the middle of the room left between
        // them and the tab buttons: set under the parts, they left 17 pt above the wheel and 93 pt of empty glass under
        // the colours, 11 Dec)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                target("Photo", on: mode == 0) { letter = false; edit.choosingPhoto = true }
                target("Colour", on: mode == 1) { letter = false; if store.me.picture != nil { store.set { $0.picture = nil } } }
                target("Letter", on: mode == 2) { letter = true; if store.me.picture != nil { store.set { $0.picture = nil } } }
            }
            .frame(width: width)
            VStack(spacing: 16) {
            ColourPicker(colour: Binding(get: { letter ? letterPick : pick }, set: { c in
                if letter { letterPick = c; store.set({ $0.letter = c }, keep: false) }
                else { pick = c; store.set({ $0.colour = c; $0.picture = nil }, keep: false) }
            }), suggested: suggested, width: width) { c in
                if letter { store.set { $0.letter = c } } else { store.set { $0.colour = c; $0.picture = nil } }
            }
            // (one picker for both, its marker going to the other's colour: rebuilt for each, the old one faded out
            // where it was as the new one faded in 30 pt higher, two wheels and two bars for ten frames, 11 Dec)
            if letter {
                // the letter itself: one character, typed in place; emptied, your name's first letter again
                // (the letter shows as itself, in the picture's own font: a typed one replaces it, never a placeholder)
                TextField("", text: Binding(get: { shownLetter }, set: { v in
                    let c = v.trimmingCharacters(in: .whitespaces).last.map { String($0).uppercased() }
                    store.set { $0.initial = c }
                }))
                    .font(Typeface.nature(36, relativeTo: .title))
                    .foregroundStyle(Palette.ink)
                    .accessibilityLabel("Letter")
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .frame(width: width, height: 44)
            } else if !edit.nationalities.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(edit.nationalities.enumerated()), id: \.element) { i, cc in
                        if i > 0 { Spacer(minLength: 8) }
                        Button {
                            Feel.tap()
                            store.set { $0.picture = "flag:" + cc }
                        } label: { FlagRect(cc: cc, width: 44).frame(height: 44) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Flag")
                    }
                }
                .frame(width: width, height: 44)
            }
            }
            .frame(width: width)
            .frame(minHeight: max(0, room - 44), alignment: .center)
        }
        .frame(width: width)
        .animation(Motion.quick, value: letter)
        // (a photo is chosen by the Photo part above or by tapping the picture itself while this sheet is up)
        .photosPicker(isPresented: Bindable(edit).choosingPhoto, selection: $item, matching: .images, photoLibrary: .shared())
        .onChange(of: item) { _, it in
            guard let it else { return }
            Task {
                if let d = try? await it.loadTransferable(type: Data.self) { Feel.tap(); await store.setPhoto(d) }
                else { Feel.refuse() }
                item = nil
            }
        }
    }
}

extension ProfilePictureSheet {
    /// one of the three parts: a third of the row each, black when in use
    func target(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { Feel.tap(); act() } label: {
            Text(t).font(.body.weight(.semibold)).foregroundStyle(on ? Palette.white : Palette.ink)
                .frame(width: (width - 16) / 3, height: 44)
                .background { if on { Capsule().fill(Palette.ink) } }
                .glassEffect(on ? Glass.see : PageGlass.control.interactive(), in: .capsule)
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// YOUR NATIONALITIES (water at 50%): the field to find one on top, then every country in one list. A passport you
/// hold is its own row where it always is, a black bar with white words (a run of them joined), never lifted to the top;
/// a tap puts one on or takes it off. The one the app shows (the first) says "Passport" under its name; another is made
/// it by its hold menu. You hold at most as many as the Profile's flags row shows side by side; at that many, the rest
/// are at half ink and refuse a tap.
struct NationalitiesSheet: View {
    let water: Water
    let map: MapController
    let width: CGFloat
    let room: CGFloat
    @State private var edit = ProfileEdit.shared
    @FocusState private var typing: Bool
    private var query: String { edit.query }

    static let rowH: CGFloat = 56

    private var cap: Int { ProfileEdit.passportCap(water.layout) }
    private var full: Bool { edit.nationalities.count >= cap }

    private var found: [(id: String, n: String)] {
        let q = query.trimmingCharacters(in: .whitespaces).townFolded
        guard let w = map.world else { return [] }
        // nothing typed: every country, the ones you have lived in first (the likeliest to be yours, 20 Nov), then the
        // rest A to Z; the ones you hold stay in that order with the rest (never lifted to the top)
        if q.isEmpty {
            let lived = { (id: String) in MarkStore.shared.state(.country(id)).lived }
            return w.places.filter { $0.id.count == 2 }
                .sorted { a, b in
                    let la = lived(a.id), lb = lived(b.id)
                    return la != lb ? la : a.n.localizedStandardCompare(b.n) == .orderedAscending
                }
                .map { (id: $0.id, n: $0.n) }
        }
        var start: [(String, String)] = [], inside: [(String, String)] = []
        for p in w.places {
            let f = p.n.townFolded
            if f.hasPrefix(q) { start.append((p.id, p.n)) }
            else if q.count >= 3, f.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { inside.append((p.id, p.n)) }
        }
        return Array((start.sorted { $0.1 < $1.1 } + inside.sorted { $0.1 < $1.1 }).prefix(5)).map { (id: $0.0, n: $0.1) }
    }

    var body: some View {
        // (picked passports are black bars side to side, joined, white words, a tap takes one off, never an X; flags as
        // flags, never circles; the list scrolls freely; typing keeps the water at 50%)
        ScrollView {
            // (made as they scroll in: every country's row and flag was made on the first open, the water and the numbers
            // standing still for 0.6 s)
            LazyVStack(spacing: 0) {
                TextField("", text: Binding(get: { edit.query }, set: { edit.query = $0 }),
                          prompt: Text("Add a passport").foregroundStyle(Palette.ink.opacity(0.5)))
                    .font(.body).foregroundStyle(Palette.ink)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { if let f = found.first(where: { !edit.nationalities.contains($0.id) }) { toggle(f.id) } }
                    .padding(.horizontal, 16)
                    .frame(minHeight: Self.rowH)
                ForEach(found, id: \.id) { f in row(f.id, f.n) }
            }
            .frame(width: width + 32)
        }
        .scrollBlur()
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        // (the water's width: the bars run side to side of it)
        .frame(width: width + 32, height: room)
        .offset(x: -16)
        .onChange(of: typing) { _, t in edit.searching = t }
    }

    private func row(_ cc: String, _ n: String) -> some View {
        let held = edit.nationalities.contains(cc)
        let shown = edit.nationalities.first == cc
        let ink = held ? Palette.white : Palette.ink.opacity(full ? 0.5 : 1)
        return HStack(spacing: 12) {
            FlagRect(cc: cc, onBand: held)
            VStack(alignment: .leading, spacing: 1) {
                Text(n).font(.body.weight(.semibold)).foregroundStyle(ink).lineLimit(2)
                if shown && edit.nationalities.count > 1 {
                    Text("Passport").font(.subheadline).foregroundStyle(Palette.white.opacity(0.5))
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: Self.rowH)
        .background(held ? Palette.ink : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { toggle(cc) }
        // (the one shown on the Profile is the first: another made it by its hold menu)
        .contextMenu {
            if held && !shown {
                Button("Show as passport") { show(cc) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(held ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(held ? "Takes it off" : "Adds it")
        .accessibilityAction(named: "Show as passport") { if held && !shown { show(cc) } }
    }

    private func show(_ cc: String) {
        var n = edit.nationalities.filter { $0 != cc }; n.insert(cc, at: 0)
        withAnimation(Motion.quick) { edit.setNationalities(n, map: map) }
    }
    private func toggle(_ cc: String) {
        if edit.nationalities.contains(cc) {
            Feel.lift()
            withAnimation(Motion.quick) { edit.setNationalities(edit.nationalities.filter { $0 != cc }, map: map) }
            return
        }
        guard !full else { Feel.refuse(); return }
        // (what is typed stays: the row turns black where it is, nothing jumps)
        Feel.tap()
        withAnimation(Motion.quick) { edit.setNationalities(edit.nationalities + [cc], map: map) }
    }
}


/// YOUR HOME (water at 50%, full while typing): the town you live in. Picked, it is its own row (its flag, its name,
/// "Home" under it, × to take it away) and the sheet goes; typed, the towns that match, the biggest first, as search
/// finds them
struct HomeSheet: View {
    let water: Water
    let width: CGFloat
    let room: CGFloat
    @State private var edit = ProfileEdit.shared
    @State private var store = ProfileStore.shared
    @State private var towns = TownIndex.shared
    @FocusState private var typing: Bool

    private var found: [TownIndex.Hit] {
        let q = edit.query.trimmingCharacters(in: .whitespaces)
        guard towns.ready else { return [] }
        if !q.isEmpty {
            // (a town's own districts, "Zürich (Kreis 11)", only when the town itself is not there: they took five of
            // the six rows under Zürich)
            let all = towns.hits(q, open: nil, limit: 12)
            let names = Set(all.map(\.name))
            return Array(all.filter { t in
                guard let i = t.name.firstIndex(of: "(") else { return true }
                return !names.contains(t.name[..<i].trimmingCharacters(in: .whitespaces))
            }.prefix(6))
        }
        // NOTHING TYPED: the likeliest homes at once, never one line on an empty sheet: the biggest towns of the
        // passport you show, else of a country you have lived in
        guard let cc = Self.likelyCountry, store.me.home == nil else { return [] }
        return towns.biggest(in: cc, count: 6)
    }
    private static var likelyCountry: String? {
        if let n = ProfileEdit.shared.nationalities.first { return n.lowercased() }
        return MarkStore.shared.marks.first { $0.key.kind == .country && $0.value.lived }?.key.id.lowercased()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let h = store.me.home {
                    HStack(spacing: 12) {
                        FlagRect(cc: h.cc)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(h.name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                            Text("Home").font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                        }
                        Spacer(minLength: 8)
                        Button {
                            Feel.lift()
                            withAnimation(Motion.quick) { store.set { $0.home = nil } }
                        } label: {
                            Icon5Still(key: "cross", progress: 0, ink: Palette.white, size: 13)
                                .frame(width: 24, height: 24).background(Palette.ink, in: .circle)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove")
                    }
                    .frame(minHeight: NationalitiesSheet.rowH)
                }
                TextField("", text: Binding(get: { edit.query }, set: { edit.query = $0 }),
                          prompt: Text(store.me.home == nil ? "Your town" : "Another town").foregroundStyle(Palette.ink.opacity(0.5)))
                    .font(.body).foregroundStyle(Palette.ink)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .submitLabel(.done)
                    // (Done keeps the town of exactly that name, else the words as typed)
                    .onSubmit {
                        let q = edit.query.trimmingCharacters(in: .whitespaces)
                        if let f = found.first(where: { $0.name.caseInsensitiveCompare(q) == .orderedSame }) ?? (q.isEmpty ? found.first : nil) { pick(f) }
                        else if !q.isEmpty { keepTyped(q) }
                    }
                    .frame(minHeight: NationalitiesSheet.rowH)
                ForEach(found, id: \.id) { t in
                    let cc = String(t.id.prefix { $0 != "/" }).lowercased()
                    HStack(spacing: 12) {
                        FlagRect(cc: cc)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            let country = Pin.countryNames[cc] ?? cc.uppercased()
                            Text(t.region.isEmpty || t.region == t.name ? country : "\(t.region), \(country)")
                                .font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: NationalitiesSheet.rowH)
                    .contentShape(Rectangle())
                    .onTapGesture { pick(t) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                }
                // WHAT YOU TYPED, AS IT IS (16 Sep, 16 Oct): a place not in the towns is kept in your words
                let q = edit.query.trimmingCharacters(in: .whitespaces)
                if !q.isEmpty, !found.contains(where: { $0.name.caseInsensitiveCompare(q) == .orderedSame }) {
                    Text(q).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: NationalitiesSheet.rowH, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { keepTyped(q) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Keeps it as you typed it")
                }
            }
            .scrollTargetLayout()
            .frame(width: width)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollBlur()
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: width, height: room)
        .onAppear { towns.load() }
        .onChange(of: typing) { _, t in
            edit.searching = t
            water.go(t ? .full : .half)
        }
    }

    /// a home in your own words: Apple's map finds where it is if it can (for Neighbours and Farthest from home);
    /// if not, it is kept by name and the badges measure from the passport you show
    private func keepTyped(_ q: String) {
        Feel.tap()
        edit.query = ""
        typing = false
        let cc = Self.likelyCountry ?? ""
        withAnimation(Motion.quick) { store.set { $0.home = .init(id: "typed:" + q, name: q, cc: cc, lat: 0, lon: 0) } }
        Task {
            if let p = try? await CLGeocoder().geocodeAddressString(q).first, let l = p.location {
                store.set { $0.home = .init(id: "typed:" + q, name: q, cc: (p.isoCountryCode ?? cc).lowercased(),
                                            lat: l.coordinate.latitude, lon: l.coordinate.longitude) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { edit.close(water: water) }
    }

    private func pick(_ t: TownIndex.Hit) {
        Feel.tap()
        let cc = String(t.id.prefix { $0 != "/" }).lowercased()
        edit.query = ""
        typing = false
        withAnimation(Motion.quick) { store.set { $0.home = .init(id: t.id, name: t.name, cc: cc, lat: t.lat, lon: t.lon) } }
        // (one home: picked, the sheet goes and the line under your passports says it)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { edit.close(water: water) }
    }
}


/// A PUSHED PAGE'S TOP ROW AS ITS LIST'S OWN BAR: the page's name in the middle of the head's row, the room down to where
/// the list starts; the list rests under it and goes up under it with Apple's soft edge over the whole row (it reached
/// only the status bar from a plain inset, and the badges' names went sharp across the title, 26 Nov)
struct TopBar: ViewModifier {
    let title: String?
    let titleY: CGFloat
    let top: CGFloat
    func body(content: Content) -> some View {
        if let title {
            // (rows gone above the list's top: the soft edge alone left them readable beside the title and through
            // the back circle; clear over the head's row, coming in over the room under it, as a place page's rows
            // under its circles)
            // (measured on the screen: the list's own frame does not start at the screen's top)
            // (laid out from the screen's top, 11 Dec: the list's frame starts under the bar, at `top`, so a mask the
            // frame's size had nothing over it, and everything that went up under the bar was cut there in a straight
            // line, through the Badges' top row and the letters of Stats' first; the fade runs from the title's foot
            // to where the lists' first rows rest, 8 pt under `top`, so a row at rest is whole)
            content.mask(alignment: .top) {
                GeometryReader { g in
                    let y0 = g.frame(in: .global).minY
                    VStack(spacing: 0) {
                        Color.clear.frame(height: titleY + 22)
                        // (eased at both ends: a straight ramp began as a faint line and met the list in a step)
                        LinearGradient(stops: [.init(color: .black.opacity(0), location: 0),
                                               .init(color: .black.opacity(0.12), location: 0.3),
                                               .init(color: .black.opacity(0.5), location: 0.6),
                                               .init(color: .black.opacity(0.88), location: 0.85),
                                               .init(color: .black, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: max(0, top + 8 - titleY - 22))
                        Color.black
                    }
                    .frame(height: g.size.height + max(0, y0), alignment: .top)
                    .offset(y: -max(0, y0))
                }
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: max(0, titleY - 22))
                    Text(title)
                        .font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .frame(height: 44)
                        .accessibilityAddTraits(.isHeader)
                    Color.clear.frame(height: max(0, top - titleY - 22))
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            content.safeAreaPadding(.top, top)
        }
    }
}

/// THE ROOM UNDER A PAGE THAT RUNS ON UNDER THE TABS (3 Dec): a clear bar the capsule's height, so the rows rest above
/// the capsule, scroll on under its glass, and take Apple's soft edge there, as under the head's title row (as
/// padding it had none: the rows stood sharp beside the capsule, cut by its rim)
struct FootBar: ViewModifier {
    let foot: CGFloat
    func body(content: Content) -> some View {
        if foot > 0 {
            content.safeAreaBar(edge: .bottom, spacing: 0) {
                // (iOS draws its soft edge only under a bar with something in it: a clear one got none; this one is
                // there and not seen, and as wide as the screen, past the page's side margins)
                Rectangle().fill(Palette.white.opacity(0.002)).frame(height: foot).frame(maxWidth: .infinity)
                    .padding(.horizontal, -40).allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}
