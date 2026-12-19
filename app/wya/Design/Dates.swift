import Foundation

/// DATES AS THE APP SAYS THEM, one voice everywhere (restudy 16 and 18 Dec: some dates were British by hand, "10 Dec
/// 2026" on every phone, others in the phone's own language, "10. Dez." among English words). In the app's language
/// (its own English: never a month name in another tongue over English words), in the order and form of the phone's
/// region, as Apple's own apps write it: "10 Dec 2026" in Britain, "Dec 10, 2026" in the US, "Thu 10 Dec" and
/// "Thu, Dec 10", "13 – 20 Oct" and "Oct 13 – 20". When the app speaks more languages, they follow by themselves.
nonisolated enum Dates {
    /// the app's language with everything else the phone's own: its region ("en_US", "en_GB", "en_DE"), its calendar,
    /// its 12- or 24-hour clock, its first day of the week (critic 19 Dec: built as "en_" and the region alone, it
    /// dropped the phone's calendar and clock, and the times beside the dates spoke the phone's language, "2:00 午後")
    static let locale: Locale = {
        let lang = Bundle.main.preferredLocalizations.first.map { String($0.prefix(while: { $0 != "-" && $0 != "_" })) } ?? "en"
        let phone = Locale.current
        var c = Locale.Components(locale: phone)
        c.languageComponents = Locale.Language.Components(languageCode: Locale.LanguageCode(lang), script: nil, region: phone.region)
        c.region = phone.region
        // (the phone's calendar where its months are the Gregorian ones, "11 Dec 2569 BE" in Thailand: every month grid
        // here is laid out in Gregorian months, and a lunar calendar's names would head the wrong days)
        let same: Set<Calendar.Identifier> = [.gregorian, .buddhist, .japanese, .republicOfChina, .iso8601]
        c.calendar = same.contains(phone.calendar.identifier) ? phone.calendar.identifier : .gregorian
        return Locale(components: c)
    }()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [String: DateFormatter] = [:]
    nonisolated(unsafe) private static var spans: [String: DateIntervalFormatter] = [:]
    private static let utc = TimeZone(identifier: "UTC")!

    /// a formatter for a template ("dMMMyyyy", "EEEdMMM", "MMMyyyy", "LLLL"), made once. `utc` for a day kept as a day
    /// (a LocalDay or "2026-12-10", read at UTC midnight); the phone's own zone for a moment (a pin made, a stamp).
    static func f(_ template: String, utc inUTC: Bool = true) -> DateFormatter {
        lock.lock(); defer { lock.unlock() }
        let k = template + (inUTC ? "|utc" : "")
        if let x = made[k] { return x }
        let x = DateFormatter()
        x.locale = locale
        if inUTC { x.timeZone = utc }
        x.setLocalizedDateFormatFromTemplate(template)
        made[k] = x
        return x
    }

    /// a day with its year: "10 Dec 2026", "Dec 10, 2026"
    static func day(_ d: Date, utc inUTC: Bool = true) -> String { held(f("dMMMyyyy", utc: inUTC).string(from: d)) }
    /// "2026-12-10" as a day with its year; the text itself when it is no day
    static func day(_ key: String) -> String {
        guard let d = date(key) else { return key }
        return day(d)
    }
    /// a month and year: "Dec 2026"
    static func month(_ d: Date, utc inUTC: Bool = true) -> String { held(f("MMMyyyy", utc: inUTC).string(from: d)) }

    /// A RUN OF DAYS, as Apple's Calendar says one: "13 Oct", "13 – 20 Oct", "28 Oct – 3 Nov", "26 Dec 2026 – 3 Jan
    /// 2027"; the year left off when both days are in `omit` (a plan of this year). Each date is held together, so a
    /// line breaks only round the dash.
    static func range(_ a: Date, _ b: Date, omit: Int? = nil) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = utc
        let ya = cal.component(.year, from: a), yb = cal.component(.year, from: b)
        let template = ya == yb && ya == omit ? "dMMM" : "dMMMyyyy"
        if cal.isDate(a, inSameDayAs: b) { return held(f(template).string(from: a)) }
        lock.lock()
        let s: DateIntervalFormatter
        if let x = spans[template] { s = x } else {
            s = DateIntervalFormatter(); s.locale = locale; s.timeZone = utc; s.dateTemplate = template
            spans[template] = s
        }
        lock.unlock()
        return held(s.string(from: min(a, b), to: max(a, b)))
    }
    /// "2026-10-13" and "2026-10-20" as a run of days
    static func range(_ a: String, _ b: String, omit: Int? = nil) -> String? {
        guard let x = date(a), let y = date(b) else { return nil }
        return range(x, y, omit: omit)
    }
    /// a year, month and day as UTC midnight
    static func date(y: Int, m: Int, d: Int) -> Date? {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = utc
        return cal.date(from: DateComponents(year: y, month: m, day: d))
    }
    /// "2026-12-10" as UTC midnight
    static func date(_ key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1 ... 12).contains(p[1]), (1 ... 31).contains(p[2]) else { return nil }
        return date(y: p[0], m: p[1], d: p[2])
    }
    /// its plain spaces made unbreakable: "Dec 10, 2026" never splits; the thin spaces round a range's dash still can
    static func held(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "\u{00A0}") }
}
