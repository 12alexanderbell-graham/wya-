import SwiftUI

/// REGIONS' LIST (BUILD-BOOK 6.3, as the old native app had it: RegionsList, map.js buildRegionList): the whole
/// screen, clear glass with the world under it, every country that has regions, by name; each row its square flag,
/// its name, and under it what its first level holds (, once you have). It starts 10 pt under the head and stops 10
/// pt above the tab bar, whole rows at rest, soft at both ends. The head's search is the list's search. The rows ride
/// the water's top edge as it comes up out of the capsule and go back down with it.
struct RegionsMenu: View {
    let water: Water
    let map: MapController
    let head: HeadState
    let form: Water.Form
    @State private var model = RegionsMenuModel.shared
    @State private var lifted: String?
    /// each row's frame on the screen, kept without redrawing anything (a page opened from a row grows out of it)
    @State private var frames = RowFrames()
    final class RowFrames { var byID: [String: CGRect] = [:] }

    static let rowH: CGFloat = 56

    var body: some View {
        let L = water.layout
        let restTop = L.headBottom + 10
        // whole rows only, so no row sits cut at rest (0.7); the list's foot (and its soft edge) is where they end
        let h = max(Self.rowH, ((L.capsule.minY - 10 - restTop) / Self.rowH).rounded(.down) * Self.rowH)
        let bottom = restTop + h
        // with the water's top while it comes and goes; under the head once it is up
        // (leaving for a stop the rows would still fit in, they go faster than the water, so the last of them is
        // through the foot by the time the water is three fifths of its way (it lingered in the
        // foot while the water slowed into its stop); riding its edge, the two at the top stayed in the 25% water and went
        // in one frame 0.6 s later, 11 Dec film)
        let end = L.top(water.stop) + 8
        let p = water.menuLeaving && !water.regions && end > restTop + 1
            ? max(0, min(1, (form.top + 8 - restTop) / (0.6 * (end - restTop)))) : 0
        let top = max(restTop, form.top + 8) + p * max(0, bottom - end)
        let rows = shownRows
        let found = regionHits
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    if rows.isEmpty, found.isEmpty, !query.isEmpty { missRow }
                    // (the countries you know first, then every other by name: with nothing between them the list
                    // read as the alphabet starting again after the United States, Abkhazia under it, 3 Dec; one empty
                    // row's height where each group starts, as Map settings keeps a gap between its groups, so the
                    // rows still rest whole)
                    let starts = query.isEmpty ? Self.groupStarts(rows) : []
                    ForEach(rows) { r in
                        if starts.contains(r.id) { Color.clear.frame(height: Self.rowH).accessibilityHidden(true) }
                        row(r)
                    }
                    // the regions anywhere whose name matches, under the countries (as the map's own search finds
                    // them): Bavaria from the list opens Germany's map on Bavaria
                    ForEach(found, id: \.key) { h in regionRow(h) }
                }
                .scrollTargetLayout()
            }
            .scrollBlur()
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .scrollTargetBehavior(RowSnap(row: Self.rowH))
            .frame(width: L.W - 2 * L.sheetInset, height: h)
            .position(x: L.W / 2, y: top + h / 2)
            .onChange(of: query) { _, q in
                if !q.isEmpty { RegionIndex.shared.load() }
                reader.scrollTo("top", anchor: .top)
            }
            .onChange(of: water.regions) { _, on in if on { lifted = nil; reader.scrollTo("top", anchor: .top) } }
        }
        // soft at the foot (above the tabs), never a straight cut (P3); the top is the scroll blur, as everywhere; the foot stays
        // where it is while the water moves, so rows going down with it leave through it
        .frame(width: L.W, height: L.H, alignment: .topLeading)
        .mask(alignment: .topLeading) {
            let mh = max(0, bottom - top)
            let f = mh > 0 ? min(0.5, 14 / mh) : 0.5
            LinearGradient(stops: [.init(color: .black, location: 0),
                                   .init(color: .black, location: 1 - f), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: L.W, height: mh)
                .offset(y: top)
                .frame(width: L.W, height: L.H, alignment: .topLeading)
        }
        .allowsHitTesting(water.menuShown)
        .task(id: MarkStore.shared.changes) { await model.recount(map: map) }
        .onAppear { model.build(map: map) }
        .accessibilityElement(children: .contain)
    }

    private var query: String {
        head.searching ? head.query.trimmingCharacters(in: .whitespaces) : ""
    }

    /// the rows as the search leaves them: what matches, names starting with what you typed first (the head's own
    /// search order), only countries of the list
    private var shownRows: [RegionsMenuModel.Row] {
        guard !query.isEmpty else {
            // (a continent picked from the zoom column's menu: its own countries, as the map shows only it; the whole
            // list again where it has none with regions)
            if let k = map.continent, MapController.continents.contains(k), let w = map.world {
                let own = model.rows.filter { w.inCont($0.place, k) }
                if !own.isEmpty { return Self.yoursFirst(own) }
            }
            return Self.yoursFirst(model.rows)
        }
        let byPlace = Dictionary(model.rows.map { ($0.place, $0) }, uniquingKeysWith: { a, _ in a })
        return SearchResults.matches(map: map, query: query).compactMap { byPlace[$0] }
    }

    /// THE COUNTRIES YOU KNOW FIRST: the countries you have stamped regions in lead, the most first; then the
    /// countries you have stamped; then every other, by name. Each group keeps the list's own A to Z within it
    static func yoursFirst(_ rows: [RegionsMenuModel.Row]) -> [RegionsMenuModel.Row] {
        return rows.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            if ra != rb { return ra < rb }
            if ra == 0, a.element.count != b.element.count { return a.element.count > b.element.count }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// the first row of each of yoursFirst's groups after the first (where the order starts again)
    static func groupStarts(_ rows: [RegionsMenuModel.Row]) -> Set<String> {
        var out = Set<String>(), last: Int?
        for r in rows {
            let k = rank(r)
            if let l = last, l != k { out.insert(r.id) }
            last = k
        }
        return out
    }
    static func rank(_ r: RegionsMenuModel.Row) -> Int {
        r.count > 0 ? 0 : MarkStore.shared.state(.country(r.id)).stamped ? 1 : 2
    }

    /// regions of every place whose name matches what was typed (the index the map's search reads)
    private var regionHits: [RegionIndex.Hit] {
        guard !query.isEmpty, let w = map.world else { return [] }
        return RegionIndex.shared.hits(query, limit: 6).filter { w.placeIndex[$0.place] != nil }
    }
    /// a region found: its country's flag, its name, its country under it; a tap opens the country's region map on it
    private func regionRow(_ h: RegionIndex.Hit) -> some View {
        let place = map.world?.placeIndex[h.place]
        let country = place.flatMap { map.world?.places[$0].n } ?? ""
        return HStack(spacing: 12) {
            Group {
                if let f = Flags.row(h.place.lowercased()) { f.resizable().interpolation(.high) } else { Color.clear }
            }
            .frame(width: 28, height: 21)
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(PlacePageState.curled(h.name)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                Text(PlacePageState.curled(country)).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        // (6 pt over and under: at the biggest type a row outgrew its 56 pt and its grey line touched the next name;
        // at the normal size the row is still 56, 25 Nov)
        .padding(.vertical, 6)
        .frame(minHeight: Self.rowH)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .contentShape(Rectangle())
        .onTapGesture { open(h) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(h.name), \(country)")
        .accessibilityHint("Opens its region map")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(h) }
    }
    private func open(_ h: RegionIndex.Hit) {
        guard let i = map.world?.placeIndex[h.place] else { Feel.refuse(); return }
        Feel.tap()
        if head.searching { head.searching = false }
        ContentView.openRegionMap(i, head: head, row: h.row, focus: h.id, map: map, card: true)
    }

    /// `note` in place of the row's count line (, as search's own rows say it)
    private func row(_ r: RegionsMenuModel.Row, note: String? = nil) -> some View {
        HStack(spacing: 12) {
            Group {
                if let f = Flags.row(r.flag) { f.resizable().interpolation(.high) } else { Color.clear }
            }
            .frame(width: 28, height: 21)
            .frame(width: 28, height: 28)
            // the picked row's flag lifts 4 pt and grows to 1.1 about its centre (A6.7's first frame)
            .scaleEffect(lifted == r.id ? 1.1 : 1)
            .offset(y: lifted == r.id ? -4 : 0)
            VStack(alignment: .leading, spacing: 1) {
                // (one line, so every row is the list's 56 pt step and none is cut at rest: a long name gets a
                // little smaller instead of a second line)
                Text(PlacePageState.curled(r.name)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                Text(note ?? r.sub).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(2)
                    .contentTransition(.numericText(value: Double(r.count)))
                    .animation(Motion.quick, value: r.count)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        // (6 pt over and under: at the biggest type a row outgrew its 56 pt and its grey line touched the next name;
        // at the normal size the row is still 56, 25 Nov)
        .padding(.vertical, 6)
        .frame(minHeight: Self.rowH)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [frames] in frames.byID[r.id] = $0 }
        .onTapGesture { pick(r) }
        // APPLE'S MENU ON A ROW (11.5), under the country's name: Open its region map · Open its page · Stamp ·
        // Wish (the words of the country's own hold menu; Add to a list waits for Lists)
        .contextMenu {
            Section(r.name) {
                Button("Open its region map") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pick(r) } }
                Button("Open its page") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        // (out of its row: it grew from a square in the map's middle, 2 Dec)
                        PlacePageState.shared.open(.country(r.id), name: r.name, country: r.id,
                                                   from: frames.byID[r.id] ?? CGRect(x: map.view.width / 2 - 22, y: map.view.height / 2 - 22, width: 44, height: 44))
                    }
                }
                let st = MarkStore.shared.state(.country(r.id))
                Button(st.stamped ? "Unstamp" : "Stamp", role: st.stamped ? .destructive : nil) {
                    ContentView.quickStamp(r.place, map: map)
                }
                // (as the country's own hold menu: Wish or Unwish, not while stamped)
                Button(st.wished ? "Unwish" : "Wish") {
                    Feel.tap()
                    Task {
                        if st.wished { await MarkStore.shared.unwish(.country(r.id), name: r.name) }
                        else { await MarkStore.shared.wish(.country(r.id), name: r.name) }
                    }
                }
                .disabled(st.stamped)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(r.name), \(r.sub)")
        .accessibilityHint("Opens its regions")
        .accessibilityAddTraits(.isButton)
    }

    /// nothing matches: the nearest country's own row, its line saying (as search's rows say it; a tap opens its
    /// regions), else (the old app's guessNode)
    @ViewBuilder private var missRow: some View {
        if let near = SearchResults.nearest(map: map, query: query).flatMap({ i in model.rows.first { $0.place == i } }) {
            row(near, note: "Did you mean?")
        } else {
            Text("No results").font(.body).foregroundStyle(Palette.ink)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: Self.rowH, alignment: .leading)
        }
    }

    /// a row tapped: its flag lifts, its region file starts loading, search closes; the flight into the country (6.4)
    private func pick(_ r: RegionsMenuModel.Row) {
        Feel.tap()
        withAnimation(Motion.quick) { lifted = r.id }
        if head.searching { head.searching = false }
        RegionsMenuModel.shared.load(r.flag)
        RegionsMenuModel.shared.onPick?(r)
    }
}

/// The menu's rows and their numbers, worked out once per launch (the list) and again as your region stamps change
/// (the numbers, off the main thread, reading only the files of countries you have stamped regions in).
@MainActor
@Observable
final class RegionsMenuModel {
    static let shared = RegionsMenuModel()
    struct Row: Identifiable, Equatable {
        let id: String
        let place: Int
        let name: String
        /// the place's id as the bundled files and flags name it (lower case)
        let flag: String
        let row: Int
        let total: Int
        /// the first level's word, singular and plural, lower case
        let one: String
        let many: String
        var count: Int
        /// , and once you have
        var sub: String {
            let n = "\(total.formatted()) \(total == 1 ? one : many)"
            return count > 0 ? n + " · \(count) stamped" : n
        }
    }
    private(set) var rows: [Row] = []
    @ObservationIgnored private var builtFor: ObjectIdentifier?
    /// what a picked row does (the flight, 6.4)
    @ObservationIgnored var onPick: ((Row) -> Void)?
    /// a country opened in Regions without the list (A6.14)
    @ObservationIgnored var openDirect: ((Int) -> Void)?

    /// every place the borders view draws that has a bundled first level, by name
    func build(map: MapController) {
        guard let w = map.world, builtFor != ObjectIdentifier(w) else { return }
        builtFor = ObjectIdentifier(w)
        let cat = RegionCatalog.shared
        var out: [Row] = []
        let last = UserDefaults.standard.dictionary(forKey: Self.countsKey) as? [String: Int] ?? [:]
        for (i, p) in w.places.enumerated() where !p.junk {
            let id = p.id.lowercased()
            guard let f = cat.first(id), f.level.n > 0 else { continue }
            out.append(Row(id: p.id, place: i, name: p.n, flag: id, row: f.row, total: f.level.n,
                           one: Self.word(f.level.one), many: Self.word(f.level.many), count: last[id] ?? 0))
        }
        rows = out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        Flags.prewarmRows(rows.map(\.flag))
    }
    /// small letters as an English word is, but a country's own word keeps its own
    static func word(_ w: String) -> String { w.unicodeScalars.allSatisfy(\.isASCII) ? w.lowercased() : w }
    /// the same word standing alone as a label (the region map's level line): its first letter capitalised
    static func label(_ w: String) -> String { let s = word(w); return s.prefix(1).uppercased() + s.dropFirst() }

    /// your number per country at its first level: the region stamps (`r:` keys) counted against each country's
    /// bundled units; with no region stamps nothing is read. Each file's region ids are read once, off the main thread,
    /// and only the ids are kept (the shapes are dropped), so a stamp later counts without reading anything again.
    func recount(map: MapController) async {
        build(map: map)
        let stamped = Set(MarkStore.shared.marks.compactMap { k, s in k.kind == .region && s.stamped ? k.id : nil })
        let places = rows.map { ($0.flag, $0.row) }
        let known = idsByPlace
        let counted: (counts: [String: Int], ids: [String: Set<String>]) = stamped.isEmpty ? ([:], [:]) : await Task.detached(priority: .utility) {
            var out: [String: Int] = [:], ids = known
            for (id, row) in places {
                if ids[id] == nil {
                    guard let url = Bundle.main.url(forResource: "\(id)-\(row)", withExtension: "wyar"),
                          let d = try? Data(contentsOf: url), let f = RegionFile(data: d) else { continue }
                    ids[id] = Set(f.ids)
                }
                let n = ids[id]?.intersection(stamped).count ?? 0
                if n > 0 { out[id] = n }
            }
            return (out, ids)
        }.value
        if !counted.ids.isEmpty { idsByPlace = counted.ids }
        var next = rows
        for i in next.indices { next[i].count = counted.counts[next[i].flag] ?? 0 }
        if next != rows { rows = next }
        UserDefaults.standard.set(counted.counts, forKey: Self.countsKey)
    }
    static let countsKey = "regions.menu.counts"

    /// each country's first-level region ids, once read
    @ObservationIgnored private var idsByPlace: [String: Set<String>] = [:]

    /// the search key over the menu: the first country the list still shows (a typo: the nearest one in the menu)
    func pickFirst(query: String, map: MapController) {
        let q = query.trimmingCharacters(in: .whitespaces)
        let byPlace = Dictionary(rows.map { ($0.place, $0) }, uniquingKeysWith: { a, _ in a })
        let near = SearchResults.nearest(map: map, query: q)
        guard let r = SearchResults.matches(map: map, query: q).lazy.compactMap({ byPlace[$0] }).first
                ?? near.flatMap({ byPlace[$0] }) else {
            Feel.refuse(); return
        }
        Feel.tap()
        load(r.flag)
        onPick?(r)
    }

    /// a country's region file read in the background (touch-down or tap), so the flight never waits on it
    func load(_ id: String) {
        guard let row = RegionCatalog.shared.first(id)?.row else { return }
        Task.detached(priority: .userInitiated) { _ = RegionCatalog.shared.file(id, row: row) }
    }
}

