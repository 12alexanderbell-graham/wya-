import Foundation

/// A PLAN'S DAYS AS DATES (the old app's rules): a day's key, a plan's length, its last day moved, its events for the
/// calendar (an .ics file), and the next trip with its countdown

nonisolated enum PlanDates {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func date(_ k: String) -> Date? {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    static func key(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 1, c.day ?? 1)
    }

    static func key(_ start: String, _ i: Int) -> String {
        guard let d = date(start), let n = cal.date(byAdding: .day, value: i, to: d) else { return start }
        return key(n)
    }

    static func length(_ from: String, _ to: String) -> Int {
        guard let a = date(from), let b = date(to) else { return 0 }
        return (cal.dateComponents([.day], from: a, to: b).day ?? 0) + 1
    }

    static func key(local d: Date, in tz: TimeZone = .current) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        let x = c.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", x.year ?? 0, x.month ?? 1, x.day ?? 1)
    }
}

nonisolated enum PlanLastDay: Equatable, Sendable {
    case set
    case before
    case cuts(Int)
}

nonisolated extension Plan {
    var undated: Bool { start.isEmpty && !days.isEmpty }

    func dayKey(_ i: Int) -> String { undated ? "day-\(i + 1)" : PlanDates.key(start, i) }

    static func undatedNumber(_ k: String) -> Int? {
        guard k.hasPrefix("day-"), let n = Int(k.dropFirst(4)), n > 0 else { return nil }
        return n
    }

    @discardableResult
    mutating func setUndatedDays(_ n: Int, force: Bool = false) -> PlanLastDay {
        let n = max(0, n)
        let cut = days.dropFirst(n).reduce(0) { $0 + $1.items.count }
        if cut > 0 && !force { return .cuts(cut) }
        start = ""; end = ""
        while days.count < n { days.append(PlanDay()) }
        putBack()
        cutDays(to: n)
        return .set
    }

    mutating func fitDays() {
        guard !start.isEmpty, !end.isEmpty else { return }
        let n = max(1, PlanDates.length(start, end))
        while days.count < n { days.append(PlanDay()) }
        putBack()
        cutDays(to: n)
    }

    /// A LONGER PLAN AGAIN TAKES BACK WHAT ITS CUT MOVED (critic 18 Dec: To 5 Oct then 9 Oct left 8 and 9 Oct's things in
    /// Ideas on a plan that covers those days again): the ideas still in Ideas go back to the day they were on, by time
    private mutating func putBack() {
        let have = Set(ideas.map(\.id))
        cut = cut.filter { have.contains($0.key) }
        let back = ideas.filter { cut[$0.id].map { $0 < days.count } ?? false }
        guard !back.isEmpty else { return }
        var touched = Set<Int>()
        for it in back { if let k = cut[it.id] { days[k].items.append(it); touched.insert(k); cut[it.id] = nil } }
        let ids = Set(back.map(\.id))
        ideas.removeAll { ids.contains($0.id) }
        for k in touched { sortDay(k) }
    }

    /// A SHORTER PLAN LOSES NOTHING (critic 17 Dec, data loss 1: the days past the new last day went with all their
    /// things, no word, no undo): what was on them becomes the plan's ideas, in day order, each kept whole (its place,
    /// note and link), to put back on a day from its row or let go one by one
    private mutating func cutDays(to n: Int) {
        guard days.count > n else { return }
        let gone = days[n...].flatMap(\.items)
        for k in n..<days.count { for it in days[k].items where !ideas.contains(where: { $0.id == it.id }) { cut[it.id] = k } }
        days.removeLast(days.count - n)
        ideas.append(contentsOf: gone.filter { g in !ideas.contains { $0.id == g.id } })
    }

    mutating func pickFirst(_ v: String, endFirst: inout Bool) {
        guard !v.isEmpty else { return }
        if endFirst && !end.isEmpty && v <= end { endFirst = false; start = v; fitDays(); return }
        endFirst = false
        let n = !start.isEmpty && !end.isEmpty ? PlanDates.length(start, end) : max(1, days.count)
        start = v
        end = PlanDates.key(v, n - 1)
        fitDays()
    }

    @discardableResult
    mutating func pickLast(_ v: String, endFirst: inout Bool, force: Bool = false) -> PlanLastDay {
        guard !v.isEmpty else { return .set }
        if !start.isEmpty && v < start && !endFirst { return .before }
        // A PLAN WITH NO DATES GIVEN ITS LAST DAY KEEPS ITS DAYS (critic 18 Dec: To on a three-day plan with no dates
        // made it one day, the other two days' things put in Ideas): it ends on that day and starts as many days before
        if start.isEmpty && !endFirst {
            start = PlanDates.key(v, -(max(1, days.count) - 1)); end = v
            fitDays()
            return .set
        }
        if start.isEmpty || endFirst { start = v; endFirst = true }
        let n = PlanDates.length(start, v)
        let cut = days.dropFirst(max(0, n)).reduce(0) { $0 + $1.items.count }
        if cut > 0 && !force { return .cuts(cut) }
        end = v
        fitDays()
        return .set
    }

    /// A DAY JUST OUTSIDE THE PLAN TAPPED ON ITS CALENDAR: the plan reaches to it, the days between added empty, the
    /// days already planned staying on their dates
    mutating func reach(_ day: String) {
        guard !start.isEmpty, !end.isEmpty, !day.isEmpty else { return }
        if day < start {
            let add = PlanDates.length(day, start) - 1
            days.insert(contentsOf: Array(repeating: PlanDay(), count: max(0, add)), at: 0)
            start = day
        } else if day > end {
            end = day
            fitDays()
        }
    }

    mutating func sortDay(_ i: Int) {
        guard days.indices.contains(i) else { return }
        days[i].items = days[i].items.enumerated().sorted { a, b in
            a.element.startMinutes != b.element.startMinutes ? a.element.startMinutes < b.element.startMinutes : a.offset < b.offset
        }.map(\.element)
    }

    func dayIndex(_ k: String) -> Int? {
        if let n = Self.undatedNumber(k) { return undated && days.indices.contains(n - 1) ? n - 1 : nil }
        guard !start.isEmpty, k >= start, end.isEmpty || k <= end else { return nil }
        let i = PlanDates.length(start, k) - 1
        return days.indices.contains(i) ? i : nil
    }
}

nonisolated struct PlanEvent: Equatable, Sendable {
    var day: String
    var at: String?
    var until: String?
    var what: String
    var place: String
    var link: String
    var note: String
    /// one of a repeating event's days (a weekly class, a birthday): never what sets a dateless plan's trip
    var repeating = false
    init(day: String, at: String?, until: String? = nil, what: String, place: String = "", link: String = "", note: String = "",
         repeating: Bool = false) {
        self.day = day; self.at = at; self.until = until; self.what = what; self.place = place; self.link = link; self.note = note
        self.repeating = repeating
    }
}

nonisolated extension Plan {
    var events: [PlanEvent] {
        guard !start.isEmpty else { return [] }
        var out: [PlanEvent] = []
        for (i, d) in days.enumerated() {
            for it in d.items {
                out.append(PlanEvent(day: PlanDates.key(start, i), at: it.at, until: it.until,
                                     what: it.what, place: it.place, link: it.link, note: it.note))
            }
        }
        return out
    }

    /// A plan with no dates takes them from the file, as ONE TRIP: from its first day on or after today (or its first
    /// at all) while the days follow each other within a week, 60 days at most (the file's whole span was taken: a
    /// year's export or a holidays calendar made hundreds of days, critic 17 Dec). The rest are outside. An event the
    /// day already has (the same time and words) is not added twice: importing again doubled every one
    @discardableResult
    mutating func merge(_ evs: [PlanEvent], today: String = PlanDates.key(local: Date())) -> (added: Int, outside: Int, already: Int) {
        guard !evs.isEmpty else { return (0, 0, 0) }
        if start.isEmpty || end.isEmpty {
            // THE TRIP IS THE BUSIEST RUN OF DAYS still to come (critic 18 Dec: the first event from today set it, so next
            // week's dentist made a one-day plan and the trip a month later was "outside"): the file's days from today in
            // runs (each within a week of the last, 60 days at most), the run with the most events, the earliest of
            // equals; none to come, the busiest of all. A repeating event's days (a weekly class) set no run unless
            // the file has nothing else
            let once = evs.filter { !$0.repeating }
            let from = once.isEmpty ? evs : once
            // (the days from today, where the file has any: a trip to come starts today at the earliest)
            let all = Array(Set(from.map(\.day))).sorted()
            let ds = all.last.map { $0 >= today } == true ? all.filter { $0 >= today } : all
            var runs: [(first: String, last: String, n: Int)] = []
            var a = 0
            while a < ds.count {
                var b = a
                while b + 1 < ds.count, PlanDates.length(ds[b], ds[b + 1]) - 1 <= 7, PlanDates.length(ds[a], ds[b + 1]) <= 60 { b += 1 }
                let (f, l) = (ds[a], ds[b])
                runs.append((f, l, from.filter { $0.day >= f && $0.day <= l }.count))
                a = b + 1
            }
            var run = runs.reduce(nil as (first: String, last: String, n: Int)?) { best, r in
                guard let best else { return r }
                return r.n > best.n ? r : best
            }!
            // (a file of repeats only, a weekly class: no trip in it, so the plan takes its next day and its own length,
            // never 60 days of copies, critic 19 Dec)
            if once.isEmpty { run.last = run.first }
            // (never fewer days than it has: a dateless plan of five days given a two-day file kept two and moved days 3
            // to 5 to Ideas with no word, critic 18 Dec)
            start = run.first; end = max(run.last, PlanDates.key(run.first, max(0, days.count - 1)))
            fitDays()
        }
        var added = 0, outside = 0, already = 0
        var touched = Set<Int>()
        for e in evs {
            guard let i = dayIndex(e.day) else { outside += 1; continue }
            // (a thing named by its place goes out with its place as its title, and comes back as it was, named by its
            // place; a nameless one goes out as "Untitled" and comes back nameless, critic 19 Dec: importing a plan's own
            // file doubled every thing named by its place)
            let what = e.what == e.place || e.what == "Untitled" ? "" : e.what
            if days[i].items.contains(where: { $0.at == e.at && ($0.what == what || $0.named == e.what) && $0.place == e.place }) { already += 1; continue }
            days[i].items.append(PlanItem(at: e.at, until: e.until, what: what, place: e.place, link: e.link, note: e.note))
            touched.insert(i); added += 1
        }
        for i in touched { sortDay(i) }
        return (added, outside, already)
    }
}

nonisolated enum PlanICS {
    static func stamp(_ d: Date) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let x = c.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return String(format: "%04d%02d%02dT%02d%02d00Z", x.year!, x.month!, x.day!, x.hour!, x.minute!)
    }
    static func esc(_ t: String) -> String {
        t.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: "\n", with: "\\n")
    }
    static func ymd(_ k: String) -> String { k.replacingOccurrences(of: "-", with: "") }

    static func write(_ p: Plan, now: Date) -> String {
        var out = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//wya?!//plan//EN", "CALSCALE:GREGORIAN"]
        let ts = stamp(now)
        for (i, d) in p.days.enumerated() {
            let day = PlanDates.key(p.start, i)
            for (k, it) in d.items.enumerated() {
                out.append("BEGIN:VEVENT")
                out.append("UID:\(p.id)-\(i)-\(k)@wya")
                out.append("DTSTAMP:\(ts)")
                if let a = PlanItem.minutes(it.at) {
                    // (an end before its start is the next morning: a thing past midnight)
                    let u = PlanItem.minutes(it.until).map { $0 > a ? $0 : $0 + 24 * 60 } ?? a + 60
                    func t(_ m: Int) -> String {
                        String(format: "%@T%02d%02d00", ymd(PlanDates.key(day, m / (24 * 60))), (m % (24 * 60)) / 60, m % 60)
                    }
                    out.append("DTSTART:" + t(a))
                    out.append("DTEND:" + t(u))
                } else {
                    out.append("DTSTART;VALUE=DATE:" + ymd(day))
                    out.append("DTEND;VALUE=DATE:" + ymd(PlanDates.key(day, 1)))
                }
                out.append("SUMMARY:" + esc(it.title))
                if !it.place.isEmpty { out.append("LOCATION:" + esc(it.place)) }
                if !it.link.isEmpty { out.append("URL:" + it.link.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")) }
                if !it.note.isEmpty { out.append("DESCRIPTION:" + esc(it.note)) }
                out.append("END:VEVENT")
            }
        }
        out.append("END:VCALENDAR")
        return out.joined(separator: "\r\n")
    }

    /// REPEATING EVENTS ON EACH OF THEIR DAYS (critic 17 Dec: a weekly class or a yearly birthday came in once, on its
    /// first day, years back): an event with an RRULE becomes one per occurrence from a year before today to two years
    /// after (and over the plan's own days, wherever they are: a 2024 trip's daily breakfast came in on none of them,
    /// critic 19 Dec), its start and end moved together by whole days (the time of day kept, as Calendar keeps it).
    /// RFC 5545's DAILY, WEEKLY, MONTHLY and YEARLY with INTERVAL, COUNT, UNTIL, BYDAY (with or without a number: SA,
    /// 2MO, -1FR), BYMONTHDAY, BYMONTH, BYSETPOS and WKST (critic 19 Dec: a bare BYDAY made the event vanish, Thanksgiving
    /// came on the start's date every year, BYMONTH and BYSETPOS and WKST were not read, and a rule giving no days
    /// froze the tap through 40,000 periods); EXDATE days are left out, and an occurrence moved or cancelled on its own
    /// (an event with the same UID and a RECURRENCE-ID) is that event instead
    static func repeated(_ evs: [[String: String]], today: Date, from: Date? = nil, to: Date? = nil) -> [[String: String]] {
        var g = Calendar(identifier: .gregorian); g.timeZone = TimeZone(identifier: "UTC")!
        func day(_ v: String) -> Date? {
            let d = v.prefix(8)
            guard d.count == 8, let y = Int(d.prefix(4)), let m = Int(d.dropFirst(4).prefix(2)), let dd = Int(d.suffix(2)) else { return nil }
            return g.date(from: DateComponents(year: y, month: m, day: dd))
        }
        func ymd(_ d: Date) -> String { let c = g.dateComponents([.year, .month, .day], from: d); return String(format: "%04d%02d%02d", c.year!, c.month!, c.day!) }
        func plus(_ n: Int, _ u: Calendar.Component, _ d: Date) -> Date { g.date(byAdding: u, value: n, to: d)! }
        let t0 = g.startOfDay(for: today)
        var lo = plus(-366, .day, t0), hi = plus(731, .day, t0)
        if let from, from < lo { lo = g.startOfDay(for: from) }
        if let to, to > hi { hi = g.startOfDay(for: to) }
        // the occurrences moved or cancelled on their own, by UID and day
        var moved = Set<String>()
        for e in evs { if let u = e["UID"], let r = e["RECURRENCE-ID"] { moved.insert(u + "|" + String(r.prefix(8))) } }
        var out: [[String: String]] = []
        let wd = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]
        for e in evs {
            if e["STATUS"]?.uppercased() == "CANCELLED" { continue }
            guard let rule = e["RRULE"], e["RECURRENCE-ID"] == nil, let s0 = e["DTSTART"], let d0 = day(s0) else { out.append(e); continue }
            var r: [String: String] = [:]
            for kv in rule.split(separator: ";") { let p = kv.split(separator: "=", maxSplits: 1); if p.count == 2 { r[p[0].uppercased()] = String(p[1]).uppercased() } }
            let freq = r["FREQ"] ?? ""
            guard ["DAILY", "WEEKLY", "MONTHLY", "YEARLY"].contains(freq) else { out.append(e); continue }
            let step = max(1, Int(r["INTERVAL"] ?? "") ?? 1)
            let count = Int(r["COUNT"] ?? "")
            let until = r["UNTIL"].flatMap(day)
            let skip = Set((e["EXDATE"] ?? "").split(separator: ",").map { String($0.prefix(8)) })
            let uid = e["UID"] ?? ""
            func ints(_ k: String) -> [Int] { (r[k] ?? "").split(separator: ",").compactMap { Int($0) } }
            // each BYDAY as its number in the period (0: every one) and its weekday
            let byday: [(n: Int, w: Int)] = (r["BYDAY"] ?? "").split(separator: ",").compactMap { b in
                guard let w = wd[String(b.suffix(2))] else { return nil }
                let n = b.dropLast(2)
                return (n.isEmpty ? 0 : Int(n) ?? 0, w)
            }
            let bymd = ints("BYMONTHDAY"), bymonth = Set(ints("BYMONTH")), setpos = ints("BYSETPOS")
            let wkst = wd[r["WKST"] ?? "MO"] ?? 2
            let weekday = { (d: Date) in g.component(.weekday, from: d) }
            let month = { (d: Date) in g.component(.month, from: d) }
            func inMonth(_ first: Date) -> [Date] { (0 ..< g.range(of: .day, in: .month, for: first)!.count).map { plus($0, .day, first) } }
            // the days a set of days keeps by BYDAY's weekdays and numbers (counted within `all`)
            func byDay(_ all: [Date]) -> [Date] {
                var keep: [Date] = []
                for (n, w) in byday {
                    let ws = all.filter { weekday($0) == w }
                    if n == 0 { keep += ws } else { let i = n > 0 ? n - 1 : ws.count + n; if ws.indices.contains(i) { keep.append(ws[i]) } }
                }
                return keep
            }
            func byMonthDay(_ month: [Date]) -> [Date] {
                bymd.compactMap { m in let i = m > 0 ? m - 1 : month.count + m; return month.indices.contains(i) ? month[i] : nil }
            }
            /// a month's days by the rule (its own day of the month where nothing narrows it: a 31st or a 29 Feb skipped
            /// where there is none, as Calendar does)
            func monthDays(_ first: Date) -> [Date] {
                let all = inMonth(first)
                if !bymd.isEmpty {
                    let d = byMonthDay(all)
                    return byday.isEmpty ? d : d.filter { x in byday.contains { $0.w == weekday(x) } }
                }
                if !byday.isEmpty { return byDay(all) }
                let dd = g.component(.day, from: d0)
                return dd <= all.count ? [all[dd - 1]] : []
            }
            /// period k: where it starts, and its days in order (BYSETPOS picked from them)
            func period(_ k: Int) -> (start: Date, days: [Date]) {
                var start = d0, ds: [Date] = []
                switch freq {
                case "DAILY":
                    start = plus(k * step, .day, d0)
                    let ok = (bymonth.isEmpty || bymonth.contains(month(start)))
                        && (byday.isEmpty || byday.contains { $0.w == weekday(start) })
                        && (bymd.isEmpty || byMonthDay(inMonth(g.date(from: g.dateComponents([.year, .month], from: start))!)).contains(start))
                    ds = ok ? [start] : []
                case "WEEKLY":
                    let w = plus(7 * k * step, .day, d0)
                    // the week from its WKST (Monday unless the calendar says: a two-weekly Sunday rule from a
                    // Sunday-first calendar landed a week off)
                    start = plus(-((weekday(w) - wkst + 7) % 7), .day, w)
                    ds = byday.isEmpty ? [w] : Set(byday.map(\.w)).map { plus(($0 - wkst + 7) % 7, .day, start) }.sorted()
                    if !bymonth.isEmpty { ds = ds.filter { bymonth.contains(month($0)) } }
                case "MONTHLY":
                    start = plus(k * step, .month, g.date(from: g.dateComponents([.year, .month], from: d0))!)
                    ds = bymonth.isEmpty || bymonth.contains(month(start)) ? monthDays(start) : []
                default:
                    start = plus(k * step, .year, g.date(from: g.dateComponents([.year], from: d0))!)
                    let months = (bymonth.isEmpty ? [month(d0)] : bymonth.sorted()).map { plus($0 - 1, .month, start) }
                    if bymonth.isEmpty, bymd.isEmpty, byday.contains(where: { $0.n != 0 }) {
                        // a number with no month counts in the whole year ("20MO": the year's 20th Monday)
                        ds = byDay((0 ..< 12).flatMap { inMonth(plus($0, .month, start)) })
                    } else {
                        ds = months.flatMap(monthDays)
                    }
                }
                ds = Array(Set(ds)).sorted()
                if !setpos.isEmpty {
                    ds = setpos.compactMap { p in let i = p > 0 ? p - 1 : ds.count + p; return ds.indices.contains(i) ? ds[i] : nil }.sorted()
                }
                return (start, ds)
            }
            var made = 0, k = 0
            periods: while k < 40000 {
                let (ps, ds) = period(k)
                // (past the window or the rule's end: no more, however few days the rule gives)
                if ps > hi { break }
                if let until, ps > until { break }
                for d in ds where d >= d0 {
                    if let count, made >= count { break periods }
                    if let until, d > until { break periods }
                    if d > hi { break periods }
                    made += 1
                    let key = ymd(d)
                    if d < lo || skip.contains(key) || moved.contains(uid + "|" + key) { continue }
                    let shift = g.dateComponents([.day], from: d0, to: d).day!
                    var x = e
                    x["RRULE"] = nil; x["repeating"] = "1"
                    for f in ["DTSTART", "DTEND"] {
                        if let v = x[f], let dv = day(v) { x[f] = ymd(plus(shift, .day, dv)) + v.dropFirst(8) }
                    }
                    out.append(x)
                }
                k += 1
            }
        }
        return out
    }

    /// `from`, `to`: the plan's own first and last day, when it has them (its repeats are read over them too)
    static func read(_ text: String, timeZone: TimeZone = .current, today: Date = Date(), from: String = "", to: String = "") -> [PlanEvent] {
        var lines: [String] = []
        for l in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
            if (l.hasPrefix(" ") || l.hasPrefix("\t")), !lines.isEmpty { lines[lines.count - 1] += String(l.dropFirst()) } else { lines.append(l) }
        }
        func un(_ v: String) -> String {
            var s = "", it = v.makeIterator()
            while let ch = it.next() {
                if ch == "\\", let n = it.next() { s.append(n == "n" || n == "N" ? "\n" : n) } else { s.append(ch) }
            }
            return s
        }
        var evs: [[String: String]] = []
        var ev: [String: String]? = nil
        // (the calendar's own zone, as Google writes it beside its UTC times: a Z time was moved to the phone's zone, so
        // a Tokyo trip's 07:00 exported from Google came in on a Zurich phone at 23:00 the day before, critic 18 Dec)
        var zone = timeZone
        for l in lines {
            let up = l.uppercased()
            if ev == nil, up.hasPrefix("X-WR-TIMEZONE:"), let z = TimeZone(identifier: String(l.dropFirst(14)).trimmingCharacters(in: .whitespaces)) {
                zone = z; continue
            }
            if up.hasPrefix("BEGIN:VEVENT") { ev = [:]; continue }
            if up.hasPrefix("END:VEVENT") { if let e = ev { evs.append(e) }; ev = nil; continue }
            guard ev != nil, let colon = l.firstIndex(of: ":") else { continue }
            let head = String(l[..<colon]), val = String(l[l.index(after: colon)...])
            let key = String(head.split(separator: ";").first ?? "").uppercased()
            switch key {
            case "DTSTART", "DTEND", "RRULE", "UID", "RECURRENCE-ID", "STATUS": ev![key] = val.trimmingCharacters(in: .whitespaces)
            case "EXDATE": ev!["EXDATE", default: ""] += "," + val.trimmingCharacters(in: .whitespaces)
            case "SUMMARY": ev!["what"] = un(val)
            case "LOCATION": ev!["where"] = un(val)
            case "URL": ev!["link"] = val.trimmingCharacters(in: .whitespaces)
            case "DESCRIPTION": ev!["note"] = String(un(val).prefix(300))
            default: break
            }
        }
        var out: [PlanEvent] = []
        let re = try! NSRegularExpression(pattern: #"^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?(Z)?)?$"#)
        func parts(_ v: String) -> [String?]? {
            guard let m = re.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)) else { return nil }
            return (1...7).map { i in Range(m.range(at: i), in: v).map { String(v[$0]) } }
        }
        /// a timed DTSTART or DTEND as the day and time it is there (a Z time from UTC to the calendar's zone, else the phone's)
        func local(_ p: [String?]) -> (day: String, at: String) {
            var day = "\(p[0]!)-\(p[1]!)-\(p[2]!)", at = "\(p[3]!):\(p[4]!)"
            if p[6] != nil {
                var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
                if let d = c.date(from: DateComponents(year: Int(p[0]!), month: Int(p[1]!), day: Int(p[2]!), hour: Int(p[3]!), minute: Int(p[4]!))) {
                    var l = Calendar(identifier: .gregorian); l.timeZone = zone
                    let x = l.dateComponents([.year, .month, .day, .hour, .minute], from: d)
                    day = String(format: "%04d-%02d-%02d", x.year!, x.month!, x.day!)
                    at = String(format: "%02d:%02d", x.hour!, x.minute!)
                }
            }
            return (day, at)
        }
        func date(_ k: String) -> Date? {
            var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
            let p = k.split(separator: "-").compactMap { Int($0) }
            return p.count == 3 ? c.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) : nil
        }
        for e in repeated(evs, today: today, from: date(from), to: date(to)) {
            guard let s = e["DTSTART"], let p = parts(s) else { continue }
            let what = e["what"] ?? "", place = e["where"] ?? "", link = e["link"] ?? "", note = e["note"] ?? ""
            let rep = e["repeating"] != nil
            if p[3] == nil {
                let day = "\(p[0]!)-\(p[1]!)-\(p[2]!)"
                var n = 1
                if let ee = e["DTEND"], let q = parts(ee), q[3] == nil {
                    n = max(1, PlanDates.length(day, "\(q[0]!)-\(q[1]!)-\(q[2]!)") - 1)
                }
                for i in 0..<min(n, 60) { out.append(PlanEvent(day: PlanDates.key(day, i), at: nil, what: what, place: place, link: link, note: note, repeating: rep)) }
                continue
            }
            let (day, at) = local(p)
            // ITS END, kept (it was read and dropped, every import an hour long): the same day, after the start. PAST
            // MIDNIGHT, UNDER A DAY, it is one thing ending the next morning (critic 19 Dec: a 20:00 to 01:00 concert came
            // as "8:00 PM to 11:59 PM" and "12:00 AM to 1:00 AM" the next day); longer, it is on each of its days, the
            // first from its start (no "to 11:59 PM")
            var until: String?
            var last: (String, String)?
            if let ee = e["DTEND"], let q = parts(ee), q[3] != nil {
                let (d2, t2) = local(q)
                if d2 == day { until = t2 > at ? t2 : nil }
                else if d2 == PlanDates.key(day, 1), t2 < at { until = t2 }
                else if d2 > day { last = (d2, t2) }
            }
            out.append(PlanEvent(day: day, at: at, until: until, what: what, place: place, link: link, note: note, repeating: rep))
            // OVER SEVERAL DAYS, ON EACH (critic 18 Dec: a stay from 15:00 to 11:00 two days later kept its first day only):
            // the days between all day, the last until its end
            if let (d2, t2) = last {
                let n = min(PlanDates.length(day, d2), 60)
                for i in 1..<max(1, n) {
                    let k = PlanDates.key(day, i)
                    if k < d2 { out.append(PlanEvent(day: k, at: nil, what: what, place: place, link: link, note: note, repeating: rep)) }
                    else if t2 > "00:00" { out.append(PlanEvent(day: k, at: "00:00", until: t2, what: what, place: place, link: link, note: note, repeating: rep)) }
                }
            }
        }
        return out
    }
}

nonisolated struct NextTrip: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case before(Int)
        case during(Int, Int)
        case after
    }
    let plan: String
    let phase: Phase
    let place: String
    let stops: [String]
    let countries: [String]

    static let afterDays = 7

    static func pick(_ plans: [Plan], today: String, booked: Set<String> = []) -> NextTrip? {
        let live = plans.filter { !$0.arch && !$0.hid && !$0.start.isEmpty && !$0.end.isEmpty }
        if let on = live.filter({ $0.start <= today && today <= $0.end }).min(by: { $0.start < $1.start }) {
            return make(on, .during(PlanDates.length(on.start, today), PlanDates.length(on.start, on.end)))
        }
        if let next = live.filter({ $0.start > today }).min(by: { $0.start < $1.start }) {
            return make(next, .before(PlanDates.length(today, next.start) - 1))
        }
        let just = live.filter { $0.end < today && PlanDates.length($0.end, today) - 1 <= afterDays && !booked.contains($0.id) }
        if let back = just.max(by: { $0.end < $1.end }) { return make(back, .after) }
        return nil
    }

    static func make(_ p: Plan, _ phase: Phase) -> NextTrip {
        var stops: [String] = [], seen = Set<String>(), ccs: [String] = [], seenC = Set<String>()
        var goesTo: String? = nil
        func add(_ name: String, _ cc: String?) {
            let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty, seen.insert(n.lowercased()).inserted { stops.append(n) }
            if let c = cc, seenC.insert(c).inserted { ccs.append(c) }
        }
        for d in p.days {
            for it in d.items.sorted(by: { $0.startMinutes < $1.startMinutes }) {
                if let g = it.go {
                    if goesTo == nil, !g.to.isEmpty { goesTo = g.to }
                    add(g.to, g.toCC)
                } else {
                    add(it.place, it.cc)
                }
            }
        }
        let name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return NextTrip(plan: p.id, phase: phase, place: goesTo ?? stops.first ?? name, stops: stops, countries: ccs)
    }
}
