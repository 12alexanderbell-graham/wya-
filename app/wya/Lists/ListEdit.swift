import SwiftUI

/// ADDING TO A LIST, IN THE LIST: a field at the list's foot. As you type, the countries, regions and towns of that
/// name come under it, each with its flag and what it is; one tapped goes in with its country (its flag, its tick).
/// Return with nothing picked puts in what was typed, as it is (a dish, a thing, a link). The best known sights are
/// found too.
struct ListAddRow: View {
    let listID: String
    /// THE WISHLIST'S OWN (11 Dec: its page had no way to add a place, only a row and empty ground): what is picked is
    /// wished, as on the map; countries only, the wishlist's own places
    var wish = false
    @State private var text = ""
    /// it has the keys (a KeptField: Return adds and they stay)
    @State private var typing = false
    /// counted up when a place tapped under it went in: the field empties (Design/KeptField)
    @State private var clears = 0

    struct Found: Hashable {
        let name: String; let cc: String; var line: String; var ref: String? = nil
        /// (the wishlist's: a country already stamped, shown dim and refused)
        var stamped = false
        /// A READY-MADE SET (17 Sep spec: all of a continent, all regions of a place): "cont:Europe" or
        /// "regions:it", every place of it going in at once; its picture is its count on glass
        var set: String? = nil
        var count = 0
        /// it is called just what was typed, by its own name or another it goes by ("Seville" for Sevilla): Return takes it
        var whole = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // (a row like the list's own: its picture a plus on the same clear glass square as a thing's letter, so
            // the field never stands alone off the margin, an empty list's first line too; a tap on the plus types)
            HStack(spacing: 12) {
                let side: CGFloat = ListsWater.picStyle == 2 ? 56 : 44
                Canvas { c, sz in
                    var p = Path()
                    let m = CGPoint(x: sz.width / 2, y: sz.height / 2), r: CGFloat = 7
                    p.move(to: CGPoint(x: m.x - r, y: m.y)); p.addLine(to: CGPoint(x: m.x + r, y: m.y))
                    p.move(to: CGPoint(x: m.x, y: m.y - r)); p.addLine(to: CGPoint(x: m.x, y: m.y + r))
                    c.stroke(p, with: .color(Palette.ink.opacity(0.5)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                .frame(width: side, height: side)
                .glassEffect(Glass.see, in: .rect(cornerRadius: ListsWater.picStyle == 2 ? 0 : 10))
                .contentShape(Rectangle())
                .onTapGesture { typing = true }
                .accessibilityHidden(true)
                // (Return adds and the keys stay for the next: Design/KeptField)
                KeptField(text: $text, typing: $typing, prompt: "Add", clears: clears, onReturn: submit)
                    .keysLiftField("listadd", typing: typing)
                    // (what it finds comes under it: the page lifts again so they stand over the keys)
                    .onChange(of: text) { if typing { NotificationCenter.default.post(name: KeysLift.again, object: nil) } }
            }
            .frame(minHeight: 52)
            ForEach(found, id: \.self) { f in
                ListFoundRow(f: f)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
                .onTapGesture { add(f); if text.isEmpty { clears += 1 } }
                .accessibilityAddTraits(.isButton)
                // (gone at once when one is picked, the page then moving on its own: they faded where they stood and
                // Add went down through their words, even at 0.08 s, 11 Dec)
                .transition(.identity)
            }
        }
        .onAppear { TownIndex.shared.load(); RegionIndex.shared.load(); ThingIndex.shared.load(); CollectionStore.shared.load() }
    }

    /// what is typed, found: countries first (the start of their name), then regions, then towns
    private var found: [Found] {
        let all = Self.find(text, listID: listID)
        guard wish else { return all }
        // (a country you have been is never wished: it says so under its name and stands at the one dim, as a button
        // that cannot act; it looked like the others and a tap was a buzz, 18 Dec)
        return all.filter { $0.set == nil && $0.ref == nil && $0.line == "Country" }.map { f in
            var f = f
            if MarkStore.shared.state(.country(f.cc)).stamped { f.stamped = true; f.line = "Stamped" }
            return f
        }
    }
    /// how much of a list is in each country, 0 to 1 (its things that are places): what a name two towns share goes by
    static func home(_ ccs: [String]) -> [String: Double] {
        let c = ccs.map { $0.lowercased() }.filter { !$0.isEmpty }
        guard !c.isEmpty else { return [:] }
        return Dictionary(c.map { ($0, 1 / Double(c.count)) }, uniquingKeysWith: +)
    }
    /// the towns called just what was typed, the likeliest first (TownIndex.called), the cities people know told apart
    static func towns(_ q: String, home: [String: Double] = [:]) -> [TownIndex.Hit] {
        let known = SearchResults.famousCityNames()
        return TownIndex.shared.called(q, home: home) { SearchResults.isKnown($0, in: known) }
    }
    static func find(_ text: String, listID: String, home: [String: Double]? = nil) -> [Found] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let fq = fold(q)
        var out: [Found] = []
        // YOUR OTHER LISTS of that name first (a list inside a list), never one that would hold this one
        let book = ListsStore.shared.book
        if let me = book.lists.first(where: { $0.id == listID }) {
            for l in book.lists where !l.wish && l.id != listID && fold(l.name).contains(fq) {
                let item = ListItem.mine(.list, l.id)
                guard !book.wouldLoop(me, item), !me.items.contains(where: { $0.ref == l.id }) else { continue }
                out.append(Found(name: l.name, cc: "", line: "List", ref: l.id))
                if out.count >= 2 { break }
            }
        }
        // (only places the map has: the phone's region list holds "European Union", "Eurozone" and "United Nations",
        // which went in as countries with no flag, 25 Nov)
        let onMap = { (c: CountryEntity) in AIContext.map?.world.map { $0.placeIndex[c.id] != nil } ?? true }
        let starts = CountryEntity.all.filter { fold($0.name).hasPrefix(fq) && onMap($0) }
        let inside = CountryEntity.all.filter { !fold($0.name).hasPrefix(fq) && fold($0.name).contains(fq) && onMap($0) }
        for c in (starts + inside).prefix(2) { out.append(Found(name: c.name, cc: c.id, line: "Country")) }
        // READY-MADE SETS: a continent named, all its countries; a country named in full, all its regions
        if fq.count >= 3, let w = AIContext.map?.world {
            for k in MapController.continents where fold(k).hasPrefix(fq) {
                let n = Self.continentCountries(k, w).count
                if n > 0 { out.append(Found(name: "All of " + k, cc: "", line: "\(n) countries", set: "cont:" + k, count: n)) }
            }
        }
        _ = RegionIndex.shared.ready
        if let c = starts.first(where: { fold($0.name) == fq }) {
            let n = RegionIndex.shared.firstLevel(c.id).count
            // (in the country's own word for its parts: Länder for Germany, cantons for Switzerland)
            let w = RegionCatalog.shared.partsWord(c.id)
            if n > 1 { out.append(Found(name: "All " + w + " of " + PlacePageState.withThe(c.name), cc: c.id, line: "\(n) " + w, set: "regions:" + c.id, count: n)) }
        }
        // THE PLACE BEFORE WHAT IS IN IT (17 Sep spec: country, region, place first, then deeper; 25 Nov: typing the
        // start of a city found its sights and never the city): a big town right after the countries; smaller towns
        // after the sights, as before
        _ = TownIndex.shared.ready
        let towns = TownIndex.shared.hits(q, open: nil, limit: 4)
        // (only by size: a village named as typed stood before the city)
        // (a city people know counts as big whatever its own count, and goes first, 26 Nov: Venice counts 51,000)
        let known = SearchResults.famousCityNames()
        let isKnown = { (t: TownIndex.Hit) in SearchResults.isKnown(t, in: known) }
        // THE TOWNS CALLED JUST THAT first (the cut to two big ones left Porto itself out, 24 Dec)
        let mine = home ?? Self.home(book.lists.first { $0.id == listID }?.items.compactMap(\.cc) ?? [])
        let called = Array(Self.towns(q, home: mine).prefix(3))
        for t in called {
            let cc = t.file.lowercased()
            out.append(Found(name: t.name, cc: cc, line: PlacePageState.countryName(cc), whole: true))
        }
        let big = towns.filter { t in (t.people >= 100_000 || isKnown(t)) && !called.contains(t) }
            .sorted { isKnown($0) != isKnown($1) ? isKnown($0) : $0.people > $1.people }
        for t in big.prefix(2) {
            let cc = t.file.lowercased()
            out.append(Found(name: t.name, cc: cc, line: PlacePageState.countryName(cc)))
        }
        // A CITY PEOPLE KNOW, TYPED WHOLE: its two best known sights straight after it (as the map's search has them):
        // Paris adds the Eiffel Tower and the Louvre, whose names don't hold the word
        let fq0 = q.townFolded
        if let c = called.first ?? big.first, isKnown(c), c.name.townFolded == fq0 || c.name.townFolded == fq0 + " city" {
            for h in ThingIndex.shared.best(lat: c.lat, lon: c.lon).filter({ $0.name.townFolded != c.name.townFolded }).prefix(2) {
                let cc = h.file.lowercased()
                out.append(Found(name: h.name, cc: cc, line: PlacePageState.countryName(cc)))
            }
        }
        _ = ThingIndex.shared.ready
        let fs = q.townFolded
        let sets: [(Found, Bool)] = CollectionStore.shared.find(q, first: nil, limit: 3).compactMap { f in
            let n = f.item.name.townFolded
            guard n == fs || fs.count >= 4 || f.item.fame >= 3 else { return nil }
            let ccs = f.item.ccs.filter { !$0.isEmpty }
            // (three named whole, never a count of one)
            let line = ccs.count > 1 ? ccs.prefix(ccs.count == 3 ? 3 : 2).map { PlacePageState.countryName($0) }.joined(separator: ", ") + (ccs.count > 3 ? " and \(ccs.count - 2) more" : "")
                : ccs.first.map { PlacePageState.countryName($0) } ?? ""
            return (Found(name: f.item.name, cc: f.item.cc, line: line), n == fs)
        }
        out += sets.filter(\.1).map(\.0)
        for h in ThingIndex.shared.hits(q, open: nil, limit: 3, near: false).filter({ $0.fame >= 2 }).prefix(2) {
            let cc = h.file.lowercased()
            out.append(Found(name: h.name, cc: cc, line: PlacePageState.countryName(cc)))
        }
        out += sets.filter { !$0.1 }.prefix(2).map(\.0)
        _ = RegionIndex.shared.ready; _ = TownIndex.shared.ready
        // (towns before regions: Tbilisi the city before Tbilisi the region; both shown, each saying what it is)
        for t in towns.filter({ t in !big.contains(t) && !called.contains(t) }).prefix(3) {
            let cc = t.file.lowercased()
            out.append(Found(name: t.name, cc: cc, line: PlacePageState.countryName(cc)))
        }
        for r in RegionIndex.shared.hits(q, limit: 2) {
            let cc = r.place.lowercased()
            out.append(Found(name: r.name, cc: cc, line: "Region of " + PlacePageState.countryName(cc)))
        }
        // A PLACE NAMED EXACTLY AS TYPED before the rest, after your lists, in the order found (11 Dec: Palm Beach
        // typed whole stood under Palmachim beach, a sight whose name only starts the same)
        for i in out.indices where out[i].ref == nil && out[i].set == nil && out[i].name.townFolded == fs { out[i].whole = true }
        let exact = { (f: Found) in f.whole }
        out = out.filter { $0.ref != nil } + out.filter(exact) + out.filter { $0.ref == nil && !exact($0) }
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0.name.lowercased() + "|" + $0.cc + "|" + $0.line).inserted }.prefix(5))
    }

    /// a continent's countries (not its territories), A to Z
    static func continentCountries(_ k: String, _ w: World) -> [World.Place] {
        w.places.filter { $0.cont == k && $0.k == "country" && !$0.junk }
            .sorted { $0.n.localizedStandardCompare($1.n) == .orderedAscending }
    }

    private func add(_ f: Found) {
        if wish {
            let key = PlaceKey.country(f.cc), st = MarkStore.shared.state(key)
            // (a place you have been is never wished, as on the passport; one wished already stays)
            // (said: a buzz alone read as a dead Return, 18 Dec)
            if st.stamped { Water.refuse("\(f.name) is stamped"); return }
            Feel.tap()
            if !st.wished { Task { await MarkStore.shared.wish(key, name: f.name) } }
            text = ""
            typing = true
            return
        }
        Feel.tap()
        if let r = f.ref { put(ListItem.mine(.list, r)); return }
        if let set = f.set {
            // every place of the set, but none the list has already (by name and country)
            var items: [ListItem] = []
            if set.hasPrefix("cont:"), let w = AIContext.map?.world {
                items = Self.continentCountries(String(set.dropFirst(5)), w).map { ListItem(n: $0.n, cc: $0.id) }
            } else if set.hasPrefix("regions:") {
                let cc = String(set.dropFirst(8))
                items = RegionIndex.shared.firstLevel(cc).map { ListItem(n: $0.name, cc: cc) }
            }
            // (many in one tap, so Undo takes them all out again, critic 17 Dec: "All of Europe" put 44 rows in with none)
            let before = ListsStore.shared.book
            var added = 0
            withAnimation(Motion.quick) {
                ListsStore.shared.change { b in
                    guard let i = b.lists.firstIndex(where: { $0.id == listID }) else { return }
                    let have = Set(b.lists[i].items.map { $0.n.lowercased() + "|" + ($0.cc ?? "") })
                    let new = items.filter { !have.contains($0.n.lowercased() + "|" + ($0.cc ?? "")) }
                    added = new.count
                    b.lists[i].items += new
                }
            }
            if added > 1 { ListsStore.shared.offerUndo("\(added) added", before: before) }
            text = ""
            typing = true
            return
        }
        put(ListItem(n: f.name, cc: f.cc))
    }

    /// Return: true when what was typed went in (the field then empties)
    private func submit() -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { typing = false; return false }  // (Done on nothing typed: the keys go)
        // the place of exactly that name when there is one, else the words as they are
        // (or by another name it goes by: "Seville" for Sevilla)
        if let f = found.first(where: \.whole) { add(f); return text.isEmpty }
        // (the wishlist holds places only: words that are no country stay typed)
        if wish { if let f = found.first { add(f) } else { Water.refuse("Not a country") }; return text.isEmpty }
        Feel.tap()
        put(t.lowercased().hasPrefix("http") ? ListItem.thing(t, link: t) : ListItem.thing(t))
        return true
    }

    private func put(_ item: ListItem) {
        withAnimation(Motion.quick) {
            ListsStore.shared.change { b in
                if let i = b.lists.firstIndex(where: { $0.id == listID }) { b.lists[i].items.append(item) }
            }
            // (what it found goes with the same move: cleared outside it, the rows under Add went in one frame and the
            // page, lifted over the keys for them, dropped 60 pt at once, 11 Dec)
            text = ""
        }
        typing = true
    }
}

/// ONE PLACE FOUND under an Add field (a list's, a tier list's): its flag, or its count for a ready-made set, or the
/// list's own cover, beside its name and what it is
struct ListFoundRow: View {
    let f: ListAddRow.Found
    var body: some View {
        HStack(spacing: 12) {
            if f.set != nil {
                Text("\(f.count)").font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Palette.ink.opacity(0.5))
                    .frame(width: 44, height: 44)
                    .glassEffect(Glass.see, in: .rect(cornerRadius: 10))
            } else if let r = f.ref, let l = ListsStore.shared.book.lists.first(where: { $0.id == r }) {
                Color.clear.frame(width: 44, height: 44)
                    .overlay { listCoverOrGlass(l) }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                // (its flag's square crop in the rows' one picture shape, 25 Nov)
                Group {
                    if let fl = Flags.square(f.cc) { fl.resizable().interpolation(.high).scaledToFill() } else { Color.clear }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1) {
                // (a stamped country in the wishlist: its name at the one dim, its line saying why)
                Text(f.name).font(.body).foregroundStyle(Palette.ink.opacity(f.stamped ? 0.5 : 1)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(f.line).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
    }
}

/// LISTS TICK AS YOU STAMP: of a list's places that are a country or one of our towns, how many you have stamped. A
/// list of other things (dishes, links) has none to count.
@MainActor
enum ListTicks {
    static func count(_ items: [ListItem]) -> (been: Int, of: Int) {
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        var been = 0, of = 0
        for it in items where it.k == .place {
            guard let cc = it.cc?.lowercased(), !cc.isEmpty else { continue }
            if fold(CountryEntity(id: cc).name) == fold(it.n) {
                of += 1
                if MarkStore.shared.state(.country(cc)).stamped { been += 1 }
            } else if let t = town(it.n, cc) {
                of += 1
                if MarkStore.shared.state(PlaceKey(.town, t.id)).stamped { been += 1 }
            }
        }
        return (been, of)
    }
    /// one place of a list: true when you have stamped it, false when not yet, nil when it is not a place we count
    static func been(name: String, cc: String?) -> Bool? {
        guard let cc = cc?.lowercased(), !cc.isEmpty else { return nil }
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        if fold(CountryEntity(id: cc).name) == fold(name) { return MarkStore.shared.state(.country(cc)).stamped }
        if let t = town(name, cc) { return MarkStore.shared.state(PlaceKey(.town, t.id)).stamped }
        return nil
    }

    /// A THING OF A LIST THAT IS ONE OF OUR TOWNS: that country's town of that name, of some size (a thousand people).
    /// A small town named with an everyday word is not taken for it: "Pasta" in a list of dishes was the village of
    /// Pasta near Turin (1,986 people), its dot on the cover in Piedmont and counted as a place to stamp (2 Dec)
    static func town(_ name: String, _ cc: String) -> TownIndex.Hit? {
        guard let t = TownIndex.shared.named(name, in: cc), t.people >= 1_000 else { return nil }
        if t.people < 50_000, everyday(name) { return nil }
        return t
    }
    /// one word the spelling dictionary knows written small ("pasta", "ramen"; not "positano", "giethoorn")
    static func everyday(_ name: String) -> Bool {
        let w = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !w.isEmpty, !w.contains(" ") else { return false }
        if let k = words[w] { return k }
        let miss = UITextChecker().rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: (w as NSString).length),
                                                         startingAt: 0, wrap: false, language: "en_US")
        let known = miss.location == NSNotFound
        words[w] = known
        return known
    }
    private static var words: [String: Bool] = [:]
}
