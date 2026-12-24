import Foundation

/// SEARCH OVER EVERY PLACE'S REGIONS (Part 1.10, D12's regions part): the first two region levels of every place
/// (52,725 regions, 54,584 names with their English names), read once from the data server (`native/regions/regions-index-2.wyri`: rows [name, place id, row,
/// region id]) the first time the map is searched. Names starting with what was typed, then (from three letters)
/// names holding it.
@MainActor
@Observable
final class RegionIndex {
    static let shared = RegionIndex()
    struct Hit: Hashable {
        let name: String
        let place: String
        let row: Int
        let id: String
        /// the region it lies in, one level up ( for a Florence County), or "" (regions-index-3)
        var parent: String = ""
        nonisolated var key: String { "r:\(place)-\(row)|\(id)" }
    }
    private(set) var ready = false
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var rows: [(folded: String, hit: Hit)] = []
    @ObservationIgnored private var last: (q: String, towns: Bool, hits: [Hit])?
    /// the folded names as bytes, one after another, and where each row's starts (one more than rows): the search's
    /// pass as strings took 15 to 20 ms a letter
    /// a region's name as people write it: Norway's 418 municipalities came with their language's code after the
    /// name and some in quote marks ("Tromsø nor", "\"Nedre Eiker\" nor" in search and on the card, 2 Dec); no other
    /// region's name ends so
    nonisolated static func tidy(_ n: String) -> String {
        guard n.hasSuffix(" nor") else { return n }
        return String(n.dropLast(4)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    @ObservationIgnored private var nameBytes: [UInt8] = []
    @ObservationIgnored private var nameStart: [Int32] = []

    /// a place's regions as people name them (its states, provinces), one each, A to Z: a list's "All regions of".
    /// The first level, unless it is a handful of groupings over a level of at most 40 (Italy's five macro-areas over
    /// its 20 regions); the UK keeps its four nations over its 216 council areas
    func firstLevel(_ place: String) -> [Hit] {
        let p = place.lowercased()
        func level(_ r: Int) -> [Hit] {
            var seen = Set<String>()
            return rows.lazy.map(\.hit).filter { $0.row == r && $0.place.lowercased() == p && seen.insert($0.id).inserted }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        let one = level(1)
        if one.count < 8 {
            let two = level(2)
            if two.count > one.count, two.count <= 40 { return two }
        }
        return one
    }

    func load() {
        if ready { buildPeople() }
        guard !ready, !loading else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            var out: [(String, Hit)] = []
            // (each region's first name in the file, its own: the others are its English names)
            var own: [String: String] = [:]
            // (and its English name by its own, where it has one: a card's title from the map's file is its own name)
            var english: [String: String] = [:]
            var data: Data?
            // (-4: and the region each lies in, one level up, for two of one name:; -5: that region found by the
            // shapes where the file names none, 1,655 of 1,808 such pairs told apart)
            for f in ["native/regions/regions-index-5.wyri", "native/regions/regions-index-4.wyri", "native/regions/regions-index-3.wyri", "native/regions/regions-index-2.wyri"] where data == nil {
                if case .ok(let d) = await Servers.data.file(f) { data = d }
            }
            if let d = data, let all = try? JSONSerialization.jsonObject(with: d) as? [[Any]] {
                for r in all {
                    guard r.count >= 4, var n = r[0] as? String, let p = r[1] as? String, let id = r[3] as? String else { continue }
                    n = Self.tidy(n)  // (Norway's names as people write them)
                    let h = Hit(name: n, place: p, row: (r[2] as? NSNumber)?.intValue ?? 1, id: id, parent: r.count > 4 ? (r[4] as? String ?? "") : "")
                    out.append((n.townFolded, h))
                    if own[h.key] == nil { own[h.key] = n }
                    else if let o = own[h.key], o != n, english[p.lowercased() + "|" + o.townFolded] == nil { english[p.lowercased() + "|" + o.townFolded] = n }
                }
            }
            var bytes: [UInt8] = [], start: [Int32] = [0]
            bytes.reserveCapacity(out.reduce(0) { $0 + $1.0.utf8.count })
            start.reserveCapacity(out.count + 1)
            for r in out { bytes.append(contentsOf: r.0.utf8); start.append(Int32(bytes.count)) }
            await MainActor.run { [out, own, english, bytes, start] in
                let me = RegionIndex.shared
                me.rows = out
                me.own = own
                me.english = english
                (me.nameBytes, me.nameStart) = (bytes, start)
                me.loading = false
                me.ready = !out.isEmpty
            }
        }
    }

    /// each region's people where the towns' index tells (a first-level region under any of its names, by its id):
    /// made once both indexes have come
    private func people() -> [String: Int] {
        if let p = peopleByID { return p }
        buildPeople()
        return [:]
    }
    @ObservationIgnored private var peopleBuilding = false
    /// the regions' people have come (read by the search, so its list is made again then)
    private(set) var peopleReady = false
    func buildPeople() {
        guard peopleByID == nil, !peopleBuilding, ready, TownIndex.shared.ready else { return }
        peopleBuilding = true
        let towns = TownIndex.shared.peopleRows()
        let regions = rows.map { (folded: $0.folded, place: $0.hit.place, row: $0.hit.row, id: $0.hit.id) }
        // (the names come folded, a division's folded once, and ahead of the background's work, 24 Dec: every town's was
        // folded again, and in the simulator on a busy Mac "san" and "new" stood without their states' people for a minute and more)
        Task.detached(priority: .userInitiated) {
            var folded: [String: String] = [:]
            // each first-level division's people (the sum of its towns'), and each town's (the biggest of its name)
            var byRegion: [String: Int] = [:], byTown: [String: Int] = [:]
            for t in towns {
                let c = t.file.lowercased()
                if !t.region.isEmpty {
                    let f = folded[t.region] ?? t.region.townFolded
                    folded[t.region] = f
                    byRegion[c + "|" + f, default: 0] += t.people
                }
                let k = c + "|" + t.name
                if t.people > byTown[k] ?? 0 { byTown[k] = t.people }
            }
            // (a second level by the town of its name there: York in the United Kingdom, 150,000, before York in
            // Western Australia; with no number at all they stood by the alphabet)
            var out: [String: Int] = [:]
            for r in regions {
                let k = r.place + "|\(r.row)|" + r.id
                if let n = (r.row == 1 ? byRegion : byTown)[r.place.lowercased() + "|" + r.folded] { out[k] = max(out[k] ?? 0, n) }
            }
            await MainActor.run { [out] in
                let me = RegionIndex.shared
                me.peopleByID = out
                me.peopleBuilding = false
                me.last = nil
                me.peopleReady = true
            }
        }
    }
    @ObservationIgnored private var peopleByID: [String: Int]?
    @ObservationIgnored private var own: [String: String] = [:]
    /// whether a region was found by its own name, not by an English one: only its own is turned into English (Lima's
    /// city region, found as "Lima", was shown as "Lima Department", the name of the department round it, twice over)
    func ownName(_ h: Hit) -> Bool { own[h.key].map { $0 == h.name } ?? true }
    @ObservationIgnored private var english: [String: String] = [:]
    /// a region's English name by its own name in its country, where the index has one: Lima's city region is
    /// "Municipalidad Metropolitana de Lima" in the map's file, and its card said so in Spanish
    func english(_ place: String, _ own: String) -> String? { ready ? english[place.lowercased() + "|" + own.townFolded] : nil }
    /// how many people live in a region found, where the towns' index tells (0: not known)
    func people(_ h: Hit) -> Int { people()[h.place + "|\(h.row)|" + h.id] ?? 0 }

    func hits(_ query: String, limit: Int = 4) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces).townFolded
        guard ready, q.count >= 2 else { return [] }
        // (read first, so the list is made again when the towns' index comes)
        let townsIn = TownIndex.shared.ready && peopleReady
        if TownIndex.shared.ready, !peopleReady { buildPeople() }
        if let l = last, l.q == q, l.towns == townsIn { return l.hits }
        let lives = people()
        var starts: [(f: String, h: Hit)] = [], inside: [Hit] = []
        guard nameStart.count == rows.count + 1 else { return [] }
        let qb = Array(q.utf8), ql = qb.count, mid = q.count >= 3
        nameBytes.withUnsafeBufferPointer { nb in
            qb.withUnsafeBufferPointer { qp in
                guard let base = nb.baseAddress, let qa = qp.baseAddress else { return }
                for i in 0 ..< rows.count {
                    let a = Int(nameStart[i]), n = Int(nameStart[i + 1]) - a
                    if n >= ql, memcmp(base + a, qa, ql) == 0 { starts.append((rows[i].folded, rows[i].hit)) }
                    // (a later word starting with it: for "denis"; never the middle of a word; the words looked at
                    // only in a name that holds it at all)
                    else if mid, inside.count < limit, n > ql, memmem(base + a, n, qa, ql) != nil,
                            rows[i].folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(q) })
                                || rows[i].folded.contains(" " + q) {
                        inside.append(rows[i].hit)
                    }
                }
            }
        }
        let pop = starts.map { lives[$0.h.place + "|\($0.h.row)|" + $0.h.id] ?? 0 }
        let order = starts.indices.sorted { ia, ib in
            let a = starts[ia], b = starts[ib]
            // (a district named Çal led California for "cal": what was typed as a whole name leads within its level,
            // not over the level above)
            let pa = pop[ia], pb = pop[ib]
            let ea = a.f == q, eb = b.f == q
            // a country's first level (states, regions) before its second
            if a.h.row != b.h.row { return a.h.row < b.h.row }
            if ea != eb { return ea }
            // the region more people live in first ("cal" is California, 39 million, before Çal and Caldas: by the
            // shorter name alone California never made the list)
            if pa != pb { return pa > pb }
            if a.f.count != b.f.count { return a.f.count < b.f.count }
            return a.f < b.f
        }
        starts = order.map { starts[$0] }
        // (a region under two of its names, Caldas and Caldas Department, once)
        var seen = Set<String>()
        let h = Array((starts.map(\.h) + inside).filter { seen.insert($0.place + "|" + $0.id).inserted }.prefix(limit))
        last = (q, townsIn, h)
        return h
    }
}

/// A REGION'S ENGLISH NAME: the map's region files name them in their own language, while its page and search say,;
/// the regions' records (regions/<cc>.json) give the English name for the names they were matched by. Read when a
/// country's region map opens
@MainActor
enum RegionNames {
    /// (watched, so a search row read before its country's names came is drawn again with them)
    @MainActor @Observable final class Store {
        var byCountry: [String: [String: String]] = [:]
        @ObservationIgnored var asked: Set<String> = []
    }
    private static let store = Store()
    private static var byCountry: [String: [String: String]] {
        get { store.byCountry }
        set { store.byCountry = newValue }
    }
    static func load(_ cc: String) async {
        let c = cc.lowercased()
        // (the regions' index too: it holds the English names the records lack)
        RegionIndex.shared.load()
        guard byCountry[c] == nil, store.asked.insert(c).inserted else { return }
        defer { if byCountry[c] == nil { store.asked.remove(c) } }
        guard case .ok(let d) = await Servers.data.file("regions/\(c).json") else { return }
        // (read off the main thread: France's records held the screen still for half a second as its region map was
        // picked from search, the search panel frozen open over Algeria, 11 Dec)
        let first = RegionCatalog.shared.first(c)
        let read: [String: String]? = await Task.detached(priority: .userInitiated) {
            guard let all = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            var m: [String: String] = [:]
            for v in all.values {
                guard let r = v as? [String: Any], let n = PlacePageState.recordName(r) else { continue }
                for u in (r["u"] as? [String]) ?? [] where u.townFolded != n.townFolded { m[u.townFolded] = n }
            }
            // the first level's own names by their codes too, where the records were matched by code alone (Germany's
            // DE-BY has its English name and no local name beside it)
            if let first {
                let units = RegionCatalog.shared.file(c, row: first.row)?.units.map { ($0.code, $0.name) } ?? []
                let word = " " + first.level.one
                for (code, name) in units {
                    guard let code, let r = all[code] as? [String: Any], var n = PlacePageState.recordName(r) else { continue }
                    if n.hasSuffix(word) && n.count > word.count { n = String(n.dropLast(word.count)) }
                    if name.townFolded != n.townFolded, m[name.townFolded] == nil { m[name.townFolded] = n }
                }
            }
            return m
        }.value
        guard let read else { return }
        byCountry[c] = read
    }
    /// a country's names read, or their reading over without them (nothing more will come by waiting)
    static func settled(_ cc: String) -> Bool {
        let c = cc.lowercased()
        return byCountry[c] != nil || !store.asked.contains(c)
    }
    /// its English name where its record has one, else the name as given
    static func english(_ cc: String, _ name: String) -> String {
        byCountry[cc.lowercased()]?[name.townFolded] ?? fixed[cc.lowercased()]?[name.townFolded]
            ?? RegionIndex.shared.english(cc, name) ?? name
    }
    /// the levels whose records carry no English name, as English names them: Italy's five macro-regions
    private static let fixed: [String: [String: String]] = [
        "it": ["nord ovest": "Northwest Italy", "nord est": "Northeast Italy", "centro": "Central Italy", "sud": "South Italy",
               "isole": "Insular Italy"]
    ]
    /// the same where a row is drawn: its country's names asked for when they have not come yet
    static func englishSoon(_ cc: String, _ name: String) -> String {
        let c = cc.lowercased()
        if byCountry[c] == nil, !store.asked.contains(c) { Task { await load(c) } }
        return english(c, name)
    }
}

