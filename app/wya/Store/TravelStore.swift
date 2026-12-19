import Foundation
import SwiftData

/// THE ONE WRITER (Part 0.2.2, 20.1): every write to stamps, wishes, visits and evidence goes through this actor, in
/// order, each one whole (SwiftData saves it in one transaction: killing the app mid-write keeps nothing half done).
/// It returns what changed and how to undo it; `MarkStore` is its face on the main thread.
@ModelActor
actor TravelStore {
    /// every write saved here: a save that fails takes its changes back out of the context, or the next save that
    /// works would write the refused change with it (critic 17 Dec: refused saves were written later)
    private func save() throws {
        do { try modelContext.save() } catch { modelContext.rollback(); throw error }
    }
    /// the stored values of one place's record, so a change can be undone exactly (nil: there was no record)
    struct Snapshot: Sendable, Codable {
        let key: PlaceKey
        let values: Values?
        /// the place's visits as they were, when the write removed them (an unstamp)
        var visits: [Visit]? = nil
        /// visits the write added (an import's found trips): undoing it takes them away again
        var added: [UUID]? = nil
        struct Visit: Sendable, Codable {
            var id: UUID
            var arrived, left, rough: String?
            var lived, transit: Bool
            var planId: String?
            var source: String
        }
        struct Values: Sendable, Codable {
            var stamped, wished: Bool
            var want: Int
            var wishWhen: String?
            var at: Date
            var source: String
            var times: Int
            var lived: Bool
            var note: String
            var how: String?
            var when: String?
            var details, wishDetails, verification: Data?
            var via: String?
            var came: Date?
            var name, cc: String
            var level: Int
        }
    }

    /// what one write did: the places it changed, before and after, and the snapshots that undo it
    struct Result: Sendable {
        var changed: [PlaceKey: (old: MarkState, new: MarkState)] = [:]
        var undo: [Snapshot] = []
    }

    private func record(_ account: String, _ key: PlaceKey) throws -> StampRecord? {
        let k = key.description
        var d = FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account && $0.key == k })
        d.fetchLimit = 1
        return try modelContext.fetch(d).first
    }

    private func visitCount(_ account: String, _ key: PlaceKey) throws -> Int {
        let k = key.description
        return try modelContext.fetchCount(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account && $0.key == k }))
    }

    private func state(_ r: StampRecord?, visits: Int) -> MarkState {
        guard let r else { return .none }
        return MarkState(stamped: r.stamped, visits: max(r.times, visits), transitOnly: false, lived: r.lived,
                         wished: r.wished, want: r.wished ? r.want : 0)
    }

    private func snapshot(_ key: PlaceKey, _ r: StampRecord?) -> Snapshot {
        guard let r else { return Snapshot(key: key, values: nil) }
        return Snapshot(key: key, values: .init(stamped: r.stamped, wished: r.wished, want: r.want, wishWhen: r.wishWhen,
                                                at: r.at, source: r.source, times: r.times, lived: r.lived, note: r.note,
                                                how: r.how, when: r.when, details: r.details, wishDetails: r.wishDetails,
                                                verification: r.verification, via: r.via, came: r.came, name: r.name,
                                                cc: r.cc, level: r.level))
    }

    /// Every mark there is for an account (the map's start).
    func all(account: String) throws -> [PlaceKey: MarkState] {
        var out: [PlaceKey: MarkState] = [:]
        for r in try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account })) {
            if let k = PlaceKey(r.key) { out[k] = state(r, visits: 0) }
        }
        let vs = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account }))
        var counts: [String: Int] = [:]
        for v in vs { counts[v.key, default: 0] += 1 }
        for (k, n) in counts { if let pk = PlaceKey(k), var s = out[pk] { s.visits = max(s.visits, n); out[pk] = s } }
        return out
    }

    /// A STAMPED PLACE'S DETAILS (Part 4.4), as one write and one undo step: the details JSON, the times you typed and
    /// the lived flag; nothing is written when nothing changed
    func setDetails(_ key: PlaceKey, account: String, details: Data?, times: Int, lived: Bool) throws -> Result {
        var res = Result()
        guard let r = try record(account, key), r.stamped else { return res }
        guard r.details != details || r.times != times || r.lived != lived else { return res }
        let v = try visitCount(account, key)
        res.undo.append(snapshot(key, r))
        let old = state(r, visits: v)
        r.details = details
        r.times = max(1, max(times, v))
        r.lived = lived
        res.changed[key] = (old, state(r, visits: v))
        try save()
        return res
    }

    /// THE STAMPED LIST'S SECOND LINE (4.6.3): each stamped place's latest visit year (its latest dated visit, else
    /// the details' dates, else the month it was stamped for) and whether its stamp is verified
    func listInfo(account: String) throws -> [String: (year: Int?, verified: Bool)] {
        let rs = try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account && $0.stamped }))
        let vs = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account }))
        func year(_ s: String?) -> Int? { s.flatMap { Int($0.prefix(4)) } }
        var latest: [String: Int] = [:]
        for v in vs { if let y = year(v.arrived) { latest[v.key] = max(latest[v.key] ?? 0, y) } }
        var out: [String: (year: Int?, verified: Bool)] = [:]
        for r in rs {
            let d = StampDetails(json: r.details)
            let y = latest[r.key] ?? [year(d.to), year(d.from)].compactMap { $0 }.max() ?? year(r.when)
            var verified = false
            if let v = r.verification, let o = try? JSONSerialization.jsonObject(with: v) as? [String: Any] {
                verified = (o["state"] as? String) == "verified"
            }
            out[r.key] = (y, verified)
        }
        return out
    }

    /// WHAT THE BADGES AND STATS COUNT FROM: every stamped record's own facts (when it was stamped and the month given
    /// for it, its details' first day and stars, whether it has words, came from a wish or through a territory, is
    /// verified; a region's, town's or thing's country and level)
    struct BadgeRow: Sendable {
        let key: String
        let at: Date
        let when: String
        let from: String
        let stars: Int
        let lived: Bool
        let noted: Bool
        let via: Bool
        let came: Bool
        let verified: Bool
        let name: String
        let cc: String
        let level: Int
        /// its earliest visit's arrival as written (, "2022" (Stats' first stamp)
        var firstVisit: String = ""
    }
    func badgeRows(account: String) throws -> [BadgeRow] {
        let rs = try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account && $0.stamped }))
        let vs = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account }))
        var earliest: [String: String] = [:]
        for v in vs {
            guard let a = v.arrived, a.count >= 4 else { continue }
            if let e = earliest[v.key], e <= a { continue }
            earliest[v.key] = a
        }
        return rs.map { r in
            let d = StampDetails(json: r.details)
            var verified = false
            if let v = r.verification, let o = try? JSONSerialization.jsonObject(with: v) as? [String: Any] {
                verified = (o["state"] as? String) == "verified"
            }
            let words = r.note.trimmingCharacters(in: .whitespacesAndNewlines) + (d.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // (the first day it holds: a lived time's or a visit's picked in Details, 18 Dec: the visits' days were not
            // read, so First stamp gave the day Stamp was pressed while the stamp itself said the picked day)
            let from = ([d.from, d.visitFrom] + (d.trips ?? []).map(\.from)).compactMap { $0 }.filter { !$0.isEmpty }.min() ?? ""
            return BadgeRow(key: r.key, at: r.at, when: r.when ?? "", from: from, stars: d.stars ?? 0, lived: r.lived,
                            noted: !words.isEmpty, via: r.via != nil, came: r.came != nil, verified: verified, name: r.name,
                            cc: r.cc, level: r.level, firstVisit: earliest[r.key] ?? "")
        }
    }

    /// YOUR PLACES AS A TABLE (Settings, Export): every place stamped or wished, one row each, in words a spreadsheet
    /// opens (Numbers, Excel, Sheets): its name, kind, country, stamped, wishlist, lived there, its visits' dates, stars
    /// and note. The raw files beside it in the zip keep everything; this is the part a person reads.
    func exportCSV(account: String, names: [String: String] = [:]) throws -> String {
        let rs = try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account && ($0.stamped || $0.wished) }))
        let vs = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account }))
        var visits: [String: [String]] = [:]
        for v in vs {
            let a = v.arrived ?? v.rough ?? "", l = v.left ?? ""
            guard !a.isEmpty || !l.isEmpty else { continue }
            visits[v.key, default: []].append(l.isEmpty || l == a ? a : a + " to " + l)
        }
        let kinds: [String: String] = ["c": "Country", "r": "Region", "t": "Town", "m": "Place", "y": "Your place"]
        let english = Locale(identifier: "en")
        func cell(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        // (stamped first, then the wishlist, each A to Z)
        var rows: [(stamped: Bool, name: String, line: String)] = []
        for r in rs {
            let kind = kinds[String(r.key.prefix { $0 != ":" })] ?? ""
            let named = { (cc: String) -> String in names[cc.lowercased()] ?? english.localizedString(forRegionCode: cc.uppercased()) ?? cc.uppercased() }
            let id = String(r.key.drop { $0 != ":" }.dropFirst())
            let name = !r.name.isEmpty ? r.name : kind == "Country" ? named(id) : id
            let country = kind == "Country" ? name : (r.cc.isEmpty ? "" : named(r.cc))
            let d = StampDetails(json: r.details)
            var when = (visits[r.key] ?? []).sorted()
            if when.isEmpty, let w = r.when, !w.isEmpty { when = [w] }
            let note = [r.note, d.note ?? ""].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
            rows.append((r.stamped, name.lowercased(), [name, kind, country, r.stamped ? "Yes" : "", r.wished ? "Yes" : "", r.lived ? "Yes" : "",
                          when.joined(separator: "; "), (d.stars ?? 0) > 0 ? String(d.stars ?? 0) : "", note].map(cell).joined(separator: ",")))
        }
        let lines = ["Place,Kind,Country,Stamped,Wishlist,Lived here,Visits,Stars,Note"]
            + rows.sorted { ($0.stamped ? 0 : 1, $0.name) < ($1.stamped ? 0 : 1, $1.name) }.map(\.line)
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// THE CALENDAR'S ROWS (Part 9.9): every visit record, and the stays kept in stamps' details (Lived here)
    func calendarRows(account: String) throws -> [CalendarIndex.Row] {
        let vs = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account }))
        var out: [CalendarIndex.Row] = vs.compactMap { v in
            PlaceKey(v.key).map { CalendarIndex.Row(key: $0, arrived: v.arrived, left: v.left, rough: v.rough, lived: v.lived, source: v.source) }
        }
        let rs = try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account && $0.stamped }))
        for r in rs {
            guard let k = PlaceKey(r.key), r.details != nil else { continue }
            let d = StampDetails(json: r.details)
            for st in d.stays ?? [] where !st.from.isEmpty {
                // (typed in Details: by hand, whatever brought the stamp, critic 18 Dec: a stamp from History had its typed
                // days read as History, and Verify's History line could show one)
                out.append(CalendarIndex.Row(key: k, arrived: st.from, left: st.to.isEmpty ? nil : st.to, rough: nil, lived: true, source: MarkSource.hand.rawValue))
            }
            // THE VISITS' DAYS PICKED IN DETAILS (18 Dec, critic: History said "No dated stamps yet" for a stamp whose
            // Details had 12 to 20 Mar, and only its ink read them): each visit of the stamp with a day, or its words
            // when it has none; a visit already written with the same arrival (from History) is not counted twice
            for i in 0...(d.trips ?? []).count {
                let t = d[trip: i]
                if let a = t.from, !a.isEmpty {
                    guard !out.contains(where: { $0.key == k && !$0.lived && $0.arrived == a }) else { continue }
                    out.append(CalendarIndex.Row(key: k, arrived: a, left: (t.to ?? "").isEmpty ? nil : t.to, rough: nil, lived: false, source: MarkSource.hand.rawValue))
                } else if let w = t.whenRough, !w.isEmpty {
                    out.append(CalendarIndex.Row(key: k, arrived: nil, left: nil, rough: w, lived: false, source: MarkSource.hand.rawValue))
                }
            }
        }
        return out
    }

    /// A STAMP'S PROOF (Part 4.5): the verification JSON as one write and one undo step (nil: none)
    func setVerification(_ key: PlaceKey, account: String, data: Data?) throws -> Result {
        var res = Result()
        guard let r = try record(account, key), r.stamped, r.verification != data else { return res }
        let v = try visitCount(account, key)
        res.undo.append(snapshot(key, r))
        let old = state(r, visits: v)
        r.verification = data
        res.changed[key] = (old, state(r, visits: v))
        try save()
        return res
    }
    func verificationOf(_ key: PlaceKey, account: String) throws -> Data? {
        try record(account, key)?.verification
    }

    /// A WISHED PLACE'S DETAILS (Part 4.4.5), as one write and one undo step: the wish details JSON and how badly
    /// (`want`, 1 to 5); nothing is written when nothing changed
    func setWishDetails(_ key: PlaceKey, account: String, details: Data?, want: Int) throws -> Result {
        var res = Result()
        guard let r = try record(account, key), r.wished else { return res }
        let w = max(1, min(5, want))
        guard r.wishDetails != details || r.want != w else { return res }
        let v = try visitCount(account, key)
        res.undo.append(snapshot(key, r))
        let old = state(r, visits: v)
        r.wishDetails = details
        r.want = w
        res.changed[key] = (old, state(r, visits: v))
        try save()
        return res
    }

    /// what a wished place's record holds for Details: its wish details JSON and how badly
    func wishDetailsOf(_ key: PlaceKey, account: String) throws -> (details: Data?, want: Int)? {
        guard let r = try record(account, key), r.wished else { return nil }
        return (r.wishDetails, max(1, r.want))
    }

    /// what a stamped place's record holds for Details: its details JSON, times and lived
    /// the country a place's record was stamped or wished in ("" when it was kept without one)
    func ccOf(_ key: PlaceKey, account: String) throws -> String? { try record(account, key)?.cc }

    func detailsOf(_ key: PlaceKey, account: String) throws -> (details: Data?, times: Int, lived: Bool)? {
        guard let r = try record(account, key), r.stamped else { return nil }
        return (r.details, r.times, r.lived)
    }

    /// THE PASSPORT'S ORDER (the old StampBook's: by when, then by id): the countries stamped, oldest first; each takes
    /// the next slot of the book
    func passportOrder(account: String) throws -> [String] {
        let rs = try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account && $0.stamped }))
        return rs.filter { $0.key.hasPrefix("c:") }
            .sorted { ($0.when ?? "", $0.at, $0.key) < ($1.when ?? "", $1.at, $1.key) }
            .map { String($0.key.dropFirst(2)) }
    }

    /// THE DAY EACH STAMP CARRIES (the old book's): the day or month you gave, else the latest visit, dated or picked
    /// in Details' calendar, else the day you stamped it, by country
    func passportDays(account: String) throws -> [String: String] {
        let rs = try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account && $0.stamped }))
        let vs = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account }))
        var first: [String: String] = [:]
        for v in vs { if let a = Self.dated(v.arrived), a < (first[v.key] ?? "~") { first[v.key] = a } }
        var out: [String: String] = [:]
        for r in rs where r.key.hasPrefix("c:") {
            out[String(r.key.dropFirst(2))] = Self.stampDay(r, firstVisit: first[r.key], details: r.details)
        }
        return out
    }
    /// one stamped country's day as passportDays gives it, with `details` in place of its stored ones: the day its
    /// stamp takes from the days being picked in an open Details, before they are written
    func passportDay(_ key: PlaceKey, account: String, details: Data?) throws -> String? {
        guard key.kind == .country, let r = try record(account, key), r.stamped else { return nil }
        let k = key.description
        let vs = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account && $0.key == k }))
        return Self.stampDay(r, firstVisit: vs.compactMap { Self.dated($0.arrived) }.min(), details: details)
    }
    /// (a day needs its month at least: a year alone is no stamp's date)
    private static func dated(_ s: String?) -> String? { s.flatMap { $0.count >= 7 ? $0 : nil } }
    private static func stampDay(_ r: StampRecord, firstVisit: String?, details: Data?) -> String {
        let d = StampDetails(json: details)
        let picked = ([d.visitFrom] + (d.trips ?? []).map { $0.from }).compactMap(dated).sorted()
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"
        // THE DAY THE PLACE WAS STAMPED (the answer of 20 Oct, #78; BUILD-BOOK 3.5): the first dated visit's arrival,
        // from the visits written with a stop's day and the days picked in Details alike, else the day it was pressed.
        // (Until 10 Dec it took the latest of them, so a second trip re-dated the stamp of the first.)
        return dated(r.when) ?? [firstVisit, picked.first].compactMap { $0 }.min() ?? f.string(from: r.at)
    }

    /// When each mark was made (for the Streak: weeks with an act).
    func markDates(account: String) throws -> [Date] {
        try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account })).map(\.at)
    }

    // MARK: the writes (the old StampBook's rules)

    /// STAMP a place. A wished place loses its wish and keeps when it was wished (`came`). A region, town or thing in
    /// one country stamps that country too, on only (unstamping it later leaves the country), the old app's cascade.
    /// With `day` (, an event stop's day: D7) the place gets that day as a visit too, in the same write and the same
    /// undo step, unless it has that visit already (a stamped place only gains the visit).
    func stamp(_ key: PlaceKey, account: String, source: MarkSource, at: Date = Date(),
               name: String = "", cc: String = "", level: Int = 0, day: String? = nil) throws -> Result {
        var res = Result()
        try stampOne(key, account: account, source: source, at: at, name: name, cc: cc, level: level, via: nil, into: &res)
        if let day {
            let k = key.description
            let have = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account && $0.key == k }))
            if !have.contains(where: { $0.arrived == day && $0.left == day }), let r = try record(account, key) {
                let before = res.changed[key]?.old ?? state(r, visits: have.count)
                let v = VisitRecord(account: account, key: key)
                v.arrived = day; v.left = day; v.source = source.rawValue
                modelContext.insert(v)
                if let i = res.undo.firstIndex(where: { $0.key == key }) { res.undo[i].added = [v.id] }
                else { var snap = snapshot(key, r); snap.added = [v.id]; res.undo.append(snap) }
                r.times = max(1, r.times, have.count + 1)
                res.changed[key] = (before, state(r, visits: have.count + 1))
            }
        }
        // (a territory's country too: its key is a country's, its `cc` its sovereign's, never its own)
        if !cc.isEmpty, !(key.kind == .country && cc.lowercased() == key.id.lowercased()) {
            let c = PlaceKey.country(cc.lowercased())
            if try record(account, c)?.stamped != true {
                try stampOne(c, account: account, source: source, at: at, name: "", cc: cc, level: 0, via: key.description, into: &res)
            }
        }
        try save()
        return res
    }

    private func stampOne(_ key: PlaceKey, account: String, source: MarkSource, at: Date, name: String, cc: String,
                          level: Int, via: String?, into res: inout Result) throws {
        let r0 = try record(account, key)
        let v = try visitCount(account, key)
        if r0?.stamped == true { return }
        res.undo.append(snapshot(key, r0))
        let old = state(r0, visits: v)
        let r = r0 ?? { let n = StampRecord(account: account, key: key); modelContext.insert(n); return n }()
        wishIntoStamp(r)
        r.stamped = true
        r.at = at
        r.source = source.rawValue
        r.times = max(1, r.times)
        r.via = via
        if !name.isEmpty { r.name = name }
        if !cc.isEmpty { r.cc = cc }
        if level > 0 { r.level = level }
        res.changed[key] = (old, state(r, visits: v))
    }

    /// UNSTAMP: the record goes, with its details, its proof and when it was wished (the old dropDetails); the places it
    /// stamped through (`via`) go with it only when nothing else holds them (a country stays stamped).
    func unstamp(_ key: PlaceKey, account: String) throws -> Result {
        var res = Result()
        guard let r = try record(account, key), r.stamped else { return res }
        let v = try visitCount(account, key)
        var snap = snapshot(key, r)
        // its visits go with it (Part 0.2.5), its evidence stays
        let k = key.description
        let visits = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account && $0.key == k }))
        snap.visits = visits.map { .init(id: $0.id, arrived: $0.arrived, left: $0.left, rough: $0.rough, lived: $0.lived,
                                         transit: $0.transit, planId: $0.planId, source: $0.source) }
        for x in visits { modelContext.delete(x) }
        res.undo.append(snap)
        res.changed[key] = (state(r, visits: v), .none)
        let cc = r.cc.lowercased()
        modelContext.delete(r)
        // ITS COUNTRY WITH IT: a country stamped only through its places (via) goes too when no other place of it is
        // still stamped and it has no visits of its own, in the same undo step; a country you stamped yourself stays
        if !cc.isEmpty, !(key.kind == .country && cc == key.id.lowercased()), let c = try record(account, .country(cc)), c.stamped, c.via != nil {
            // (the country codes compared without case: places are saved with their file's code as it came)
            let others = try modelContext.fetch(FetchDescriptor<StampRecord>(predicate: #Predicate { $0.account == account && $0.stamped }))
            // (another territory of it holds it too: Greenland and the Faroes both hold Denmark)
            let held = others.contains { $0.key != "c:" + cc && $0.key != k && $0.cc.lowercased() == cc }
            let ck = PlaceKey.country(cc)
            let cv = try visitCount(account, ck)
            // (a country with visits of its own, dates you gave it, is yours: it stays)
            if !held && cv == 0 {
                var csnap = snapshot(ck, c)
                let kk = ck.description
                let cvisits = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account && $0.key == kk }))
                csnap.visits = cvisits.map { .init(id: $0.id, arrived: $0.arrived, left: $0.left, rough: $0.rough, lived: $0.lived,
                                                   transit: $0.transit, planId: $0.planId, source: $0.source) }
                for x in cvisits { modelContext.delete(x) }
                res.undo.append(csnap)
                res.changed[ck] = (state(c, visits: cv), .none)
                modelContext.delete(c)
            }
        }
        try save()
        return res
    }

    /// A WISH BECOMING A STAMP: what you wrote about it as a wish kept (critic 17 Dec 13:23: stamping a wished place
    /// deleted its notes and activities with no word): its activities and notes go on into the stamp's Notes, under any
    /// already there; its priority and its "when" were the wish's own and go with it (the undo step holds them all).
    /// Every way a wish is stamped: by hand and by an import (critic 18 Dec: an import still wiped them)
    private func wishIntoStamp(_ r: StampRecord) {
        if r.wished { r.came = r.at }
        let wd = WishDetails(json: r.wishDetails)
        let kept = [wd.why, wd.note].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !kept.isEmpty {
            var d = StampDetails(json: r.details)
            let had = d.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            d.note = ((had.isEmpty ? [] : [had]) + kept).joined(separator: "\n\n")
            r.details = d.json
        }
        r.wished = false; r.want = 0; r.wishWhen = nil; r.wishDetails = nil
    }

    /// WISH a place, `want` 1 to 5. A stamped place can't be wished (the old toggleWish refused it).
    func wish(_ key: PlaceKey, account: String, want: Int = 3, source: MarkSource = .hand,
              name: String = "", cc: String = "", level: Int = 0, when: String? = nil) throws -> Result {
        var res = Result()
        let r0 = try record(account, key)
        if r0?.stamped == true { return res }
        if r0?.wished == true && r0?.want == want { return res }
        res.undo.append(snapshot(key, r0))
        let old = state(r0, visits: 0)
        let r = r0 ?? { let n = StampRecord(account: account, key: key); modelContext.insert(n); return n }()
        r.wished = true
        r.want = min(5, max(1, want))
        if let when { r.wishWhen = when }
        r.at = Date()
        r.source = source.rawValue
        if !name.isEmpty { r.name = name }
        if !cc.isEmpty { r.cc = cc }
        if level > 0 { r.level = level }
        res.changed[key] = (old, state(r, visits: 0))
        try save()
        return res
    }

    func unwish(_ key: PlaceKey, account: String) throws -> Result {
        var res = Result()
        guard let r = try record(account, key), r.wished else { return res }
        res.undo.append(snapshot(key, r))
        res.changed[key] = (state(r, visits: 0), .none)
        modelContext.delete(r)
        try save()
        return res
    }

    /// THE OLD APP'S BOOK, read in (OldStamps.swift) as one write and one undo step. It only adds: a place that
    /// already has a record here keeps it as it is (nothing you did in this app is overwritten).
    func importOld(_ book: OldBook, account: String) throws -> Result {
        var res = Result()
        for row in book.rows {
            guard try record(account, row.key) == nil else { continue }
            res.undo.append(snapshot(row.key, nil))
            let r = StampRecord(account: account, key: row.key)
            modelContext.insert(r)
            r.stamped = row.stamped; r.wished = row.wished; r.want = row.want
            r.at = row.at; r.source = MarkSource.imported.rawValue; r.times = row.times; r.lived = row.lived
            r.note = row.note; r.how = row.how; r.when = row.when; r.via = row.via; r.came = row.came
            r.name = row.name; r.cc = row.cc; r.level = row.level
            r.details = row.details; r.wishDetails = row.wishDetails; r.verification = row.verification
            res.changed[row.key] = (.none, state(r, visits: 0))
        }
        try save()
        return res
    }

    /// AN UPLOAD'S FINDS STAMPED (Part 9.5's go), as one write and one undo step: each place stamped (source the
    /// import; a wished one loses its wish) unless it already is, and each found trip added as a dated visit unless
    /// the place has that trip already; times rise to the visits there are. Undo takes the stamps and these visits
    /// away again (and nothing else).
    struct Found: Sendable {
        var key: PlaceKey
        var name: String
        var cc: String
        /// each trip's first and last day
        var trips: [(String, String)]
        /// a region's level row (its regions' counts read it); 0 for a country
        var level: Int = 0
    }
    func importFinds(_ finds: [Found], account: String, source: MarkSource, at: Date = Date()) throws -> Result {
        var res = Result()
        for f in finds {
            let r0 = try record(account, f.key)
            let k = f.key.description
            let have = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account && $0.key == k }))
            let new = f.trips.filter { t in !have.contains { $0.arrived == t.0 && $0.left == t.1 } }
            if r0?.stamped == true && new.isEmpty { continue }
            var snap = snapshot(f.key, r0)
            let old = state(r0, visits: have.count)
            let r = r0 ?? { let n = StampRecord(account: account, key: f.key); modelContext.insert(n); return n }()
            if r.stamped != true {
                wishIntoStamp(r)
                r.stamped = true; r.at = at; r.source = source.rawValue; r.via = nil
                if !f.name.isEmpty { r.name = f.name }
                if !f.cc.isEmpty { r.cc = f.cc }
                if f.level > 0 { r.level = f.level }
            }
            var ids: [UUID] = []
            for t in new {
                let v = VisitRecord(account: account, key: f.key)
                v.arrived = t.0; v.left = t.1; v.source = source.rawValue
                modelContext.insert(v)
                ids.append(v.id)
            }
            snap.added = ids
            r.times = max(1, r.times, have.count + new.count)
            res.undo.append(snap)
            res.changed[f.key] = (old, state(r, visits: have.count + new.count))
        }
        try save()
        return res
    }

    /// PUT BACK what a write changed (its snapshots), as one write
    func restore(_ snaps: [Snapshot], account: String) throws -> Result {
        var res = Result()
        for s in snaps.reversed() {
            let r0 = try record(account, s.key)
            // the visits this write added go (kept in the redo's snapshot, so a redo puts them back)
            var gone: [Snapshot.Visit] = []
            for id in s.added ?? [] {
                if let x = try modelContext.fetch(FetchDescriptor<VisitRecord>(predicate: #Predicate { $0.account == account && $0.id == id })).first {
                    gone.append(.init(id: x.id, arrived: x.arrived, left: x.left, rough: x.rough, lived: x.lived,
                                      transit: x.transit, planId: x.planId, source: x.source))
                    modelContext.delete(x)
                }
            }
            let v = try visitCount(account, s.key)
            var redo = snapshot(s.key, r0)
            if !gone.isEmpty { redo.visits = gone }
            if let back = s.visits, !back.isEmpty { redo.added = back.map(\.id) }
            res.undo.append(redo)
            let old = state(r0, visits: v)
            if let vals = s.values {
                let r = r0 ?? { let n = StampRecord(account: account, key: s.key); modelContext.insert(n); return n }()
                r.stamped = vals.stamped; r.wished = vals.wished; r.want = vals.want; r.wishWhen = vals.wishWhen
                r.at = vals.at; r.source = vals.source; r.times = vals.times; r.lived = vals.lived; r.note = vals.note
                r.how = vals.how; r.when = vals.when; r.details = vals.details; r.wishDetails = vals.wishDetails
                r.verification = vals.verification; r.via = vals.via; r.came = vals.came
                r.name = vals.name; r.cc = vals.cc; r.level = vals.level
                res.changed[s.key] = (old, state(r, visits: v))
            } else if let r0 {
                modelContext.delete(r0)
                res.changed[s.key] = (old, .none)
            }
            for x in s.visits ?? [] {
                let n = VisitRecord(account: account, key: s.key)
                n.id = x.id; n.arrived = x.arrived; n.left = x.left; n.rough = x.rough; n.lived = x.lived
                n.transit = x.transit; n.planId = x.planId; n.source = x.source
                modelContext.insert(n)
            }
        }
        try save()
        return res
    }

    /// SIGN OUT (Part 19.3, 20.10): everything of an account goes
    func empty(account: String) throws {
        try modelContext.delete(model: StampRecord.self, where: #Predicate { $0.account == account })
        try modelContext.delete(model: VisitRecord.self, where: #Predicate { $0.account == account })
        try modelContext.delete(model: EvidenceRecord.self, where: #Predicate { $0.account == account })
        try save()
    }
}
