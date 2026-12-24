import Foundation

/// SEARCH OVER EVERY TOWN (Part 1.10 in Places, D12's towns part): every town of every place (228,388, D3), biggest
/// first, read once from the data server (`native/towns/towns-index-2.wyti`: rows [name, file, GeoNames id, people,
/// lat, lon, kind, region]) the first time Places is searched, folded off the main thread. A search lists names starting with what
/// was typed, then (from three letters) names holding it; the open country's towns before everywhere else's. Then a
/// town's other names (`native/towns/towns-alt-1.wyta`, GeoNames' alternate names, CC BY 4.0: Tiflis, Москва, 東京,
/// Shenzen), when its own names gave fewer than asked; the row shows its own name.
@MainActor
@Observable
final class TownIndex {
    static let shared = TownIndex()
    struct Hit: Hashable {
        let name: String
        let file: String
        let id: String
        let people: Int
        let lat: Double
        let lon: Double
        /// its first-level division's name, or ""
        let region: String
        var key: String { "t:" + id }
    }
    private(set) var ready = false
    /// being read now (a page waiting for the index stops waiting once this ends without it: offline, 18 Dec critic)
    @ObservationIgnored private(set) var loading = false
    /// the last load came back empty (its file not reached): the next `load()` tries again
    @ObservationIgnored private(set) var failed = false
    @ObservationIgnored private var rows: [(folded: String, hit: Hit)] = []
    /// each row's other names folded, ("" for none), read after the index
    @ObservationIgnored private var alt: [String] = []
    /// each country's towns as their rows, in the index's order (made with it, off the main thread): a town found by its
    /// name and country looks through its own country's rows, not all 228,000 (Lists asked it for every thing in every
    /// list as their tiles drew, and Big Ben's page opened slowly behind it, 26 Nov)
    @ObservationIgnored private var byCC: [String: [Int]] = [:]
    @ObservationIgnored private var last: (q: String, open: String?, hits: [Hit])?
    /// THE NAMES AS BYTES, for the search's pass over every town (a pass over the names as strings held the screen a
    /// quarter of a second a letter): each row's folded name, and its other names as, one after another, with where
    /// each row's starts (one more entry than rows, the end)
    @ObservationIgnored private var ownBytes: [UInt8] = []
    @ObservationIgnored private var ownStart: [Int32] = []
    @ObservationIgnored private var altBytes: [UInt8] = []
    @ObservationIgnored private var altStart: [Int32] = []
    nonisolated private static func pack(_ names: [String]) -> ([UInt8], [Int32]) {
        var bytes: [UInt8] = [], start: [Int32] = [0]
        bytes.reserveCapacity(names.reduce(0) { $0 + $1.utf8.count })
        start.reserveCapacity(names.count + 1)
        for n in names { bytes.append(contentsOf: n.utf8); start.append(Int32(bytes.count)) }
        return (bytes, start)
    }

    /// EACH FIRST-LEVEL DIVISION'S PEOPLE, the sum of its towns' (: 39 million), by country and the division's folded
    /// name: how the regions' search tells California from Çal. Made once.
    func regionPeople() -> [String: Int] {
        if let p = peopleByRegion { return p }
        guard ready else { return [:] }
        var out: [String: Int] = [:]
        for r in rows where !r.hit.region.isEmpty {
            out[r.hit.file.lowercased() + "|" + r.hit.region.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), default: 0] += r.hit.people
        }
        peopleByRegion = out
        return out
    }
    @ObservationIgnored private var peopleByRegion: [String: Int]?
    /// every town's country, folded name, division and people, for the regions' search to make its numbers off the main
    /// thread (an array, handed over without copying)
    func peopleRows() -> [(file: String, name: String, region: String, people: Int)] {
        // (its name folded already, as the index keeps it)
        rows.map { (file: $0.hit.file, name: $0.folded, region: $0.hit.region, people: $0.hit.people) }
    }

    /// EACH TOWN'S PEOPLE by country and folded name (: 150,000; the biggest of that name there): what the regions'
    /// search goes by for a second-level division, which is most often its town's name. Made once.
    func townPeople() -> [String: Int] {
        if let p = peopleByTown { return p }
        guard ready else { return [:] }
        var out: [String: Int] = [:]
        for r in rows {
            let k = r.hit.file.lowercased() + "|" + r.hit.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if r.hit.people > out[k] ?? 0 { out[k] = r.hit.people }
        }
        peopleByTown = out
        return out
    }
    @ObservationIgnored private var peopleByTown: [String: Int]?

    /// read the index once (in the background)
    func load() {
        guard !ready, !loading else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            var out: [(String, Hit)] = []
            var gids: [Int] = []
            if case .ok(let d) = await Servers.data.file("native/towns/towns-index-2.wyti"),
               let all = try? JSONSerialization.jsonObject(with: d) as? [[Any]] {
                out.reserveCapacity(all.count)
                for r in all {
                    guard r.count >= 6, let n = r[0] as? String, let f = r[1] as? String else { continue }
                    let gid = (r[2] as? NSNumber)?.intValue ?? 0
                    let h = Hit(name: n, file: f, id: gid != 0 ? "\(f)/\(gid)" : "\(f)/\(n)",
                                people: (r[3] as? NSNumber)?.intValue ?? 0,
                                lat: (r[4] as? NSNumber)?.doubleValue ?? 0, lon: (r[5] as? NSNumber)?.doubleValue ?? 0,
                                region: r.count > 7 ? r[7] as? String ?? "" : "")
                    out.append((n.townFolded, h))
                    gids.append(gid)
                }
            }
            var alt = [String](repeating: "", count: out.count)
            if case .ok(let d) = await Servers.data.file("native/towns/towns-alt-1.wyta"),
               let all = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
                for (i, g) in gids.enumerated() where g != 0 {
                    if let a = all[String(g)] { alt[i] = "|" + a.townFolded }
                }
            }
            var cc: [String: [Int]] = [:]
            for (i, r) in out.enumerated() { cc[r.1.file.lowercased(), default: []].append(i) }
            let own = Self.pack(out.map(\.0))
            let others = Self.pack(alt.map { $0.isEmpty ? "" : $0 + "|" })
            await MainActor.run { [out, alt, cc] in
                let me = TownIndex.shared
                me.rows = out
                me.alt = alt
                me.byCC = cc
                (me.ownBytes, me.ownStart) = own
                (me.altBytes, me.altStart) = others
                me.loading = false
                me.ready = !out.isEmpty
                me.failed = out.isEmpty
                #if DEBUG
                NSLog("wya town index: %d towns", out.count)
                #endif
            }
        }
    }

    /// one town by its key's id, if the index has come a town's other names, folded ( for Luzern), for finding its
    /// guide under the name English uses
    func otherNames(_ id: String) -> [String] {
        _ = hit(id)
        guard let i = byID?[id], i < alt.count else { return [] }
        return alt[i].split(separator: "|").map(String.init)
    }
    /// A COUNTRY'S BIGGEST TOWNS (the index is biggest first): what "japan" typed whole also lists (Tokyo, Yokohama,
    /// Osaka), made once per country
    func biggest(in cc: String, count: Int) -> [Hit] {
        let c = cc.lowercased()
        if let b = biggestBy[c] { return Array(b.prefix(count)) }
        guard ready else { return [] }
        var out: [Hit] = []
        for r in rows where r.hit.file.lowercased() == c {
            out.append(r.hit)
            if out.count == 3 { break }
        }
        biggestBy[c] = out
        return Array(out.prefix(count))
    }
    @ObservationIgnored private var biggestBy: [String: [Hit]] = [:]
    /// a country's biggest towns filed under one region (the index is biggest first)
    func towns(in cc: String, region: String, count: Int) -> [Hit] {
        guard ready, let idx = byCC[cc.lowercased()] else { return [] }
        var out: [Hit] = []
        for i in idx where rows[i].hit.region == region {
            out.append(rows[i].hit)
            if out.count == count { break }
        }
        return out
    }
    func hit(_ id: String) -> Hit? {
        if byID == nil, ready { byID = Dictionary(rows.enumerated().map { ($1.hit.id, $0) }, uniquingKeysWith: { a, _ in a }) }
        if let byID { return byID[id].map { rows[$0].hit } }
        return rows.first { $0.hit.id == id }?.hit
    }
    /// ONE COUNTRY'S TOWN BY ITS NAME as it was typed (case and accents aside; its own name, then its other names), the
    /// most peopled of that name there, or nil: how a town written into a country's Details is found
    func named(_ name: String, in cc: String) -> Hit? {
        let q = name.trimmingCharacters(in: .whitespaces).townFolded
        guard ready, !q.isEmpty else { return nil }
        // (each answer kept: Lists asks again for every thing in a list each time its tile draws)
        let k = cc.lowercased() + "|" + q
        if let known = namedKept[k] { return known }
        let found = lookUp(q, cc.lowercased())
        namedKept[k] = .some(found)
        return found
    }
    @ObservationIgnored private var namedKept: [String: Hit?] = [:]
    /// THE INDEX'S OWN TOWN FOR A CITY OF THE CITIES' FILE (which has no ids for the United States): of that name in that
    /// country, the one at that point (within about 25 km), so a city from a page's list has the same key as from the
    /// map or the search (Maine's Portland was Oregon's, critic 17 Dec)
    func at(_ name: String, in cc: String, lat: Double, lon: Double) -> Hit? {
        let c = cc.lowercased()
        guard ready, let mine = byCC[c] else { return nil }
        if byNameIn[c] == nil {
            var d: [String: [Int]] = [:]
            for i in mine { d[rows[i].folded, default: []].append(i) }
            byNameIn[c] = d
        }
        let k = cos(lat * .pi / 180)
        var best: Hit?, bd = 0.05
        for i in byNameIn[c]?[name.townFolded] ?? [] {
            let h = rows[i].hit, dy = h.lat - lat, dx = (h.lon - lon) * k
            if dx * dx + dy * dy < bd { bd = dx * dx + dy * dy; best = h }
        }
        return best
    }
    @ObservationIgnored private var byNameIn: [String: [String: [Int]]] = [:]
    private func lookUp(_ q: String, _ c: String) -> Hit? {
        guard let mine = byCC[c] else { return nil }
        for i in mine where rows[i].folded == q { return rows[i].hit }
        guard alt.count == rows.count else { return nil }
        // (its other names, each between bars: the last one has no bar after it)
        let bar = "|" + q + "|", last = "|" + q
        for i in mine where !alt[i].isEmpty && (alt[i].hasSuffix(last) || alt[i].contains(bar)) { return rows[i].hit }
        return nil
    }
    /// each town's row by its id, made once at the first look-up (the Stamped list asks for many)
    @ObservationIgnored private var byID: [String: Int]?

    /// DID YOU MEAN (1.10's rule for a typo, D12): nothing found, the biggest of the 40,000 most peopled towns within
    /// two letters' change of what was typed (its whole name or its first word; from four letters; is Frankfurt am
    /// Main), or nil
    @ObservationIgnored private var lastGuess: (q: String, hit: Hit?)?
    func guess(_ query: String) -> Hit? {
        let q = query.trimmingCharacters(in: .whitespaces).townFolded
        // (longer than any town's name give or take two: nothing to guess, and the guess's pass held the screen)
        guard ready, q.count >= 4, q.count <= 60 else { return nil }
        if let g = lastGuess, g.q == q { return g.hit }
        let a = Array(q.unicodeScalars)
        // (how many slips: one in a short name, two from seven letters, as the countries' own guess, a third of them)
        let cap = a.count >= 7 ? 2 : 1
        var best: (Hit, Int)?
        for r in rows.prefix(40_000) {
            // its whole name, or its first word when what was typed is one ( for Frankfurt am Main)
            let whole = Array(r.folded.unicodeScalars)
            let first = q.contains(" ") ? whole : Array((r.folded.split(separator: " ").first.map(String.init) ?? r.folded).unicodeScalars)
            let b = abs(a.count - first.count) < abs(a.count - whole.count) ? first : whole
            guard abs(a.count - b.count) <= cap else { continue }
            let d = Self.distance(a, b, cap: cap)
            if d <= cap, best == nil || d < best!.1 { best = (r.hit, d); if d == 1 { break } }
        }
        lastGuess = (q, best?.0)
        return best?.0
    }
    /// letters to change, insert or drop (stopped past `cap`), with two neighbours swapped counting as one
    private static func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], cap: Int) -> Int {
        let n = a.count, m = b.count
        var pp = [Int](repeating: 0, count: m + 1), p = Array(0 ... m), c = [Int](repeating: 0, count: m + 1)
        for i in 1 ... n {
            c[0] = i
            var low = c[0]
            for j in 1 ... m {
                var v = min(p[j] + 1, c[j - 1] + 1, p[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { v = min(v, pp[j - 2] + 1) }
                c[j] = v; low = min(low, v)
            }
            if low > cap { return cap + 1 }
            pp = p; p = c
        }
        return p[m]
    }

    /// A REGION BY ONE NAME (3 Dec): the towns' divisions come in two tongues within one country (Italy's World Heritage
    /// list read Lombardia over Lombardy, Toscana over Tuscany; Bayern and Bavaria); a rarer name whose towns lie among
    /// another's, each town's nearest neighbour mostly of that other name, is said as that one. A region of its own
    /// (Berlin inside Brandenburg) keeps its name: its towns' neighbours are its own. Worked out once a country, for
    /// what the app shows; the towns keep their names for the regions' search
    func regionName(_ region: String, cc: String) -> String {
        guard ready, !region.isEmpty else { return region }
        let c = cc.lowercased()
        // (in English where the country's outlines and records name it, as a set's place in it is named, 3 Dec)
        if let e = RegionShapes.shared.english(towns: region, cc: c) { return e }
        if aliases[c] == nil { aliases[c] = makeAliases(c) }
        return aliases[c]?[region] ?? region
    }
    @ObservationIgnored private var aliases: [String: [String: String]] = [:]
    private func makeAliases(_ cc: String) -> [String: String] {
        guard let idx = byCC[cc] else { return [:] }
        let towns = idx.map { rows[$0].hit }.filter { !$0.region.isEmpty }
        var count: [String: Int] = [:]
        for t in towns { count[t.region, default: 0] += 1 }
        guard count.count > 1 else { return [:] }
        // (half-degree cells: a town's nearest neighbour is looked for in its own cell and the eight round it)
        func cell(_ a: Double) -> Int { Int((a * 2).rounded(.down)) }
        var grid: [Int: [Int]] = [:]
        for (i, t) in towns.enumerated() { grid[cell(t.lat) * 1000 + cell(t.lon), default: []].append(i) }
        var near: [String: [String: Int]] = [:]
        for (i, t) in towns.enumerated() {
            let r0 = cell(t.lat), c0 = cell(t.lon), k = cos(t.lat * .pi / 180)
            var best = -1, bd = Double.infinity
            for dr in -1 ... 1 {
                for dc in -1 ... 1 {
                    for j in grid[(r0 + dr) * 1000 + c0 + dc] ?? [] where j != i {
                        let dy = towns[j].lat - t.lat, dx = (towns[j].lon - t.lon) * k
                        let d = dx * dx + dy * dy
                        if d < bd { bd = d; best = j }
                    }
                }
            }
            if best >= 0 { near[t.region, default: [:]][towns[best].region, default: 0] += 1 }
        }
        // (a city that is its own region keeps it, Bremen's four towns lying among Lower Saxony's)
        let cities = Set(towns.filter { $0.name == $0.region }.map(\.region))
        var out: [String: String] = [:]
        for (r, n) in count where !cities.contains(r) {
            guard let m = near[r]?.filter({ $0.key != r }).max(by: { $0.value < $1.value }) else { continue }
            if (count[m.key] ?? 0) > n, Double(m.value) >= 0.6 * Double(n) { out[r] = m.key }
        }
        for (r, m) in out { if let mm = out[m], mm != r { out[r] = mm } }
        return out
    }

    /// the town nearest a spot within `km`, or nil (a pin's own place, 11.5's); nil until loaded
    func nearest(lat: Double, lon: Double, km: Double = 15) -> Hit? {
        guard ready else { return nil }
        let reach = km / 111.2, k = cos(lat * .pi / 180)
        var best: Hit?, bd = reach * reach
        for r in rows {
            let dy = r.hit.lat - lat
            guard abs(dy) < reach else { continue }
            var dx = r.hit.lon - lon
            if dx > 180 { dx -= 360 } else if dx < -180 { dx += 360 }
            dx *= k
            let d = dx * dx + dy * dy
            if d < bd { bd = d; best = r.hit }
        }
        return best.map(city)
    }

    /// THE PLACE A SPOT IS IN, by the name people know: the nearest town, unless a city at least five times its size
    /// has the spot well inside it (within 2 km + √people / 200 of its middle: Barcelona 8.5 km, New York 17 km;
    /// Versailles, 17 km from Paris, stays Versailles)
    func place(lat: Double, lon: Double, km: Double = 15) -> Hit? {
        guard let n = nearest(lat: lat, lon: lon, km: km) else { return nil }
        let k = cos(lat * .pi / 180)
        for r in rows {
            let h = r.hit
            guard h.people >= 300_000 else { break }
            guard h.people >= n.people * 5, h.file == n.file else { continue }
            // (a little wider, 26 Nov: the Golden Gate Bridge, 7.2 km from San Francisco, had gone to Sausalito)
            let reach = (2 + Double(h.people).squareRoot() / 150) / 111.2
            let dy = h.lat - lat, dx = (h.lon - lon) * k
            if dx * dx + dy * dy <= reach * reach { return city(h) }
        }
        return n
    }

    /// THE COUNTRY A POINT FILED UNDER `file` IS IN: the file's, unless none of that country's towns is within 60 km of
    /// it and another's is (26 Nov: the Alps' record is filed under Hungary, its point in Switzerland); kept per key
    @ObservationIgnored private var countryKept: [String: String] = [:]
    func country(of key: String, lat: Double, lon: Double, file: String) -> String {
        guard ready else { return file }
        if let had = countryKept[key] { return had }
        let k = cos(lat * .pi / 180)
        let within = nearest(lat: lat, lon: lon, count: 12).filter { t in
            let dy = (t.lat - lat) * 111.2, dx = (t.lon - lon) * 111.2 * k
            return dx * dx + dy * dy <= 3600
        }
        var out = file
        if let other = within.first, !within.contains(where: { $0.file.lowercased() == file.lowercased() }) { out = other.file.lowercased() }
        countryKept[key] = out
        return out
    }

    /// the `count` towns nearest a point, nearest first (What's here?, A11.4), however far
    func nearest(lat: Double, lon: Double, count: Int) -> [Hit] {
        guard ready, count > 0 else { return [] }
        // (a city's districts are its city: the nearest few are found, then one of each, 18 Dec: by the Eiffel Tower
        // What's here listed "Paris" three times, three districts)
        var seen = Set<String>()
        return nearestRaw(lat: lat, lon: lon, count: count * 4).map(city).filter { seen.insert($0.id).inserted }.prefix(count).map { $0 }
    }
    private func nearestRaw(lat: Double, lon: Double, count: Int) -> [Hit] {
        let k = cos(lat * .pi / 180)
        var best: [(Double, Hit)] = []
        var worst = Double.infinity
        for r in rows {
            let dy = r.hit.lat - lat
            guard best.count < count || dy * dy < worst else { continue }
            var dx = r.hit.lon - lon
            if dx > 180 { dx -= 360 } else if dx < -180 { dx += 360 }
            dx *= k
            let d = dx * dx + dy * dy
            guard best.count < count || d < worst else { continue }
            best.append((d, r.hit))
            best.sort { $0.0 < $1.0 }
            if best.count > count { best.removeLast() }
            if best.count == count { worst = best[count - 1].0 }
        }
        return best.map(\.1)
    }
    /// A CITY'S NUMBERED DISTRICT AS THE CITY ITSELF: the country's own town of that name (18 Dec, critic: "Paris 16
    /// Passy" was renamed "Paris" and kept Passy's id, so a stamp of "Paris" stamped Passy and the real Paris card still
    /// said Stamp); renamed in place only where the country has no such town
    func city(_ h: Hit) -> Hit {
        let c = Self.asCity(h)
        guard c.name != h.name, let real = named(c.name, in: h.file), !Self.isDistrict(real.name) else { return c }
        return real
    }

    /// at most `limit` towns for what was typed: the open country's first (`open`, its file), then everywhere a
    /// district by its city's name ( is Paris); any other town as it is
    nonisolated static func asCity(_ h: Hit) -> Hit {
        guard isDistrict(h.name), let d = h.name.range(of: " [0-9]{1,2}( |$)", options: .regularExpression) else { return h }
        return Hit(name: String(h.name[..<d.lowerBound]), file: h.file, id: h.id, people: h.people, lat: h.lat, lon: h.lon, region: h.region)
    }
    /// how many people live in a town's first-level division more than 25 km from it (kept per town)
    func peopleBeyond(_ t: Hit) -> Int {
        if let n = beyond[t.id] { return n }
        guard ready, !t.region.isEmpty else { return 0 }
        let f = t.region.townFolded, cosLat = cos(t.lat * .pi / 180)
        var n = 0
        for i in byCC[t.file.lowercased()] ?? [] {
            let h = rows[i].hit
            guard h.id != t.id, h.region.townFolded == f else { continue }
            let dy = (h.lat - t.lat) * 111, dx = (h.lon - t.lon) * 111 * cosLat
            if dx * dx + dy * dy > 25 * 25 { n += h.people }
        }
        beyond[t.id] = n
        return n
    }
    @ObservationIgnored private var beyond: [String: Int] = [:]
    /// a country's towns as points with their people (for what a region's outline holds)
    func points(in cc: String) -> [(id: String, lat: Double, lon: Double, people: Int)] {
        (byCC[cc.lowercased()] ?? []).map { let h = rows[$0].hit; return (id: h.id, lat: h.lat, lon: h.lon, people: h.people) }
    }
    /// the town is its first-level division: under 15% of its own people live in the division beyond 25 km of it
    func isItsDivision(_ t: Hit) -> Bool { t.people > 0 && Double(peopleBeyond(t)) < 0.15 * Double(t.people) }

    /// a city's numbered district (,,)
    nonisolated static func isDistrict(_ n: String) -> Bool {
        n.range(of: "^[^0-9]+ [0-9]{1,2}( .*)?$", options: .regularExpression) != nil
    }
    /// THE TOWNS CALLED JUST WHAT WAS TYPED, the likeliest first, for a place added to a list: by size, a city people know
    /// counting five times over, and a town of a country the list is in up to thirty times, by how much of the list is
    /// there (`home`: 0 to 1 by country). Toledo after Madrid and Seville is Spain's, on its own Ohio's; Paris after Texas'
    /// towns still France's. (Porto went in as Brazil's, behind Porto Alegre and Porto Velho; Seville as one of 2,340
    /// people in the United States, Spain's being Sevilla in the index, 24 Dec)
    func called(_ query: String, home: [String: Double], known: (Hit) -> Bool) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces).townFolded
        guard ready, q.count >= 2 else { return [] }
        var all = hits(query, open: nil, limit: 4).filter { h in h.name.townFolded == q || otherNames(h.id).contains(q) }
        for cc in home.keys { if let h = own(q, cc) { all.append(h) } }
        // (and the town World Heritage is named for, behind bigger ones of the name)
        for t in SearchResults.heritageTowns() where t.name == q { if let h = own(q, t.cc, near: t.at) { all.append(h) } }
        let big = all.contains { $0.name.townFolded == q && $0.people >= 50_000 }
        var seen = Set<String>()
        return all.filter { seen.insert($0.id).inserted }.map { h -> (Hit, Double) in
            // (a town only once called so, somewhere in GeoNames, waits behind a big one of the name itself)
            let named = h.name.townFolded == q || !big
            return (h, Double(max(1, h.people)) * (known(h) ? 5 : 1) * (1 + 29 * (home[h.file.lowercased()] ?? 0)) * (named ? 1 : 0.02))
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }
    /// a country's biggest town of exactly this folded name, by its own name
    /// (or, given a place on the map, the one nearest it: Salamanca the city, not Madrid's district of the name)
    func own(_ q: String, _ cc: String, near at: SIMD2<Float>? = nil) -> Hit? {
        guard let mine = byCC[cc] else { return nil }
        if byNameIn[cc] == nil {
            var d: [String: [Int]] = [:]
            for i in mine { d[rows[i].folded, default: []].append(i) }
            byNameIn[cc] = d
        }
        guard let all = byNameIn[cc]?[q] else { return nil }
        guard let at, all.count > 1 else { return all.first.map { rows[$0].hit } }
        let far = { (h: Hit) -> Float in let d = EqualEarth.project(lon: h.lon, lat: h.lat) - at; return d.x * d.x + d.y * d.y }
        return all.map { rows[$0].hit }.min { far($0) < far($1) }
    }

    func hits(_ query: String, open: String?, limit: Int = 6) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces).townFolded
        guard ready, !q.isEmpty else { return [] }
        if let l = last, l.q == q, l.open == open { return l.hits }
        // (: a town whose name is exactly what was typed, in its own name or one of its other names, comes first: is
        // Lucerne (Luzern) before Lucerne Valley; the other names are looked at every time, not only when the own
        // names left room)
        var exact: [Hit] = []
        var home: [Hit] = [], away: [Hit] = [], homeIn: [Hit] = [], awayIn: [Hit] = []
        let qb = Array(q.utf8), ql = qb.count, inside = q.count >= 3
        guard ownStart.count == rows.count + 1 else { return [] }
        ownBytes.withUnsafeBufferPointer { nb in
            qb.withUnsafeBufferPointer { qp in
                guard let base = nb.baseAddress, let qa = qp.baseAddress else { return }
                var reached = rows.count
                for i in 0 ..< rows.count {
                    let a = Int(ownStart[i]), n = Int(ownStart[i + 1]) - a
                    // (the same tests as the names as strings: all of it, its start; anywhere in it below)
                    let starts = n >= ql && memcmp(base + a, qa, ql) == 0
                    if starts && n == ql {
                        if exact.count < limit { exact.append(rows[i].hit) }
                    } else if starts {
                        if rows[i].hit.file == open { home.append(rows[i].hit) } else if away.count < limit { away.append(rows[i].hit) }
                    }
                    // enough found: the open country's (or, with none open, everywhere's) names starting with what
                    // was typed
                    if home.count >= limit
                        || (open == nil && away.count >= limit && exact.count >= 1 && (exact.count >= limit || rows[i].hit.people < 10_000)) {
                        reached = i + 1; break
                    }
                }
                guard inside, reached > 0 else { return }
                let end = Int(ownStart[reached])
                var from = 0
                while from < end, let f = memmem(base + from, end - from, qa, ql) {
                    let off = base.distance(to: f.assumingMemoryBound(to: UInt8.self))
                    var lo = 0, hi = reached - 1
                    while lo < hi { let mid = (lo + hi + 1) / 2; if Int(ownStart[mid]) <= off { lo = mid } else { hi = mid - 1 } }
                    let i = lo, a = Int(ownStart[i]), n = Int(ownStart[i + 1]) - a
                    guard off + ql <= a + n else { from = off + 1; continue }
                    from = a + n
                    // (one that starts with it is counted above already)
                    guard off > a else { continue }
                    if rows[i].hit.file == open { if homeIn.count < limit { homeIn.append(rows[i].hit) } }
                    else if awayIn.count < limit { awayIn.append(rows[i].hit) }
                    if homeIn.count >= limit && awayIn.count >= limit { break }
                }
            }
        }
        var exactAlt: [Hit] = [], homeAlt: [Hit] = [], awayAlt: [Hit] = []
        if q.count >= 2, !q.contains("|"), altStart.count == rows.count + 1 {
            // (each row's other names are: one starting with it holds "|q|q|")
            let bar = Array(("|" + q).utf8), whole = Array(("|" + q + "|").utf8)
            altBytes.withUnsafeBufferPointer { ab in
                bar.withUnsafeBufferPointer { bp in
                    whole.withUnsafeBufferPointer { wp in
                        guard let base = ab.baseAddress, let b = bp.baseAddress, let w = wp.baseAddress else { return }
                        let total = ab.count
                        var from = 0
                        while from < total, let f = memmem(base + from, total - from, b, bar.count) {
                            let off = base.distance(to: f.assumingMemoryBound(to: UInt8.self))
                            // (its row: the last whose names start at or before the find)
                            var lo = 0, hi = rows.count - 1
                            while lo < hi { let mid = (lo + hi + 1) / 2; if Int(altStart[mid]) <= off { lo = mid } else { hi = mid - 1 } }
                            let i = lo, a = Int(altStart[i]), n = Int(altStart[i + 1]) - a
                            // (a find running on into the next row's names is none: look again one byte on)
                            guard off + bar.count <= a + n else { from = off + 1; continue }
                            from = a + n
                            guard n > bar.count else { continue }
                            let hit = rows[i].hit
                            // (another name of three letters or fewer is often a code: Limão, a district of São Paulo,
                            // is also LIM, Lima's airport, and as named exactly it pushed Limassol out of lim; such a
                            // name counts whole only for a big town, nyc, la)
                            if memmem(base + a, n, w, whole.count) != nil, q.count > 3 || hit.people >= 100_000 {
                                if exactAlt.count < limit { exactAlt.append(hit) }
                            } else if hit.file == open { if homeAlt.count < limit { homeAlt.append(hit) } } else if awayAlt.count < limit { awayAlt.append(hit) }
                            if exactAlt.count >= limit { break }
                        }
                    }
                }
            }
        }
        // exact names, biggest first (the rows are in order of size)
        let ownBig = exact.contains { $0.people >= 50_000 }
        // (a small one called so only by another name waits behind a big town that starts with what was typed)
        let bigBegun = (home + away).first.map { $0.people >= 100_000 } ?? false
        let smallAlt = bigBegun ? exactAlt.filter { $0.people < 50_000 } : []
        let exactAll = (ownBig ? exact : exact + exactAlt.filter { !smallAlt.contains($0) }).sorted { $0.people > $1.people }
        var seen = Set<String>()
        let numbered = !q.contains(where: \.isNumber)
        let h = Array((exactAll + home + homeIn + away + awayIn + homeAlt + awayAlt + (ownBig ? exactAlt : smallAlt))
            .filter { seen.insert($0.id).inserted && !(numbered && Self.isDistrict($0.name)) }.prefix(limit))
        last = (q, open, h)
        return h
    }
}

extension String {
    /// two or more words typed (folded), each starting a word of this folded name, wherever they stand in it
    nonisolated func hasWordsApart(_ q: String) -> Bool {
        let words = q.split(separator: " ")
        guard words.count >= 2 else { return false }
        return words.allSatisfy { hasPrefix($0) || contains(" " + $0) }
    }
    /// a name as search compares it: case and accents gone, and German's written-out umlauts read as the plain vowel
    /// on both sides ( finds Zürich, Münster)
    nonisolated var townFolded: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "æ", with: "ae")
            .replacingOccurrences(of: "ø", with: "o").replacingOccurrences(of: "ł", with: "l").replacingOccurrences(of: "ß", with: "ss")
            .replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "đ", with: "d").replacingOccurrences(of: "þ", with: "th")
            .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "\u{2013}", with: " ").replacingOccurrences(of: "\u{2010}", with: " ")
            // (and an apostrophe is nothing: was only a for Côte d'Ivoire)
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "ae", with: "a").replacingOccurrences(of: "oe", with: "o")
            .replacingOccurrences(of: "ue", with: "u")
            // (one form of every letter, so names and what was typed compare as bytes as they did as strings)
            .precomposedStringWithCanonicalMapping
    }
}
