import Foundation
import SwiftData
import CoreGraphics

/// ONE CHANGE TO YOUR MARKS (Part 0.2.3's one signature): the places, before and after, where the touch was (nil when
/// no finger caused it), and who acted. The map's colours, the Cosmos, the caption, Count, the Streak, lists' counts
/// and the passport listen to it.
struct MarksChanged {
    let changed: [PlaceKey: (old: MarkState, new: MarkState)]
    let origin: CGPoint?
    let who: Who
    var ids: Set<PlaceKey> { Set(changed.keys) }
}

/// THE STORE'S FACE ON THE MAIN THREAD (Part 0.2.2:): what every marking surface calls, the marks as they are now for
/// drawing, the change stream, and undo (every write one step, up to 20 in a session; Part 3.10's drop and the shake
/// use it).
@MainActor @Observable
final class MarkStore {
    static let shared = MarkStore()

    /// every mark of the signed-in account (or of no account, "")
    private(set) var marks: [PlaceKey: MarkState] = [:]
    /// the store has been read (until then the map shows nothing of yours, and the caption waits)
    private(set) var loaded = false
    /// the account the records belong to ("": no account, Part 20.10)
    private(set) var account = ""
    /// the words of the last change, for the undo drop
    /// the words of the step an undo here would take back (the newest of the things on screen: UndoTab.pins)
    var lastWords: String? { words(pins: UndoTab.pins) }
    /// the newest step of one kind's words (Pins' own things, or the marks and your own places)
    func words(pins: Bool) -> String? { undoStack.last(where: { $0.pins == pins })?.words }
    /// the kind of the newest step of all (what the drop rising after a change offers: that very change)
    var newestPins: Bool? { undoStack.last?.pins }
    /// counts every undoable write (not the undos): the undo drop rises when it changes
    private(set) var changes = 0
    /// counts every change of the marks, undos and redos too: what views that show the marks redraw on (they read
    /// `changes`, which an undo leaves alone, so after an Undo the map still said "Bulgaria, stamped, 5 times" to
    /// VoiceOver, and region counts, stamp cards and the Stamped list stayed as before, 18 Dec)
    private(set) var version = 0

    @ObservationIgnored private var store: TravelStore?
    /// (`run`: a change that is not a mark's, Pins' pins: its own way back, Part 3.10's one undo for everything)
    /// (`forth`: that change made again, for redo; a step with `run` and no `forth` cannot be redone)
    /// (`pins`: a change of Pins' own things, a pin, a route, a drawing, a map, wherever it was made. UNDO TAKES BACK
    /// THE THINGS IN FRONT OF YOU, critic 18 Dec: from Countries a shake offered Pins' "Map made" and took away a map
    /// not on screen. Tagged first by the screen it was made on, critic 19 Dec: a stamp made on Pins could not be
    /// undone from Countries, a pin dropped from a town's menu on Countries was a Countries step, and two stamp steps
    /// undone out of order brought a place back bare. By kind, each history is in order and is its own: the marks'
    /// snapshots never mix with Pins' steps)
    @ObservationIgnored private var undoStack: [(snaps: [TravelStore.Snapshot], words: String, run: (@MainActor () -> Void)?, forth: (@MainActor () -> Void)?, pins: Bool)] = []
    /// what undo took back, for a three-finger swipe right (Part 3.10, proposal); any new change empties it
    @ObservationIgnored private var redoStack: [(snaps: [TravelStore.Snapshot], words: String, run: (@MainActor () -> Void)?, back: (@MainActor () -> Void)?, pins: Bool)] = []
    @ObservationIgnored private var listeners: [UUID: (MarksChanged) -> Void] = [:]
    @ObservationIgnored private(set) var container: ModelContainer?
    /// the store would not open: nothing can be read or kept (the map says so, every change is refused)
    private(set) var unopened = false

    /// THE APP GROUP (Part 0.2.2:); the app's own container when the group isn't there (a build without the
    /// entitlement), never a crash
    nonisolated static let group = "group.com.alexanderbell.wya"

    private init() { open() }

    /// THE STORE OPENED: the group's (Part 0.2.2), or the app's own only when the build has no group. One made in its
    /// place when the group's store would not open showed every stamp gone and took new ones into a file the real
    /// store never sees; now nothing is written anywhere, the map says so, and the opening is tried again when the
    /// marks are read (later in the launch, the phone perhaps unlocked by then)
    private func open() {
        let schema = Schema(versionedSchema: TravelSchemaV1.self)
        // SwiftData stops the app (not an error) when the group isn't in the entitlements, so ask first
        let hasGroup = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.group) != nil
        let config = hasGroup ? ModelConfiguration("Travel", schema: schema, groupContainer: .identifier(Self.group))
                              : ModelConfiguration("Travel", schema: schema, groupContainer: .none)
        if let c = try? ModelContainer(for: schema, migrationPlan: TravelMigrationPlan.self, configurations: config) {
            #if DEBUG
            NSLog("wya store at %@", config.url.path)
            #endif
            container = c
            store = TravelStore(modelContainer: c)
        }
        unopened = container == nil
    }

    /// THE STORE TRIED AGAIN, from "Can’t open your stamps": opened now, the marks are read and every listener told
    /// (the map takes them as after any change); still shut, false
    func reopen() async -> Bool {
        guard unopened else { return true }
        await load()
        guard !unopened else { return false }
        emit(MarksChanged(changed: [:], origin: nil, who: .importer))
        return true
    }

    /// read every mark (once, at launch, off the main thread)
    func load() async {
        if store == nil { open() }
        guard let store, !loaded else { return }
        #if DEBUG
        await seedDemoIfEmpty()
        #endif
        marks = (try? await store.all(account: account)) ?? [:]
        markDates = ((try? await store.markDates(account: account)) ?? []) + Self.actDays(account)
        loaded = true
        for f in whenLoaded { f() }
        whenLoaded = []
        await refreshCalendar()
    }
    /// told once, when the marks have been read (at once if they have been)
    @ObservationIgnored private var whenLoaded: [() -> Void] = []
    func afterLoad(_ f: @escaping () -> Void) {
        if loaded { f() } else { whenLoaded.append(f) }
    }

    /// THE CALENDAR BASE (Part 9.9), rebuilt after every change (a write, an undo, a sign out) and at launch; the
    /// finds waiting for their review are on it too
    private(set) var calendar = CalendarIndex()
    @ObservationIgnored private var calendarJob = 0
    func refreshCalendar() async {
        guard let store else { return }
        calendarJob += 1
        let me = calendarJob
        let acc = account
        let rows = (try? await store.calendarRows(account: acc)) ?? []
        guard me == calendarJob else { return }
        calendar = CalendarIndex(rows: rows, finds: UploadState.shared.calendarFinds)
    }

    /// when each mark was made (the Streak counts weeks with one)
    private(set) var markDates: [Date] = []

    /// THE STREAK'S DAYS, KEPT (critic 17 Dec: during a run every act counted, but at launch the weeks came from the
    /// stamps' records alone; an unstamp deletes its record and a wish stamped moves its date, so "5 weeks" read 1 after
    /// the app was killed): each day with an act, per account, in the app's defaults (cleared by Delete everything)
    nonisolated private static func actKey(_ account: String) -> String { "wya.acts." + account }
    nonisolated private static func dayWords(_ d: Date) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    nonisolated static func actDays(_ account: String) -> [Date] {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"
        // (noon: never across a week's edge by a time zone)
        return (UserDefaults.standard.stringArray(forKey: actKey(account)) ?? []).compactMap { f.date(from: $0)?.addingTimeInterval(12 * 3600) }
    }
    /// AN ACT: a stamp, a wish, and what else you make (pins, routes, drawings, lists) counts for the Streak today
    func act(_ d: Date = Date()) {
        markDates.append(d)
        let key = Self.actKey(account), day = Self.dayWords(d)
        var days = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard days.last != day, !days.contains(day) else { return }
        days.append(day)
        // (three years of days at most)
        if days.count > 1100 { days.removeFirst(days.count - 1100) }
        UserDefaults.standard.set(days, forKey: key)
        onNewActDay?()
    }
    /// an act landed on a day that had none (the map's Streak is counted again)
    @ObservationIgnored var onNewActDay: (() -> Void)?

    /// listen to every change; returns a token to stop
    @discardableResult
    func listen(_ f: @escaping (MarksChanged) -> Void) -> UUID {
        let id = UUID(); listeners[id] = f; return id
    }
    func stopListening(_ id: UUID) { listeners[id] = nil }

    func state(_ key: PlaceKey) -> MarkState { marks[key] ?? .none }

    // MARK: the writes every marking surface calls (Part 20.1: the same eleven ways in, the same functions)

    func stamp(_ key: PlaceKey, name: String = "", cc: String = "", level: Int = 0, source: MarkSource = .hand,
               who: Who = .you, origin: CGPoint? = nil, day: String? = nil) async {
        // a region stamped any way (its page, its card, search) is no longer held only through a child; the chain that
        // stamps a parent marks it held again straight after (critic 19 Dec: one stamped by hand on its page went with
        // the child that had stamped it before)
        if key.kind == .region { RegionStamps.touched(key.id) }
        guard let store else { refused(); return }
        let acc = account
        // a territory stamps its country with it (Territories:, the default)
        var cc = cc
        if key.kind == .country, cc.isEmpty, MapSettingsStore.shared.value.territories != "separate",
           let s = Territories.sovereign[key.id.lowercased()] { cc = s }
        // (a thing under the country it is in, not the one its record is filed under: the Alps counted for Hungary)
        // (the towns read first if they are not yet, so the answer never depends on when the stamp comes, 27 Nov critic)
        if key.kind == .thing, !cc.isEmpty, !TownIndex.shared.ready {
            TownIndex.shared.load()
            for _ in 0 ..< 50 where !TownIndex.shared.ready { try? await Task.sleep(for: .milliseconds(100)) }
        }
        if key.kind == .thing, !cc.isEmpty, let t = ThingStore.shared.thing(key.id)?.thing {
            let p = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
            cc = TownIndex.shared.country(of: t.id, lat: p.lat, lon: p.lon, file: cc)
        }
        // (stamped again after an unstamp that took something with it: it comes back whole, RECENTLY UNSTAMPED)
        let kept = day == nil && source != .imported && source != .demo ? readUnstamped() : [:]
        // (a dated or imported stamp of a kept place: the record back first, the new day on top, critic 19 Dec: it came
        // back bare, the kept record gone for good)
        let first = (day != nil || source == .imported) && source != .demo
            ? await bringBack([key] + (cc.isEmpty ? [] : [PlaceKey.country(cc.lowercased())]), acc: acc) : nil
        guard let r0 = try? await store.stamp(key, account: acc, source: source, name: name, cc: cc, level: level, day: day) else {
            if let first { _ = try? await store.restore(first.undo, account: acc) }
            refused(); return
        }
        if let first {
            apply(Self.joined(first, r0), words: "\(both(r0, key, name)) stamped, as it was", origin: origin, who: who)
            return
        }
        let r = r0
        // EACH PLACE THIS STAMP STAMPED that was kept takes its own record back, after the stamp's own rules have run (a
        // kept Kyoto stamped again stamps Japan too), and only if nothing was made there since: a wish with its notes
        // since the unstamp is the newer record (critic 18 Dec: the restore wrote back every record the unstamp had
        // touched, whole, over Details written since, and skipped the stamp rules). One step, its undo the stamp's
        let back = r.changed.compactMap { k, c -> TravelStore.Snapshot? in
            guard !c.old.stamped, c.new.stamped, let s = kept["\(acc)|\(k)"]?.snaps.first(where: { $0.key == k }),
                  !(r.undo.first(where: { $0.key == k }).map(Self.madeSince) ?? false) else { return nil }
            return s
        }
        if !back.isEmpty, let r2 = try? await store.restore(back, account: acc) {
            var m = r
            for (k, c) in r2.changed { m.changed[k] = (m.changed[k]?.old ?? c.old, c.new) }
            // (the visits that came back go again with its undo)
            for s2 in r2.undo { if let a = s2.added, let i = m.undo.firstIndex(where: { $0.key == s2.key }) { m.undo[i].added = (m.undo[i].added ?? []) + a } }
            apply(m, words: "\(both(r, key, name)) stamped, as it was", origin: origin, who: who)
            return
        }
        apply(r, words: "\(both(r, key, name)) stamped", origin: origin, who: who)
    }

    // MARK: recently unstamped

    /// RECENTLY UNSTAMPED (18 Dec: Stamped takes a stamp off at one tap, acting at once with undo; but the undo was gone
    /// after the drop's 4 s or a relaunch, and with it every note, star, photo, visit and proof): a stamp that held
    /// anything, unstamped, is kept on the phone for 30 days, and stamped again by hand it comes back whole, its first
    /// day too. A slip is never a loss, and nothing asks first
    private struct Unstamped: Codable { var at: Date; var snaps: [TravelStore.Snapshot] }
    private static var unstampedURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appending(path: "unstamped.json")
    }
    private static let unstampedDays: TimeInterval = 30 * 86_400
    private func readUnstamped() -> [String: Unstamped] {
        guard let u = Self.unstampedURL, let d = try? Data(contentsOf: u),
              let all = try? JSONDecoder().decode([String: Unstamped].self, from: d) else { return [:] }
        return all.filter { Date().timeIntervalSince($0.value.at) < Self.unstampedDays }
    }
    private func writeUnstamped(_ all: [String: Unstamped]) {
        guard let u = Self.unstampedURL else { return }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if all.isEmpty { try? FileManager.default.removeItem(at: u); return }
        try? JSONEncoder().encode(all).write(to: u, options: .atomic)
    }
    /// THE KEPT RECORDS OF THESE PLACES PUT BACK (an import or a dated stamp about to stamp them), unless the place is
    /// stamped or wished now (a wish since is the newer record); nil when none was kept
    private func bringBack(_ keys: [PlaceKey], acc: String) async -> TravelStore.Result? {
        guard let store else { return nil }
        let kept = readUnstamped()
        var seen = Set<PlaceKey>()
        let snaps = keys.compactMap { k -> TravelStore.Snapshot? in
            guard seen.insert(k).inserted, marks[k]?.stamped != true, marks[k]?.wished != true else { return nil }
            return kept["\(acc)|\(k)"]?.snaps.first { $0.key == k }
        }
        guard !snaps.isEmpty, let r = try? await store.restore(snaps, account: acc), !r.changed.isEmpty else { return nil }
        return r
    }
    /// two writes as one step: the first's old states, the second's new, both undone (the second first)
    private static func joined(_ a: TravelStore.Result, _ b: TravelStore.Result) -> TravelStore.Result {
        var m = b
        for (k, c) in a.changed { m.changed[k] = (c.old, b.changed[k]?.new ?? c.new) }
        m.undo = a.undo + b.undo
        return m
    }
    /// did the stamp hold anything beyond being stamped (words, stars, photos, places, visits, more times, a lived stay,
    /// proof): a bare stamp stamps fresh
    private static func held(_ s: TravelStore.Snapshot) -> Bool {
        guard let v = s.values, v.stamped else { return false }
        return !(s.visits ?? []).isEmpty || v.times > 1 || v.lived || v.verification != nil
            || !v.note.isEmpty || !(v.how ?? "").isEmpty || StampDetails(json: v.details) != StampDetails(json: nil)
    }
    /// something made on the place since it was unstamped (a wish, notes, words, proof): the newer record stays
    private static func madeSince(_ s: TravelStore.Snapshot) -> Bool {
        guard let v = s.values else { return false }
        return v.wished || !v.note.isEmpty || !(v.how ?? "").isEmpty || v.verification != nil
            || StampDetails(json: v.details) != StampDetails(json: nil) || !(v.wishDetails ?? Data()).isEmpty
    }
    /// EVERY WRITE, UNDO AND REDO KEEPS THE KEEP TRUE (critic 18 Dec: a bare unstamp left an older entry, so a deleted note
    /// came back; a stamp and its Undo lost the record for good; a quick stamp left the old one to come back later): each
    /// place a write took off that held anything is kept on its own, its own record only; each place it stamped or took
    /// off bare lets go of what was kept
    private func noteUnstamps(_ r: TravelStore.Result) {
        let flips = r.changed.filter { $0.value.old.stamped != $0.value.new.stamped }
        guard !flips.isEmpty else { return }
        var all = readUnstamped()
        for (k, c) in flips {
            all["\(account)|\(k)"] = nil
            if c.old.stamped, let s = r.undo.first(where: { $0.key == k }), Self.held(s) {
                all["\(account)|\(k)"] = Unstamped(at: Date(), snaps: [s])
            }
        }
        writeUnstamped(all)
    }

    func unstamp(_ key: PlaceKey, name: String = "", who: Who = .you, origin: CGPoint? = nil) async {
        // a country unstamped any way is no longer "stamped only through a town" (7.4's unstamp rule)
        if key.kind == .country { TownStamps.forget(key.id) }
        if key.kind == .region { RegionStamps.touched(key.id) }
        guard let store else { refused(); return }
        let acc = account
        guard let r = try? await store.unstamp(key, account: acc) else { refused(); return }
        apply(r, words: "\(both(r, key, name)) unstamped", origin: origin, who: who)
    }

    func wish(_ key: PlaceKey, want: Int = 3, name: String = "", cc: String = "", level: Int = 0,
              source: MarkSource = .hand, who: Who = .you, origin: CGPoint? = nil, when: String? = nil) async {
        guard let store else { refused(); return }
        let acc = account
        guard let r = try? await store.wish(key, account: acc, want: want, source: source, name: name, cc: cc, level: level,
                                            when: when) else { refused(); return }
        apply(r, words: "\(label(key, name)) wished", origin: origin, who: who)
    }

    func unwish(_ key: PlaceKey, name: String = "", who: Who = .you, origin: CGPoint? = nil) async {
        guard let store else { refused(); return }
        let acc = account
        guard let r = try? await store.unwish(key, account: acc) else { refused(); return }
        apply(r, words: "\(label(key, name)) off the wishlist", origin: origin, who: who)
    }

    /// THE OLD APP'S stamps.json read in (OldStamps.swift): one write, one undo step; returns how many places came in
    @discardableResult
    func importOld(_ data: Data, who: Who = .importer) async -> Int {
        guard let store, let book = try? OldBook(json: data) else { return 0 }
        let acc = account
        guard let r = try? await store.importOld(book, account: acc) else { return 0 }
        apply(r, words: r.changed.count == 1 ? "1 place from the old app" : "\(r.changed.count) places from the old app", origin: nil, who: who)
        markDates = ((try? await store.markDates(account: acc)) ?? markDates) + Self.actDays(acc)
        return r.changed.count
    }

    /// AN UPLOAD'S FINDS STAMPED with their found trips (Part 9.5's go): one write, one undo step
    /// false when the store refused the write (nothing was changed)
    @discardableResult
    /// `join`: this write joins the last undo step instead of making its own (an import's second round: one undo takes
    /// the whole import back, its countries and its regions), the step taking the new words
    func importFinds(_ finds: [TravelStore.Found], source: MarkSource, words: String, join: Bool = false) async -> Bool {
        // (refused, it is said as every refused write is, "Not kept" in the drop: Upload put its review back with a
        // buzz and no word, the finds ticked as if nothing had happened, 11 Dec)
        guard let store else { refused(); return false }
        let acc = account
        #if DEBUG
        if failWrites { refused(); return false }
        #endif
        // (a kept place found again: its record back first, the trips on top, critic 19 Dec)
        let first = source != .demo ? await bringBack(finds.map(\.key), acc: acc) : nil
        guard let r0 = try? await store.importFinds(finds, account: acc, source: source) else {
            if let first { _ = try? await store.restore(first.undo, account: acc) }
            refused(); return false
        }
        let r = first.map { Self.joined($0, r0) } ?? r0
        if join, !r.changed.isEmpty, let last = undoStack.last, last.run == nil {
            undoStack[undoStack.count - 1] = (last.snaps + r.undo, words, nil, nil, last.pins)
            undoSerial &+= 1
            take(r)
            redoStack.removeAll { !$0.pins }
            changes += 1
            emit(MarksChanged(changed: r.changed, origin: nil, who: .importer))
            return true
        }
        apply(r, words: words, origin: nil, who: .importer)
        return true
    }

    /// DETAILS (Part 4.4): read a stamped place's, and write them back once when Details closes (one undo step;
    /// nothing changed, nothing written and no undo drop)
    func details(_ key: PlaceKey) async -> (details: StampDetails, times: Int, lived: Bool)? {
        // (a write not kept yet: its changes, as you left them, not the store's older ones)
        if let u = unsavedDetails[key] { return u }
        guard let store else { return nil }
        let acc = account
        guard let d = try? await store.detailsOf(key, account: acc) else { return nil }
        return (StampDetails(json: d.details), d.times, d.lived)
    }
    /// the day a stamped country's stamp would take with these details (TravelStore.passportDay)
    func passportDay(_ key: PlaceKey, details: StampDetails) async -> String? {
        guard let store else { return nil }
        let acc = account
        return (try? await store.passportDay(key, account: acc, details: details.json)) ?? nil
    }
    /// true once kept (the passport's Details capsule then says Saved)
    @discardableResult
    func setDetails(_ key: PlaceKey, name: String, details: StampDetails, times: Int, lived: Bool) async -> Bool {
        unsavedDetails[key] = nil
        // (the drop says it is kept, 10 Dec: nothing said Details had been saved)
        let ok = await keep("details \(key)", words: "\(label(key, name)) saved") { store, acc in
            try await store.setDetails(key, account: acc, details: details.json, times: times, lived: lived)
        }
        if !ok { unsavedDetails[key] = (details, times, lived) }
        return ok
    }

    /// a stamp's proof (4.5): read, and written as one undo step
    /// THE COUNTRY A STAMP IS IN, as its record keeps it (a sight's "whs:91" or your own place's id says nothing of it)
    func country(of key: PlaceKey) async -> String? {
        guard let store else { return nil }
        let acc = account
        let cc = (try? await store.ccOf(key, account: acc)) ?? nil
        return cc?.isEmpty == false ? cc : nil
    }
    func verification(_ key: PlaceKey) async -> Verification? {
        if let u = unsavedProof[key] { return u }
        guard let store else { return nil }
        let acc = account
        return Verification(json: (try? await store.verificationOf(key, account: acc)) ?? nil)
    }
    func setVerification(_ key: PlaceKey, name: String, _ v: Verification?) async {
        unsavedProof[key] = nil
        let ok = await keep("proof \(key)", words: "\(label(key, name)) proof") { store, acc in
            try await store.setVerification(key, account: acc, data: v?.json)
        }
        if !ok { unsavedProof[key] = .some(v) }
    }

    /// every stamped record's facts, for the badges and the stats
    func badgeRows() async -> [TravelStore.BadgeRow] {
        guard let store else { return [] }
        let acc = account
        return (try? await store.badgeRows(account: acc)) ?? []
    }

    /// your places as a spreadsheet's rows (Settings, Export)
    func exportCSV() async -> String {
        guard let store else { return "" }
        let acc = account
        // (the countries by the map's own names: a country's record keeps no name of its own)
        var names: [String: String] = [:]
        if let w = AIContext.map?.world { for p in w.places { names[p.id.lowercased()] = p.n } }
        return (try? await store.exportCSV(account: acc, names: names)) ?? ""
    }

    /// the Stamped list's second line: latest year and verified, by key ("c:fr")
    func listInfo() async -> [String: (year: Int?, verified: Bool)] {
        guard let store else { return [:] }
        let acc = account
        return (try? await store.listInfo(account: acc)) ?? [:]
    }

    /// a wished place's details (4.4.5), read and written once as Details closes
    func wishDetails(_ key: PlaceKey) async -> (details: WishDetails, want: Int)? {
        if let u = unsavedWish[key] { return u }
        guard let store else { return nil }
        let acc = account
        guard let d = try? await store.wishDetailsOf(key, account: acc) else { return nil }
        return (WishDetails(json: d.details), d.want)
    }
    @discardableResult
    func setWishDetails(_ key: PlaceKey, name: String, details: WishDetails, want: Int) async -> Bool {
        unsavedWish[key] = nil
        let ok = await keep("wish \(key)", words: "\(label(key, name)) details") { store, acc in
            try await store.setWishDetails(key, account: acc, details: details.json, want: want)
        }
        if !ok { unsavedWish[key] = (details, want) }
        return ok
    }

    /// the passport's order of stamped countries (oldest first), read fresh from the store
    func passportOrder() async -> [String] {
        guard let store else { return [] }
        let acc = account
        // (each stamp's day with it: the words set on its stamp, Design/StampArt.swift)
        if var d = try? await store.passportDays(account: acc) {
            // (a stamp lifting off its page keeps its day while it goes: unstamped as it left, it was drawn again with
            // no day, so today's, and 09.12.26 turned to 10.12.26 on its way into the button, film 245)
            if let f = Passport.shared.flying, d[f] == nil, let old = StampArt.days[f] { d[f] = old }
            StampArt.days = d
        }
        return (try? await store.passportOrder(account: acc)) ?? []
    }

    var canUndo: Bool { undoStack.contains { $0.pins == UndoTab.pins } }
    /// changes each time the top of the undo stack does (a step pushed, joined, undone or redone): a step to be joined
    /// later checks it is still the top
    @ObservationIgnored private(set) var undoSerial = 0

    /// UNDO the last write (the drop, a shake, a three-finger swipe left; Part 3.10)
    /// false when nothing was undone (the step back failed to write: nothing is said as undone, critic 18 Dec)
    @discardableResult
    func undo(pins kind: Bool? = nil) async -> Bool {
        let k = kind ?? UndoTab.pins
        guard let store, let at = undoStack.lastIndex(where: { $0.pins == k }) else { return false }
        let last = undoStack.remove(at: at)
        undoSerial &+= 1
        if let run = last.run {
            run()
            // a change of Pins' made again by redo when it says how (8 Nov: pin and route steps had no redo)
            if let forth = last.forth {
                redoStack.append(([], last.words, forth, run, last.pins))
                capRedo(last.pins)
            }
            return true
        }
        let acc = account
        // (a step that would not write stays on the stack, to be tried again)
        guard let r = try? await store.restore(last.snaps, account: acc) else { undoStack.insert(last, at: min(at, undoStack.count)); return false }
        take(r)
        redoStack.append((r.undo, last.words, nil, nil, last.pins))
        capRedo(last.pins)
        emit(MarksChanged(changed: r.changed, origin: nil, who: .undo))
        return true
    }

    var canRedo: Bool { redoStack.contains { $0.pins == UndoTab.pins } }

    /// REDO the last undone write (a three-finger swipe right; Part 3.10, proposal)
    @discardableResult
    func redo() async -> Bool {
        guard let store, let at = redoStack.lastIndex(where: { $0.pins == UndoTab.pins }) else { return false }
        let last = redoStack.remove(at: at)
        undoSerial &+= 1
        if let run = last.run {
            run()
            undoStack.append(([], last.words, last.back, run, last.pins))
            capUndo(last.pins)
            return true
        }
        let acc = account
        guard let r = try? await store.restore(last.snaps, account: acc) else { redoStack.insert(last, at: min(at, redoStack.count)); return false }
        take(r)
        undoStack.append((r.undo, last.words, nil, nil, last.pins))
        capUndo(last.pins)
        emit(MarksChanged(changed: r.changed, origin: nil, who: .undo))
        return true
    }

    /// SIGN OUT (Part 19.3): everything of this account goes, and the map is plain
    func signOut() async {
        guard let store else { return }
        // finds waiting from an upload are this account's too
        UploadState.shared.signedOut()
        let acc = account
        try? await store.empty(account: acc)
        writeUnstamped(readUnstamped().filter { !$0.key.hasPrefix("\(acc)|") })
        UserDefaults.standard.removeObject(forKey: Self.actKey(acc))
        markDates = []
        let old = marks
        marks = [:]
        undoStack = []
        redoStack = []
        var changed: [PlaceKey: (old: MarkState, new: MarkState)] = [:]
        for (k, s) in old { changed[k] = (s, .none) }
        emit(MarksChanged(changed: changed, origin: nil, who: .you))
    }

    // MARK: inside

    /// a change made elsewhere (a pin dropped or deleted) that the undo drop takes back with `back` `rises`: false
    /// when the screen already answers the change (a new map's name being typed under its title), so the drop stays
    /// down; the step is still there for a shake A WRITE THE STORE REFUSED (4.4.6): nothing changed; the undo drop
    /// rises with and no undo in it
    private(set) var notKept = 0
    // (with no store at all only the buzz: "Not kept, try again" would offer a try that can never work; the map's
    // standing line says why)
    private func refused() { if !unopened { notKept &+= 1 }; Feel.refuse() }

    /// NOT KEPT, TRY AGAIN (4.4.6, 10 Dec): Details, a wish's details and a proof are what you typed or chose, so a
    /// refused write keeps them, here in memory and on screen (Details opened again shows them as you left them), and
    /// the drop says "Not kept, try again": a tap writes them again; left alone (the spec's Later), the next write that
    /// is kept takes them too, and so does the app going to the background
    @ObservationIgnored private var unsaved: [String: () async -> Bool] = [:]
    @ObservationIgnored private var unsavedDetails: [PlaceKey: (details: StampDetails, times: Int, lived: Bool)] = [:]
    @ObservationIgnored private var unsavedWish: [PlaceKey: (details: WishDetails, want: Int)] = [:]
    @ObservationIgnored private var unsavedProof: [PlaceKey: Verification?] = [:]
    var canTryAgain: Bool { !unsaved.isEmpty }
    #if DEBUG
    /// the driver's `failwrites on|off`: every kept write refused, to see Not kept
    @ObservationIgnored var failWrites = false
    #endif
    /// one write of what you typed or chose: true when kept; refused, it stays to be tried again (its newer
    /// version, under the same id, replaces it)
    @discardableResult
    private func keep(_ id: String, words: String,
                      _ write: @escaping (TravelStore, String) async throws -> TravelStore.Result) async -> Bool {
        guard let store else { refused(); return false }
        let acc = account
        var r: TravelStore.Result?
        #if DEBUG
        if !failWrites { r = try? await write(store, acc) }
        #else
        r = try? await write(store, acc)
        #endif
        guard let r else {
            unsaved[id] = { [weak self] in await self?.keep(id, words: words, write) ?? false }
            refused()
            return false
        }
        unsaved[id] = nil
        apply(r, words: words, origin: nil, who: .you)
        if !unsaved.isEmpty { Task { await tryAgain() } }
        return true
    }
    /// every write not kept, tried again (the drop's tap, the next kept write, the app put away)
    func tryAgain() async {
        let waiting = unsaved
        unsaved = [:]
        for (_, again) in waiting { _ = await again() }
    }

    /// `made`: false for a deletion (critic 18 Dec: "Pin deleted" counted as a Streak day; the Streak counts what you
    /// make)
    func did(_ words: String, pins: Bool = false, made: Bool = true, rises: Bool = true, back: @escaping @MainActor () -> Void, forth: (@MainActor () -> Void)? = nil) {
        undoStack.append(([], words, back, forth, pins))
        undoSerial &+= 1
        // (a new change empties its own kind's redo only: a stamp no longer takes away Pins' redo)
        redoStack.removeAll { $0.pins == pins }
        // (a pin, a route, a map, a drawing: something made counts for the Streak)
        if made { act() }
        capUndo(pins)
        if rises { changes += 1 }
    }
    /// a change of Pins' own things (a pin, a route, a drawing, a map), wherever it was made
    func didPin(_ words: String, made: Bool = true, rises: Bool = true, back: @escaping @MainActor () -> Void, forth: (@MainActor () -> Void)? = nil) {
        did(words, pins: true, made: made, rises: rises, back: back, forth: forth)
    }
    /// twenty steps a kind (a shared twenty let twenty stamps push out every Pins step, critic 19 Dec)
    private func capUndo(_ pins: Bool) {
        while undoStack.filter({ $0.pins == pins }).count > 20, let i = undoStack.firstIndex(where: { $0.pins == pins }) { undoStack.remove(at: i) }
    }
    private func capRedo(_ pins: Bool) {
        while redoStack.filter({ $0.pins == pins }).count > 20, let i = redoStack.firstIndex(where: { $0.pins == pins }) { redoStack.remove(at: i) }
    }

    /// ONE UNDO FOR ONE TAP: the writes made inside `body` (a region and the parents it stamps, a town and its region
    /// chain and country) are one undo step, named by the first (the place tapped)
    func grouped(_ body: () async -> Void) async {
        // (a group inside a group is part of it: a town's stamp stamps its region, which stamps its parents)
        if groupDepth == 0 { groupSerial = nil }
        groupDepth += 1
        await body()
        groupDepth -= 1
        if groupDepth == 0 { groupSerial = nil }
    }
    @ObservationIgnored private var groupDepth = 0
    private var grouping: Bool { groupDepth > 0 }
    @ObservationIgnored private var groupSerial: Int?

    private func apply(_ r: TravelStore.Result, words: String, origin: CGPoint?, who: Who) {
        guard !r.changed.isEmpty else { return }
        take(r)
        // a later write of the same tap joins its first step (only while that step is still the top)
        if grouping, let g = groupSerial, g == undoSerial, let last = undoStack.last, last.run == nil {
            undoStack[undoStack.count - 1] = (last.snaps + r.undo, last.words, nil, nil, last.pins)
            undoSerial &+= 1
            groupSerial = undoSerial
            redoStack.removeAll { !$0.pins }
            changes += 1
            emit(MarksChanged(changed: r.changed, origin: origin, who: who))
            return
        }
        undoStack.append((r.undo, words, nil, nil, false))
        undoSerial &+= 1
        if grouping { groupSerial = undoSerial }
        redoStack.removeAll { !$0.pins }
        act()
        capUndo(false)
        changes += 1
        emit(MarksChanged(changed: r.changed, origin: origin, who: who))
    }

    private func take(_ r: TravelStore.Result) {
        for (k, c) in r.changed { marks[k] = c.new == .none ? nil : c.new }
        if !r.changed.isEmpty { version &+= 1 }
        noteUnstamps(r)
    }

    private func emit(_ c: MarksChanged) {
        for f in listeners.values { f(c) }
        Task { await refreshCalendar() }
    }

    /// (a country marked with no name given, as one that comes with its town: the map's own name for it, never "NO stamped")
    private func label(_ key: PlaceKey, _ name: String) -> String {
        guard name.isEmpty else { return name }
        let n = key.kind == .country ? PlacePageState.countryName(key.id) : ""
        return n.isEmpty ? key.id.uppercased() : n
    }
    /// a place and the country that came or went with it, both in the undo drop's words:
    /// the words name every country the write changed: a town's or thing's country, and a territory's (the Isle of Man
    /// stamps the United Kingdom with it: the words named only the first, and an undo took back both)
    private func both(_ r: TravelStore.Result, _ key: PlaceKey, _ name: String) -> String {
        guard let c = r.changed.keys.first(where: { $0.kind == .country && $0 != key }) else { return label(key, name) }
        // (by the map's own name, as every country in the app: the phone's language said "Isle of Man and Vereinigtes
        // Königreich stamped", 19 Dec)
        return "\(label(key, name)) and \(label(c, ""))"
    }

    #if DEBUG
    /// THE DEMO ACCOUNT, in the store (it was hard-coded in the map, MapController's DemoAccount): the same 34 stamped
    /// and 6 wished countries, put in once when the store is empty, dated over the last three weeks so the streak is
    /// the 3 weeks the sun has shown. Debug builds only.
    static let demoStamped = ["fr", "es", "pt", "it", "gr", "tr", "ma", "eg", "de", "gb", "ch", "at", "hr", "nl", "be", "ie",
                              "no", "se", "dk", "pl", "cz", "tn", "jo", "il", "ae", "in", "th", "jp", "us", "br", "ar", "za",
                              "ke", "tz"]
    static let demoWished = ["na", "is", "ir", "et", "mg", "fi"]
    private func seedDemoIfEmpty() async {
        guard let store, let all = try? await store.all(account: account), all.isEmpty else { return }
        // (-wyaEmpty: a test of what a new account sees, so nothing is planted)
        if ProcessInfo.processInfo.arguments.contains("-wyaEmpty") { return }
        let now = Date()
        for (i, id) in Self.demoStamped.enumerated() {
            let at = now.addingTimeInterval(-Double(i % 3) * 7 * 86_400)
            _ = try? await store.stamp(.country(id), account: account, source: .demo, at: at)
        }
        for id in Self.demoWished { _ = try? await store.wish(.country(id), account: account, source: .demo) }
    }
    #endif
}

/// what an undo took away, kept for its redo (a pin or route as it was when taken back, names and colours with it)
@MainActor final class UndoBox<T> { var value: T? }
