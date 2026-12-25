import Foundation
import simd

/// THINGS (Part 7.1, D5): the places to go in a country that are not towns (museums, castles, lakes, parks, beaches,
/// stations ...), each in one of the twelve kinds, read from the data server per country (`native/things/
/// things-<cc>-3.wyth`: rows [Wikidata id, name, kind, lat, lon, fame, description, photo], famous first; built from the
/// server's Wikidata places by data/pipeline d5_things.py) the first time the country opens in Places, kept for the
/// session. Fame: 3 World Heritage or known in 40+ Wikipedias, 2 from 12, 1 from 4, 0.
@MainActor
@Observable
final class ThingStore {
    static let shared = ThingStore()
    static let kinds = ["city", "area", "landmark", "mountain", "water", "nature", "spot", "stay", "station", "route", "event", "other"]
    struct Thing: Hashable {
        let id: String
        let name: String
        let kind: Int
        let at: SIMD2<Float>
        let fame: Int
        let line: String
        let photo: String
        /// `m:wd:Q1234` (Part 0.2.2's thing key, its source's id)
        var key: PlaceKey { PlaceKey(.thing, "wd:" + id) }
        var kindName: String { ThingStore.kinds[min(max(kind, 0), 11)] }
        /// A description as a card's line: its first part only (before a semicolon or a second sentence), no full
        /// stop, no continent after its country, and a long one ends at the last whole phrase that fits two lines.
        nonisolated static func noContinent(_ raw: String, name: String = "") -> String {
            let continent = #",\s*(Europe|Africa|Asia|North America|South America|Oceania|Antarctica)$"#
            var d = raw.trimmingCharacters(in: .whitespaces)
            // (Wikidata's own filing, "Wikimedia list article", is no line: the card says its country instead)
            if d.range(of: "Wikimedia", options: .caseInsensitive) != nil { return "" }
            // (only another or a former name, "ex Thrumshingla National Park", "also known as ...": no line, its country)
            if d.range(of: #"^(ex|formerly|former name|also known as|aka)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return "" }
            if let r = d.range(of: "; "), d.distance(from: d.startIndex, to: r.lowerBound) >= 12 { d = String(d[..<r.lowerBound]) }
            if let r = d.range(of: #"\.\s+[A-Z]"#, options: .regularExpression), d.distance(from: d.startIndex, to: r.lowerBound) >= 12 {
                d = String(d[..<r.lowerBound])
            }
            // (a sentence naming it first, "The Wisconsin Maritime Museum is a premiere Great Lakes maritime museum ...":
            // what follows "is a", where the words before it are its own name or start with "The")
            if let r = d.range(of: #" (is|was) (an?|the) "#, options: .regularExpression),
               (3 ... 80).contains(d.distance(from: d.startIndex, to: r.lowerBound)) {
                let before = d[..<r.lowerBound].lowercased(), rest = String(d[r.upperBound...])
                let first = name.split(separator: " ").first.map { $0.lowercased() } ?? ""
                let own = (before.hasPrefix("the ") || (!first.isEmpty && before.hasPrefix(first + " "))) && !before.contains(", and ")
                if own, rest.count >= 8 { d = rest }
            }
            if d.hasSuffix(".") { d.removeLast() }
            d = d.replacingOccurrences(of: continent, with: "", options: .regularExpression)
            // (two lines of the card's words hold about 84 letters on the narrowest phone)
            let most = 84
            if d.count > most {
                let head = String(d.prefix(most))
                for sep in [", ", " – ", " - ", " (", " located ", " which ", " that "] {
                    if let r = head.range(of: sep, options: .backwards), head.distance(from: head.startIndex, to: r.lowerBound) >= 20 {
                        d = String(head[..<r.lowerBound]); break
                    }
                }
                d = d.replacingOccurrences(of: continent, with: "", options: .regularExpression)
            }
            return d
        }
        /// its line as a card or page says it: capitalised, its country where it is empty, and "in <country>" after a
        /// line that names no place at all ("fortress", "railway station": Goryokaku's card read only "Fortress" where
        /// a town's says its region and country, 3 Dec walk)
        func cardLine(_ country: String) -> String {
            guard !line.isEmpty else { return country }
            let said = line.prefix(1).uppercased() + line.dropFirst()
            let placeless = line == line.lowercased()
                && line.range(of: #"\b(in|of|on|at|near|from|between|across|along|by|within|off|above|below|under|around|outside|inside)\b"#, options: .regularExpression) == nil
            return placeless && !country.isEmpty ? "\(said) in \(country)" : said
        }
        func called(_ n: String) -> Thing { Thing(id: id, name: n, kind: kind, at: at, fame: fame, line: line, photo: photo) }
    }
    private(set) var version = 0
    @ObservationIgnored private var byCC: [String: [Thing]] = [:]
    @ObservationIgnored private var loading = Set<String>()
    /// a country's file being read now (a page waiting for it stops waiting once its read ends without it: offline, 18 Dec)
    func busy(_ cc: String) -> Bool { loading.contains(cc) }

    func things(_ cc: String) -> [Thing]? { byCC[cc] }
    /// not read yet, and not failed either
    func waiting(_ cc: String) -> Bool { byCC[cc] == nil && failedAt[cc] == nil }
    /// A COUNTRY'S THINGS' FILE
    nonisolated static func file(_ cc: String) -> String { "native/things/things-\(cc)-7.wyth" }

    /// A THING FOUND BY THE NAME PEOPLE KNOW IT BY: picked in search as, it is called so on the map, its card and its
    /// page for the rest of the session, not; its own name stays everywhere it was not found so (ThingIndex's other
    /// names)
    @ObservationIgnored private var foundAs: [String: String] = [:]
    /// the shorter names people know for long formal ones (ThingIndex.shorter), applied to every country read and to come
    func know(_ names: [String: String]) {
        for (id, n) in names where foundAs[id] == nil { foundAs[id] = n }
        for (cc, all) in byCC {
            for (k, t) in all.enumerated() { if let n = names[t.id], t.name != n { byCC[cc]![k] = t.called(n) } }
        }
        version += 1
    }
    func call(_ id: String, _ name: String) {
        guard foundAs[id] != name else { return }
        foundAs[id] = name
        for (cc, all) in byCC { if let k = all.firstIndex(where: { $0.id == id }) { byCC[cc]![k] = all[k].called(name) } }
        version += 1
    }
    /// one thing by its key's id  among the countries read
    func thing(_ id: String) -> (cc: String, thing: Thing)? {
        let q = id.hasPrefix("wd:") ? String(id.dropFirst(3)) : id
        for (cc, all) in byCC { if let t = all.first(where: { $0.id == q }) { return (cc, t) } }
        return nil
    }

    /// countries whose file could not be had, and when (a pan over them doesn't ask again for a minute)
    @ObservationIgnored private var failedAt: [String: Date] = [:]

    /// `opened`: the country itself opened in Places, which always asks again
    func load(_ cc: String, opened: Bool = false) {
        guard byCC[cc] == nil, !loading.contains(cc) else { return }
        // (the index brings the shorter names people know for long formal ones: asked for with the first country)
        ThingIndex.shared.load()
        if !opened, let t = failedAt[cc], Date().timeIntervalSince(t) < 60 { return }
        loading.insert(cc)
        Task.detached(priority: .userInitiated) {
            var out: [Thing] = []
            // nil: the file could not be had now (no network, or the server failed): nothing is kept, so the country
            // is asked for again (an empty country, or one the server has no file for, is kept as empty)
            let path = ThingStore.file(cc)
            var read = false
            switch await Servers.data.file(path) {
            case .missing: read = true
            case .offline, .failed: break
            case .ok(let d):
                guard let all = try? JSONSerialization.jsonObject(with: d) as? [[Any]] else {
                    // kept but unreadable: it goes, so the next ask downloads it again
                    DevDataClient.forget(path)
                    break
                }
                read = true
                for r in all {
                    guard r.count >= 8, let id = r[0] as? String, let n = r[1] as? String,
                          let lat = (r[3] as? NSNumber)?.doubleValue, let lon = (r[4] as? NSNumber)?.doubleValue else { continue }
                    out.append(Thing(id: id, name: n, kind: (r[2] as? NSNumber)?.intValue ?? 11,
                                     at: EqualEarth.project(lon: lon, lat: lat), fame: (r[5] as? NSNumber)?.intValue ?? 0,
                                     line: Thing.noContinent(r[6] as? String ?? "", name: n), photo: r[7] as? String ?? ""))
                }
            }
            let found = read ? out : nil
            await MainActor.run {
                let me = ThingStore.shared
                me.loading.remove(cc)
                guard let found else { me.failedAt[cc] = Date(); me.version += 1; return }
                me.failedAt[cc] = nil
                me.byCC[cc] = found.map { me.foundAs[$0.id].map($0.called) ?? $0 }
                me.version += 1
            }
        }
    }
}
