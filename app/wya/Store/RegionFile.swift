import Foundation
import simd

/// ONE COUNTRY'S REGIONS AT ONE LEVEL (Part 6, D10): a `.wyar` file ("WYAR", u32 1, u32 head length, a JSON head
/// {t: [sx, sy, tx, ty], u: units, o: each unit's rings as arc indices (~i reversed), f}, u32 arcs, their starts, then
/// every point as absolute quantized int32 x, y; raw DEFLATE, or plain). A unit is {id, n (name), c (code), p (its
/// parent one level up), q (the disputed piece it lies in, D1b)}; a unit cut by a piece line is several entries with
/// the same id. Rings are even-odd: a ring inside another of the same unit is a hole.
nonisolated struct RegionFile: Sendable {
    struct Unit: Sendable {
        let id: String
        let name: String
        let code: String?
        let parent: String?
        let piece: String?
        /// its rings in longitude and latitude
        let rings: [[SIMD2<Double>]]
    }
    let units: [Unit]
    /// the lines between two different regions (each arc used by units of two ids), in longitude and latitude: the
    /// borders drawn inside the country (its outline is the world's own line)
    let inner: [[SIMD2<Double>]]

    /// the distinct regions (a unit cut by a piece line counts once)
    var ids: [String] {
        var seen = Set<String>(), out: [String] = []
        for u in units where seen.insert(u.id).inserted { out.append(u.id) }
        return out
    }

    init?(data packed: Data) {
        let raw: Data
        if packed.starts(with: [0x57, 0x59, 0x41, 0x52]) { raw = packed }   // "WYAR", plain
        else if let d = try? (packed as NSData).decompressed(using: .zlib) as Data { raw = d }
        else { return nil }
        guard raw.count > 12, raw.starts(with: [0x57, 0x59, 0x41, 0x52]) else { return nil }
        struct Head: Decodable {
            struct U: Decodable { let id: String; let n: String?; let c: String?; let p: String?; let q: String? }
            let t: [Double]
            let u: [U]
            let o: [[[Int]]]
        }
        func u32(_ at: Int) -> Int {
            raw.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian) }
        }
        let jn = u32(8)
        guard raw.count >= 12 + jn + 4,
              let head = try? JSONDecoder().decode(Head.self, from: raw.subdata(in: 12 ..< 12 + jn)),
              head.t.count == 4, head.u.count == head.o.count else { return nil }
        var o = 12 + jn
        let n = u32(o); o += 4
        guard raw.count >= o + 4 * (n + 1) else { return nil }
        var starts = [Int](repeating: 0, count: n + 1)
        for i in 0 ... n { starts[i] = u32(o + 4 * i) }
        o += 4 * (n + 1)
        let total = starts[n]
        guard raw.count >= o + 8 * total else { return nil }
        let sx = head.t[0], sy = head.t[1], tx = head.t[2], ty = head.t[3]
        let pts: [SIMD2<Double>] = raw.withUnsafeBytes { b in
            (0 ..< total).map { k in
                let x = Int32(littleEndian: b.loadUnaligned(fromByteOffset: o + 8 * k, as: Int32.self))
                let y = Int32(littleEndian: b.loadUnaligned(fromByteOffset: o + 8 * k + 4, as: Int32.self))
                return SIMD2(Double(x) * sx + tx, Double(y) * sy + ty)
            }
        }
        func arc(_ r: Int) -> ArraySlice<SIMD2<Double>> {
            let i = r >= 0 ? r : ~r
            guard i < n else { return [] }
            let s = pts[starts[i] ..< starts[i + 1]]
            return r >= 0 ? s : ArraySlice(s.reversed())
        }
        var users = [Set<String>](repeating: [], count: n)
        for (u, rings) in zip(head.u, head.o) {
            for ring in rings { for r in ring { let i = r >= 0 ? r : ~r; if i < n { users[i].insert(u.id) } } }
        }
        // one line per border between two regions: the arcs the same two regions share, joined end to end (a border
        // built from many small arcs, as levels built on their communes' arcs are, draws as one line, A6.9)
        var groups: [[String]: [Int]] = [:]
        for i in 0 ..< n where users[i].count >= 2 { groups[users[i].sorted(), default: []].append(i) }
        func q(_ p: SIMD2<Double>) -> SIMD2<Int64> { SIMD2(Int64((p.x * 1e6).rounded()), Int64((p.y * 1e6).rounded())) }
        var lines: [[SIMD2<Double>]] = []
        for (_, arcs) in groups.sorted(by: { $0.value[0] < $1.value[0] }) {
            var pieces = arcs.map { Array(arc($0)) }.filter { $0.count >= 2 }
            while !pieces.isEmpty {
                var line = pieces.removeLast()
                var grew = true
                while grew {
                    grew = false
                    for (k, pc) in pieces.enumerated() {
                        let a = q(pc.first!), b = q(pc.last!), s0 = q(line.first!), e0 = q(line.last!)
                        if a == e0 { line += pc.dropFirst() }
                        else if b == e0 { line += pc.reversed().dropFirst() }
                        else if b == s0 { line = pc + line.dropFirst() }
                        else if a == s0 { line = pc.reversed() + line.dropFirst() }
                        else { continue }
                        pieces.remove(at: k); grew = true; break
                    }
                }
                lines.append(line)
            }
        }
        inner = lines
        units = zip(head.u, head.o).map { u, rings in
            let rs: [[SIMD2<Double>]] = rings.map { ring in
                var p: [SIMD2<Double>] = []
                for r in ring { let a = arc(r); p.append(contentsOf: p.isEmpty ? a : a.dropFirst()) }
                return p
            }
            return Unit(id: u.id, name: u.n.map(RegionIndex.tidy) ?? u.id, code: u.c, parent: u.p, piece: u.q, rings: rs)
        }
    }
}

/// THE REGION LEVELS OF EVERY PLACE (D10's `region-levels.json`): per place its levels in the file's order (a level's
/// file is `<place>-<row>.wyar`), each with its count and its English names; the bundled level is marked `first`
nonisolated final class RegionCatalog: @unchecked Sendable {
    static let shared = RegionCatalog()
    struct Level: Decodable, Sendable {
        let n: Int
        let k: String?
        let e: [String]?
        let first: Bool?
        var one: String { e?.first ?? k ?? "Region" }
        var many: String { e?.last ?? k ?? "Regions" }
    }
    private let lock = NSLock()
    private var table: [String: [Level]]?
    private var files: [String: RegionFile] = [:]

    var levels: [String: [Level]] {
        lock.lock(); defer { lock.unlock() }
        if let t = table { return t }
        var t: [String: [Level]] = [:]
        if let url = Bundle.main.url(forResource: "region-levels", withExtension: "json"),
           let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode([String: [Level]].self, from: d) { t = m }
        table = t
        return t
    }
    /// a place's bundled level: its row (1-based, the file's number) and the level
    func first(_ place: String) -> (row: Int, level: Level)? {
        guard let rows = levels[place], let i = rows.firstIndex(where: { $0.first == true }) else { return nil }
        return (i + 1, rows[i])
    }
    /// what a place calls its first parts, in a sentence (Länder, cantons, states and territories) and as a
    /// title; regions where the table has no word for them
    func partsWord(_ place: String) -> String {
        guard let l = first(place.lowercased())?.level else { return "regions" }
        let w = l.many
        return w.unicodeScalars.allSatisfy(\.isASCII) ? w.lowercased() : w
    }
    func partsTitle(_ place: String) -> String {
        let w = partsWord(place)
        return w.prefix(1).uppercased() + w.dropFirst()
    }
    /// the levels in use, coarsest first (the table's order is not top-down where a reform added a row at the end)
    func used(_ place: String) -> [(row: Int, level: Level)] {
        (levels[place] ?? []).enumerated().filter { $0.element.n > 0 }.map { ($0.offset + 1, $0.element) }
            .sorted { $0.1.n < $1.1.n }
    }
    /// a level's file, read once: the bundled first level, or a finer one already downloaded (off the main thread is
    /// the caller's business: the biggest bundled one is 1 MB)
    func file(_ place: String, row: Int) -> RegionFile? {
        let key = "\(place)-\(row)"
        lock.lock()
        if let f = files[key] { lock.unlock(); return f }
        lock.unlock()
        let url = Bundle.main.url(forResource: key, withExtension: "wyar") ?? DevDataClient.cache(Self.path(key))
        guard let d = try? Data(contentsOf: url), let f = RegionFile(data: d) else { return nil }
        lock.lock(); files[key] = f; lock.unlock()
        return f
    }
    /// a level's file from wherever it is: the phone, or the data server (Part 17.7), kept once it has come. nil when it
    /// can't be had now (offline, or the server has no such file)
    func fetch(_ place: String, row: Int) async -> RegionFile? {
        if case .ok(let f) = await load(place, row: row) { return f }
        return nil
    }
    /// the same, saying why when it can't: no network or no server ("Not ready", 6.6), or the server answered with no
    /// file or one that can't be read ("Couldn't load", 12.5)
    enum Load: Sendable { case ok(RegionFile), offline, failed }
    func load(_ place: String, row: Int) async -> Load {
        if let f = file(place, row: row) { return .ok(f) }
        let key = "\(place)-\(row)"
        switch await Servers.data.file(Self.path(key)) {
        case .offline: return .offline
        case .missing, .failed: return .failed
        case .ok(let d):
            guard let f = RegionFile(data: d) else { DevDataClient.forget(Self.path(key)); return .failed }
            keep(f, key)
            return .ok(f)
        }
    }
    private func keep(_ f: RegionFile, _ key: String) { lock.lock(); files[key] = f; lock.unlock() }
    /// is a level's file on the phone (read, bundled or downloaded), without reading it
    func has(_ place: String, row: Int) -> Bool {
        let key = "\(place)-\(row)"
        lock.lock(); let read = files[key] != nil; lock.unlock()
        return read || Bundle.main.url(forResource: key, withExtension: "wyar") != nil
            || FileManager.default.fileExists(atPath: DevDataClient.cache(Self.path(key)).path)
    }
    /// where a level's file is on the data server
    static func path(_ key: String) -> String { "native/regions/\(key).wyar" }
}

/// WHAT A REGION HOLDS, from its outline in the country's file: its area in km², and how many people of the country's
/// towns live inside it more than 25 km from the town it is named for. Read once in the background, kept, and watched
/// (a search row read before it came is drawn again with it). How the search tells a city's own council area (the
/// City of Sydney, 25 km², for a city of 5.4 million) and a province of many towns (Madrid's, 8,000 km²) from the city
/// the region is named for, 3 Dec.
@MainActor
@Observable
final class RegionAreas {
    static let shared = RegionAreas()
    struct Facts: Sendable, Codable { let km2: Double; let beyond: Int }
    /// (kept on the phone: a region's outline is read once, ever, not each time the app opens)
    private(set) var facts: [String: Facts] = RegionAreas.saved()
    @ObservationIgnored private var asked: Set<String> = []
    private static var file: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("region-facts-1.json")
    }
    private static func saved() -> [String: Facts] {
        guard let d = try? Data(contentsOf: file), let f = try? JSONDecoder().decode([String: Facts].self, from: d) else { return [:] }
        return f
    }
    private func save() {
        let all = facts, url = Self.file
        Task.detached(priority: .background) { if let d = try? JSONEncoder().encode(all) { try? d.write(to: url, options: .atomic) } }
    }
    /// what it holds around that town, or nil until it has come (asked for the first time it is wanted)
    func facts(_ place: String, row: Int, id: String, around t: TownIndex.Hit) -> Facts? {
        let k = "\(place.lowercased())-\(row)|\(id)|\(t.id)"
        if let f = facts[k] { return f }
        guard asked.insert(k).inserted else { return nil }
        let p = place.lowercased(), lat = t.lat, lon = t.lon, me = t.id
        let towns = TownIndex.shared.points(in: t.file).filter { $0.id != me }
        Task.detached(priority: .utility) {
            guard let file = await RegionCatalog.shared.fetch(p, row: row) else { return }
            let rings = file.units.filter { $0.id == id || $0.code == id }.flatMap(\.rings)
            let km2 = rings.reduce(0) { $0 + abs(Self.ringArea($1)) }
            let cosLat = cos(lat * .pi / 180)
            var beyond = 0
            for x in towns {
                let dy = (x.lat - lat) * 111, dx = (x.lon - lon) * 111 * cosLat
                guard dx * dx + dy * dy > 25 * 25, Self.inside(x.lon, x.lat, rings) else { continue }
                beyond += x.people
            }
            let f = Facts(km2: km2, beyond: beyond)
            await MainActor.run {
                RegionAreas.shared.facts[k] = f
                RegionAreas.shared.save()
                #if DEBUG
                NSLog("wya region facts %@ %.1f km2, %d beyond 25 km", k, km2, beyond)
                #endif
            }
        }
        return nil
    }
    /// a point inside the rings (even-odd: a hole's ring takes it out again)
    nonisolated static func inside(_ x: Double, _ y: Double, _ rings: [[SIMD2<Double>]]) -> Bool {
        var c = false
        for r in rings where r.count > 2 {
            var j = r.count - 1
            for i in r.indices {
                let a = r[i], b = r[j]
                if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { c.toggle() }
                j = i
            }
        }
        return c
    }
    /// a ring's area in km² (longitude and latitude laid flat at its own latitude: a region is small beside the Earth)
    nonisolated static func ringArea(_ r: [SIMD2<Double>]) -> Double {
        guard r.count > 2 else { return 0 }
        let lat0 = r.reduce(0) { $0 + $1.y } / Double(r.count)
        let kx = 111.32 * cos(lat0 * .pi / 180), ky = 110.57
        var s = 0.0
        for i in r.indices {
            let a = r[i], b = r[(i + 1) % r.count]
            s += (a.x * kx) * (b.y * ky) - (b.x * kx) * (a.y * ky)
        }
        return s / 2
    }
}
