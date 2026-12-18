import SwiftUI

/// THE STAMPED LIST (Part 4.6): every country you have stamped, one list sorted by name, in the water at full under
/// the caption (which stays). Opened and closed by the caption's number; a pull down closes it.
/// Rows 56 pt: the flag a 44 pt rounded square, the name 17 pt, under it how often (13 pt black 50%).
/// A row: tap = the card from the place on the map (the water at 25%, the camera framing it first); swipe right =
/// Details; swipe left = Unstamp; hold = Apple's menu. Black and white as Map settings and Details are.
/// A4.19: the rows arrive each in its own place, top down, 0.025 s apart (the first 15; the rest are simply there),
/// once the water is 80% of the way up: the flag grows about its own centre (smooth 0.26 s) and the words roll in once
/// the flag is past 60%; closing is the reverse, bottom row first, while the water goes down.
/// A4.20: an unstamped row's words roll out and its flag shrinks, then the rows below move up.
/// A4.21: Details from a row, the list leaving as one block through its bottom edge. Not here yet (logged): regions /
/// towns / things scopes, Show in passport.
struct StampedList: View {
    let water: Water
    let map: MapController
    let form: Water.Form
    /// where the caption's bottom is (the rows start 12 pt under it)
    let top: CGFloat
    @State private var marks = MarkStore.shared
    /// each row's frame on the screen, kept without redrawing anything (its page grows out of it)
    @State private var frames = RowFrames()
    final class RowFrames { var byID: [String: CGRect] = [:] }
    /// each place's latest year and verified, from the store
    @State private var info: [String: (year: Int?, verified: Bool)] = [:]
    /// A4.19: the rows whose flag is out, and whose words are
    @State private var flagOut: Set<String> = []
    @State private var wordsOut: Set<String> = []
    /// the rows on screen now (the ones that animate when the list closes)
    @State private var onScreen: Set<String> = []
    /// the water's top when the list appeared (its rise is measured from there)
    @State private var startTop: CGFloat?
    @State private var arrived = false
    @State private var openedAt = Date()
    /// A4.20: the rows as they were last, and the ones gone from the store still leaving
    @State private var last: [Row] = []
    @State private var kept: [Row] = []
    /// A4.21: how far the rows have dropped through the list's bottom edge
    @State private var listDrop: CGFloat = 0
    /// the rows moved off their top: the top's soft edge shows (Details' and Places' own rule)
    @State private var scrolled = false
    /// closing: where the list stood when it closed, kept while its rows drop out (it no longer rides the water down)
    @State private var pinnedY0: CGFloat?
    /// closing: the water's top when it began to go down (the rows' way out is measured on the water's own way)
    @State private var leaveFrom: CGFloat?
    /// the continent the list was opened on (nil: the world)
    @State private var scope: String?

    init(water: Water, map: MapController, form: Water.Form, top: CGFloat) {
        self.water = water; self.map = map; self.form = form; self.top = top
        _scope = State(initialValue: map.continent)
    }
    static let each = 0.26, gap = 0.025, animated = 15

    struct Row: Identifiable {
        let id: String
        let name: String
        let place: Int
        let line: String
        /// what the row is (7.6: in Places the list is the current map's towns and things, a collection's stops)
        var kind: Kind = .country
        /// the country whose flag the row shows
        var flag = ""
        /// an event stop's day, for the stops' order
        var day = ""
        enum Kind { case country, region, town, thing, stop, yours }
        /// a journey's row: its stop's own key (the row's id carries its place in the journey) and the stop
        var journey: HistoryTrack.Stop?
        var town: Bool { kind == .town }
        /// the place's own id (a journey's row id carries its stop; a country's flag, Details, Unstamp, the book and
        /// Share want the country's)
        var placeID: String { journey?.key.id ?? id }
        var key: PlaceKey { journey?.key ?? (kind == .country ? .country(id) : PlaceKey(kind == .region ? .region : kind == .town ? .town : kind == .yours ? .yours : .thing, id)) }
    }

    /// a row's words for how often: "Twice", ("" for once)
    private static func often(_ s: MarkState) -> String {
        s.visits <= 1 ? "" : s.visits == 2 ? " · Twice" : " · \(s.visits) times"
    }

    /// a row's line from its parts and how often (; "Twice" alone when it has no parts)
    private static func line(_ parts: [String], _ s: MarkState) -> String {
        let o = often(s)
        return (parts.filter { !$0.isEmpty } + (o.isEmpty ? [] : [String(o.dropFirst(3))])).joined(separator: " · ")
    }

    private var rows: [Row] {
        guard let w = map.world else { return [] }
        var index: [String: Int] = [:]
        for (i, p) in w.places.enumerated() { index[p.id] = i }
        // THE JOURNEY (13.4, the caption's number with history on): its stops in journey order, each with its day
        if journeyOn { return journeyRows(w) }
        // PLACES (7.6): the Stamped list scoped to the current map, as the caption's number counts it
        if map.placesMode { return placesRows(w, index) }
        // A COUNTRY'S REGION MAP (Regions, 4.6:): its regions you stamped at the level on screen
        if let sc = map.regionScene { return regionRows(sc, w) }
        return marks.marks.compactMap { k, s -> Row? in
            guard k.kind == .country, s.stamped, let i = index[k.id] else { return nil }
            // a continent picked: its stamps only (20.3.2), fixed as the list opened, so a row's flight (which leaves the
            // continent) never reflows the rows while they leave. Every stamp is a row; under Count = Countries the
            // caption's number leaves territories out
            if let c = scope, !w.inCont(i, c) { return nil }

            // "Lived" / "Twice" / "<n> times", the latest visit's year, "Verified" (no tick), joined by " · "; one visit
            // says nothing
            var parts = [s.lived ? "Lived" : s.visits <= 1 ? "" : s.visits == 2 ? "Twice" : "\(s.visits) times"]
            if let x = info[k.description] {
                if let y = x.year { parts.append("\(y)") }
                if x.verified { parts.append("Verified") }
            }
            let line = parts.filter { !$0.isEmpty }.joined(separator: " · ")
            return Row(id: k.id, name: w.places[i].n, place: i, line: line)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func regionRows(_ sc: RegionScene, _ w: World) -> [Row] {
        var index: [String: Int] = [:]
        for (u, id) in sc.unitIDs.enumerated() { index[id] = u }
        let flag = sc.place < w.places.count ? w.places[sc.place].id : ""
        return marks.marks.compactMap { k, s -> Row? in
            guard k.kind == .region, s.stamped, let u = index[k.id], u < sc.unitNames.count else { return nil }
            let line = s.lived ? "Lived" : s.visits <= 1 ? "" : s.visits == 2 ? "Twice" : "\(s.visits) times"
            return Row(id: k.id, name: RegionNames.english(sc.id, sc.unitNames[u]), place: sc.place, line: line, kind: .region, flag: flag)
        }
    }

    /// history is on: the list is the journey's
    private var journeyOn: Bool { water.historyUp && map.historyTrack != nil }
    /// THE JOURNEY'S ROWS (13.4): the stops in range, in order, the same place again as its own row; each row's line
    /// is the day it starts; a tap flies to that stop and history stays on
    private func journeyRows(_ w: World) -> [Row] {
        guard let t = map.historyTrack else { return [] }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "d MMM yyyy"
        var seen: [String: Int] = [:]
        return t.stops.map { s in
            var c = DateComponents(); c.year = s.from.y; c.month = s.from.m; c.day = s.from.d
            let day = Calendar(identifier: .gregorian).date(from: c).map { f.string(from: $0) } ?? ""
            let kind: Row.Kind = s.key.kind == .country ? .country : s.key.kind == .town ? .town : .thing
            let flag = s.place < w.places.count ? w.places[s.place].id : ""
            // (keyed by the stop itself, its place and the day it starts: a stop taken away moves the rows under it up,
            // never makes them new rows rolling in again)
            let base = "j|\(s.key.description)|\(s.from.y)-\(s.from.m)-\(s.from.d)"
            let k = seen[base, default: 0]; seen[base] = k + 1
            return Row(id: k == 0 ? base : "\(base)|\(k)", name: s.name, place: s.place, line: day, kind: kind, flag: flag,
                       day: "", journey: s)
        }
    }

    /// PLACES' ROWS (7.6): a collection's stops you stamped, by their day; with a country open its towns and things you
    /// stamped; otherwise (Everywhere, a continent, a world region) every town and thing you stamped on that map
    private func placesRows(_ w: World, _ index: [String: Int]) -> [Row] {
        if let c = map.setCollection {
            return c.items.compactMap { it -> Row? in
                let s = marks.state(it.key)
                // (a sea or a range is no country's: its row has no flag and no country, place -1)
                guard s.stamped, let i = it.cc.isEmpty ? -1 : index[it.cc] ?? index[it.cc.uppercased()] else { return nil }
                return Row(id: it.key.id, name: it.name, place: i, line: Self.line([CollectionStore.line(it)], s), kind: .stop,
                           flag: it.cc, day: it.date)
            }
            .sorted { ($0.day, $0.name) < ($1.day, $1.name) }
        }
        // (the indexes read once they have come: a thing or town not in a loaded country is named from them)
        _ = TownIndex.shared.ready; _ = ThingIndex.shared.ready
        TownIndex.shared.load(); ThingIndex.shared.load()
        let ids: Set<String>? = map.members(of: map.placesPick).map { Set($0.map { w.places[$0].id.lowercased() }) }
        let open = map.placeOpenID
        return marks.marks.compactMap { k, s -> Row? in
            guard s.stamped else { return nil }
            switch k.kind {
            case .town:
                let cc = String(k.id.prefix { $0 != "/" })
                guard ids?.contains(cc) ?? true, let i = index[cc] ?? index[cc.uppercased()] else { return nil }
                // the open country's scene first (its region), else the index
                let name: String
                var region: String
                if let sc = map.townScenes[cc], let j = sc.index[k.id] { name = sc.towns[j].name; region = sc.towns[j].region }
                else if let h = TownIndex.shared.hit(k.id) { name = h.name; region = h.region }
                else { return nil }
                // a region named in two languages: the first
                region = String(region.prefix { $0 != "/" })
                // (in English, as the town's card says it, 3 Dec: a stamped Bonn read Nordrhein-Westfalen)
                region = TownIndex.shared.regionName(region, cc: cc)
                let wherePart = cc == open ? region : [region, w.places[i].n].filter { !$0.isEmpty }.joined(separator: ", ")
                return Row(id: k.id, name: name, place: i, line: Self.line([wherePart], s),
                           kind: .town, flag: cc)
            case .thing:
                let found: (cc: String, name: String, what: String)?
                if let (cc, t) = ThingStore.shared.thing(k.id) { found = (cc, t.name, "") }
                else if let h = ThingIndex.shared.hit(k.id) { found = (h.file, h.name, "") }
                // a collection's stop that isn't among the things (a circuit): its collection's line
                else if let it = CollectionStore.shared.item(k) { found = (it.cc, it.name, CollectionStore.line(it)) }
                else { found = nil }
                guard let f = found, ids?.contains(f.cc) ?? true, let i = index[f.cc] ?? index[f.cc.uppercased()] else { return nil }
                let wherePart = f.cc == open ? "" : w.places[i].n
                return Row(id: k.id, name: f.name, place: i, line: Self.line([f.what, wherePart], s),
                           kind: .thing, flag: f.cc)
            case .yours:
                // your own places (7.8): the caption counts them, so the list holds them
                guard let o = OwnPlaces.shared.place(k.id), ids?.contains(o.cc) ?? true, let i = index[o.cc] ?? index[o.cc.uppercased()] else { return nil }
                return Row(id: k.id, name: o.name, place: i, line: (o.cc == open ? "Your place" : "Your place · \(w.places[i].n)") + Self.often(s),
                           kind: .yours, flag: o.cc)
            default: return nil
            }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let L = water.layout
        let y0 = pinnedY0 ?? top + 12
        // LEAVING WITH THE WATER (as Regions' rows, 11 Dec): the rows go by the water's own way, never by a clock of
        // their own: at least as far as the caption above them has come (`top` follows the water's top), and all of them
        // through the foot by three fifths of the water's way. (Their own 0.26 s drop fell behind the water's first
        // frames: its edge cut Algeria through its flag and "World 9 of 263" came down among the rows, 12 Dec film)
        let follow: CGFloat = {
            guard let y = pinnedY0, let a = leaveFrom else { return 0 }
            let end = L.top(water.stop)
            guard end - a > 20 else { return 0 }
            let p = max(0, min(1, (form.top - a) / (0.6 * (end - a))))
            return max(max(0, top + 12 - y), p * (L.capsule.minY - y))
        }()
        let bottom = L.capsule.minY - 24
        let h = max(60, bottom - y0)
        // whole rows only (0.7: nothing sits cut off at rest): the height ends between two rows, the soft edge lies
        // over their empty margins, and a scroll stops on a row boundary
        let n = max(1, Int((h - 8) / 56))
        let vh = CGFloat(n) * 56 + 8
        // (worked out once a pass: the body runs every frame the water moves, and the rows were built from every mark
        // and sorted six times in each)
        let rows = self.rows
        let listed = self.listed(rows)
        List {
            ForEach(listed) { r in
                row(r)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button { details(r) } label: { Text("Details") }.tint(Palette.ink)
                    }
                    // (no full swipe for Unstamp, 18 Dec: one long swipe took a stamp's whole Details with it; a swipe
                    // shows the red button, a tap on it unstamps, with its undo)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        // not the destructive role: that slides the row away at once; the row leaves by A4.20 (the
                        // same red as the destructive button)
                        Button { unstamp(r) } label: { Text("Unstamp") }.tint(Palette.red)
                    }
                    // A ROW'S HOLD MENU (11.5), under the place's name: Show on the map · Show in passport · Open its
                    // page | Details · Verify | Share | Unstamp (as the swipe; Apple's lists keep the swipe's red row
                    // in the menu too)
                    .contextMenu {
                        Section(r.name) {
                            Button("Show on the map") { open(r) }
                            // the passport on that stamp's page (11.5); the list closes first
                            if r.kind == .country {
                                Button("Show in passport") {
                                    water.closeList(to: .quarter)
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { BookState.shared.open(showing: r.placeID) }
                                }
                            }
                            Button("Open its page") { page(r) }
                        }
                        Section {
                            Button("Details") { details(r) }
                            if r.place >= 0 {
                                Button("Verify") {
                                    VerifyState.shared.open(r.key, name: r.name, place: r.place, water: water)
                                }
                            }
                        }
                        // offline for now: the app's own link and the name (11.7)
                        ShareLink(item: URL(string: r.kind == .country ? "wya://country/\(r.placeID)" : "wya://page/\(r.key.description)")!,
                                  subject: Text(r.name), message: Text(r.name)) {
                            Text("Share")
                        }
                        Button("Unstamp", role: .destructive) { unstamp(r) }
                    }
            }
        }
        // (a pull down from the list's top at full brings the water down, Water/WaterHandoff)
        .background(WaterHandoff(beside: true))
        .listStyle(.plain)
        // A4.21: the rows drop as one block down through the bottom edge (first tried row by row with a stagger:
        // List's own cell layout moved the rows over each other on the way)
        .compositingGroup()
        .offset(y: listDrop + follow)
        // the list's bottom soft edge (P3): rows scrolling and leaving go out through it, never cut by a hard line;
        // and once scrolled its top under the caption the same, as Details and Places have it (a row part way up was
        // sliced straight through its flag and name there, or left a thin strip of a flag)
        .mask(alignment: .top) {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: scrolled ? 20 : 0)
                Rectangle().frame(height: max(0, vh - 16 - (scrolled ? 20 : 0)))
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
            }
        }
        // a row going or coming: the rows below move by its height (A4.20; A4.19's own motion does the row itself)
        .animation(Motion.quick, value: listed.map(\.id))
        .scrollContentBackground(.hidden)
        .scrollBlur()
        .scrollIndicators(.hidden)
        .environment(\.defaultMinListRowHeight, 56)
        .contentMargins(.top, 0, for: .scrollContent)
        .contentMargins(.bottom, 8, for: .scrollContent)
        .scrollTargetBehavior(RowSnap(row: 56))
        .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y + $0.contentInsets.top > 1 }) { _, v in scrolled = v }
        .task(id: marks.changes) { info = await MarkStore.shared.listInfo() }
        .frame(width: L.W - 2 * L.sheetInset, height: vh)
        .position(x: L.W / 2, y: y0 + vh / 2)
        .allowsHitTesting(water.stampedList)
        .onAppear {
            startTop = form.top; openedAt = Date()
            Self.testDetails = { id in if let r = self.rows.first(where: { $0.id == id }) { details(r) } }
        }
        // the rows come once the water is 80% of the way up (from wherever it was when the list opened)
        .onChange(of: water.stampedList && form.top <= L.top(.full) + 0.2 * max(0, (startTop ?? form.top) - L.top(.full))
                  && !rows.isEmpty, initial: true) { _, go in
            if go && !arrived { arrive() }
        }
        .onChange(of: water.stampedList) { _, open in
            if open {
                // (back from a close still dropping: in place again at once, nothing dropped)
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { listDrop = 0; pinnedY0 = nil; leaveFrom = nil }
                startTop = form.top; openedAt = Date(); arrived = false
            } else { leave() }
        }
        // a row that comes while the list is up (an undo, a stamp elsewhere) arrives the same way; one that goes
        // (unstamped here or anywhere) leaves by A4.20: it stays on screen while its words roll out and its flag
        // shrinks, then the rows below move up (List's own removal would fade it)
        .onChange(of: rows.map(\.id)) { old, new in
            let gone = last.filter { !new.contains($0.id) }
            last = self.rows
            guard arrived else { return }
            let added = new.filter { !old.contains($0) }
            // the space opens first (List's insertion fades a row in: it must be blank then), then the row arrives
            for (k, id) in added.enumerated() {
                kept.removeAll { $0.id == id }
                flagOut.remove(id); wordsOut.remove(id)
                show(id, after: Self.each + Self.gap * Double(k))
            }
            for r in gone where flagOut.contains(r.id) || wordsOut.contains(r.id) || onScreen.contains(r.id) {
                kept.append(r)
                withAnimation(Motion.quick) { _ = wordsOut.remove(r.id) }
                withAnimation(.smooth(duration: Self.each)) { _ = flagOut.remove(r.id) }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.each) { kept.removeAll { $0.id == r.id } }
            }
        }
        .onAppear { last = self.rows }
    }

    /// the rows as shown: the store's, plus any still leaving
    /// (`last` too: on the first frame after the store drops a row, before onChange has put it in `kept`, it is still
    /// there, so List never removes it and puts it back)
    private func listed(_ rows: [Row]) -> [Row] {
        var ids = Set(rows.map(\.id))
        var out = rows
        for r in last + kept where !ids.contains(r.id) { out.append(r); ids.insert(r.id) }
        // (a journey keeps its order)
        if journeyOn { return out }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A4.19: top down, 0.025 s apart, the first 15 animated and the rest simply there.
    private func arrive() {
        arrived = true
        if Self.backFromDetails { Self.backFromDetails = false; rise(); return }
        let wait = 0.0
        for (i, r) in rows.enumerated() {
            if i < Self.animated { show(r.id, after: wait + Self.gap * Double(i)) }
            else { flagOut.insert(r.id); wordsOut.insert(r.id) }
        }
    }
    private func show(_ id: String, after d: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + d) {
            withAnimation(.smooth(duration: Self.each)) { _ = flagOut.insert(id) }
            // the words with the flag
            withAnimation(Motion.quick) { _ = wordsOut.insert(id) }
        }
    }
    /// CLOSING: the rows drop together down and out through the list's bottom soft edge, as for Details (A4.21),
    /// while the water goes down; the list stays where it stood, so its edge stays above the tabs. They went in one
    /// frame; now they leave through the edge
    private func leave() {
        let ids = rows.map(\.id)
        let shown = ids.filter { onScreen.contains($0) }
        for id in ids where !onScreen.contains(id) { flagOut.remove(id); wordsOut.remove(id) }
        arrived = false
        pinnedY0 = top + 12
        // going down with the water: the rows ride its way (`follow`); a close that leaves the water where it is (a
        // pull let go there) drops them on their own
        if water.layout.top(water.stop) - form.top > 20 { leaveFrom = form.top }
        else { withAnimation(Motion.quick) { listDrop = listHeight + 8 } }
        // the solar system comes back as soon as the last row has gone (Water's own timer is the cap)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.leaving(shown.count)) {
            guard !water.stampedList else { return }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) {
                for id in ids { wordsOut.remove(id); flagOut.remove(id) }
                listDrop = 0
                pinnedY0 = nil
                leaveFrom = nil
            }
            water.listLeaving = false
        }
    }
    /// how long the list stays on screen after it is closed, for its rows to leave
    static func leaving(_ rows: Int) -> Double { each + gap * Double(min(rows, animated)) + 0.05 }

    private func row(_ r: Row) -> some View {
        HStack(spacing: 12) {
            FlagSquare(id: r.kind == .country ? r.placeID : r.flag, side: 44)
            // (10 Dec: the app's one row picture, a 44 pt rounded square as Lists' rows, ListsView.rowPicture)
            .opacity(flagOut.contains(r.id) ? 1 : 0).transaction { $0.disablesAnimations = true; $0.animation = nil }  // (just there, never grown from a point, 8 Nov)
            // the words by the text roll (never scaled, never faded): a blank of the same length until they come
            let w = wordsOut.contains(r.id)
            VStack(alignment: .leading, spacing: 1) {
                // (the name semibold over its grey line, the one rule for such rows across the app, 25 Nov)
                Text(w ? r.name : Caption.blank(r.name, "\u{2002}")).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .contentTransition(.identity)
                if !r.line.isEmpty {
                    Text(w ? r.line : Caption.blank(r.line, "\u{2002}")).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                        .lineLimit(1)
                        .contentTransition(.identity)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 56)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onAppear { onScreen.insert(r.id) }
        .onDisappear { onScreen.remove(r.id) }
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [frames] in frames.byID[r.id] = $0 }
        .onTapGesture { open(r) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.line.isEmpty ? r.name : "\(r.name), \(r.line)")
        .accessibilityAddTraits(.isButton)
    }

    /// its page (16): grown out of its row, the list going down with the water under it and back up when it closes
    /// (it went down first and the page grew from a square in the map's middle, 2 Dec, as Regions' list now does)
    private func page(_ r: Row) {
        let cc = map.world.flatMap { w in r.place >= 0 && r.place < w.places.count ? w.places[r.place].id : nil } ?? r.id
        let from = frames.byID[r.id] ?? CGRect(x: map.view.width / 2 - 22, y: map.view.height / 2 - 22, width: 44, height: 44)
        // (after the hold menu has gone)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            PlacePageState.shared.open(r.key, name: r.name, what: r.kind == .country ? "" : r.line, country: cc, from: from)
        }
    }

    /// the card from the place: the water to 25%, the camera frames the place, then the card grows out of it
    private func open(_ r: Row) {
        Feel.tap()
        water.closeList(to: .quarter)
        // a journey's row: the camera frames that stop; history stays on, the water back at history height
        if let s = r.journey { map.frameHistoryStop(s); return }
        // a region: shown on its country's region map, as a region found by search
        if r.kind == .region, let sc = map.regionScene { map.openRegions(sc.place, row: nil, focus: r.id); return }
        // a town: the camera frames it and it darkens (as a town found by search)
        if r.town { map.showTown(file: String(r.id.prefix { $0 != "/" }), id: r.id); return }
        // a thing: its country opens and the camera comes close to it (as a thing found by search)
        if r.kind == .thing { map.showThing(file: r.flag.lowercased(), id: String(r.id.dropFirst(3))); return }
        // your own place: its country opens and the camera comes close to it, its mark pressed
        if r.kind == .yours { map.showOwn(r.id); return }
        // a collection's stop: the camera comes to it on the collection's map, its mark pressed for a moment
        if r.kind == .stop, let it = CollectionStore.shared.collection(map.placesCollection ?? "")?.items.first(where: { $0.key.id == r.id }) {
            let d: Float = 2
            map.thingPressed = it.id
            // (an area set's place: its own shape framed; no country is pressed with it)
            if r.place < 0 {
                let b = map.setScene?.box(it.id) ?? SIMD4(it.at.x - d, it.at.y - d, it.at.x + d, it.at.y + d)
                map.frameArea(SIMD4(Double(b.x), Double(b.y), Double(b.z), Double(b.w)))
            } else {
                map.showBox(SIMD4(it.at.x - d, it.at.y - d, it.at.x + d, it.at.y + d), place: r.place)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { if map.thingPressed == it.id { map.thingPressed = nil; map.needsFrame = true } }
            return
        }
        map.show(place: r.place, sheetTop: water.y(.quarter))
        // the card from the place once the camera has landed (show's flight is 0.8 s) and the water is at 25%, so
        // nothing moves into the card's way while it grows
        Self.openJob += 1
        let me = Self.openJob
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + 0.1) {
            // nothing else came meanwhile (another row, settings, Upload, a page, another mode's map, the list again)
            guard me == Self.openJob, let w = map.world, !water.settings, !water.upload, !water.stampedList, !water.details,
                  !PlacePageState.shared.isOpen, !map.placesMode, !map.pinsMode, map.regionScene == nil else { return }
            guard r.place < w.places.count else { return }
            Passport.shared.show(r.place, map: map, water: water)
        }
    }

    /// A4.21: Details over the list, in the same water. The rows go down and out through the list's bottom soft edge
    /// together (quick curve; the book's 0.025 s stagger is not kept, see `listDrop`), and only then Details come;
    /// closing them, the rows come back up through the edge (`rise`). (Details' own rows arriving from the swiped row's centre,
    /// A4.14, are not built: they are there in one frame once the list has gone.)
    private func details(_ r: Row) {
        Feel.tick()
        if r.kind != .country {
            DetailsState.shared.open(r.key, name: r.name, water: water)
            return
        }
        Self.backFromDetails = true
        // its Provinces read now, as the passport's card reads them: read only as Details opened, they came 0.6 s
        // after its rows, in one frame, over the Places heading (film 241)
        DetailsRegions.prefetch(r.placeID.lowercased())
        withAnimation(Motion.quick) { listDrop = listHeight + 8 }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.each) {
            DetailsState.shared.open(.country(r.placeID), name: r.name, water: water)
        }
    }
    /// back from Details: every row in, the ones on screen (the list starts at its top again) coming up through the
    /// bottom edge, nearest it first
    private func rise() {
        let ids = rows.map(\.id)
        flagOut = Set(ids); wordsOut = Set(ids)
        listDrop = listHeight + 8
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            withAnimation(Motion.quick) { listDrop = 0 }
        }
    }
    private var listHeight: CGFloat { max(60, water.layout.capsule.minY - 24 - (top + 12)) }
    @MainActor private static var openJob = 0
    /// Details were opened from a row: the list coming back rises instead of arriving (A4.21)
    @MainActor static var backFromDetails = false
    /// the test driver's way to swipe a row right (simulator checks: a synthesized drag does not trigger List swipes)
    @MainActor static var testDetails: ((String) -> Void)?

    /// A4.20: the row's words roll out and its flag shrinks into its own centre (0.26 s), then the stamp lifts and the
    /// rows below move up into its place
    private func unstamp(_ r: Row) {
        Feel.lift()
        if r.kind == .region {
            Task { await MarkStore.shared.unstamp(r.key, name: r.name) }
            return
        }
        if r.kind != .country {
            // with the country stamped only through it (7.4's unstamp rule)
            Task { await TownStamps.unstamp(r.key, name: r.name, cc: r.flag.lowercased()) }
            return
        }
        Task { await MarkStore.shared.unstamp(.country(r.placeID), name: r.name) }
    }
}

