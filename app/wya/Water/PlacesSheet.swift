import SwiftUI
import simd

/// PLACES' WATER. Laid out as Pins' water is, so the two read as one app: - THE MENU: on the name line, where Pins
/// says its map's name; under it the sets as rows, one under the other: the set's name, and at its right yours of it 
/// once you have one, and the arrow that says it opens. No icons, no tiles, no capsules, no count of every place
/// there is. - A SET (a row tapped): the caption says the set, yours of it and of how many; the back arrow at the
/// sheet's top left brings the menu back. Under the caption the set's own kinds as rows (Seas and oceans: Oceans,
/// Seas, Gulfs and bays, Straits), the one picked a black band edge to edge with white words, as the map shown in
/// Pins; a second tap shows all of the set again. Our twelve kinds are never a row: they file things. Where is the
/// map's job: a country tapped narrows the set to it.
struct PlacesSheet: View {
    let water: Water
    let map: MapController
    /// the caption's centre
    let captionY: CGFloat
    /// the water's top edge
    let top: CGFloat
    /// the caption's words are up (the back arrow is there with them, never alone)
    let captionUp: Bool

    static let rowH: CGFloat = 52
    /// the gaps between the rows, measured (EdgeRows): the list's visible height ends in one
    @State private var cuts: [CGFloat] = []
    /// the list is scrolled (its top goes out softly)
    @State private var scrolled = false
    /// the list's visible height at rest, kept while it is scrolled: scrolled, a lazy list measures only the rows near
    /// the view, whose gaps all lie past the room, and the fit fell back to the whole room, a sliver of the next row's
    /// photo under the soft foot (Mountain peaks scrolled four rows, 3 Dec)
    @State private var restFit: CGFloat?
    /// A ROW TAPPED: the list stays as it was until the falling water has taken it (the tapped place's country opens at once,
    /// and its own list came in over the old one on the way down, Milan's name through Rome's, 24 Dec)
    @State private var held: (rows: [PlacesRows.Row], places: [CollectionStore.Item])?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let L = water.layout
        let picked = map.placesPicked
        let store = CollectionStore.shared
        // (the name line as Pins has it: the water's top, never under the head)
        let lineTop = max(top, L.headBottom + 8)
        // (the menu's rows under; a set's kinds under its caption's count)
        // (the list begins `head` higher than its first row, so a row scrolled to its top keeps its photo whole)
        let head: CGFloat = 6
        let from = (picked ? captionY + 62 + Caption.footGrowth(typeSize) : lineTop + 20) - head
        let to = L.capsule.minY - 12
        // (the rows' room with the water at 50%, where they rest)
        let rest = to - (max(L.headBottom + 12 + 52, L.top(.half) + 72) + 62 + Caption.footGrowth(typeSize) - head)
        // (with the caption as the menu, the old menu's rows never show: for the moment before the first set was picked
        // they stood as a cloud of words over the caption's count, then slid away, filmed 11 Dec)
        let rows = !picked && Self.swipeCaption ? [] : held?.rows ?? PlacesRows.rows(map: map, water: water)
        ZStack(alignment: .topLeading) {
            // (the rows are there once the sets have been read, and only with room for one whole row at least; the
            // rest scroll, going out softly at the foot)
            let places = picked ? held?.places ?? Self.places(map: map) : []
            // A SET'S ROWS SLIDE WITH THE SWIPE: swiped to the next set, the caption rolled but the rows below were
            // the next set's in one frame; now the set's rows go out the way the finger went and the next set's come
            // in from the other side, inside the water's sides, as Lists' shelves do
            ZStack(alignment: .topLeading) {
            if store.ready, !rows.isEmpty || !places.isEmpty, to - from > 4 {
                // (whole rows where the water rests; on its way the rows go out at the soft foot as it reaches them: fitted at
                // every height, each went whole in one frame, 24 Dec)
                let shown = min(to - from, scrolled ? restFit ?? (to - from) : EdgeRows.fit(max(rest, to - from), cuts: cuts))
                ScrollView(.vertical) {
                  VStack(spacing: 8) {
                    if !rows.isEmpty {
                    // (25 Nov alignment pass: three, six or nine of them go three a line, each word over a tab's icon,
                    // when every one fits a tab's part: World Heritage's Cultural, Natural stood over Mixed alone)
                    // (at big type sizes, too wide for the tabs' parts, they stay three a line across the water before
                    // ever going two over one, 25 Nov)
                    let tab = (L.capsule.width - 8) / 3, full = L.W - 2 * L.sheetInset - 24
                    let onTabs = rows.count % 3 == 0 && !rows.contains { Self.wide($0.title, small: picked, part: tab) }
                    let three = onTabs || (rows.count % 3 == 0 && !rows.contains { Self.wide($0.title, small: picked, part: full / 3) })
                    let w = onTabs ? 3 * tab : full
                    setGrid(rows, columns: three ? 3 : rows.contains { Self.wide($0.title, small: picked, part: w / 2) } ? 1 : 2, width: w, small: picked)
                    .padding(.vertical, 4)
                    .edgeRow()
                    }
                    // A SET'S PLACES: the best known first, each its name and its country; a tap shows it on the map,
                    // the water at 25% (12 pt between rows: a gap for the list's end to fall in, so it ends on a
                    // whole row, PL7)
                    LazyVStack(spacing: 12) {
                        ForEach(places, id: \.id) { it in
                            Button {
                                Feel.tick()
                                held = (rows, places)
                                water.go(.quarter)
                                Self.show(it, map: map)
                            } label: {
                                HStack(spacing: 12) {
                                    // (a country open, a place with no photo shows its first letter, not that country's
                                    // flag again, 3 Dec: Caserta's palace stood as Italy's flag in Italy's list)
                                    SetPlaceThumb(own: it.photo, thing: it.id, cc: it.cc, flag: map.placeOpen == nil,
                                                  letter: map.placeOpen == nil ? nil : it.short)
                                    VStack(alignment: .leading, spacing: 2) {
                                        // (a row's name semibold over its grey second line, as Regions' countries and Pins' maps, 25 Nov)
                                        Text(PlacePageState.curled(it.short)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                                        let land = Self.country(it, map: map)
                                        if !land.isEmpty { Text(PlacePageState.curled(land)).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1) }
                                    }
                                }
                                // (16 pt inside the water, as Pins' maps, Map settings and Regions: the photos stood
                                // 8 pt further in than every other sheet's rows, 25 Nov)
                                .padding(.horizontal, 16)
                                .frame(maxWidth: .infinity, minHeight: Self.rowH, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            // ITS PHOTO'S SOURCE: held, the row offers the photo's own page on Commons, its author
                            // and licence
                            .contextMenu {
                                if let f = SetPlaceThumb.file(own: it.photo, thing: it.id), let u = SetPlaceThumb.page(f) {
                                    Link("Photo on Wikimedia Commons", destination: u)
                                }
                            }
                            .edgeRow()
                        }
                    }
                  }
                  // (a pull down at the rows' top brings the water down, as every other sheet's rows do: here the rows
                  // took it and bounced, and Places stood at 50% whatever the finger did, 12 Dec)
                  .background(WaterHandoff())
                  .padding(.top, head)
                  .coordinateSpace(name: EdgeRows.space)
                  .onPreferenceChange(EdgeRows.self) { v in
                      cuts = Self.steadyCuts(v)
                      if !scrolled { restFit = EdgeRows.fit(max(rest, to - from), cuts: cuts) }
                  }
                }
                // WHOLE ROWS ONLY: the visible height ends in the gap between two rows, as Details' does, its 16 pt
                // soft foot over that gap, and a scroll stops on a gap (it ended part way through under a long fade)
                .scrollBlur()
                .scrollIndicators(.hidden)
                .mask(alignment: .top) {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            // (no deeper than the gap over a row's photo: at 20 pt it greyed the first photo's top at rest, 24 Dec)
                            .frame(height: scrolled ? head : 0)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                    }
                }
                // (not while the water moves: snapped again at every height, a scrolled list stood still on the screen and
                // the caption came down over its rows, 24 Dec)
                .scrollTargetBehavior(GapSnap(cuts: cuts, off: to - from < rest - 1))
                .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > 1 }) { _, v in scrolled = v }
                .frame(width: L.W - 2 * L.sheetInset, height: shown)
                .position(x: L.W / 2, y: shown / 2)
                .allowsHitTesting(water.stop == .half)
                .id(map.placesSet)
                // (in place with Reduce Motion)
                .transition(Motion.reduce ? .opacity : .asymmetric(insertion: .modifier(active: PlacesSlide(on: true, leaving: false, w: L.W),
                                                             identity: PlacesSlide(on: false, leaving: false, w: L.W)),
                                        removal: .modifier(active: PlacesSlide(on: true, leaving: true, w: L.W),
                                                           identity: PlacesSlide(on: false, leaving: true, w: L.W))))
            }
            }
            .frame(width: L.W, height: L.H, alignment: .topLeading)
            .clipShape(SidesBand(inset: L.sheetInset))
            // (Places opening on its set is a switch, not a swipe: the rows are there at once; they slid in from the right over
            // empty water, 24 Dec film)
            .animation(Self.opening ? nil : Motion.chrome, value: map.placesSet)
            // (the water's height is given to all of them from out here: rows on their way out no longer hear where the water
            // is, and stood at their old height, under the new caption, while the sheet fell round them, 24 Dec)
            .geometryGroup()
            .offset(y: from)
            .softAboveTabs(L)
            if picked, captionUp, !Self.swipeCaption {
                // the back arrow, as on Map settings' pages: 22 pt in a 44 pt square, on the caption's name's line
                // (the menu's rows need the water at 50%: a set that sent it down to 25% brings it back up with them)
                Button { Feel.tap(); map.clearPlacesSet(); if water.stop == .quarter { water.go(.half) } } label: {
                    Icon5(key: "back", ink: Palette.ink, size: 22).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .position(x: L.sheetInset + 8 + 22, y: captionY - 41)
            }
        }
        .frame(width: L.W, height: L.H, alignment: .topLeading)
        .transaction { $0.animation = nil }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onChange(of: to - from > 4) { _, on in if !on { held = nil } }
        .onChange(of: water.stop) { _, v in if v != .quarter { held = nil } }
        .onAppear { ThingIndex.shared.load(); CollectionStore.shared.load() }
        // (the caption as the menu: Places opens on a set as soon as the sets are read; never the old menu)
        .task(id: "\(store.ready)|\(picked)") {
            guard Self.swipeCaption, store.ready, !map.placesPicked, map.placesMode else { return }
            Self.step(0, map: map)
        }
    }

    /// the gaps between the rows, from rows that stand where a list's rows stand: a row a lazy list has only just made can
    /// report itself far below its place for a frame (the fifth of Mountain peaks at 525 under the fourth's 244, 3 Dec),
    /// and when its true place never came the list was fitted short, two or three rows over empty glass at 50%; a row
    /// further past the one before than any gap the list has is left out, and the list is taken to go on past it
    static func steadyCuts(_ rects: [CGRect]) -> [CGFloat] {
        let all = rects.filter { $0.height > 0 }.sorted { $0.minY < $1.minY }
        var keep: [CGRect] = []
        for (i, r) in all.enumerated() {
            if let last = keep.last, r.minY > last.maxY + 40 {
                // (rows scrolled out at the top, let go of by the lazy list, under the word that stays: Cities' first row
                // gone, the list was taken to end at "Capitals", and scrolled a row it rolled back to its top by itself,
                // 24 Dec. Two rows standing together say the pitch, and the ones let go of are put back by it)
                guard i + 1 < all.count, all[i + 1].minY <= r.maxY + 40, all[i + 1].minY - r.minY > 20 else { break }
                let pitch = all[i + 1].minY - r.minY
                let gone = max(0, Int(((r.minY - last.maxY) / pitch).rounded(.down)))
                for k in stride(from: gone, to: 0, by: -1) { keep.append(r.offsetBy(dx: 0, dy: -CGFloat(k) * pitch)) }
            }
            keep.append(r)
        }
        var c = EdgeRows.cuts(keep)
        if keep.count < all.count, let end = c.last { c.append(end + 1000) }
        return c
    }

    /// THE CAPTION IS THE MENU: Places opens on a set and the caption is swiped from set to set. (The test switch can
    /// still turn it off to see the old menu.)
    static var swipeCaption: Bool { UserDefaults.standard.object(forKey: "wya.placesSwipe") as? Bool ?? true }
    /// the set after (1) or before (-1) the one shown, round the menu's order; 0 the last one looked at (or the first)
    /// the last set step went forward (the next set: rows out to the left, in from the right)
    @MainActor static var forward = true
    /// Places is opening on the set last looked at (nobody swiped to it)
    @MainActor private static var opening = false
    @MainActor static func step(_ by: Int, map: MapController) {
        let menu = CollectionStore.shared.menu
        guard !menu.isEmpty else { return }
        let last = UserDefaults.standard.string(forKey: "wya.placesLast")
        let now = map.placesPicked ? map.placesSet : (last.flatMap { menu.contains($0) ? $0 : nil } ?? menu[0])
        let i = menu.firstIndex(of: now) ?? 0
        let next = menu[(i + by + menu.count) % menu.count]
        if by != 0 { Feel.tick() }
        forward = by >= 0
        if by == 0 {
            opening = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { opening = false }
        }
        map.showPlacesSet(next)
        UserDefaults.standard.set(next, forKey: "wya.placesLast")
    }
    /// the sets (or a set's kinds) in rows of `columns` equal parts, each word whole in the middle of its part
    @ViewBuilder private func setGrid(_ rows: [PlacesRows.Row], columns: Int, width: CGFloat, small: Bool) -> some View {
        let lines = stride(from: 0, to: rows.count, by: columns).map { Array(rows[$0 ..< min($0 + columns, rows.count)]) }
        VStack(spacing: 0) {
            ForEach(lines.indices, id: \.self) { k in
                HStack(spacing: 0) {
                    ForEach(lines[k]) { r in
                        Button { Feel.tick(); r.act() } label: {
                            Text(r.title)
                                .font(small ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                                .foregroundStyle(r.on ? Palette.white : Palette.ink)
                                .lineLimit(1).fixedSize()
                                .padding(.horizontal, 12).frame(height: 34)
                                .background { if r.on { Capsule().fill(Palette.ink) } }
                                // (the chosen one just appears, as Pins' chips since 21 Nov: under the sheet's animation
                                // the black chip faded in over five frames, "Natural" unreadable grey on grey, 25 Nov)
                                .transaction { $0.animation = nil }
                                .frame(width: width / CGFloat(columns), height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .accessibilityLabel(r.count.isEmpty ? r.title : r.title + ", " + r.count)
                        .accessibilityAddTraits(r.on ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
        }
        .frame(width: width)
    }
    private static func wide(_ t: String, small: Bool, part: CGFloat) -> Bool {
        // (measured at the size the sheet draws: its type stops at xxxLarge)
        let cat = UIApplication.shared.preferredContentSizeCategory
        let f = UIFont.preferredFont(forTextStyle: small ? .subheadline : .body,
                                     compatibleWith: UITraitCollection(preferredContentSizeCategory: cat > .extraExtraExtraLarge ? .extraExtraExtraLarge : cat))
        let bold = UIFont.systemFont(ofSize: f.pointSize, weight: .semibold)
        return (t as NSString).size(withAttributes: [.font: bold]).width + 24 > part
    }

    /// the picked set's places (its kind's, when one is picked), in the set's own order (best known first); 300 at most
    static func places(map: MapController) -> [CollectionStore.Item] {
        // (the capitals are their own list, each keyed as its town)
        let kind = map.placesKind, capitals = kind == CollectionStore.capitals
        // (Cities has no list of its own, every town being one: the cities people know, the marks its map shows, 25 Nov:
        // "Cities 2" stood over one word and empty glass, where every other set listed its places)
        let id = capitals ? CollectionStore.capitals
            : map.placesSet == CollectionStore.towns ? CollectionStore.famousCities : map.placesSet
        guard let c = CollectionStore.shared.collection(id) else { return [] }
        let all = c.items.lazy.filter { capitals || kind == nil || $0.type == kind }
        // (a country open: only its own, as the caption counts them, 26 Nov: France's Cities had listed Paris, London and
        // Rome; Cities in a country with no city people know lists its capital)
        if let i = map.placeOpen, let w = map.world, i < w.places.count {
            let cc = w.places[i].id.lowercased()
            let mine = { (it: CollectionStore.Item) in it.cc == cc || it.ccs.contains(cc) }
            let own = Array(all.filter(mine).prefix(300))
            if own.isEmpty, id == CollectionStore.famousCities, let caps = CollectionStore.shared.collection(CollectionStore.capitals) {
                return caps.items.filter(mine)
            }
            return own
        }
        // (a continent picked: only its own, as the caption counts them)
        if !capitals, id == map.placesSet, let k = map.continent, let sc = map.setCollection, sc.scope == k {
            return Array(sc.items.lazy.filter { kind == nil || $0.type == kind }.prefix(300))
        }
        // (Cities, the capitals, or a set with no countries to cut by: its places in that continent, by their country)
        if let k = map.continent, MapController.continents.contains(k), let w = map.world {
            let inK = { (cc: String) in (w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()]).map { w.inCont($0, k) } ?? false }
            return Array(all.filter { inK($0.cc) || $0.ccs.contains(where: inK) }.prefix(300))
        }
        return Array(all.prefix(300))
    }
    /// a row tapped: the place on the map, then its card. A city is a town, its own country opened round it as a city
    /// found by search is (Cities has no list of its own to find it in: a tap on Rome sent the water down and nothing
    /// more, 24 Dec)
    static func show(_ it: CollectionStore.Item, map: MapController) {
        let capitals = map.placesKind == CollectionStore.capitals
        if !capitals, map.placesSet == CollectionStore.towns {
            guard let k = it.own ?? (it.id.hasPrefix("t:") ? it.id : nil), k.hasPrefix("t:") else { Feel.refuse(); return }
            let key = String(k.dropFirst(2))
            if let h = TownIndex.shared.hit(key) { map.showTown(file: h.file, id: h.id); return }
            let parts = key.split(separator: "/", maxSplits: 1)
            guard parts.count == 2 else { Feel.refuse(); return }
            map.showTown(file: String(parts[0]), id: String(parts[1]))
            return
        }
        map.showSetPlace(capitals ? CollectionStore.capitals : map.placesSet, id: it.id)
    }
    /// its country, or the two it lies between; a sea or a range says none
    static func country(_ it: CollectionStore.Item, map: MapController) -> String {
        let named = { (cc: String) -> String? in map.world.flatMap { w in (w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()]).map { w.places[$0].n } } }
        let ccs = (it.ccs.isEmpty ? [it.cc] : it.ccs).compactMap(named)
        // (never a count of one: the one left is named, in the card's own form, 2 Dec: the Dead Sea's row counted its
        // third country where its card named all three)
        // (a place that is a country of the map itself, by its name, says whose it is, as Guam says the United States:
        // Greenland's row named Greenland again)
        let one = it.ccs.count <= 1 ? (it.ccs.first ?? it.cc) : ""
        if ccs == [it.name], let s = Territories.sovereign[one], let n = named(s) { return n }
        // (a country open, a place only in it says its region, not the country the caption already names, 3 Dec: Italy's
        // 62 World Heritage sites each named Italy under their names; Pompei now reads Campania, Rome Lazio)
        if !one.isEmpty, let i = map.placeOpen, let w = map.world, i < w.places.count, w.places[i].id.lowercased() == one.lowercased() {
            return region(it, cc: one.lowercased())
        }
        let sorted = ccs.sorted()
        return sorted.count <= 3 ? sorted.joined(separator: ", ") : sorted.prefix(2).joined(separator: ", ") + " and \(sorted.count - 2) more"
    }
    /// a place's region in its own country, by the nearest town (empty when none is known); kept per place
    @MainActor private static var regions: [String: String] = [:]
    @MainActor static func region(_ it: CollectionStore.Item, cc: String) -> String {
        let lat = EqualEarth.lat(y: Double(it.at.y)), lon = EqualEarth.lon(x: Double(it.at.x), lat: lat)
        return region(key: it.id, name: it.short, cc: cc, lat: lat, lon: lon)
    }
    /// the same for any place by its point (a thing found in search: its row says its region, as a town's does)
    @MainActor static func region(key: String, name: String, cc: String, lat: Double, lon: Double) -> String {
        if let r = regions[key] { return r }
        // (before the towns are read: the region its outline names in English, at once, so a row never comes up bare
        // and fills a moment later where the outline alone can say it; kept only once the towns can check it)
        guard TownIndex.shared.ready else {
            if case .found(let u) = RegionShapes.shared.unit(cc, lat: lat, lon: lon), let e = RegionShapes.shared.english(cc, u) {
                return e == name ? "" : e
            }
            return ""
        }
        // the region whose outline holds the place, where the country's outlines are read (3 Dec: Yellowstone said
        // Montana, its nearest town across the line; the park is in Wyoming), named as its towns inside it name it
        switch RegionShapes.shared.unit(cc, lat: lat, lon: lon) {
        case .pending: break
        case .found(let u):
            let k = cos(lat * .pi / 180)
            let town = TownIndex.shared.nearest(lat: lat, lon: lon, count: 40).first { t in
                guard t.file.lowercased() == cc, !t.region.isEmpty else { return false }
                let dy = t.lat - lat, dx = (t.lon - lon) * k
                return dx * dx + dy * dy < 9 && RegionShapes.shared.unit(cc, lat: t.lat, lon: t.lon).id == u.id
            }
            // (in English where the country's records name it, 3 Dec: Germany's list said Bavaria beside
            // Nordrhein-Westfalen, its towns filed in both languages; without its level's word, Akita not Akita Prefecture)
            let said = RegionShapes.shared.english(cc, u) ?? town.map { TownIndex.shared.regionName($0.region, cc: cc) } ?? u.name
            let r = said == name ? "" : said
            regions[key] = r
            return r
        case .outside:
            regions[key] = town(name, cc: cc, lat: lat, lon: lon)
            return regions[key] ?? ""
        }
        return town(name, cc: cc, lat: lat, lon: lon)
    }
    /// the region of the nearest town of the country (while its outlines are read, or where none holds the place)
    @MainActor private static func town(_ name: String, cc: String, lat: Double, lon: Double) -> String {
        // (and where no town is that near, the nearest within 250 km of its own country, 3 Dec: the Nicobar Islands,
        // Disko Island and Kaffeklubben had an empty line among their neighbours' regions)
        let own = { (h: TownIndex.Hit?) in h.flatMap { $0.file.lowercased() == cc && !$0.region.isEmpty ? $0 : nil } }
        let h = own(TownIndex.shared.nearest(lat: lat, lon: lon, km: 60)) ?? own(TownIndex.shared.nearest(lat: lat, lon: lon, km: 250))
        return h.map { TownIndex.shared.regionName($0.region, cc: cc) }.flatMap { $0 == name ? nil : $0 } ?? ""
    }
}

/// A COUNTRY'S FIRST-LEVEL OUTLINES FOR PLACES' ROWS (3 Dec): read off the main thread the first time a row asks;
/// `ready` is watched, so rows drawn by the nearest town redraw by the outline once it is read
@MainActor @Observable final class RegionShapes {
    static let shared = RegionShapes()
    private(set) var ready: Set<String> = []
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var boxes: [String: [(lo: SIMD2<Double>, hi: SIMD2<Double>)]] = [:]
    /// each region's English name from the country's records (regions/<cc>.json), by its code and by the names it was
    /// matched by
    @ObservationIgnored private var names: [String: (code: [String: String], name: [String: String])] = [:]
    /// the English name of a region the towns are filed under: the region whose outline holds most of its biggest
    /// towns, as the records name it (nil while the outlines are read, or where none can be told)
    @ObservationIgnored private var townRegions: [String: String] = [:]
    func english(towns region: String, cc: String) -> String? {
        let k = cc + "|" + region
        if let e = townRegions[k] { return e.isEmpty ? nil : e }
        let sample = TownIndex.shared.towns(in: cc, region: region, count: 5)
        guard let first = sample.first else { return nil }
        if case .pending = unit(cc, lat: first.lat, lon: first.lon) { return nil }
        var votes: [String: (n: Int, u: RegionFile.Unit)] = [:]
        for t in sample { if case .found(let u) = unit(cc, lat: t.lat, lon: t.lon) { votes[u.id] = ((votes[u.id]?.n ?? 0) + 1, u) } }
        let e = votes.values.max { $0.n < $1.n }.flatMap { english(cc, $0.u) } ?? ""
        townRegions[k] = e
        return e.isEmpty ? nil : e
    }
    func english(_ cc: String, _ u: RegionFile.Unit) -> String? {
        guard let n = names[cc], let e = u.code.flatMap({ n.code[$0] }) ?? n.name[u.name.townFolded] ?? n.name[u.id.townFolded] else { return nil }
        let word = RegionCatalog.shared.first(cc)?.level.one ?? ""
        return word.isEmpty || !e.hasSuffix(" " + word) ? e : String(e.dropLast(word.count + 1))
    }
    enum Answer { case pending, outside, found(RegionFile.Unit)
        var id: String? { if case .found(let u) = self { return u.id }; return nil }
    }
    private func took(_ cc: String, boxes b: [(lo: SIMD2<Double>, hi: SIMD2<Double>)]) async {
        if case .ok(let d) = await Servers.data.file("regions/\(cc).json"),
           let all = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            var byCode: [String: String] = [:], byName: [String: String] = [:]
            for (k, v) in all {
                guard let r = v as? [String: Any], let n = PlacePageState.recordName(r) else { continue }
                byCode[k] = n
                for u in [n] + ((r["u"] as? [String]) ?? []) { byName[u.townFolded] = n }
            }
            names[cc] = (byCode, byName)
        }
        boxes[cc] = b
        ready.insert(cc)
    }
    func unit(_ cc: String, lat: Double, lon: Double) -> Answer {
        guard let row = RegionCatalog.shared.first(cc)?.row else { return .outside }
        guard ready.contains(cc), let f = RegionCatalog.shared.file(cc, row: row) else {
            if ready.contains(cc) { return .outside }
            if asked.insert(cc).inserted {
                Task.detached(priority: .userInitiated) {
                    let f = RegionCatalog.shared.file(cc, row: row)
                    let b = f?.units.map { u -> (lo: SIMD2<Double>, hi: SIMD2<Double>) in
                        var lo = SIMD2(Double.infinity, .infinity), hi = -lo
                        for r in u.rings { for p in r { lo = simd_min(lo, p); hi = simd_max(hi, p) } }
                        return (lo, hi)
                    } ?? []
                    await RegionShapes.shared.took(cc, boxes: b)
                }
            }
            return .pending
        }
        // (a country across the date line keeps its longitudes past 180: the United States' run from 172 to 295)
        let b = boxes[cc] ?? []
        for (i, u) in f.units.enumerated() where i < b.count {
            guard lat >= b[i].lo.y, lat <= b[i].hi.y,
                  let x = [lon, lon + 360, lon - 360].first(where: { $0 >= b[i].lo.x && $0 <= b[i].hi.x }) else { continue }
            let p = SIMD2(x, lat)
            var inside = false
            for r in u.rings where r.count > 2 {
                var j = r.count - 1
                for k in 0 ..< r.count {
                    let a = r[k], c = r[j]
                    if (a.y > p.y) != (c.y > p.y), p.x < (c.x - a.x) * (p.y - a.y) / (c.y - a.y) + a.x { inside.toggle() }
                    j = k
                }
            }
            if inside { return .found(u) }
        }
        return .outside
    }
}

/// the rows: the sets, or the picked set's kinds
struct PlacesRows: View {
    struct Row: Identifiable {
        let id: String
        let title: String
        /// yours of it, (empty until you have one)
        let count: String
        /// a set (opens) or a kind (narrows)
        let opens: Bool
        let on: Bool
        let act: () -> Void
    }
    let rows: [Row]
    let height: CGFloat

    @MainActor static func rows(map: MapController, water: Water) -> [Row] {
        let store = CollectionStore.shared
        guard map.placesPicked else {
            return store.menu.map { id in
                Row(id: "set:" + id, title: store.title(id), count: Self.yours(id, map: map), opens: true, on: false) {
                    map.showPlacesSet(id)
                }
            }
        }
        let set = map.placesSet, kind = map.placesKind
        return store.types(set).compactMap { t in
            guard t.count == 2 else { return nil }
            return Row(id: "kind:" + set + ":" + t[0], title: t[1], count: "", opens: false, on: kind == t[0]) {
                map.showPlacesType(kind == t[0] ? nil : t[0])
            }
        }
    }

    /// yours of a set and of how many it lists; the towns, yours only (no one holds a list of the world's towns);
    /// nothing while you have none of it. Worked out once per change of your stamps
    @MainActor private static func yours(_ id: String, map: MapController) -> String {
        let changes = MarkStore.shared.version
        if seen != changes { counts = [:]; seen = changes }
        if let s = counts[id] { return s }
        let s: String
        if id == CollectionStore.towns {
            let n = map.stampedTowns(on: .everywhere)
            s = n > 0 ? SheetContent.number(n) : ""
        } else if let c = CollectionStore.shared.collection(id) {
            let n = c.items.filter { MarkStore.shared.state($0.key).stamped }.count
            s = n > 0 ? SheetContent.number(n) + " of " + SheetContent.number(c.total) : ""
        } else {
            s = ""
        }
        counts[id] = s
        return s
    }
    @MainActor private static var counts: [String: String] = [:]
    @MainActor private static var seen = -1

    var body: some View {
        let more = CGFloat(rows.count) * PlacesSheet.rowH > height + 0.5
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row($0) }
            }
            .scrollTargetLayout()
        }
        .scrollBlur()
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .scrollDisabled(!more)
    }

    private func row(_ r: Row) -> some View {
        let ink = r.on ? Color.white : Palette.ink
        return Button {
            Feel.tick()
            r.act()
        } label: {
            HStack(spacing: 10) {
                Text(r.title).font(.body).foregroundStyle(ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if !r.count.isEmpty {
                    Text(r.count).font(.body).foregroundStyle(ink.opacity(0.5)).lineLimit(1).monospacedDigit()
                }
                if r.opens {
                    Icon5(key: "forward", ink: ink.opacity(0.5), size: 15)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: PlacesSheet.rowH)
            .background { Rectangle().fill(r.on ? Palette.ink : .clear) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.count.isEmpty ? r.title : r.title + ", " + r.count)
        .accessibilityAddTraits(r.on ? [.isButton, .isSelected] : .isButton)
    }
}


/// A SET'S PLACE'S PICTURE: the place's own photo (its Commons file, as its page shows it), small and square with
/// round corners, as Apple Maps' guides list places; its country's flag where it has none or while the photo comes
struct SetPlaceThumb: View {
    /// its own photo (a Commons file, or ""), its thing's id (its photo when it has none of its own), its country
    let own: String
    let thing: String
    let cc: String
    /// its country's flag where it has no photo (false: the space left empty, as a page's Activities)
    var flag = true
    /// its side and its corner (a list's rows may ask a square at the row's full height)
    var side: CGFloat = 44
    var corner: CGFloat = 10
    /// where it has no photo and no flag: this name's first letter on the rows' clear glass, as a list's thing with no
    /// place (nil: the space left empty)
    var letter: String? = nil
    @State private var things = ThingStore.shared
    @State private var photo: UIImage?
    /// its photo was asked for and never came
    @State private var failed = false
    /// where the data has no photo for its thing: Wikidata's (P18), once asked
    @State private var wdFile: String?

    var body: some View {
        let _ = things.version
        let cc = cc.lowercased()
        let file = Self.file(own: own, thing: thing) ?? wdFile
        let url = file.flatMap { Self.commons($0) }
        // (fetched and kept as the pages' photos are: AsyncImage keeps nothing, and a list scrolled back blinked)
        let shot = url.flatMap { photo ?? PagePhoto.cached($0) }
        // (a photo that comes while its flag stands fades in over it)
        let onFlag = flag && (shot == nil || photo != nil) ? Flags.square(cc) : nil
        ZStack {
            if let onFlag { onFlag.resizable().interpolation(.high).scaledToFill().frame(width: side, height: side) }
            if let shot { Image(uiImage: shot).resizable().scaledToFill().frame(width: side, height: side).transition(.opacity) }
            else if onFlag != nil { EmptyView() }
            // (a photo on its way: its square kept as the rows' clear glass, never an empty hole the photo pops into
            // a second later)
            else if url != nil || letter != nil {
                // (and a row with none: its first letter there, as a list's thing with no place, 2 Dec: Seoul's N Seoul
                // Tower and Olympic Stadium stood as empty squares among pictured sights)
                // (its first word that begins with a letter, 3 Dec: the 18th-Century Royal Palace at Caserta read "1")
                Text(url == nil || failed ? letter.map(Self.initial) ?? "" : "")
                    .font(.body.weight(.semibold)).foregroundStyle(Palette.ink.opacity(0.5))
                    .frame(width: side, height: side)
                    .glassEffect(Glass.see, in: .rect(cornerRadius: corner))
            }
        }
        // (a sight the data has no photo for: Wikidata's, where it has one)
        .task(id: thing) {
            guard letter != nil, Self.file(own: own, thing: thing) == nil, let q = Self.wikidataID(thing) else { return }
            wdFile = await Self.wikidataPhoto(q)
        }
        .task(id: url) {
            guard let url, shot == nil else { return }
            await PagePhoto.prefetch(url, focus: false)
            withAnimation(.smooth(duration: 0.3)) { photo = PagePhoto.cached(url) }
            failed = photo == nil && !Task.isCancelled
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .onAppear { if !cc.isEmpty { things.load(cc) } }
        .accessibilityHidden(true)
    }
    /// a thing's Wikidata id ("wd:Q123" or "Q123"), or nil
    static func wikidataID(_ thing: String) -> String? {
        let q = thing.hasPrefix("wd:") ? String(thing.dropFirst(3)) : thing
        return q.range(of: #"^Q\d+$"#, options: .regularExpression) != nil ? q : nil
    }
    /// each id's Wikidata photo (its first P18 the pages' photo rule takes), kept for the app's run
    @MainActor private static var wdPhotos: [String: String?] = [:]
    @MainActor static func wikidataPhoto(_ q: String) async -> String? {
        if let had = wdPhotos[q] { return had }
        var c = URLComponents(string: "https://www.wikidata.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "wbgetclaims"), .init(name: "entity", value: q),
                        .init(name: "property", value: "P18"), .init(name: "format", value: "json")]
        guard let u = c.url else { return nil }
        var r = URLRequest(url: u); r.timeoutInterval = 4
        guard let (d, _) = try? await URLSession.shared.data(for: r),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let claims = (j["claims"] as? [String: Any])?["P18"] as? [[String: Any]] else { return nil }
        let files = claims.compactMap { ((($0["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"]) as? String }
        let pick = files.lazy.compactMap { PlacePageState.photo($0) }.first
        wdPhotos[q] = .some(pick)
        return pick
    }
    /// a name's first letter, from its first word that begins with one (18th-Century Royal Palace is R)
    nonisolated static func initial(_ name: String) -> String {
        let word = name.split(separator: " ").first { $0.first?.isLetter == true }
        return (word?.first ?? name.first).map { String($0).uppercased() } ?? ""
    }
    /// the photo it shows: its own, else its thing's, through the pages' photo rule
    static func file(own: String, thing: String) -> String? {
        let _ = ThingStore.shared.version
        let mine = own.isEmpty ? nil : PlacePageState.photo(own)
        return mine ?? ThingStore.shared.thing(thing).map(\.thing.photo).flatMap { $0.isEmpty ? nil : PlacePageState.photo($0) }
    }
    /// its file's own page on Commons (its author, licence and history)
    static func page(_ file: String) -> URL? {
        let name = file.replacingOccurrences(of: " ", with: "_")
        guard let e = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://commons.wikimedia.org/wiki/File:\(e)")
    }
    /// its Commons file at three times the row's size (Special:FilePath, as the pages ask)
    static func commons(_ file: String) -> URL? {
        let name = file.replacingOccurrences(of: " ", with: "_")
        guard let e = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://commons.wikimedia.org/wiki/Special:FilePath/\(e)?width=144")
    }
}

/// a set's rows coming or going sideways, the side read while they move (as Lists' ShelfSlide)
struct PlacesSlide: ViewModifier {
    let on: Bool
    let leaving: Bool
    let w: CGFloat
    func body(content: Content) -> some View {
        let fwd = PlacesSheet.forward
        content.offset(x: on ? (leaving ? (fwd ? -w : w) : (fwd ? w : -w)) : 0)
    }
}
/// the water's width, the screen's height: what slides sideways stays inside the water's sides
struct SidesBand: Shape {
    let inset: CGFloat
    func path(in r: CGRect) -> Path { Path(CGRect(x: r.minX + inset, y: r.minY, width: r.width - 2 * inset, height: r.height)) }
}
