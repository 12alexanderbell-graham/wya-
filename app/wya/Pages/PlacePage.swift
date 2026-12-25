import SwiftUI
import Vision
import simd
import MapKit
import Network

/// A PLACE'S PAGE (Part 16), first build: a country's page from the data server's country facts (D9 as it is on the
/// server: `country/<cc>.json`), any other place with what the app carries (16.2 "No page yet": the top, the marking
/// block, your record). It grows out of what opened it (A16.1: one rounded rectangle from the origin's frame to the
/// screen, its corners always rounded, nothing fading) under the head, and goes back into it by a drag down on its top.
/// WHETHER THE PHONE HAS A NETWORK now (a page that got no words while it had none says it could not load, 18 Dec)
@MainActor
@Observable
final class Online {
    static let shared = Online()
    private(set) var up = true
    @ObservationIgnored private let monitor = NWPathMonitor()
    private init() {
        monitor.pathUpdateHandler = { path in
            let ok = path.status == .satisfied
            Task { @MainActor in if Online.shared.up != ok { Online.shared.up = ok } }
        }
        monitor.start(queue: DispatchQueue(label: "wya.online"))
    }
}

@MainActor
@Observable
final class PlacePageState {
    static let shared = PlacePageState()
    struct Facts {
        var prose = ""
        var rows: [(String, String)] = []
        /// For you (16.4.9): the visa line for each of your nationalities first, then each government's advice
        var visa: [String] = []
        var advice: [(who: String, text: String, when: String)] = []
        /// What is in it (16.4.8): a country's regions (first level) and its cities, most peopled first
        var regions: [Inside] = []
        var cities: [Inside] = []
        /// Highlights (16.4.6): the country's World Heritage sites for now (the server's heritage list)
        var highlights: [Highlight] = []
        /// the cards' title: a country's World Heritage sites are its, a sight's neighbours
        var highlightsTitle = "Highlights"
        /// Activities (16.4.7): Wikivoyage's "see" and "do" listings, a town's sights first (a country's from all its cities
        /// in turn, a town's its own)
        var activities: [Activity] = []
        /// the page's photo (Wikimedia Commons), shown under the marking block
        var photo: String?
        /// the prose is a Wikivoyage article's opening (else Wikidata's description), for Sources
        var proseWikivoyage = false
        /// or English Wikipedia's opening, where no guide has a word on it
        var proseWikipedia = false
    }
    struct Activity: Hashable { let name: String; let line: String; var wd: String? = nil }
    /// A CARD'S NAME ON ITS OWN PLACE'S PAGE without that place after a comma ("Rector's Palace, Dubrovnik" on
    /// Dubrovnik's page reads "Rector's Palace"): kept whole when what is left is one word
    static func withoutPlace(_ name: String, _ place: String) -> String {
        guard let c = name.range(of: ", ", options: .backwards) else { return name }
        let tail = String(name[c.upperBound...]).townFolded, own = place.townFolded
        let base = own.components(separatedBy: " (").first ?? own
        let head = String(name[..<c.lowerBound])
        guard tail == own || tail == base, head.split(separator: " ").count >= 2 else { return name }
        return head
    }
    /// A CARD'S LINE WITHOUT WHERE THE PAGE ALREADY IS: a last ", <place>" or " in <place>" naming the page or its
    /// country is dropped, as long as something is left to say
    nonisolated static func lineHere(_ line: String, _ places: [String]) -> String {
        var l = line
        for _ in 0 ..< 2 {
            for p in places where !p.isEmpty {
                let cut = l.replacingOccurrences(of: #"(,| in( the)?) "# + NSRegularExpression.escapedPattern(for: p) + #"\.?$"#, with: "",
                                                 options: [.regularExpression, .caseInsensitive, .diacriticInsensitive])
                if cut != l, cut.count >= 3 { l = cut }
            }
        }
        return l
    }
    struct Highlight: Hashable {
        let id: String; let name: String; let line: String; let photo: String?
        /// a site of several countries (the Carpathians' beech forests are eighteen countries'): its picture may be another's
        var shared = false
    }
    /// the server's World Heritage list, read once
    static var heritage: [String: [String: Any]]?
    /// a World Heritage site's name: its record's, else (a record that has only its id,: 1,546 of 3,460) the World
    /// Heritage set's ("Caral"), else nil
    @MainActor static func heritageName(_ q: String) -> String? {
        if let n = heritage?[q]?["n"] as? String, n.range(of: #"^Q[0-9]+$"#, options: .regularExpression) == nil { return n }
        return CollectionStore.shared.collection("world-heritage")?.items.first { $0.id == q }?.name
    }
    struct Inside: Hashable { let key: PlaceKey; let name: String; let line: String; let code: String?; var at: SIMD2<Float>? = nil
        /// its own photo (a Commons file, as its page shows it), or ""
        var photo = ""
        /// a photo of where it is, shown when it has none of its own and no sight near (a city: its region's)
        var near = "" }
    /// ONE PAGE of the stack (16.2: a row or card on a page pushes its own page on top; closing it returns to this one)
    @MainActor
    @Observable
    final class OnePage: Identifiable {
        let key: PlaceKey
        let name: String
        /// one line of what it is; empty for a country
        var what: String
        /// the country it is in (its flag and colours)
        let country: String
        /// a region's ISO 3166-2 code (its facts on the server are keyed by it)
        let code: String?
        /// what it grew from (closing goes back into it); empty when nothing on screen opened it (a link, Siri): it then
        /// comes up whole from below the screen (it grew from a small square in the middle of the sea, 25 Dec)
        let origin: CGRect
        /// when it began to grow: its words come in only once the growing is over
        @ObservationIgnored var grewFrom = CACurrentMediaTime()
        var facts: Facts?
        /// everything it asks for has come (or given up): the page shows only then, so nothing arrives after it and
        /// moves what is already there
        var settled = false { didSet { if settled { offline = !Online.shared.up } } }
        /// the phone had no network when the page last settled (its Can't load row goes by this, not the live network)
        var offline = false
        /// (a thing's page waits ONCE for the towns' index and its neighbours' sights, then is made once: it was made,
        /// shown, and made again when they came, its text gone and back, Matterhorn, Niagara, Iguazu, critic 17 Dec)
        @ObservationIgnored var waitedTowns = false
        @ObservationIgnored var waitedLands = false
        /// its top (photo, words, facts) is there: the page may show while what is below the first screen comes
        var headReady = false
        /// a photo it came with (a highlight's), for a thing the data has no row for
        var photo: String?
        /// the card's photo it grew out of (a highlight's), drawn in the growing shape under the page: the page opens
        /// out of that photo and closes back into it, one shape all the way (the card's own photo waits hidden)
        var fromPhoto: URL?
        /// 0 at the origin to 1 full screen
        var p: CGFloat = 0
        var drag: CGFloat = 0
        /// on its way back into its origin (the stack is not "up" for the water once every page is)
        var closing = false
        /// a region that is the place itself, by its name with or without its level's word
        static func namesItself(_ region: String, _ name: String) -> Bool {
            func bare(_ s: String) -> String {
                var t = " " + s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) + " "
                for w in ["city of", "municipality of", "city", "municipality", "metropolitan", "special", "capital",
                          "prefecture", "province", "region", "district", "governorate", "county", "territory"] {
                    t = t.replacingOccurrences(of: " \(w) ", with: " ")
                }
                return t.trimmingCharacters(in: .whitespaces)
            }
            let b = bare(region)
            return !b.isEmpty && b == bare(name)
        }
        /// a line that names the place itself again ( under Tokyo) skips it:
        static func trim(_ what: String, _ name: String, country: String = "") -> String {
            for lead in ["Town in ", "City in "] where what.hasPrefix(lead) {
                var parts = what.dropFirst(lead.count).components(separatedBy: ", ")
                if Self.namesItself(parts[0], name) {
                    // ( under Tokyo: its region has its name; its country instead)
                    if parts.count > 1 { parts.removeFirst() }
                    else if let land = Locale(identifier: "en_GB").localizedString(forRegionCode: country.uppercased()) { parts = [land] }
                }
                // ( under Paris, 2.1 million: a place of 100,000 people and more is a city, as the menu's own word
                // for them; the towns' index says how many, once it is read)
                var word = lead
                if lead == "Town in ", (TownIndex.shared.townPeople()[country.lowercased() + "|"
                        + name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)] ?? 0) >= 100_000 { word = "City in " }
                return word + parts.joined(separator: ", ")
            }
            // (a thing's own line from its data starts lower case:)
            return what.prefix(1).uppercased() + what.dropFirst()
        }
        /// its line as shown: its heights in the phone's units, read each time it is drawn (made once at its start, a
        /// line set later, a mountain's own, stayed in metres on a US phone, critic 19 Dec)
        var shownWhat: String { Units.us ? Self.inFeet(what) : what }
        /// a line's heights in the phone's units: "4,478 m" under a grid in feet read in two systems on a US phone,
        /// critic 18 Dec (never m², never a word that starts with m)
        static func inFeet(_ s: String) -> String {
            guard let re = try? NSRegularExpression(pattern: #"(?<![\d.,])(\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?\s?m(?![\p{L}\d²³])(?:\s*\(\d[\d,.]*\s?ft\))?"#) else { return s }
            var out = s
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let whole = Range(m.range, in: s), let num = Range(m.range(at: 1), in: s),
                      let v = Double(s[num].replacingOccurrences(of: ",", with: "")) else { continue }
                out.replaceSubrange(whole, with: Units.height(m: v))
            }
            return out
        }
        init(key: PlaceKey, name: String, what: String, country: String, code: String?, origin: CGRect) {
            self.key = key; self.name = name; self.what = Self.trim(what, name, country: country); self.country = country.lowercased(); self.code = code
            self.origin = origin
        }
        /// once its growing is over (its working out runs on the main thread; run while it grew, the growing stood still
        /// and jumped)
        func grown() async {
            let left = grewFrom + 0.55 - CACurrentMediaTime()
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
        }
        func load() {
            if key.kind == .country { Task { await loadCountry(key.id.lowercased()); settled = true } }
            else if key.kind == .town { Task { await grown(); await loadTown(country, id: key.id); settled = true } }
            else if key.kind == .region { Task { await grown(); await loadRegion(country, code: code ?? ""); settled = true } }
            else if key.kind == .thing { loadThing() }
            else { settled = true }
        }
    }
    private(set) var pages: [OnePage] = []
    /// the page on top (the one you see)
    var top: OnePage? { pages.last }
    var key: PlaceKey? { top?.key }
    var name: String { top?.name ?? "" }
    var country: String { top?.country ?? "" }
    var facts: Facts? { top?.facts }
    /// how far the first page has grown (the plus rolls into Share with it, and stays Share while pages are pushed)
    var p: CGFloat { pages.first?.p ?? 0 }
    /// the test driver's scroll to the end, and its opening of Sources (checks)
    var toEnd = 0
    var sourcesTest = 0
    /// the page's own sheet asked for (Sources tapped, 16.6): the water rises to 50% with it
    var sheetAsked = 0
    /// the test driver's way into Report a mistake (a reason picked, then Send)
    var reportTest = ""
    var sendTest = 0
    /// a reason the page's sheet opens on, at Report a mistake (a hold menu's Report a wrong place)
    var reportAsked: String?
    var isOpen: Bool { !pages.isEmpty }
    /// countries' pages worked out this launch, with the passports they were worked out for
    static var kept: [String: (String, Facts)] = [:]
    /// the map rested by a page standing over it whole (woken as the last page starts going)
    @ObservationIgnored var restedMap = false
    /// where closing the last page takes you back to (a list's place: its list, the page having shrunk into the row's
    /// spot); not when something else closes the pages (another tab, the Map tab again, a search pick)
    var back: (() -> Void)?
    /// ONE SEARCH PER SCREEN: the head's field, open over a page, narrows the page's long lists (Activities, what is in
    /// it) to what it holds; empty when search is shut
    var filter = ""
    /// a name as the page's search compares it (no case, no accents)
    nonisolated static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    /// a page that stays: false from the moment the last one starts closing (its close animation still running)
    var standing: Bool { pages.contains { !$0.closing } }

    /// the first page, grown from what opened it on the map, the card or the list (A16.1)
    func open(_ key: PlaceKey, name: String, what: String = "", country: String, code: String? = nil, from origin: CGRect) {
        if !pages.isEmpty, pages.allSatisfy(\.closing) { pages.removeAll() }
        guard pages.isEmpty else { return }
        back = nil
        push(key, name: name, what: what, country: country, code: code, from: origin)
    }
    /// REPORT A WRONG PLACE (11.5's town or thing menu): the page opens as from Open its page, then its sheet rises at
    /// Report a mistake with Wrong place picked (16.6)
    func openReporting(_ key: PlaceKey, name: String, what: String = "", country: String, from origin: CGRect) {
        guard pages.isEmpty else { return }
        open(key, name: name, what: what, country: country, from: origin)
        reportAsked = "Wrong place"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.sheetAsked += 1 }
    }
    /// a page pushed on top of the one up, grown from the row or card tapped on it (16.7:)
    func push(_ key: PlaceKey, name: String, what: String = "", country: String, code: String? = nil, from origin: CGRect,
              photo: String? = nil, fromPhoto: URL? = nil) {
        guard key != self.key else { return }
        let page = OnePage(key: key, name: name, what: what, country: country, code: code, origin: origin)
        page.photo = photo
        page.fromPhoto = fromPhoto
        pages.append(page)
        Feel.tap()
        // (the growing starts from the page's own view once it has been drawn at its origin: started from here, the main
        // queue's next turn could come before SwiftUI's first drawing, and the page was drawn full at once, filmed 11 Dec)
        page.load()
    }
    /// the page on top goes back into what it grew from; the one under it is there as it was
    func close() {
        // the top page still standing (a quick second back closes the page under the one already going; it used to
        // land on the closing one and do nothing)
        guard let page = pages.last(where: { $0.p > 0.5 || $0.drag > 0 }) else { return }
        page.closing = true
        if restedMap, !standing { restedMap = false; MapLayer.rest(false) }
        withAnimation(Motion.reduce ? Motion.tight : .spring(response: 0.42, dampingFraction: 1)) { page.p = 0; page.drag = 0 } completion: { [weak self] in
            guard let self, page.p < 0.01 else { return }
            self.pages.removeAll { $0 === page }
        }
        // (the way back once the page is all but in the row's spot, the spring's length: at the spring's end it stood a
        // faint empty band over the map for a quarter of a second first)
        if pages.allSatisfy(\.closing), let back {
            self.back = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
                guard let self, !self.standing else { return }
                back()
            }
        }
    }
    /// every page closed at once (a search result picked, the tab left)
    func closeAll() {
        back = nil
        guard let first = pages.first else { return }
        pages = [first]
        close()
    }
    /// every page closed, back once they have gone (a link opening a page over one already up: `open` refuses while
    /// any is up, so the old page closed and the new one never came)
    func closeAllAndWait() async {
        closeAll()
        for _ in 0 ..< 20 where isOpen { try? await Task.sleep(for: .milliseconds(50)) }
    }
}

extension PlacePageState.OnePage {
    /// A THING'S PAGE (16.2 for things, D5 as it is): its photo, its own line as the prose, its kind and where it is
    fileprivate func loadThing() {
        guard let (cc, t) = ThingStore.shared.thing(key.id) ?? (ThingStore.shared.things(country.lowercased()) != nil ? setThing() : nil) else {
            // its country's things not read yet: once they are, or (a World Heritage site the data keeps as a whole) its
            // photo and kind from what opened it
            if ThingStore.shared.things(country.lowercased()) == nil {
                ThingStore.shared.load(country.lowercased())
                Task { @MainActor in
                    for _ in 0 ..< 100 where ThingStore.shared.things(country.lowercased()) == nil && ThingStore.shared.busy(country.lowercased()) { try? await Task.sleep(for: .milliseconds(100)) }
                    if ThingStore.shared.thing(key.id) != nil || (ThingStore.shared.things(country.lowercased()) != nil && setThing() != nil) { loadThing(); return }
                    seedOnly()
                }
            } else { seedOnly() }
            return
        }
        if what.isEmpty, t.line.isEmpty, let l = setLine() { what = l }
        var out = PlacePageState.Facts()
        if !t.photo.isEmpty { out.photo = PlacePageState.photo(t.photo) }
        if out.photo == nil {
            out.photo = CollectionStore.shared.all.lazy.compactMap { c in c.items.first { $0.key == self.key }?.photo }
                .compactMap { PlacePageState.photo($0) }.first
        }
        // (its own line is already under its name; no prose repeating it) (a set that says what it is names it: Lake
        // Baikal read)
        let kind = setKind() ?? t.kindName
        let vague = ["water", "nature"].contains(kind)
        // (a page with no line under its name says what it is there, in words; the Kind row then goes, the line
        // saying it)
        if what.isEmpty, let noun = ["stay": "Place to stay", "station": "Station", "route": "Route", "event": "Event",
                                     "mountain": "Mountain"][kind] { what = noun }
        // (nor where its line or its name says it in other words)
        let said = ["mountain": #"\b(volcano|peak|mount|mt|hill|summit|massif|ridge|stratovolcano)\b"#,
                    "station": #"\b(airport|aerodrome|railway|train|bus|metro|subway|tram|ferry|port|terminal|heliport)\b"#,
                    "stay": #"\b(hotel|hostel|hut|refuge|resort|lodge|inn|campsite|camping|guesthouse|motel)\b"#][kind]
            .map { (what + " " + name).range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } ?? false
        if !["spot", "other", "area", "landmark"].contains(kind), !vague, !said, !what.lowercased().contains(kind) {
            out.rows.append(("Kind", kind.prefix(1).uppercased() + kind.dropFirst()))
        }
        out.rows += setFacts()
        let ll = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
        // where it is in words (the nearest town and its country), the numbers only when no town is near; the towns'
        // index read first if it is not yet (it is read once, in the background)
        if !TownIndex.shared.ready, !waitedTowns {
            TownIndex.shared.load()
            Task { @MainActor in
                for _ in 0 ..< 150 where !TownIndex.shared.ready && TownIndex.shared.loading { try? await Task.sleep(for: .milliseconds(100)) }
                self.waitedTowns = true
                if self.key.kind == .thing { self.loadThing() } else { self.settled = true }
            }
            return
        }
        let land = PlacePageState.countryName(cc)
        var own = Set(CollectionStore.shared.all.compactMap { c in c.items.first { $0.key == key } }.flatMap { $0.ccs.map { $0.lowercased() } })
        if !cc.isEmpty { own.insert(cc.lowercased()) }
        var whereTown = TownIndex.shared.place(lat: ll.lat, lon: ll.lon, km: 40)
        if let n = whereTown, !own.isEmpty, !own.contains(n.file.lowercased()) {
            let k = cos(ll.lat * .pi / 180)
            let mine = TownIndex.shared.nearest(lat: ll.lat, lon: ll.lon, count: 12).first { (h: TownIndex.Hit) -> Bool in
                let dy: Double = (h.lat - ll.lat) * 111.2
                let dx: Double = (h.lon - ll.lon) * 111.2 * k
                return own.contains(h.file.lowercased()) && dx * dx + dy * dy <= 1600
            }
            whereTown = mine ?? n
        }
        // (a sight out of town by the town it is known by: a much bigger one, three times the people, within twice the
        // nearest's distance)
        if let n = whereTown {
            let k = cos(ll.lat * .pi / 180)
            func d2(_ h: TownIndex.Hit) -> Double {
                let dy = (h.lat - ll.lat) * 111.2, dx = (h.lon - ll.lon) * 111.2 * k
                return dx * dx + dy * dy
            }
            let dn = d2(n)
            // (only past a small town: Gatineau, a city of its own, kept the Canadian Museum of History from Ottawa)
            if dn >= 4, n.people < 50_000, let bigger = TownIndex.shared.nearest(lat: ll.lat, lon: ll.lon, count: 12).filter({ h in
                h.people >= max(1000, n.people * 3) && d2(h) <= min(dn * 4, 400) && (own.isEmpty || own.contains(h.file.lowercased()))
            }).max(by: { $0.people < $1.people }) { whereTown = bigger }
        }
        // (a near town its own line names comes before the nearest one, so the page never names two towns)
        do {
            let k = cos(ll.lat * .pi / 180)
            // (among the forty nearest: Ottawa's districts filled the twelve nearest the Canadian Museum of History, whose
            // line says Gatineau)
            // (the line's town before one of its own name: a district named for the sight is not its town)
            let towns = TownIndex.shared.nearest(lat: ll.lat, lon: ll.lon, count: 40).filter { (h: TownIndex.Hit) -> Bool in
                let dy: Double = (h.lat - ll.lat) * 111.2, dx: Double = (h.lon - ll.lon) * 111.2 * k
                return dx * dx + dy * dy <= 1600 && h.name.count >= 4 && (own.isEmpty || own.contains(h.file.lowercased()))
            }
            func says(_ text: String, _ h: TownIndex.Hit) -> Bool {
                text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: h.name) + "\\b", options: [.regularExpression, .caseInsensitive]) != nil
            }
            if let named = towns.first(where: { says(what, $0) }) ?? towns.first(where: { says(self.name, $0) }) { whereTown = named }
        }
        if let town = whereTown {
            let land = PlacePageState.countryName(town.file)
            // (and an island or a lake by its region whatever its size, 26 Nov: Corfu had named Kompitsion, a
            // village on it, and Hvar "Jelsa")
            let big = setArea() >= 100 || town.name.townFolded == self.name.townFolded || ["island", "lake"].contains(kind.lowercased())
            // (the town's first-level division as its record names it, its first name where it gives two,)
            let region = town.region.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let name = big ? (region.isEmpty || self.name.townFolded.contains(region.townFolded) ? "" : region) : town.name
            // (a big place of several countries says them: Lake Geneva,)
            let several = big && own.count > 1
            if several {
                let names: [String] = own.sorted().prefix(3).map { PlacePageState.countryName($0) }.filter { !$0.isEmpty }
                if !names.isEmpty { out.rows.append(("Where", names.joined(separator: ", "))) }
            } else if name.isEmpty {
                if !land.isEmpty { out.rows.append(("Where", land)) }
            } else if !what.localizedCaseInsensitiveContains(name) {
                out.rows.append(("Where", land.isEmpty || land == name ? name : name + ", " + land))
            }
        } else {
            let names: [String] = own.sorted().prefix(3).map { PlacePageState.countryName($0) }.filter { !$0.isEmpty }
            let lands: String = land.isEmpty ? names.joined(separator: ", ") : land
            if !lands.isEmpty { out.rows.append(("Where", lands)) }
        }
        if setArea() >= 20_000, own.count < 2 { out.rows.removeAll { $0.0 == "Where" } }
        // (no Where that the line under its name says whole: over)
        out.rows.removeAll { r in
            r.0 == "Where" && r.1.split(separator: ",").allSatisfy { what.localizedCaseInsensitiveContains($0.trimmingCharacters(in: .whitespaces)) }
        }
        out.rows = out.rows.map { r in
            guard r.0 == "Where" else { return r }
            let parts = r.1.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            // (whole words only: a short part is not found inside another word)
            let left = parts.filter { what.range(of: "\\b" + NSRegularExpression.escapedPattern(for: $0) + "\\b",
                                                 options: [.regularExpression, .caseInsensitive]) == nil }
            return left.isEmpty || left.count == parts.count ? r : (r.0, left.joined(separator: ", "))
        }
        // NEARBY: the best known sights with a photo within 2 km, as cards like a country's highlights, each how far
        // it is
        let size = Double(setArea())
        // (a mountain's 25 km round its summit, 26 Nov: Mount Fuji's had none at 10, its lakes and the Chureito pagoda
        // 15 to 25 km off)
        // (a sight's 3 km, so a famous neighbour just past 2 km is not missed)
        let reach = size > 0 ? min(90, max(2, size.squareRoot() / 2)) : kind == "mountain" ? 25 : 3
        var lands = [cc.lowercased()]
        for c in CollectionStore.shared.all { if let i = c.items.first(where: { $0.key == key }) { lands += i.ccs } }
        if let f = TownIndex.shared.nearest(lat: ll.lat, lon: ll.lon, km: max(40, reach))?.file { lands.append(f.lowercased()) }
        lands = lands.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        let unread = lands.filter { ThingStore.shared.things($0) == nil }
        if !unread.isEmpty, !waitedLands {
            for u in unread { ThingStore.shared.load(u) }
            let id = key.id
            Task { @MainActor in
                for _ in 0 ..< 60 where unread.contains(where: { ThingStore.shared.things($0) == nil && ThingStore.shared.busy($0) }) { try? await Task.sleep(for: .milliseconds(100)) }
                self.waitedLands = true
                if self.key.id == id { self.loadThing() }
            }
            return
        }
        let mine = SIMD2(ll.lat, ll.lon)
        var ownPhotos = Set<String>()
        if let a = PlacePageState.photo(t.photo) { ownPhotos.insert(a) }
        if let b = out.photo { ownPhotos.insert(b) }
        // (the distance first and the photo's check only for what is near: every sight in the country went through the
        // photo's check, thousands for Britain, and Big Ben's page held the screen still as it opened, 26 Nov)
        // (the wider look, below: a lake's, a bay's or wild land's 25 km, anything else's 15)
        let wide: Double = ["water", "nature", "mountain"].contains(t.kindName) ? 25 : 15
        let candidates = lands.flatMap { ThingStore.shared.things($0) ?? [] }.compactMap { o -> (ThingStore.Thing, Double)? in
            guard o.id != t.id, !o.photo.isEmpty, !["station", "stay", "route", "event"].contains(o.kindName), !o.isWaterAround else { return nil }
            let p = EqualEarth.unproject(SIMD2(Double(o.at.x), Double(o.at.y)))
            let dy = (p.lat - mine.x) * 111.2, dx = (p.lon - mine.y) * 111.2 * cos(mine.x * .pi / 180)
            let km = (dx * dx + dy * dy).squareRoot()
            guard km <= max(reach, wide), let ph = PlacePageState.photo(o.photo), !ownPhotos.contains(ph) else { return nil }
            // (nor the town it stands in, nor the ground it stands on: "Prague" for Charles Bridge, Corcovado for
            // Christ the Redeemer)
            guard o.kindName != "city", !o.isTownItself, !(["mountain", "nature"].contains(o.kindName) && km <= 0.3) else { return nil }
            return (o, km)
        }
        // (with nothing within its reach, what is within 15 km: a lake out in the mountains had no Nearby at all; and
        // so far only what one would go for, not a ground, a school or a place to eat)
        // (and with under three within its reach, those after them)
        let inReach = candidates.filter { $0.1 <= reach }
        let further = candidates.filter { o, km in
            km > reach && !PlacePageState.isVenue(o.name, o.line) && !PlacePageState.isStudy(o.name) && !PlacePageState.isEatery(o.line)
        }
        let near = (inReach.count >= 3 ? inReach : inReach + further)
        // (as well known, a sports ground after the sights, then the nearest, as the other cards)
        .sorted { a, b in
            let sa = PlacePageState.isStudy(a.0.name), sb = PlacePageState.isStudy(b.0.name)
            let va = PlacePageState.isVenue(a.0.name, a.0.line) || PlacePageState.isEatery(a.0.line),
                vb = PlacePageState.isVenue(b.0.name, b.0.line) || PlacePageState.isEatery(b.0.line)
            return sa != sb ? !sa : va != vb ? !va : a.0.fame != b.0.fame ? a.0.fame > b.0.fame : a.1 < b.1
        }
        // (a lesser thing within 300 m of a better known card is most often a part of it)
        .reduce(into: [(ThingStore.Thing, Double)]()) { kept, e in
            let p = EqualEarth.unproject(SIMD2(Double(e.0.at.x), Double(e.0.at.y)))
            let part = kept.contains { k in
                // (and a mountain under a sight as well known as it: Sugarloaf's had Corcovado right after Christ
                // the Redeemer, the statue on it)
                guard k.0.fame > e.0.fame || ["mountain", "nature"].contains(e.0.kindName) else { return false }
                let q = EqualEarth.unproject(SIMD2(Double(k.0.at.x), Double(k.0.at.y)))
                let dy = (q.lat - p.lat) * 111.2, dx = (q.lon - p.lon) * 111.2 * cos(p.lat * .pi / 180)
                return dx * dx + dy * dy <= 0.09
            }
            if !part { kept.append(e) }
        }
        .prefix(6)
        if !near.isEmpty {
            out.highlights = near.map { o, km in
                // (in the phone's own units, Units)
                let d = Units.distance(km: km) + " away"
                return PlacePageState.Highlight(id: o.id, name: PlacePageState.withoutPlace(o.name, t.name), line: d, photo: PlacePageState.photo(o.photo))
            }
            out.highlightsTitle = "Nearby"
        }
        facts = out
        // ITS TEXT: the guide's own listing of it, where a Wikivoyage guide lists it (by its Wikidata id, else its
        // name), so a castle's page says what the castle is
        let id = key.id, name = self.name, wd = t.id
        let landsNow = lands
        let isTown = t.kindName == "city"
        // (its Wikidata facts asked for at once, beside its words, not after them: the page waits for both)
        // (nor a park or reserve filed under another kind)
        let built = !["nature", "water", "mountain", "area"].contains(t.kindName)
            && (t.name + " " + t.line).range(of: #"\b(national park|nature park|natural park|nature reserve|game reserve|reserve|sanctuary|protected area|conservation area|geopark|biosphere)\b"#,
                                             options: [.regularExpression, .caseInsensitive]) == nil
        // (a building no taller than the tallest church, 161 m: Wikidata gives Agra Fort a height of 214 m)
        let low = (t.name + " " + t.line).range(of: #"\b(fort|fortress|castle|palace|church|cathedral|basilica|chapel|mosque|temple|monastery|abbey|tomb|mausoleum|museum|synagogue|shrine|house|villa|manor|citadel|kasbah)\b"#,
                                                  options: [.regularExpression, .caseInsensitive]) != nil
            && (t.name + " " + t.line).range(of: #"\b(tower|minaret|skyscraper|spire|statue|dam|bridge|mast)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
        // (a museum's, library's or zoo's year is the founding of the institution, not of its building)
        // (by its name, or by what its line says it is, the words before " in ": "Art and archeology museum in Paris";
        // not a museum among other things, Hagia Sophia's "Mosque, museum, and former church")
        let bodyWord = #"\b(museum|museo|musée|museu|gallery|galleria|library|archives?|university|college|zoo|aquarium|botanical gardens?|institute|academy)\b"#
        let what = t.line.components(separatedBy: " in ").first ?? t.line
        let body = t.name.range(of: bodyWord, options: [.regularExpression, .caseInsensitive]) != nil
            || what.range(of: bodyWord + #"\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
        let moreFacts = Task { await PlacePageState.wikidataFacts(wd, landmark: built, low: low, founded: body) }
        let began = CFAbsoluteTimeGetCurrent()
        Task { @MainActor in
            var d = await PlacePageState.listingText(cc, wd: wd, name: name)
            var fromWikipedia = false
            // (a listing that opens on a notice, tickets or hours or "closed", 25 Nov: Big Ben's page began "Strictly
            // limited numbers of tickets are available"): Wikipedia's opening first, which says what it is; else the
            // listing with its notice moved to the end
            // (and one that opens on the way there from its guide's town, 25 Nov: Lake Baikal's "lies about an hour
            // away by train", from Irkutsk's guide; an airport's "About five minutes away by car")
            // (and a price list, Wikipedia's opening before it where there is one)
            // (and one that opens on a pronoun with nothing named before it)
            if let x = d, PlacePageState.leadsWithNotice(x) || PlacePageState.leadsFromElsewhere(x) || PlacePageState.leadsAsTip(x)
                || PlacePageState.isPriceList(x) || PlacePageState.leadsWithCost(x) || PlacePageState.leadsWithoutSubject(x) {
                if let w = await PlacePageState.wikipediaIntro(wd: wd, name: name, lat: ll.lat, lon: ll.lon) { d = w; fromWikipedia = true }
                else if PlacePageState.leadsWithNotice(x) { d = PlacePageState.noticeLast(x, name: name) }
                // (no article: the listing without its prices; what is left too little to say anything, nothing)
                else if PlacePageState.isPriceList(x) || PlacePageState.leadsWithCost(x) { d = PlacePageState.withoutPrices(x) }
            }
            if d == nil {
                // (and by its name without and the like: the Grand Canyon's article is)
                let bare = name.replacingOccurrences(of: " (National Park|National Monument|National Historical Park|Nature Reserve|Biosphere Reserve)$", with: "", options: .regularExpression)
                let others = bare == name ? [] : [bare.townFolded, ("Mount " + bare).townFolded]
                d = await PlacePageState.guideIntro(cc, name: name, lat: ll.lat, lon: ll.lon, within: 30, others: others)
                // (an article of exactly its name further off, where the thing is that big: the Great Barrier Reef's,
                // 2,300 km long, is 436 km from its point)
                if d == nil { d = await PlacePageState.guideIntro(cc, name: name, lat: ll.lat, lon: ll.lon, within: 500) }
                // (and in the other countries its sets give it: the Dead Sea, filed under Israel, has its article in
                // Jordan's guide,,)
                for other in landsNow where d == nil && other != cc.lowercased() {
                    d = await PlacePageState.guideIntro(other, name: name, lat: ll.lat, lon: ll.lon, within: 30, others: others)
                }
            }
            if d == nil {
                let me = name.townFolded, k = cos(ll.lat * .pi / 180)
                func close(_ la: Double, _ lo: Double) -> Bool {
                    let dy = (la - ll.lat) * 111.2, dx = (lo - ll.lon) * 111.2 * k
                    return dx * dx + dy * dy <= 900
                }
                let inside = (ThingStore.shared.things(cc.lowercased()) ?? []).filter { o in
                    let n = o.name.townFolded
                    guard o.id != wd, n.count >= 5, n != me, me.contains(n) else { return false }
                    let p = EqualEarth.unproject(SIMD2(Double(o.at.x), Double(o.at.y)))
                    return close(p.lat, p.lon)
                }.sorted { $0.fame > $1.fame }
                for o in inside.prefix(3) where d == nil {
                    d = await PlacePageState.listingText(cc, wd: o.id, name: o.name)
                }
                if d == nil {
                    let words = name.split(whereSeparator: { !$0.isLetter && $0 != "-" && $0 != "'" }).map(String.init)
                    for w in words where d == nil && w.count >= 4 && w.first?.isUppercase == true {
                        if let t = TownIndex.shared.hits(w, open: cc.lowercased(), limit: 3).first(where: { $0.name.townFolded == w.townFolded && $0.file.lowercased() == cc.lowercased() && close($0.lat, $0.lon) }) {
                            d = await PlacePageState.guideIntro(cc, name: t.name, lat: t.lat, lon: t.lon)
                        }
                    }
                }
            }
            // (Wikipedia's opening on the thing itself before a guide article on the area round it)
            if d == nil, let w = await PlacePageState.wikipediaIntro(wd: wd, name: name, lat: ll.lat, lon: ll.lon) { d = w; fromWikipedia = true }
            // (or the article that lists it, where that article is named for it: Angkor Wat is listed, without words,
            // in)
            if d == nil, let art = await PlacePageState.listingArticle(cc, wd: wd),
               art.townFolded.split(separator: " ").contains(where: { w in w.count >= 4 && name.townFolded.split(separator: " ").contains(w) }) {
                d = await PlacePageState.guideIntro(cc, name: art, lat: ll.lat, lon: ll.lon, within: 30)
            }
            if d == nil, let w = await PlacePageState.wikipediaIntro(wd: wd, name: name, lat: ll.lat, lon: ll.lon) { d = w; fromWikipedia = true }
            // (a line too short to say what it is, Wikipedia's opening where that says more: Niagara Falls' page read
            // only that its town is in the Niagara Frontier region, from the town's guide, 26 Nov walk)
            // (a guide's article of its name that is a town's: Wikipedia's opening on the thing itself)
            if let x = d, !fromWikipedia, !isTown, PlacePageState.saysTown(x),
               let w = await PlacePageState.wikipediaIntro(wd: wd, name: name, lat: ll.lat, lon: ll.lon) { d = w; fromWikipedia = true }
            if let x = d, x.count < 100, !fromWikipedia,
               let w = await PlacePageState.wikipediaIntro(wd: wd, name: name, lat: ll.lat, lon: ll.lon), w.count > x.count { d = w; fromWikipedia = true }
            if let d, self.key.id == id, self.facts?.prose.isEmpty == true {
                self.facts?.prose = PlacePageState.unrepeated(PlacePageState.whole(PlacePageState.cut(PlacePageState.plain(d, name: name), 620)),
                                                              line: self.what, name: name)
                self.facts?.proseWikivoyage = !fromWikipedia
                self.facts?.proseWikipedia = fromWikipedia
                // (an area the text gives already is not given again beside it in another figure, 2 Dec: Lake Victoria
                // read 59,947 km² in its opening and 67,332 km² under Area, from the lakes set's own record)
                if let p = self.facts?.prose, p.range(of: #"\d[\d,.]*\s*(km2|km²|square kilomet)"#, options: .regularExpression) != nil {
                    self.facts?.rows.removeAll { $0.0 == "Area" }
                }
            }
            // (no photo of its own fit to show: its Wikipedia article's, 26 Nov: Socotra's only picture was a view from
            // space, so its page had none)
            if self.key.id == id, self.facts?.photo == nil,
               let ph = await PlacePageState.wikipediaPhoto(wd: wd, name: name, lat: ll.lat, lon: ll.lon), self.key.id == id {
                self.facts?.photo = ph
            }
            // ITS OWN FACTS (26 Nov walk: the Eiffel Tower's page had no facts at all, a country's and a town's have a
            // grid): Wikidata's height, year built, architect and visitors a year, the ones it has, none it already shows
            if self.key.id == id, let more = await moreFacts.value, self.key.id == id {
                let have = Set((self.facts?.rows ?? []).map(\.0))
                self.facts?.rows += more.filter { !have.contains($0.0) }
            }
            #if DEBUG
            NSLog("wya thing words and facts %@ in %.2f s", name, CFAbsoluteTimeGetCurrent() - began)
            #endif
            // (its town still to come: the page waits for that answer too)
            if TownIndex.shared.ready { self.settled = true }
        }
    }
    /// what a Places set knows of it and its own record does not: a peak's height, a park's, lake's or island's area
    /// a set's place's line from its sets, or nil
    private func setLine() -> String? {
        let words = ["world-heritage": "World Heritage site", "peaks": "Mountain", "ranges": "Mountain range",
                     "famouslakes": "Lake", "lakes": "Lake", "famousislands": "Island", "islands": "Island",
                     "parks": "Protected area", "seas": "Sea", "landmarks": "Landmark"]
        var word: String?, ccs: [String] = []
        for c in CollectionStore.shared.all {
            guard let i = c.items.first(where: { $0.key == key }) else { continue }
            if ccs.isEmpty { ccs = i.ccs.isEmpty ? [i.cc] : i.ccs }
            if word == nil || c.id == "world-heritage" { word = words[c.id] ?? word }
        }
        guard let word else { return nil }
        let names = ccs.prefix(3).map { PlacePageState.countryName($0) }.filter { !$0.isEmpty }
        let lands = names.count <= 1 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return lands.isEmpty ? word : word + " in " + lands
    }
    /// a set's place as a thing (its kind by its set, no line of its own), or nil
    private func setThing() -> (cc: String, thing: ThingStore.Thing)? {
        guard key.kind == .thing else { return nil }
        let its = CollectionStore.shared.all.compactMap { c in c.items.first { $0.key == key } }
        guard let i = its.first else { return nil }
        let k = ThingStore.kinds.firstIndex(of: setKind() == "lake" ? "water" : setKind() == "island" ? "nature" : setKind() ?? "landmark") ?? 2
        let cc = i.cc.isEmpty ? country.lowercased() : i.cc
        return (cc, ThingStore.Thing(id: i.id, name: i.name, kind: k, at: i.at, fame: min(3, i.fame), line: "", photo: its.lazy.map(\.photo).first { !$0.isEmpty } ?? ""))
    }
    private func setKind() -> String? {
        let named = ["peaks": "mountain", "ranges": "mountain range", "famouslakes": "lake", "lakes": "lake",
                     "famousislands": "island", "islands": "island"]
        for c in CollectionStore.shared.all {
            guard let k = named[c.id], c.items.contains(where: { $0.key == key }) else { continue }
            return k
        }
        return nil
    }
    private func setArea() -> Int {
        CollectionStore.shared.all.compactMap { c in c.items.first { $0.key == key }?.area }.max() ?? 0
    }
    private func setFacts() -> [(String, String)] {
        // (every set it is in: Lake Baikal's World Heritage record has no area, its lakes record has)
        let its = CollectionStore.shared.all.compactMap { c in c.items.first { $0.key == key } }
        let height = its.map(\.height).max() ?? 0, area = its.map(\.area).max() ?? 0
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Dates.locale
        var rows: [(String, String)] = []
        // (not what the line under its name says already: over)
        // (in the phone's own units, Units)
        if height > 0, !what.contains(Units.height(m: Double(height))) { rows.append(("Height", Units.height(m: Double(height)))) }
        if area > 0, let n = f.string(from: area as NSNumber), !what.contains(n) { rows.append(("Area", Units.area(wholeKm2: Double(area)))) }
        return rows
    }
    private func seedOnly() {
        var out = PlacePageState.Facts()
        out.photo = photo.flatMap { PlacePageState.photo($0) }
        out.rows = setFacts()
        facts = out
        settled = true
    }
    /// A CITY WITH NO PHOTO OF ITS OWN SHOWS THE ONE ITS PAGE OPENS ON (3 Dec walk: Portugal's Lisbon row was an
    /// office block, the nearest sight's photo, and its page opened on the city over the river, its Wikipedia
    /// article's; 228 of the countries' first five cities have only a montage, a map or a drawing): the article's
    /// photo, asked as its page asks it (same name, point and region, so the same kept answer), for the rows shown and
    /// the next ten, after the page is shown; a city whose article has none keeps its nearest sight's
    typealias CityAsk = (n: String, lat: Double, lon: Double, r: String)
    fileprivate func lookCityPhotos(_ cc: String, ask: [PlaceKey: CityAsk]) async {
        let page = key
        guard let cities = facts?.cities else { return }
        // (and one whose own photo is a montage of small photos, as its page leaves it: Montage)
        let first = Array(cities.prefix(PlacePageState.rowsFirst + 10))
        var montage = Set<PlaceKey>()
        await withTaskGroup(of: (PlaceKey, Bool).self) { g in
            for c in first where !c.photo.isEmpty { g.addTask { @MainActor in (c.key, await Montage.isMontage(c.photo)) } }
            for await (k, m) in g where m { montage.insert(k) }
        }
        let asked = first.filter { $0.photo.isEmpty || montage.contains($0.key) }.compactMap { c in ask[c.key].map { (c.key, $0) } }
        guard !asked.isEmpty else { return }
        let country = PlacePageState.countryName(cc)
        var found: [PlaceKey: String] = [:]
        await withTaskGroup(of: (PlaceKey, String?).self) { g in
            for (k, a) in asked {
                g.addTask { @MainActor in
                    let f = await PlacePageState.wikipediaPhoto(wd: nil, name: a.n, lat: a.lat, lon: a.lon, within: [a.r, country])
                    if let f, await Montage.isMontage(f) { return (k, nil) }
                    return (k, f)
                }
            }
            for await (k, f) in g { if let f { found[k] = f } }
        }
        guard key == page, !found.isEmpty || !montage.isEmpty, let now = facts?.cities else { return }
        facts?.cities = now.map { c in
            guard c.photo.isEmpty || montage.contains(c.key) else { return c }
            // (a montage with no other photo: none, so the row takes its nearest sight's, as its page opens on)
            var c2 = c; c2.photo = found[c.key] ?? ""; return c2
        }
    }
    fileprivate func loadCountry(_ cc: String) async {
        // (the things' index: the checked spelling of an activity's name, F147)
        ThingIndex.shared.load()
        let nats0 = (UserDefaults.standard.stringArray(forKey: MapController.nationalitiesKey) ?? []).filter { $0 != cc }
        let paths = ["country/\(cc).json", "regions/\(cc).json", "cities/\(cc).json", "heritage.json",
                     ThingStore.file(cc), "native/activities/\(cc).json"] + nats0.map { "country/\($0).json" }
        await withTaskGroup(of: Void.self) { g in
            for p in paths { g.addTask { _ = await Servers.data.file(p) } }
        }
        // (the working out below runs on the main thread: begun while the page was still growing, the growing stood
        // still and jumped to full size; the files come in while it grows)
        await grown()
        // (a country opened before, with the same passports: its page as it was, at once; working it out again took
        // over half a second every time)
        let natsKey = nats0.joined(separator: ",")
        if let k = PlacePageState.kept[cc], k.0 == natsKey { facts = k.1; settled = true; return }
        var got: Data?
        for attempt in 0 ..< 3 {
            let answer = await Servers.data.file("country/\(cc).json")
            if case .ok(let d) = answer, (try? JSONSerialization.jsonObject(with: d)) != nil { got = d; break }
            NSLog("wya page %@: no data on try %d", cc, attempt + 1)
            if case .ok = answer { DevDataClient.forget("country/\(cc).json") }
            try? await Task.sleep(for: .milliseconds(700))
        }
        guard let d = got, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], key.id.lowercased() == cc else { return }
        let f = j["facts"] as? [String: Any] ?? [:]
        var out = PlacePageState.Facts()
        if let g = j["guide"] as? [String: Any], let intro = g["intro"] as? String { out.prose = PlacePageState.cut(PlacePageState.plain(intro, name: name), 620); out.proseWikivoyage = true }
        else if let desc = f["desc"] as? String { out.prose = desc.prefix(1).uppercased() + desc.dropFirst() + "." }
        // its photo (Wikidata's image of the country), at the top as every page's
        out.photo = PlacePageState.photo(f["image"])
        func s(_ k: String) -> String? {
            switch f[k] {
            case let v as String: return v
            // (each once: Germany's capital came as, the city and the state)
            case let v as [String]: var seen = Set<String>(); return v.filter { seen.insert($0).inserted }.prefix(3).joined(separator: ", ")
            case let v as NSNumber: return v.stringValue
            default: return nil
            }
        }
        let capitals = ["gb-eng": "London", "gb-sct": "Edinburgh", "gb-wls": "Cardiff", "gb-nir": "Belfast", "ag": "St. John's",
                        "bq": "Kralendijk", "sj": "Longyearbyen"]
        if let v = capitals[cc] ?? s("capital") { out.rows.append(("Capital", v)) }
        let wbPeople = ((j["worldbank"] as? [String: Any])?["population"] as? [Any])?.first as? NSNumber
        if let v = wbPeople ?? (f["population"] as? NSNumber) { out.rows.append(("People", PlacePageState.big(v.doubleValue))) }
        if let v = PlacePageState.area(f["area"], cc: cc) { out.rows.append(("Area", v)) }
        if let z = PlacePageState.zones(f["timezone"], cc: cc) { out.rows.append(z) }
        // (and the currency: the UK's nations, Ascension and Svalbard had none; Zimbabwe's first was the Botswana pula,
        // Cuba's the convertible peso, gone since 2021)
        let currencies = ["gb-eng": "British pound (£)", "gb-sct": "British pound (£)", "gb-wls": "British pound (£)",
                          "gb-nir": "British pound (£)", "ac": "Saint Helena pound (£)", "sj": "Norwegian krone (kr)",
                          "zw": "Zimbabwe Gold (ZiG)", "cu": "Cuban peso ($)",
                          "ge": "Georgian lari (₾)", "gl": "Danish krone (kr.)", "gm": "Gambian dalasi (D)", "mk": "Macedonian denar (den)",
                          "ve": "Venezuelan bolívar (Bs.)", "sh": "Saint Helena pound (£)"]
        if let v = currencies[cc] { out.rows.append(("Currency", v)) }
        else if let c = f["currency"] as? [[String: Any]], let first = c.first {
            let n = (first["name"] as? String).map { $0.prefix(1).uppercased() + $0.dropFirst() }
            out.rows.append(("Currency", [n, (first["sym"] as? String).map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")))
        }
        if let v = PlacePageState.languages(f["officialLanguage"], used: f["languageUsed"], cc: cc) { out.rows.append(("Languages", v)) }
        if let v = s("drivingSide") { out.rows.append(("Driving side", v.capitalized)) }
        if let v = PlacePageState.plugs(f["plug"]) { out.rows.append(("Plugs", v)) }
        if let v = s("callingCode") { out.rows.append(("Calling code", v)) }
        // (a list, or one number: the United States', Canada's and Australia's came as one and were left out)
        // (and by hand where the record has none: the UK's nations, Australia's and France's territories and others)
        let emergencies = ["gb-eng": "999", "gb-sct": "999", "gb-wls": "999", "gb-nir": "999", "fk": "999", "cx": "000", "cc": "000",
                           "nf": "000", "gf": "112", "bl": "112", "mf": "112", "wf": "112", "sj": "112", "mp": "911", "sx": "911", "bq": "911"]
        if let first = emergencies[cc] ?? (f["emergency"] as? [String])?.first ?? (f["emergency"] as? String) { out.rows.append(("Emergency", first)) }
        // (the Netherlands here is the one in Europe, the Caribbean islands places of their own: Wikidata's highest point
        // is Mount Scenery, on Saba)
        // (and Australia's is the mainland's, not Mawson Peak on Heard Island; the United States had none)
        let peaks = ["nl": "Vaalserberg", "au": "Mount Kosciuszko", "us": "Denali", "gb-eng": "Scafell Pike", "gb-sct": "Ben Nevis",
                     "gb-wls": "Yr Wyddfa (Snowdon)", "gb-nir": "Slieve Donard"]
        if let v = peaks[cc] ?? s("highestPoint") {
            out.rows.append(("Highest point", v))
        }
        // each government's advice, with who says it and when it was checked
        let adv = j["advisories"] as? [String: Any] ?? [:]
        if let ca = adv["ca"] as? [String: Any], let t = ca["text"] as? String {
            out.advice.append(("Canada", t, PlacePageState.day(ca["updated"] as? String)))
        }
        if let us = adv["us"] as? [String: Any], let l = us["level"] as? String {
            // (in a sentence's case, as Canada's and the UK's: "Exercise Normal Precautions" read as a title among them)
            let t = l.replacingOccurrences(of: #"^Level \d+: "#, with: "", options: .regularExpression).lowercased()
            out.advice.append(("United States", t.prefix(1).uppercased() + t.dropFirst(), PlacePageState.day(us["updated"] as? String)))
        }
        if let uk = adv["uk"] as? [String: Any], let a = uk["alert"] as? String, !a.isEmpty {
            // (the FCDO's levels as sentences: the codes with their underscores made spaces read "Avoid all travel to
            // parts avoid all but essential travel to parts", critic 18 Dec)
            let parts = Set(a.split(separator: " ").map(String.init))
            let t: String
            if parts.contains("avoid_all_travel_to_whole_country") { t = "Avoid all travel" }
            else if parts.contains("avoid_all_but_essential_travel_to_whole_country") { t = "Avoid all but essential travel" }
            else if parts.contains("avoid_all_travel_to_parts") && parts.contains("avoid_all_but_essential_travel_to_parts") {
                t = "Avoid all travel to parts, and all but essential travel to others"
            }
            else if parts.contains("avoid_all_travel_to_parts") { t = "Avoid all travel to parts of the country" }
            else if parts.contains("avoid_all_but_essential_travel_to_parts") { t = "Avoid all but essential travel to parts of the country" }
            else { let w = a.replacingOccurrences(of: "_", with: " "); t = w.prefix(1).uppercased() + w.dropFirst() }
            out.advice.append(("United Kingdom", t, PlacePageState.day(uk["updated"] as? String)))
        }
        // THE PAGE'S TOP FIRST (11 Dec: a page stood with the turning logo for 0.6 to 2 s after it had grown, its long
        // lists being worked out): the photo, the opening words and the facts are there now, so the page shows them;
        // its cards and lists, all below the first screen, follow out of sight. The top photo is looked for here
        // (the best known sight's, as below), so the page never shows without it
        if out.photo == nil { out.photo = await PlacePageState.bestSightPhoto(cc) }
        // the visa lines: for each of your nationalities (Profile), what its passport needs here
        // (read before the page's top shows: read after, "For you" came in under a page already up and pushed all below
        // it down, critic 18 Dec; the README's rule, a pushed page holds until its facts are in)
        let name = (f["name"] as? String) ?? (j["name"] as? String) ?? ""
        var partial = false
        // (your own country is never a visa line: England, Scotland, Wales and Northern Ireland are Britain's, so a UK
        // passport on Scotland read "No entry", critic 19 Dec; the data's -1 is its own country, never a refusal)
        let own = PlacePageState.visaName[cc] ?? cc
        let nats = (UserDefaults.standard.stringArray(forKey: MapController.nationalitiesKey) ?? []).filter { $0 != cc && (PlacePageState.visaName[$0] ?? $0) != own }
        for n in nats {
            guard case .ok(let nd) = await Servers.data.file("country/\(n).json") else { partial = true; continue }
            guard let nj = try? JSONSerialization.jsonObject(with: nd) as? [String: Any],
                  let v = (nj["visaFromHere"] as? [String: Any])?[PlacePageState.visaName[cc] ?? name] as? String, v != "-1" else { continue }
            let who = ((nj["facts"] as? [String: Any])?["name"] as? String) ?? (nj["name"] as? String) ?? n.uppercased()
            out.visa.append(PlacePageState.visa(v, to: cc) + "\n" + "With your passport from \(PlacePageState.countryInSentence(who))")
        }
        if out.photo != nil, key.id.lowercased() == cc { facts = out; headReady = true }
        var regionLooks: ([String: String], [String: Set<String>]) = ([:], [:])
        var regionShown: [String: String] = [:]
        // what is in it: the first level's regions (by people, from the server's regions where it has them) and the cities
        if let first = RegionCatalog.shared.first(cc), let file = await RegionCatalog.shared.fetch(cc, row: first.row) {
            var pop: [String: Double] = [:], img: [String: String] = [:]
            // (its capital and its names, for a region with no photo to take its capital's or biggest city's)
            var capOf: [String: String] = [:], namesOf: [String: Set<String>] = [:]
            var nameOf: [String: String] = [:]
            var byName: [String: String] = [:]
            let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            if case .ok(let rd) = await Servers.data.file("regions/\(cc).json"),
               let all = try? JSONSerialization.jsonObject(with: rd) as? [String: Any] {
                // (in one order, the records with people last, so where two share a name the one with people names the
                // unit: Spain's Murcia and Cantabria are each both a region and a province, and which one the row took
                // changed from one opening to the next)
                let hasPop = { (k: String) in ((all[k] as? [String: Any])?["pop"] as? NSNumber) != nil }
                for k in all.keys.sorted(by: { (hasPop($0) ? 1 : 0, $0) < (hasPop($1) ? 1 : 0, $1) }) {
                    let v = all[k]
                    let r = v as? [String: Any]
                    pop[k] = (r?["pop"] as? NSNumber)?.doubleValue
                    if let f = PlacePageState.photo(r?["img"]) { img[k] = f }
                    for n in (r?["u"] as? [String]) ?? [] { byName[fold(n)] = k; namesOf[k, default: []].insert(fold(n)) }
                    if let c = r?["cap"] as? String { capOf[k] = fold(c) }
                    if let r, let n = PlacePageState.recordName(r) { nameOf[k] = n }
                    if let n = r?["n"] as? String { namesOf[k, default: []].insert(fold(n)) }
                }
            }
            let key = { (u: RegionFile.Unit) -> String? in
                if let c = u.code, pop.keys.contains(c) { return c }
                return byName[fold(u.name)] ?? (u.code?.isEmpty == false ? u.code : nil)
            }
            var seen = Set<String>()
            let word = RegionsMenuModel.word(first.level.one)
            // (each region's outline kept, for a region with no photo to take the best known sight inside it; the
            // last country's only, what was found from them kept with the sights)
            var rings: [PlaceKey: [[SIMD2<Double>]]] = [:]
            for u in file.units { rings[PlaceKey(.region, u.id), default: []] += u.rings }
            PlacePageState.regionRings = rings
            let units = file.units.filter { seen.insert($0.id).inserted }
            let ranked = units.sorted { a, b in (pop[key(a) ?? ""] ?? 0) > (pop[key(b) ?? ""] ?? 0) }
            let level: String = String(word.prefix(1)).uppercased() + String(word.dropFirst())
            var rows: [PlacePageState.Inside] = []
            for u in ranked {
                // (the level's word once: over is "Osaka")
                var line: String = level
                if let n = pop[key(u) ?? ""] { line = level + " · " + PlacePageState.rowPeople(n) + " people" }
                rows.append(PlacePageState.Inside(key: PlaceKey(.region, u.id), name: PlacePageState.withoutLevel(nameOf[key(u) ?? ""] ?? u.name, word),
                                                  line: line, code: key(u), photo: img[key(u) ?? ""] ?? ""))
                namesOf[key(u) ?? u.id, default: []].insert(fold(u.name))
            }
            // (the records' own word for the level, where most rows end on it and it is not the level's name)
            for w in ["Department", "Region", "Province", "Oblast", "Governorate", "Prefecture", "County", "Voivodeship", "District"] {
                let ends = rows.filter { $0.name.hasSuffix(" " + w) }.count
                guard ends >= 3, ends * 2 >= rows.count else { continue }
                rows = rows.map { r in
                    PlacePageState.Inside(key: r.key, name: PlacePageState.withoutLevel(r.name, w), line: r.line, code: r.code, at: r.at, photo: r.photo, near: r.near)
                }
            }
            // (and at the front: "Canton of …" all down the list)
            for w in ["Canton", "Province", "Region", "Department", "County", "Prefecture", "Governorate", "Municipality"] {
                let rx = #"^"# + w + #" of (the )?(?=\p{Lu})"#
                let starts = rows.filter { $0.name.range(of: rx, options: .regularExpression) != nil }.count
                guard starts >= 3, starts * 2 >= rows.count else { continue }
                rows = rows.map { r in
                    PlacePageState.Inside(key: r.key, name: r.name.replacingOccurrences(of: rx, with: "", options: .regularExpression),
                                          line: r.line, code: r.code, at: r.at, photo: r.photo, near: r.near)
                }
            }
            // (two rows of one name, the level's word taken off one of them: it keeps its word. Argentina's Buenos Aires
            // Province and the city of Buenos Aires both read "Buenos Aires")
            let counts = Dictionary(rows.map { (fold($0.name), 1) }, uniquingKeysWith: +)
            for i in rows.indices where counts[fold(rows[i].name), default: 0] > 1 {
                let r = rows[i]
                if let full = nameOf[r.code ?? ""], full != r.name {
                    rows[i] = PlacePageState.Inside(key: r.key, name: full, line: r.line, code: r.code, at: r.at, photo: r.photo, near: r.near)
                }
            }
            out.regions = rows
            regionLooks = (capOf, namesOf)
            for r in rows { for n in namesOf[r.code ?? r.key.id] ?? [] where regionShown[n] == nil { regionShown[n] = r.name } }
            // (and by its bare name, without the level's words, accents aside)
            for (n, shown) in regionShown { let b = PlacePageState.bareRegion(n); if regionShown[b] == nil { regionShown[b] = shown } }
        }
        // (each city's name, point and region as its own page reads them, for the photo its page opens on)
        var cityAsk: [PlaceKey: CityAsk] = [:]
        // (keyed without the town index, a city is "us/Portland|Maine"; with it, "us/<id>", the key the map and search
        // give it: where a city has no id of its own and the index is not read yet (it took 17 s on a busy phone), the
        // cities are keyed again once it is, and only then is the page kept, so one town's stamps never split between
        // two keys, critic 18 Dec)
        var keyedByName = false
        if case .ok(let cd) = await Servers.data.file("cities/\(cc).json"),
           let all0 = try? JSONSerialization.jsonObject(with: cd) as? [[String: Any]] {
            let all = PlacePageState.withoutDistricts(all0)
            if all.contains(where: { $0["gid"] == nil }) {
                TownIndex.shared.load()
                // (waited on a moment first, as a page holds till its facts are in: keyed by name and keyed again later,
                // a stamped city's row stood unstamped, then flipped in place, critic 19 Dec; past 3 s, keyed again)
                for _ in 0 ..< 30 where !TownIndex.shared.ready && TownIndex.shared.loading { try? await Task.sleep(for: .milliseconds(100)) }
                keyedByName = !TownIndex.shared.ready
            }
            // (each city's photo tried once, away from the screen: the long pattern that turns away maps and flags,
            // tried on every city's pictures twice on the main thread, held France's page still as it opened)
            let photos = await Task.detached(priority: .userInitiated) { () -> [String?] in
                guard let a0 = try? JSONSerialization.jsonObject(with: cd) as? [[String: Any]] else { return [] }
                return PlacePageState.withoutDistricts(a0).map { PlacePageState.photo($0["img"]) }
            }.value
            let photoAt = { (i: Int) -> String? in photos.count == all.count ? photos[i] : PlacePageState.photo(all[i]["img"]) }
            let biggest = PlacePageState.biggest(all0)
            out.cities = all.indices.compactMap { i in
                let t = all[i]
                guard let n0 = t["n"] as? String, !PlacePageState.notACity(t) else { return nil }
                // (Romanian's s and t with the comma below, as its regions are written; the towns file has the cedilla)
                let n = ["ro", "md"].contains(cc.lowercased()) ? PlacePageState.commaBelow(n0) : n0
                // (its region, unless that is its own name again:, on Japan's page)
                let r0 = t["r"] as? String ?? ""
                let f0 = r0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                // (one no row matches still says no level's word)
                let r1 = regionShown[f0] ?? regionShown[PlacePageState.bareRegion(f0)]
                    ?? r0.replacingOccurrences(of: #"^(Region|Province|Department) (of |de la |del |de )?(?=\p{Lu})|\s+(Region|Región|Province|Department|Departamento)$"#,
                                               with: "", options: .regularExpression)
                let r = r1.compare(n, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                    || r1.localizedCaseInsensitiveContains(n) && r1.count <= n.count + 12 ? "" : r1
                let ll = t["ll"] as? [NSNumber]
                if let ll, ll.count == 2 {
                    cityAsk[townKey(cc, t, name: n0, biggest: biggest)] = (n0, ll[0].doubleValue, ll[1].doubleValue, t["r"] as? String ?? "")
                }
                return PlacePageState.Inside(key: townKey(cc, t, name: n0, biggest: biggest), name: n, line: r, code: nil,
                              at: ll.flatMap { $0.count == 2 ? EqualEarth.project(lon: $0[1].doubleValue, lat: $0[0].doubleValue) : nil },
                              photo: photoAt(i) ?? "")
            }
            // THE CITIES PEOPLE KNOW FIRST (26 Nov: Japan's five above Show more were Tokyo, Yokohama, Osaka, Nagoya and
            // Sapporo, never Kyoto): the famous cities set's first, the best known first; the rest by people
            let fk = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            // (by the set's fame, then by people within it, not the set's own order: France's fifth was Roubaix, ahead
            // of Toulouse, Bordeaux and Nice, Spain's Melilla and Ceuta ahead of Valencia, 26 Nov walk)
            let knownItems = (CollectionStore.shared.collection(CollectionStore.famousCities)?.items ?? [])
                .filter { $0.cc.lowercased() == cc.lowercased() }
            let known = knownItems.map { fk($0.name) }
            // THEN THE GUIDE'S MAIN CITIES (3 Dec: Thailand's five were Bangkok, Samut Prakan, Mueang Nonthaburi, Chon
            // Buri and Phra Pradaeng, Bangkok's suburbs by people, and never Chiang Mai): the set of cities people know
            // has only a few a country, so the cities its guide names as its main ones come next, by people among
            // themselves (Chiang Mai, Nakhon Ratchasima, Hat Yai, Pattaya), and the rest by people after them
            let main = Set((((j["guide"] as? [String: Any])?["cities"] as? [[String: Any]]) ?? []).compactMap { ($0["n"] as? String).map(fk) })
            if !known.isEmpty || !main.isEmpty {
                // (a known name leads once, for its biggest town, the list being by people: every Washington took
                // Washington's place, so the US listed New York, then Washington in DC, Utah, Illinois and Pennsylvania,
                // 26 Nov)
                var taken = Set<String>()
                // (a guide's city under another spelling, once, for the biggest town that has it; a guide name that is
                // some town's own name is that town's)
                let named = Set(out.cities.map { PageLayer.guideForm($0.name) })
                var altsOf: [String: [String]] = [:]
                for t in all { if let n = t["n"] as? String, altsOf[fk(n)] == nil { altsOf[fk(n)] = ((t["alt"] as? [String]) ?? []).map(PageLayer.guideForm) } }
                let guide = Set(main.map(PageLayer.guideForm))
                let free = guide.subtracting(named)
                var guideUsed = Set<String>()
                let ranks = out.cities.map { c -> Int in
                    let n = fk(c.name)
                    guard taken.insert(n).inserted else { return Int.max }
                    if let r = known.firstIndex(of: n) { return -knownItems[r].fame - 1_000_000 }
                    let g0 = PageLayer.guideForm(c.name)
                    if guide.contains(g0) { return 0 }
                    if let g = free.first(where: { g in !guideUsed.contains(g) && PageLayer.sameGuideCity(g, name: g0, alts: altsOf[n] ?? []) }) {
                        guideUsed.insert(g)
                        return 0
                    }
                    return Int.max
                }
                out.cities = out.cities.enumerated().sorted { a, b in
                    let x = ranks[a.offset], y = ranks[b.offset]
                    return x != y ? x < y : a.offset < b.offset
                }.map(\.element)
            }
            let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            let raw = all.indices.compactMap { i -> (String, String, String)? in
                let t = all[i]
                guard let n = t["n"] as? String, let f = photoAt(i) else { return nil }
                return (fold(n), fold(t["r"] as? String ?? ""), f)
            }
            // (never a photo one of the first city rows shows, a screen below: Georgia's Tbilisi and Adjara stood with
            // Tbilisi's and Batumi's own photos over those cities, 2 Dec critic; a region whose own photo is its city's
            // gives it up too. With none left it takes the best known sight inside it, PlacePageState.sightIn)
            let cityPhotos = Set(out.cities.prefix(PlacePageState.rowsFirst).map(\.photo).filter { !$0.isEmpty })
            // (nor one another region shows: Buenos Aires Province took its capital La Plata's, and the city of Buenos
            // Aires, its own given to the Cities row, took the first city filed under "Buenos Aires", La Plata again)
            var used = Set(out.regions.map(\.photo).filter { !$0.isEmpty && !cityPhotos.contains($0) })
            let borrow = { (r: PlacePageState.Inside) -> String? in
                let k = r.code ?? r.key.id
                let names = regionLooks.1[k] ?? [fold(r.name)]
                let cap = regionLooks.0[k], own = fold(r.name)
                let free = { (f: String) in !cityPhotos.contains(f) && !used.contains(f) }
                return raw.first(where: { cap != nil && $0.0 == cap! && free($0.2) })?.2
                    ?? raw.first(where: { (names.contains($0.1) || $0.1.hasPrefix(own)) && free($0.2) })?.2
            }
            out.regions = out.regions.map { r in
                guard r.photo.isEmpty || cityPhotos.contains(r.photo) else { return r }
                // (a region whose own photo is its city's is that city: never another town's picture, its best known
                // sight inside it instead, sightIn; the city of Buenos Aires took Avellaneda's)
                if !r.photo.isEmpty { var r2 = r; r2.photo = ""; return r2 }
                var r2 = r; r2.photo = borrow(r) ?? ""
                if !r2.photo.isEmpty { used.insert(r2.photo) }
                return r2
            }
            // (a city's stand-in, where its region took none: another town's of that region, Sokhumi's in Abkhazia)
            // (never the photo a region row above already shows, 3 Dec: Peru's Trujillo stood with La Libertad
            // Department's very lake, two rows one picture; with none, its letter)
            let shownAbove = Set(out.regions.prefix(PlacePageState.rowsFirst).map(\.photo).filter { !$0.isEmpty })
            let standIn = Dictionary(out.regions.map { r -> (String, String) in
                let f = r.photo.isEmpty ? (borrow(r) ?? "") : r.photo
                return (fold(r.name), shownAbove.contains(f) ? "" : f)
            }) { a, _ in a }
            // (a city with no photo of its own: its region's, shown if no sight is near it either; Sokhumi stood as an
            // empty space among Georgia's pictured cities)
            out.cities = out.cities.map { c in
                guard c.photo.isEmpty, !c.line.isEmpty, let f = standIn[fold(c.line)], !f.isEmpty else { return c }
                var c2 = c; c2.near = f; return c2
            }
        }
        // highlights: the country's World Heritage sites (the list the server's country file names)
        if let ids = j["heritage"] as? [String], !ids.isEmpty {
            if PlacePageState.heritage == nil, case .ok(let hd) = await Servers.data.file("heritage.json"),
               let all = try? JSONSerialization.jsonObject(with: hd) as? [String: [String: Any]] { PlacePageState.heritage = all }
            // (the best known first, by the country's things' own order, as its activities are ranked: France's
            // opened on a fort listed in 2023, the newest first)
            var known: [String: Int] = [:]
            // (the names as they come: folded only for a thing near a site, so a page opens without holding the screen)
            var spots: [(i: Int, name: String, lat: Double, lon: Double)] = []
            if case .ok(let td) = await Servers.data.file(ThingStore.file(cc)),
               let rows = try? JSONSerialization.jsonObject(with: td) as? [[Any]] {
                for (i, r) in rows.enumerated() {
                    if let q = r.first as? String, known[q] == nil { known[q] = i }
                    if r.count > 4, let n = r[1] as? String, let la = (r[3] as? NSNumber)?.doubleValue, let lo = (r[4] as? NSNumber)?.doubleValue {
                        spots.append((i, n, la, lo))
                    }
                }
            }
            var folded: [Int: String] = [:]
            for q in ids where known[q] == nil {
                guard let h = PlacePageState.heritage?[q], let ll = h["ll"] as? [NSNumber], ll.count == 2 else { continue }
                let lat = ll[0].doubleValue, lon = ll[1].doubleValue, k = cos(lat * .pi / 180)
                let wn = (PlacePageState.heritageName(q) ?? "").townFolded
                let best = spots.filter { sp in
                    let dy = (sp.lat - lat) * 111.2, dx = (sp.lon - lon) * 111.2 * k, d = (dx * dx + dy * dy).squareRoot()
                    guard d > 1.5 else { return true }
                    guard d <= 30 else { return false }
                    let sn = folded[sp.i] ?? sp.name.townFolded
                    folded[sp.i] = sn
                    return sn.count >= 6 && wn.contains(sn)
                }.map(\.i).min()
                if let best { known[q] = best }
            }
            let whole = Set(CollectionStore.shared.collection("world-heritage")?.items.map(\.id) ?? [])
            let sites = ids.filter { q in
                let h = PlacePageState.heritage?[q]
                return whole.contains(q) || (h?["year"] as? String != nil && !((h?["crit"] as? [String]) ?? []).isEmpty)
            }
            var kept: [(String, Double, Double, Bool)] = []
            let ranked = sites.enumerated().sorted { a, b in
                let x = known[a.element] ?? Int.max, y = known[b.element] ?? Int.max
                return x != y ? x < y : a.offset < b.offset
            }.map(\.element).filter { q in
                guard let h = PlacePageState.heritage?[q], let ll = h["ll"] as? [NSNumber], ll.count == 2 else { return true }
                let sig = (h["year"] as? String ?? "") + ((h["crit"] as? [String]) ?? []).joined()
                guard !sig.isEmpty else { return true }
                let lat = ll[0].doubleValue, lon = ll[1].doubleValue
                // (two whole sites of the set are never one: Kraków's Old Town and the Wieliczka salt mines, both 1978)
                let mine = whole.contains(q)
                if kept.contains(where: { k in k.0 == sig && !(k.3 && mine) && abs(k.1 - lat) * 111.2 < 10 && abs(k.2 - lon) * 111.2 * cos(lat * .pi / 180) < 10 }) { return false }
                kept.append((sig, lat, lon, mine))
                return true
            }
            out.highlights = ranked.compactMap { q in
                guard let h = PlacePageState.heritage?[q], let n = PlacePageState.heritageName(q) else { return nil }
                // (not a whole prefecture, province or state the list took in by mistake: Japan's had)
                if ((h["kind"] as? [String]) ?? []).contains(where: { $0.hasPrefix("prefecture") || $0.hasPrefix("province of") || $0.hasPrefix("state of") }) { return nil }
                let year = h["year"] as? String
                // (the short of a long official name, as Places' lists have it)
                let sn = CollectionStore.Item.short(n)
                return PlacePageState.Highlight(id: q, name: PlacePageState.upFirst(sn), line: year.map { "World Heritage since \($0)" } ?? "World Heritage",
                                 photo: PlacePageState.photo(h["img"]) ?? (h["img"] as? [String])?.first, shared: ((h["cc"] as? [String])?.count ?? 1) > 1)
            }
        }
        // THE COUNTRY'S TWO BEST KNOWN SIGHTS LEAD (26 Nov: Brazil's cards had no Christ the Redeemer, Thailand's opened on
        // Ban Chiang and Australia's on Heard Island): the sights file's famous-first order, as the page's top photo takes
        // its first; never a school, a ground, a station, an airport or a memorial; its World Heritage sites after them
        do {
            ThingStore.shared.load(cc)
            for _ in 0 ..< 60 where ThingStore.shared.things(cc) == nil && ThingStore.shared.busy(cc) { try? await Task.sleep(for: .milliseconds(100)) }
            let skip = "border|between|universit|college|school|stadium|arena|airport|station|territory|concentration|camp\\b|memorial|genocide|cemetery|prison"
            // (nor one whose point is in another country on the map, 3 Dec walk: Poland's opened on Usedom, an island
            // shared with Germany, its point on the German side)
            let world = AIContext.map?.world
            let me = world.flatMap { $0.placeIndex[cc.lowercased()] ?? $0.placeIndex[cc.uppercased()] }
            let lead = (ThingStore.shared.things(cc) ?? []).enumerated().filter { _, o in
                // (never a river or a lake: the Mississippi led the USA's, the Nile Egypt's)
                // (nor a name a card cannot hold whole, 3 Dec walk: New Zealand's first was the hill of the 85-letter name)
                o.fame >= 3 && (2...6).contains(o.kind) && o.kind != 4 && !o.hasUnbreakableName && !o.photo.isEmpty && PlacePageState.photo(o.photo) != nil
                    && !PlacePageState.isStudy(o.name) && !PlacePageState.isVenue(o.name, o.line)
                    && (o.name + " " + o.line).range(of: skip, options: [.regularExpression, .caseInsensitive]) == nil
            }.sorted { a, b in a.element.fame != b.element.fame ? a.element.fame > b.element.fame : a.offset < b.offset }
            .map(\.element)
            .filter { o in
                guard let world, let me, let at = world.place(at: SIMD2(Float(o.at.x), Float(o.at.y))) else { return true }
                return at == me
            }
            .prefix(2)
            let firsts = lead.map { o in
                return PlacePageState.Highlight(id: o.id, name: PlacePageState.upFirst(o.name), line: PlacePageState.cardLine(o), photo: PlacePageState.photo(o.photo))
            }
            let leadNames = firsts.map { $0.name.townFolded }
            // (and not the same place again by its World Heritage name, within 5 km of a lead: Mount Fuji and "Fujisan",
            // Fernando de Noronha and the Brazilian Atlantic Islands)
            let leadAt = lead.map { EqualEarth.unproject(SIMD2(Double($0.at.x), Double($0.at.y))) }
            let rest = out.highlights.filter { h in
                let n = h.name.townFolded
                if leadNames.contains(where: { $0 == n || $0.contains(n) || n.contains($0) }) { return false }
                guard let ll = PlacePageState.heritage?[h.id]?["ll"] as? [NSNumber], ll.count == 2 else { return true }
                let lat = ll[0].doubleValue, lon = ll[1].doubleValue
                return !leadAt.contains { p in
                    let dy = (p.lat - lat) * 111.2, dx = (p.lon - lon) * 111.2 * cos(lat * .pi / 180)
                    return dx * dx + dy * dy < 25
                }
            }
            out.highlights = Array((firsts + rest).prefix(8))
        }
        if out.highlights.count < 8 {
            ThingStore.shared.load(cc)
            for _ in 0 ..< 60 where ThingStore.shared.things(cc) == nil && ThingStore.shared.busy(cc) { try? await Task.sleep(for: .milliseconds(100)) }
            let have = Set(out.highlights.map { $0.name.townFolded })
            // (never a river, 3 Dec walk: Nigeria's had the Ogun and the Gongola, Ethiopia's the Omo)
            let more = (ThingStore.shared.things(cc) ?? []).filter { o in
                o.fame >= 1 && (2...6).contains(o.kind) && !o.isWaterAround && !o.hasUnbreakableName && !o.photo.isEmpty && PlacePageState.photo(o.photo) != nil
                    && !PlacePageState.isStudy(o.name) && !PlacePageState.isVenue(o.name, o.line)
                    && !have.contains(where: { $0.contains(o.name.townFolded) || o.name.townFolded.contains($0) })
            }.enumerated().sorted { a, b in a.element.fame != b.element.fame ? a.element.fame > b.element.fame : a.offset < b.offset }
            .map(\.element).prefix(8 - out.highlights.count)
            out.highlights += more.map { o in
                return PlacePageState.Highlight(id: o.id, name: PlacePageState.upFirst(o.name), line: PlacePageState.cardLine(o), photo: PlacePageState.photo(o.photo))
            }
        }
        // the guide's own main cities first (Rome, then Bologna ... for Italy), the rest after
        let mainCities = ((j["guide"] as? [String: Any])?["cities"] as? [[String: Any]])?.compactMap { $0["n"] as? String } ?? []
        // (the country's things, to put its best known sights first: read here too, as a country with eight World Heritage
        // cards never read them above)
        ThingStore.shared.load(cc)
        for _ in 0 ..< 60 where ThingStore.shared.things(cc) == nil && ThingStore.shared.busy(cc) { try? await Task.sleep(for: .milliseconds(100)) }
        out.activities = PlacePageState.placedNear(
            PlacePageState.oneEach(PlacePageState.knownFirst(await PlacePageState.activities(cc, town: nil, first: mainCities),
                                                             things: ThingStore.shared.things(cc) ?? []),
                                   things: ThingStore.shared.things(cc) ?? []),
            cities: out.cities, things: ThingStore.shared.things(cc) ?? [])
        // a country whose own picture is a map (most are): its first sight's photo at the top instead
        if out.photo == nil { out.photo = await PlacePageState.bestSightPhoto(cc) }
        if out.photo == nil { out.photo = out.highlights.lazy.filter { !$0.shared }.compactMap { PlacePageState.photo($0.photo) }.first }
        // (a page opened since this one began loading keeps its own facts)
        guard key.id.lowercased() == cc else { return }
        facts = out
        settled = true
        // (the cities far down the page: their photos looked for once it is shown)
        await lookCityPhotos(cc, ask: cityAsk)
        if keyedByName {
            for _ in 0 ..< 600 where !TownIndex.shared.ready && TownIndex.shared.loading { try? await Task.sleep(for: .milliseconds(100)) }
            guard TownIndex.shared.ready, key.id.lowercased() == cc, var f = facts else { return }
            f.cities = f.cities.map { c in
                guard Int(c.key.id.split(separator: "/").last ?? "") == nil, let a = cityAsk[c.key],
                      let h = TownIndex.shared.at(a.n, in: cc, lat: a.lat, lon: a.lon), h.id != c.key.id else { return c }
                return PlacePageState.Inside(key: PlaceKey(.town, h.id), name: c.name, line: c.line, code: c.code, at: c.at,
                                             photo: c.photo, near: c.near)
            }
            facts = f
            keyedByName = false
        }
        // (a page worked out with a passport's file missing is not kept: Monaco opened while the data was slow had no
        // "For you" for the rest of the session, 19 Dec)
        if key.id.lowercased() == cc, !keyedByName, !partial, let facts { PlacePageState.kept[cc] = (natsKey, facts) }
    }

    /// A TOWN'S FACTS (16.4.5: People, Height, Local time, Climate) from the server's cities (D9 as it is), by its
    /// GeoNames id
    /// ITS REGION IN ENGLISH, as its card says it (3 Dec: Frankfurt opened by its link read "City in Hessen, Germany",
    /// the country's outlines not read yet): the outlines are asked for and waited on a moment, before the page shows
    fileprivate func englishRegion(_ cc: String, id: String) async {
        TownIndex.shared.load()
        for _ in 0 ..< 60 where !TownIndex.shared.ready && TownIndex.shared.loading { try? await Task.sleep(for: .milliseconds(50)) }
        guard let h = TownIndex.shared.hit(id), !h.region.isEmpty else { return }
        _ = RegionShapes.shared.english(towns: h.region, cc: cc)
        for _ in 0 ..< 30 where !RegionShapes.shared.ready.contains(cc) { try? await Task.sleep(for: .milliseconds(50)) }
        let e = TownIndex.shared.regionName(h.region, cc: cc)
        for lead in ["Town in ", "City in "] where what.hasPrefix(lead) {
            var parts = what.dropFirst(lead.count).components(separatedBy: ", ")
            // (only a line of its region and its country; one that skipped its region keeps its form)
            guard parts.count == 2, !e.isEmpty, parts[0] != e, !Self.namesItself(e, name) else { return }
            parts[0] = e
            what = lead + parts.joined(separator: ", ")
        }
    }
    /// a city of the cities' file as a key: the town index's own where it has the town (the key the map and the search
    /// give it), else by name (and region, where towns share the name)
    fileprivate func townKey(_ cc: String, _ t: [String: Any], name: String, biggest: [String: Int]) -> PlaceKey {
        if t["gid"] == nil, let ll = t["ll"] as? [NSNumber], ll.count == 2,
           let h = TownIndex.shared.at(name, in: cc, lat: ll[0].doubleValue, lon: ll[1].doubleValue) { return PlaceKey(.town, h.id) }
        return PlacePageState.cityKey(cc, t, name: name, biggest: biggest)
    }
    fileprivate func loadTown(_ cc: String, id: String) async {
        await englishRegion(cc, id: id)
        // (a town with no GeoNames id is keyed by its name,: found by it, the most peopled of that name; London's and
        // New York's pages had no facts at all)
        let last = String(id.split(separator: "/", maxSplits: 1).last ?? "")
        // (a name and its region, "Portland|Maine", where towns share the name: cityKey)
        let named = last.split(separator: "|", maxSplits: 1).map(String.init)
        let lastName = named.first ?? last, lastRegion = named.count > 1 ? named[1] : nil
        var all: [[String: Any]] = []
        if case .ok(let d) = await Servers.data.file("cities/\(cc).json") { all = (try? JSONSerialization.jsonObject(with: d) as? [[String: Any]]) ?? [] }
        // (a town index id the cities' file has no id for, the United States' towns: its row by name at its point)
        let indexed: [String: Any]? = Int(last) == nil ? nil : TownIndex.shared.hit(id).flatMap { h in
            all.filter { $0["gid"] == nil && $0["n"] as? String == h.name }.first { x in
                guard let ll = x["ll"] as? [NSNumber], ll.count == 2 else { return false }
                return abs(ll[0].doubleValue - h.lat) < 0.2 && abs(ll[1].doubleValue - h.lon) < 0.2
            }
        }
        guard let t = Int(last).flatMap({ gid in all.first(where: { ($0["gid"] as? NSNumber)?.intValue == gid }) }) ?? indexed
                ?? all.filter({ $0["gid"] == nil && $0["n"] as? String == lastName && (lastRegion == nil || $0["r"] as? String == lastRegion) })
                      .max(by: { (($0["p"] as? NSNumber)?.intValue ?? 0) < (($1["p"] as? NSNumber)?.intValue ?? 0) }),
              key.id == id else { await loadSmallTown(cc, id: id, near: all); return }
        var out = PlacePageState.Facts()
        // (a capital says so first: Paris's page never said it is France's)
        if CollectionStore.shared.collection(CollectionStore.capitals)?.items.contains(where: { $0.key == key }) == true,
           case let land = PlacePageState.countryName(cc), !land.isEmpty, land != name { out.rows.append(("Capital of", land)) }
        if let p = t["p"] as? NSNumber, p.intValue > 0 { out.rows.append(("People", PlacePageState.big(p.doubleValue))) }
        // (the towns' file marks a height it doesn't know as -9999: Tromsø's page said "-9,999 m"; the lowest
        // town on land stands at about -430 m, by the Dead Sea)
        // (a town's is how high it stands, shown as Elevation so it is not read as a building's
        // height beside a castle's own height)
        if let e = t["ele"] as? NSNumber, e.doubleValue > -1000 { out.rows.append(("Elevation", Units.height(m: e.doubleValue))) }
        var zone = (t["tz"] as? String).flatMap(TimeZone.init(identifier:))
        if zone == nil, let ll = t["ll"] as? [NSNumber], ll.count == 2 { zone = await Self.zone(lat: ll[0].doubleValue, lon: ll[1].doubleValue) }
        if let tz = zone {
            // (its zone, not a time: the page shows it as a clock that keeps going, 26 Nov walk: Paris read 15:23 at 15:24,
            // and a page kept from before showed the hour it was first opened)
            out.rows.append(("Local time", PlacePageState.zoneMark + tz.identifier))
        }
        if let c = t["climate"] as? [String: Any], let hi = c["hi"] as? [NSNumber], let lo = c["lo"] as? [NSNumber], hi.count == 12, lo.count == 12 {
            let h = hi.map(\.doubleValue), l = lo.map(\.doubleValue)
            let hm = h.indices.max { h[$0] < h[$1] } ?? 6, lm = l.indices.min { l[$0] < l[$1] } ?? 0
            let mf = DateFormatter(); mf.locale = Dates.locale
            let mon = mf.monthSymbols ?? []
            if mon.count == 12 {
                // (a true minus, 3 Dec: Annecy's January read "-4°" with a hyphen)
                let deg = { (v: Double) -> String in let d = Units.degrees(c: v); return d < 0 ? "\u{2212}\(-d)" : "\(d)" }
                // (two facts, each saying what it is: the warmest month's high and the coldest month's low)
                out.rows.append(("High in " + mon[hm], "\(deg(h[hm]))°"))
                out.rows.append(("Low in " + mon[lm], "\(deg(l[lm]))°"))
            }
        }
        if let n = t["n"] as? String {
            let ll = t["ll"] as? [NSNumber]
            let reach = ((t["p"] as? NSNumber)?.doubleValue ?? 0) >= 1_000_000 ? 12.0 : 5.0
            let near = ll.flatMap { $0.count == 2 ? (lat: $0[0].doubleValue, lon: $0[1].doubleValue, km: reach) : nil }
            // (the best known first, as a country's page has them: Paris's five were in its guide's own order, Basilique
            // de Saint-Denis, La Bastille, Cimetière du Père Lachaise, the Élysée, the Opéra, 26 Nov walk; all its rows are
            // the one town, so no two-a-town limit)
            ThingStore.shared.load(cc)
            for _ in 0 ..< 60 where ThingStore.shared.things(cc) == nil && ThingStore.shared.busy(cc) { try? await Task.sleep(for: .milliseconds(100)) }
            let things = ThingStore.shared.things(cc) ?? []
            out.activities = PlacePageState.oneEach(PlacePageState.knownFirst(await PlacePageState.activities(cc, town: n, near: near, others: TownIndex.shared.otherNames(id)),
                                                                              things: things, perTown: .max, near: near), things: things)
                // (a row's name without its own town after a comma, as its cards)
                .map { PlacePageState.Activity(name: PlacePageState.withoutPlace($0.name, n), line: $0.line, wd: $0.wd) }
        }
        // its photo (Wikidata's image of the place with this GeoNames id) and its opening words (its Wikivoyage
        // article's), as a country's page has them
        out.photo = PlacePageState.photo(t["img"])
        // (a montage of small photos is not its photo: Bursa's and Konya's pages opened on grids of six, 3 Dec walk)
        if let p = out.photo, await Montage.isMontage(p) { out.photo = nil }
        if let n = t["n"] as? String, let ll = t["ll"] as? [NSNumber], ll.count == 2,
           let intro = await PlacePageState.guideIntro(cc, name: n, lat: ll[0].doubleValue, lon: ll[1].doubleValue,
                                                       others: TownIndex.shared.otherNames(id)) {
            out.prose = PlacePageState.cut(PlacePageState.plain(intro, name: n), 620); out.proseWikivoyage = true
        }
        // (no guide's article: Wikipedia's opening of the town of its name, its article standing within 150 km, as a
        // sight's page has it)
        // (and a guide's opening of one short line, where Wikipedia's says more, as a region's)
        let thin = out.proseWikivoyage && out.prose.count < 100
        if out.prose.isEmpty || thin, let n = t["n"] as? String, let ll = t["ll"] as? [NSNumber], ll.count == 2,
           let w = await PlacePageState.wikipediaIntro(wd: nil, name: n, lat: ll[0].doubleValue, lon: ll[1].doubleValue,
                                                       within: [t["r"] as? String ?? "", PlacePageState.countryName(cc)]),
           !thin || w.count > out.prose.count {
            out.prose = PlacePageState.cut(w, 620); out.proseWikipedia = true; out.proseWikivoyage = false
        }
        // ITS HIGHLIGHTS: the best known sights with a photo near it, 12 km round a city of a million, 5 km round a
        // smaller one, as a region's page has them
        // (15 km round a city of a million, 26 Nov: Dubai's point lies 13 km from the Burj Khalifa, and its highlights
        // were a mall, a garden and a theme park)
        if let ll = t["ll"] as? [NSNumber], ll.count == 2 {
            // (8 km round a city of a quarter of a million, 26 Nov: Lisbon's had neither the Belem Tower nor the
            // Jeronimos Monastery, 7.4 km from its point)
            let people = (t["p"] as? NSNumber)?.doubleValue ?? 0
            let reach = people >= 1_000_000 ? 15.0 : people >= 250_000 ? 8.0 : 5.0
            out.highlights = await nearHighlights(cc, lat: ll[0].doubleValue, lon: ll[1].doubleValue, reach: reach)
            if let n = t["n"] as? String {
                out.highlights = out.highlights.map { h in
                    var h2 = PlacePageState.Highlight(id: h.id, name: PlacePageState.withoutPlace(h.name, n), line: h.line, photo: h.photo)
                    h2.shared = h.shared
                    return h2
                }
            }
        }
        if out.photo == nil, let n = t["n"] as? String, let ll = t["ll"] as? [NSNumber], ll.count == 2 {
            out.photo = await PlacePageState.wikipediaPhoto(wd: nil, name: n, lat: ll[0].doubleValue, lon: ll[1].doubleValue,
                                                            within: [t["r"] as? String ?? "", PlacePageState.countryName(cc)])
        }
        if let p = out.photo, await Montage.isMontage(p) { out.photo = nil }
        if out.photo == nil { out.photo = out.highlights.lazy.compactMap { $0.photo }.first }
        guard key.id == id else { return }
        facts = out
        settled = true
    }

    /// A POINT'S CLOCK from Apple's maps, where the data has none; nil offline
    static func zone(lat: Double, lon: Double) async -> TimeZone? {
        guard let r = MKReverseGeocodingRequest(location: CLLocation(latitude: lat, longitude: lon)) else { return nil }
        return await withCheckedContinuation { (c: CheckedContinuation<TimeZone?, Never>) in
            r.getMapItems { items, _ in c.resume(returning: items?.first?.timeZone) }
        }
    }

    /// A TOWN THE CITIES' FILE DOES NOT HAVE: what the towns' index knows of it (its people; its region is already
    /// under its name), and its guide's opening words where Wikivoyage has an article near it (its local time from
    /// the nearest town the cities' file has, which shares its clock) A TOWN'S HIGHLIGHTS: the best known sights with
    /// a photo within `reach` km of it, and the best known of the sets' places that no country's things hold
    private func nearHighlights(_ cc: String, lat: Double, lon: Double, reach: Double) async -> [PlacePageState.Highlight] {
        ThingStore.shared.load(cc)
        for _ in 0 ..< 100 where ThingStore.shared.things(cc) == nil && ThingStore.shared.busy(cc) { try? await Task.sleep(for: .milliseconds(100)) }
        let picks = (ThingStore.shared.things(cc) ?? []).enumerated().filter { _, o in
            guard !o.photo.isEmpty, PlacePageState.photo(o.photo) != nil,
                  !["station", "stay", "route", "event", "city", "area"].contains(o.kindName),
                  // (never an airport, filed as a spot: Lisbon's third highlight was its airport, 26 Nov)
                  !["airport", "aeroporto", "aeropuerto", "aéroport", "flughafen", "aeroport"].contains(where: { o.name.lowercased().contains($0) }),
                  // (nor the water the town stands on: a river, a harbour)
                  !o.isWaterAround, !o.isTownItself
            else { return false }
            let p = EqualEarth.unproject(SIMD2(Double(o.at.x), Double(o.at.y)))
            let dy = (p.lat - lat) * 111.2, dx = (p.lon - lon) * 111.2 * cos(lat * .pi / 180)
            // (a small town's view too: a known mountain or lake within 12 km, 3 Dec walk: Hallstatt's
            // had its museum and ossuary and not the Dachstein over it; a city's landmarks stay a suburb's own city's)
            return dx * dx + dy * dy <= reach * reach
                || (reach < 12 && dx * dx + dy * dy <= 144 && o.fame >= 2 && ["mountain", "water"].contains(o.kindName)
                    // (a canal is a city's street of water, not a view)
                    && !(o.name + " " + o.line).lowercased().contains("canal"))
                // (and a world-famous sight within 12 km whose nearest town is this one, as Angkor Wat for Siem Reap;
                // a suburb's neighbour city stays nearer its own landmarks)
                || (reach < 12 && dx * dx + dy * dy <= 144 && o.fame >= 3 && {
                    guard let h = TownIndex.shared.nearest(lat: p.lat, lon: p.lon, count: 12).first(where: { $0.people >= 1000 }) else { return false }
                    let hy = (h.lat - lat) * 111.2, hx = (h.lon - lon) * 111.2 * cos(lat * .pi / 180)
                    return hx * hx + hy * hy <= 4
                }())
        }
        // (as well known, the sights file's own order, as a region's)
        .sorted { a, b in
            let sa = PlacePageState.isStudy(a.element.name), sb = PlacePageState.isStudy(b.element.name)
            let va = PlacePageState.isVenue(a.element.name, a.element.line) || PlacePageState.isEatery(a.element.line),
                vb = PlacePageState.isVenue(b.element.name, b.element.line) || PlacePageState.isEatery(b.element.line)
            return sa != sb ? !sa : va != vb ? !va : a.element.fame != b.element.fame ? a.element.fame > b.element.fame : a.offset < b.offset
        }
        .map(\.element)
        // (one card a place, 3 Dec walk: Rio's Corcovado came right after Christ the Redeemer, which stands on it, and
        // Beijing's Tiananmen after Tiananmen Square): a mountain or a piece of nature within 300 m of a sight already
        // kept is that sight's ground, and a name all of whose words are in a kept one's within 1 km reads as it again
        .reduce(into: [ThingStore.Thing]()) { kept, o in
            func words(_ n: String) -> Set<String> { Set(n.townFolded.split(whereSeparator: { !$0.isLetter }).map(String.init)) }
            let p = EqualEarth.unproject(SIMD2(Double(o.at.x), Double(o.at.y))), w = words(o.name)
            let again = kept.contains { k in
                let q = EqualEarth.unproject(SIMD2(Double(k.at.x), Double(k.at.y)))
                let dy = (q.lat - p.lat) * 111.2, dx = (q.lon - p.lon) * 111.2 * cos(p.lat * .pi / 180), d2 = dx * dx + dy * dy
                return (["mountain", "nature"].contains(o.kindName) && d2 <= 0.09) || (d2 <= 1 && !w.isEmpty && w.isSubset(of: words(k.name)))
            }
            if !again { kept.append(o) }
        }
        // (three towers at most, and none named by its street address, before the town's other sights, 3 Dec walk:
        // a city's list could otherwise be mostly office towers)
        .towersLast
        .prefix(8)
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Dates.locale
        var seen = Set(picks.map(\.id))
        // (in no thing of this country's: the Matterhorn and Mont Blanc are Italy's things, and Zermatt's and Chamonix's
        // pages left them out as some country's)
        let mine = Set((ThingStore.shared.things(cc) ?? []).map(\.id))
        let extra = ["peaks", "famouslakes", "famousislands", "parks", "landmarks"].flatMap { id in
            (CollectionStore.shared.collection(id)?.items ?? []).filter { i in
                guard i.fame == 3, !i.photo.isEmpty else { return false }
                let p = EqualEarth.unproject(SIMD2(Double(i.at.x), Double(i.at.y)))
                let dy = (p.lat - lat) * 111.2, dx = (p.lon - lon) * 111.2 * cos(lat * .pi / 180)
                // (a peak, lake or park within 12 km of a small town is its view: Zermatt's Matterhorn, 8.6 km off, and
                // Chamonix's Mont Blanc, 3 Dec walk, both pages had no highlights at all)
                let far = id == "landmarks" || id == "famousislands" ? reach : max(reach, 12)
                return dx * dx + dy * dy <= far * far && PlacePageState.photo(i.photo) != nil && !mine.contains(i.id)
            }
        }.filter { seen.insert($0.id).inserted }
        // ONE CARD A PLACE (3 Dec walk: New York's second was Liberty Island, the statue's own island, right after the
        // Statue of Liberty): an island, park, lake or peak within 1 km of a sight already picked that shares a word of
        // its name of five letters or more, not a kind word, is that sight's place again (Paris's Île de la Cité, which
        // shares no such word with Notre-Dame, stays)
        .filter { i in
            let common: Set<String> = ["island", "islands", "church", "museum", "palace", "tower", "square", "bridge", "garden",
                                       "gardens", "national", "street", "temple", "mosque", "cathedral", "basilica", "castle",
                                       "saint", "great", "royal", "house", "building", "center", "centre", "market", "station",
                                       "memorial", "monument", "mount", "mountain", "river", "valley", "beach"]
            func words(_ n: String) -> Set<String> {
                Set(n.townFolded.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 5 && !common.contains($0) })
            }
            let p = EqualEarth.unproject(SIMD2(Double(i.at.x), Double(i.at.y))), w = words(i.name)
            return !picks.contains { k in
                let q = EqualEarth.unproject(SIMD2(Double(k.at.x), Double(k.at.y)))
                let dy = (q.lat - p.lat) * 111.2, dx = (q.lon - p.lon) * 111.2 * cos(p.lat * .pi / 180)
                return dx * dx + dy * dy <= 1 && !words(k.name).isDisjoint(with: w)
            }
        }
        // (the nearest two: the sets are in their own order, the peaks by height, and Zermatt's were the Dom and the
        // Weisshorn before the Matterhorn, nearer than both)
        .sorted { a, b in
            func d(_ i: CollectionStore.Item) -> Double {
                let p = EqualEarth.unproject(SIMD2(Double(i.at.x), Double(i.at.y)))
                let dy = (p.lat - lat) * 111.2, dx = (p.lon - lon) * 111.2 * cos(lat * .pi / 180)
                return dx * dx + dy * dy
            }
            return d(a) < d(b)
        }
        .prefix(2).map { (i: CollectionStore.Item) -> PlacePageState.Highlight in
            let name: String = PlacePageState.upFirst(i.name)
            let high: String = i.height > 0 ? Units.height(m: Double(i.height)) + " high" : ""   // (the phone's units, critic 17 Dec)
            return PlacePageState.Highlight(id: i.id, name: name, line: high, photo: PlacePageState.photo(i.photo))
        }
        // (after the city's best known sight: Paris opened on the Île de la Cité before the Eiffel Tower)
        var all = picks.map { o in
            return PlacePageState.Highlight(id: o.id, name: PlacePageState.upFirst(o.name), line: PlacePageState.cardLine(o), photo: PlacePageState.photo(o.photo))
        }
        all.insert(contentsOf: extra, at: min(1, all.count))
        // (never the place itself: Prague's first highlight was Prague, 26 Nov)
        let own = name.townFolded
        return Array(all.filter { $0.name.townFolded != own }.prefix(8))
    }
    fileprivate func loadSmallTown(_ cc: String, id: String, near all: [[String: Any]]) async {
        guard let t = TownIndex.shared.hit(id), key.id == id else { return }
        var out = PlacePageState.Facts()
        if t.people > 0 { out.rows.append(("People", PlacePageState.big(Double(t.people)))) }
        let k = cos(t.lat * .pi / 180)
        let near = all.min { a, b in
            func d(_ x: [String: Any]) -> Double {
                guard let ll = x["ll"] as? [NSNumber], ll.count == 2 else { return .infinity }
                let dy = ll[0].doubleValue - t.lat, dx = (ll[1].doubleValue - t.lon) * k
                return dy * dy + dx * dx
            }
            return d(a) < d(b)
        }
        var zone = (near?["tz"] as? String).flatMap(TimeZone.init(identifier:))
        if zone == nil { zone = await Self.zone(lat: t.lat, lon: t.lon) }
        if let tz = zone {
            // (its zone, not a time: the page shows it as a clock that keeps going, 26 Nov walk: Paris read 15:23 at 15:24,
            // and a page kept from before showed the hour it was first opened)
            out.rows.append(("Local time", PlacePageState.zoneMark + tz.identifier))
        }
        if let intro = await PlacePageState.guideIntro(cc, name: t.name, lat: t.lat, lon: t.lon, others: TownIndex.shared.otherNames(id)) {
            out.prose = PlacePageState.cut(PlacePageState.plain(intro, name: t.name), 620); out.proseWikivoyage = true
        }
        let thin = out.proseWikivoyage && out.prose.count < 100
        if out.prose.isEmpty || thin, let w = await PlacePageState.wikipediaIntro(wd: nil, name: t.name, lat: t.lat, lon: t.lon,
                                                                                   within: [t.region, PlacePageState.countryName(cc)]),
           !thin || w.count > out.prose.count {
            out.prose = PlacePageState.cut(w, 620); out.proseWikipedia = true; out.proseWikivoyage = false
        }
        // (its highlights, 5 km round it as a smaller city's, and its photo the first of them's: Hallstatt, Positano and Zermatt opened bare)
        out.highlights = await nearHighlights(cc, lat: t.lat, lon: t.lon, reach: 5)
        // (and its guide's things to see and do, as a bigger town's: Banff's guide lists 132, Göreme's its open-air
        // museum, and their pages had no Activities)
        let reach = (lat: t.lat, lon: t.lon, km: 5.0)
        ThingStore.shared.load(cc)
        for _ in 0 ..< 60 where ThingStore.shared.things(cc) == nil && ThingStore.shared.busy(cc) { try? await Task.sleep(for: .milliseconds(100)) }
        let things = ThingStore.shared.things(cc) ?? []
        out.activities = PlacePageState.oneEach(PlacePageState.knownFirst(await PlacePageState.activities(cc, town: t.name, near: reach, others: TownIndex.shared.otherNames(id)),
                                                                          things: things, perTown: .max, near: reach), things: things)
            .map { PlacePageState.Activity(name: PlacePageState.withoutPlace($0.name, t.name), line: $0.line, wd: $0.wd) }
        if out.photo == nil { out.photo = await PlacePageState.wikipediaPhoto(wd: nil, name: t.name, lat: t.lat, lon: t.lon, within: [t.region, PlacePageState.countryName(cc)]) }
        if out.photo == nil { out.photo = out.highlights.lazy.compactMap { $0.photo }.first }
        guard key.id == id, !out.rows.isEmpty || !out.prose.isEmpty else { return }
        facts = out
        settled = true
    }

    /// A REGION'S FACTS (16.4.5: People, Area, Capital, its parent) from the server's regions (level 1, by ISO code)
    fileprivate func loadRegion(_ cc: String, code: String) async {
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let me = fold(name)
        guard case .ok(let d) = await Servers.data.file("regions/\(cc).json"),
              let all = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let r = (all[code] as? [String: Any]) ?? all.values.compactMap({ $0 as? [String: Any] }).first(where: { v in
                  ((v["u"] as? [String]) ?? []).contains { fold($0) == me } || (v["n"] as? String).map(fold) == me
              }), (self.code ?? "") == code else { return }
        var out = PlacePageState.Facts()
        // (a record that is another thing of its name, a park, a mountain: none of its words, photo or figures; its
        // cities and sights still found by its own name)
        let sound = PlacePageState.recordSound(r)
        if sound, let desc = r["d"] as? String { out.prose = desc.prefix(1).uppercased() + desc.dropFirst() + "." }
        // its photo (Wikidata's) and, where Wikivoyage has an article for it, that article's opening words in place
        // of the one-line description
        out.photo = sound ? PlacePageState.photo(r["img"]) : nil
        if sound, let n = r["n"] as? String, let ll = r["ll"] as? [NSNumber], ll.count == 2,
           let intro = await PlacePageState.guideIntro(cc, name: n, lat: ll[0].doubleValue, lon: ll[1].doubleValue, within: 150) {
            out.prose = PlacePageState.cut(PlacePageState.plain(intro, name: n), 620); out.proseWikivoyage = true
        }
        // (no guide's article, only the one line of what it is: Wikipedia's opening, its article standing within 150 km,
        // 26 Nov: Andalusia had only its one line)
        // (and a guide's opening too short to say more than what it is, where Wikipedia's says more)
        if sound, !out.proseWikivoyage || out.prose.count < 100, let ll = r["ll"] as? [NSNumber], ll.count == 2,
           let w = await PlacePageState.wikipediaIntro(wd: r["wd"] as? String, name: (r["n"] as? String) ?? name,
                                                       lat: ll[0].doubleValue, lon: ll[1].doubleValue, within: [PlacePageState.countryName(cc)]),
           !out.proseWikivoyage || w.count > out.prose.count {
            out.prose = PlacePageState.cut(w, 620); out.proseWikipedia = true; out.proseWikivoyage = false
        }
        if sound, let p = r["pop"] as? NSNumber { out.rows.append(("People", PlacePageState.big(p.doubleValue))) }
        if sound, let a = r["area"] as? NSNumber { out.rows.append(("Area", PlacePageState.areaWords(a.doubleValue))) }
        if sound, let c = r["cap"] as? String { out.rows.append(("Capital", c)) }
        // ITS CITIES: the country's cities whose region is this one (by its record's name, its own, or the names its
        // record was matched by), the most peopled first, as a country's page lists them
        var cityAsk: [PlaceKey: CityAsk] = [:]
        var names = Set([me] + ((r["u"] as? [String]) ?? []).map(fold))
        if let n = r["n"] as? String { names.insert(fold(n)) }
        if case .ok(let cd) = await Servers.data.file("cities/\(cc).json"),
           let cities0 = try? JSONSerialization.jsonObject(with: cd) as? [[String: Any]] {
            let cities = PlacePageState.withoutDistricts(cities0)
            let biggest = PlacePageState.biggest(cities0)
            out.cities = cities.compactMap { t in
                guard let n = t["n"] as? String, let rr = t["r"] as? String, names.contains(fold(rr)), !PlacePageState.notACity(t) else { return nil }
                let ll = t["ll"] as? [NSNumber]
                if let ll, ll.count == 2 { cityAsk[townKey(cc, t, name: n, biggest: biggest)] = (n, ll[0].doubleValue, ll[1].doubleValue, rr) }
                return PlacePageState.Inside(key: townKey(cc, t, name: n, biggest: biggest), name: n, line: "", code: nil,
                              at: ll.flatMap { $0.count == 2 ? EqualEarth.project(lon: $0[1].doubleValue, lat: $0[0].doubleValue) : nil },
                              photo: PlacePageState.photo(t["img"]) ?? "")
            }
        }
        if out.photo == nil {
            let cap = (r["cap"] as? String).map(fold)
            out.photo = (out.cities.first { cap != nil && fold($0.name) == cap && !$0.photo.isEmpty }
                         ?? out.cities.first { !$0.photo.isEmpty }).map(\.photo)
        }
        // ITS HIGHLIGHTS: the best known sights with a photo inside its own outline (its units' rings, even-odd), as
        // cards like a country's World Heritage
        var rings: [[SIMD2<Double>]] = []
        for lv in RegionCatalog.shared.used(cc) {
            if let f = await RegionCatalog.shared.fetch(cc, row: lv.row) {
                let mine = f.units.filter { $0.id == key.id }
                if !mine.isEmpty { rings = mine.flatMap(\.rings); break }
            }
        }
        if !rings.isEmpty {
            ThingStore.shared.load(cc)
            // (the United States' sights take longer than four seconds to come: ten)
            for _ in 0 ..< 100 where ThingStore.shared.things(cc) == nil && ThingStore.shared.busy(cc) { try? await Task.sleep(for: .milliseconds(100)) }
            let east = rings.contains { r in r.contains { $0.x > 180 } }
            func inside(_ p0: SIMD2<Double>) -> Bool {
                let p = east && p0.x < 0 ? SIMD2(p0.x + 360, p0.y) : p0
                var odd = false
                for r in rings where r.count > 2 {
                    var j = r.count - 1
                    for i in 0 ..< r.count {
                        let a = r[i], b = r[j]
                        if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { odd.toggle() }
                        j = i
                    }
                }
                return odd
            }
            // (not on a speck of it far out at sea: a sight more than eight times its main land's width from that land,
            // and over 500 km, is left out; islands a few widths out stay)
            let main = rings.max { a, b in
                func size(_ r: [SIMD2<Double>]) -> Double {
                    guard r.count > 2 else { return 0 }
                    var s = 0.0
                    for i in r.indices { let p = r[i], q = r[(i + 1) % r.count]; s += p.x * q.y - q.x * p.y }
                    return abs(s)
                }
                return size(a) < size(b)
            } ?? []
            let lo = main.reduce(SIMD2<Double>(.infinity, .infinity)) { SIMD2(min($0.x, $1.x), min($0.y, $1.y)) }
            let hi = main.reduce(SIMD2<Double>(-.infinity, -.infinity)) { SIMD2(max($0.x, $1.x), max($0.y, $1.y)) }
            func farOut(_ p0: SIMD2<Double>) -> Bool {
                guard main.count > 2 else { return false }
                let p = east && p0.x < 0 ? SIMD2(p0.x + 360, p0.y) : p0
                let k = cos((lo.y + hi.y) / 2 * .pi / 180) * 111.2
                let width = ((hi.x - lo.x) * k * (hi.x - lo.x) * k + (hi.y - lo.y) * 111.2 * (hi.y - lo.y) * 111.2).squareRoot()
                let dx = max(lo.x - p.x, 0, p.x - hi.x) * k, dy = max(lo.y - p.y, 0, p.y - hi.y) * 111.2
                let off = (dx * dx + dy * dy).squareRoot()
                return off > 500 && off > 8 * width
            }
            let picks = (ThingStore.shared.things(cc) ?? []).enumerated().filter { _, o in
                !o.photo.isEmpty && PlacePageState.photo(o.photo) != nil && !["station", "stay", "route", "event", "city", "area"].contains(o.kindName)
                    // (no river flowing through, no town filed as a sight, no name a card cannot hold, as a country's)
                    && !o.isWaterAround && !o.isTownItself && !o.hasUnbreakableName
            }
            .sorted { a, b in
                let sa = PlacePageState.isStudy(a.element.name), sb = PlacePageState.isStudy(b.element.name)
                let va = PlacePageState.isVenue(a.element.name, a.element.line), vb = PlacePageState.isVenue(b.element.name, b.element.line)
                return sa != sb ? !sa : va != vb ? !va : a.element.fame != b.element.fame ? a.element.fame > b.element.fame : a.offset < b.offset
            }
            .map(\.element)
            .lazy.filter { o in
                let ll = EqualEarth.unproject(SIMD2(Double(o.at.x), Double(o.at.y)))
                return inside(SIMD2(ll.lon, ll.lat)) && !farOut(SIMD2(ll.lon, ll.lat))
            }
            .prefix(8)
            var all: [PlacePageState.Highlight] = picks.map { o in
                // (Wikidata's line starts small,: a capital, as a sentence under a name)
                return PlacePageState.Highlight(id: o.id, name: PlacePageState.upFirst(o.name), line: PlacePageState.cardLine(o), photo: PlacePageState.photo(o.photo))
            }
            let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Dates.locale
            var seen = Set(all.map(\.id))
            let extra = ["parks", "peaks", "famouslakes", "famousislands", "landmarks"].flatMap { id in
                (CollectionStore.shared.collection(id)?.items ?? []).filter { i in
                    guard i.fame == 3, !i.photo.isEmpty, i.cc == cc.lowercased() || i.ccs.contains(cc.lowercased()) else { return false }
                    let ll = EqualEarth.unproject(SIMD2(Double(i.at.x), Double(i.at.y)))
                    return inside(SIMD2(ll.lon, ll.lat)) && !farOut(SIMD2(ll.lon, ll.lat)) && PlacePageState.photo(i.photo) != nil && ThingStore.shared.thing("wd:" + i.id) == nil
                }
            }.filter { seen.insert($0.id).inserted }.prefix(2).map { (i: CollectionStore.Item) -> PlacePageState.Highlight in
                let name: String = PlacePageState.upFirst(i.name)
                let high: String = i.height > 0 ? Units.height(m: Double(i.height)) + " high" : ""   // (the phone's units, critic 17 Dec)
                return PlacePageState.Highlight(id: i.id, name: name, line: high, photo: PlacePageState.photo(i.photo))
            }
            all.insert(contentsOf: extra, at: min(1, all.count))
            // (one card a place: a name whose words, the World Heritage label aside, are all in a kept card's or hold
            // all of them reads as that card again)
            all = all.reduce(into: []) { kept, h in
                func words(_ n: String) -> Set<String> {
                    Set(n.townFolded.split(whereSeparator: { !$0.isLetter }).map(String.init)).subtracting(["world", "heritage", "site", "sites"])
                }
                let w = words(h.name)
                if w.count >= 2, kept.contains(where: { k in let v = words(k.name); return v.count >= 2 && (w.isSubset(of: v) || v.isSubset(of: w)) }) { return }
                // (its name without the World Heritage label)
                let n = h.name.replacingOccurrences(of: #" (World Heritage Site|UNESCO World Heritage Site)$"#, with: "", options: .regularExpression)
                var h2 = PlacePageState.Highlight(id: h.id, name: n.isEmpty ? h.name : n, line: h.line, photo: h.photo)
                h2.shared = h.shared
                kept.append(h2)
            }
            out.highlights = Array(all.prefix(8))
            // ITS ACTIVITIES, as a country's and a town's page have them: the country's rows in the country's order
            // whose sight lies inside its outline, or, with no sight to place a row, whose town is one of its cities
            var mainCities: [String] = []
            if case .ok(let cd) = await Servers.data.file("country/\(cc).json"),
               let cj = try? JSONSerialization.jsonObject(with: cd) as? [String: Any] {
                mainCities = ((cj["guide"] as? [String: Any])?["cities"] as? [[String: Any]])?.compactMap { $0["n"] as? String } ?? []
            }
            let things = ThingStore.shared.things(cc) ?? []
            let towns = Set(out.cities.map { $0.name.townFolded })
            let acts = PlacePageState.oneEach(PlacePageState.knownFirst(await PlacePageState.activities(cc, town: nil, first: mainCities),
                                                                        things: things), things: things)
            out.activities = acts.filter { a in
                if let wd = a.wd, let t = ThingStore.shared.thing(wd)?.thing {
                    let ll = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
                    return inside(SIMD2(ll.lon, ll.lat))
                }
                let at = ActivitiesList.where_(a.line).townFolded
                return !at.isEmpty && towns.contains(at)
            }
        }
        if out.photo == nil { out.photo = out.highlights.lazy.compactMap { $0.photo }.first }
        facts = out
        settled = true
        await lookCityPhotos(cc, ask: cityAsk)
    }

}

extension PlacePageState {
    /// A PLACE'S OPENING WORDS: its own Wikivoyage article, found in the country's index by its title (the place's
    /// name, or its name with a bracket after it,) and lying within `within` km of it (25 for a town, more for a
    /// region, whose point is its middle); the nearest if several. Nil when it has none, or the article has no intro.
    /// `others`: its other names, folded
    static func guideIntro(_ cc: String, name: String, lat: Double, lon: Double, within: Double = 25, others: [String] = []) async -> String? {
        let wanted = Set(others)
        func km(_ a: Double, _ b: Double) -> Double {
            let p = Double.pi / 180
            let x = (b - lon) * p * cos((a + lat) / 2 * p), y = (a - lat) * p
            return (x * x + y * y).squareRoot() * 6371
        }
        // (the United Kingdom's articles are filed by its four nations: London is in gb-eng)
        let files = cc == "gb" ? ["gb", "gb-eng", "gb-sct", "gb-wls", "gb-nir"] : [cc]
        var best: (file: String, key: String, km: Double)?
        for file in files {
            guard case .ok(let d) = await Servers.data.file("placeindex/\(file).json"),
                  let rows = try? JSONSerialization.jsonObject(with: d) as? [[Any]] else { continue }
            for r in rows where r.count >= 6 {
                guard let title = r[0] as? String,
                      title == name || title.hasPrefix(name + " (")
                        || (!wanted.isEmpty && wanted.contains(String(title.split(separator: " (").first ?? "").townFolded)),
                      let a = (r[3] as? NSNumber)?.doubleValue, let b = (r[4] as? NSNumber)?.doubleValue, let key = r[5] as? String else { continue }
                // (its own name first: another name's guide counts as 10 km further)
                let own = title == name || title.hasPrefix(name + " (")
                let k = km(a, b) + (own ? 0 : 10)
                if k < within + (own ? 0 : 10), k < (best?.km ?? .infinity) { best = (file, key, k) }
            }
        }
        guard let file = best?.file, let key = best?.key, case .ok(let pd) = await Servers.data.file("place/\(file)/\(key).json"),
              let j = try? JSONSerialization.jsonObject(with: pd) as? [String: Any],
              let intro = (j["g"] as? [String: Any])?["intro"] as? String, !intro.isEmpty else { return nil }
        return uncaptioned(intro, name: name)
    }
    static func uncaptioned(_ s: String, name: String) -> String {
        var t = s
        if let r = t.range(of: "]]"), t.distance(from: t.startIndex, to: r.lowerBound) < 300 {
            t = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        if t.hasPrefix("thumb ") { t = String(t.dropFirst(6)) }
        let head = t.prefix(300)
        // (only marks that open the text: one later on,, is the cleaner's below)
        let opens = head.firstIndex(of: "|").map { head.distance(from: head.startIndex, to: $0) < 30 } ?? false
        if opens, t.hasPrefix("thumb|") || head.contains("px|") || head.contains("thumb|"), let bar = head.range(of: "|", options: .backwards) {
            let rest = String(t[bar.upperBound...])
            let n = NSRegularExpression.escapedPattern(for: name)
            if let r = rest.range(of: "\\b" + n + "( \\(| is | was | are |, )", options: .regularExpression),
               let start = rest[..<r.lowerBound].isEmpty ? nil : Optional(r.lowerBound) {
                t = String(rest[start...])
            } else { t = rest }
        }
        // (its own name dropped before "is":)
        if t.hasPrefix("is ") || t.hasPrefix("are ") { t = name + " " + t }
        t = unmarked(t)
        return t.isEmpty ? s : t
    }
    nonisolated static func unmarked(_ s: String) -> String {
        func re(_ x: String, _ p: String, _ w: String) -> String { x.replacingOccurrences(of: p, with: w, options: .regularExpression) }
        var t = s
        t = re(t, "\\{\\{[^{}]*(\\{[^{}]*\\}[^{}]*)*\\}\\}\\}?", "")
        t = re(re(t, "\\[\\[[^\\]|]*\\|([^\\]]*)\\]\\]", "$1"), "\\[\\[([^\\]]*)\\]\\]", "$1")
        t = re(t, "\\(?\\[?https?://[^\\s\\])]*\\s*\\]?\\)?", "")
        while let r = t.range(of: "]]") {
            let before = t[..<r.lowerBound]
            if let dot = before.range(of: ". ", options: .backwards), before.distance(from: dot.upperBound, to: before.endIndex) < 200 {
                t.removeSubrange(dot.upperBound..<r.upperBound)
            } else { t.removeSubrange(r) }
        }
        if let r = t.range(of: "(\\d+px\\||thumb\\||right\\||left\\||upright\\||center\\||noborder\\|)+", options: .regularExpression) {
            let before = t[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let after = t[r.upperBound...]
            if let next = after.range(of: "\\s(This|These|The|It|Its|In|During|There|With|Since|Located|Founded|Today|Once|From)\\s", options: .regularExpression),
               after.distance(from: after.startIndex, to: next.lowerBound) < 150, after.distance(from: after.startIndex, to: next.lowerBound) > 2 {
                t = before + " " + after[after.index(after: next.lowerBound)...]
            } else {
                t = before.count >= 60 || before.hasSuffix(".") ? before : String(after)
            }
        }
        // (an empty bracket goes with the space before it, before the spaces are closed up: removed last, it left two
        // spaces where it stood)
        t = re(re(re(re(t, "\\[\\[|\\]\\]", ""), "\\s*\\( *\\)", ""), " {2,}", " "), " ([.,;:)])", "$1")
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func activities(_ cc: String, town: String?, first: [String] = [], near: (lat: Double, lon: Double, km: Double)? = nil,
                           others: [String] = []) async -> [Activity] {
        // (kept once worked out, beside the listings file's own size: the same file gives the same rows)
        let key = firstKey(first)
        let keep = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("activities").appendingPathComponent("\(cc)-\(key).json")
        // a country's rows ready-made by the data server (its file a few hundred rows, not the whole guide: the United
        // States' guide is 11.5 MB and took 2.5 s to read and rank the first time): taken when it was made for the
        // same main cities
        // (the guides that are places, by the guide index: a topic's title is no place to put on a row)
        let places = town == nil ? await placeTitles(cc) : []
        if town == nil, case .ok(let pd) = await Servers.data.file("native/activities/\(cc).json"),
           let j = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], j["first"] as? String == key,
           let rows = j["rows"] as? [[String]] {
            return Self.settled(rows.compactMap { $0.count == 3 && !isTicket($0[0]) ? activity($0[0], line: Self.readyLine($0[2], wd: $0[1], places: places), wd: $0[1].isEmpty ? nil : $0[1]) : nil })
        }
        guard case .ok(let d) = await Servers.data.file("listings/\(cc).json") else { return [] }
        // (a town's rows are never kept: its file name has no town in it, and a town's few rows come fast)
        if town == nil, let k = try? Data(contentsOf: keep), let j = try? JSONSerialization.jsonObject(with: k) as? [String: Any],
           (j["bytes"] as? NSNumber)?.intValue == d.count, let rows = j["rows"] as? [[String]] {
            return rows.compactMap { $0.count == 2 ? activity($0[0], line: Self.readyLine($0[1], wd: "", places: places), wd: nil) : nil }
        }
        var things: Data?
        if case .ok(let td) = await Servers.data.file(ThingStore.file(cc)) { things = td }
        // (a town's: which guide each guide is filed under, from the guide index, so only its own count)
        var parent: [String: String] = [:]
        if town != nil {
            for file in cc == "gb" ? ["gb", "gb-eng", "gb-sct", "gb-wls", "gb-nir"] : [cc] {
                guard case .ok(let pd) = await Servers.data.file("placeindex/\(file).json"),
                      let rows = try? JSONSerialization.jsonObject(with: pd) as? [[Any]] else { continue }
                for r in rows where r.count >= 3 { if let t = r[0] as? String, let p = r[2] as? String { parent[t] = p } }
            }
        }
        let rows = await Task.detached(priority: .userInitiated) { [parent] in
            Self.activityRows(d, things, town: town, first: first, near: near, others: others, parent: parent)
        }.value
        let out = Self.settled(rows.map { Self.activity($0.name, line: town == nil ? Self.readyLine($0.line, wd: "", places: places) : $0.line, wd: $0.wd) })
        // (kept only when worked out whole: ranked by the things file, the spellings checked; a list made without
        // them was kept for good)
        if town == nil, out.count > 50, things != nil, ThingIndex.shared.ready,
           let j = try? JSONSerialization.data(withJSONObject: ["bytes": d.count, "rows": out.map { [$0.name, $0.line] }] as [String: Any]) {
            try? FileManager.default.createDirectory(at: keep.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? j.write(to: keep, options: .atomic)
        }
        return out
    }

    /// the main cities' mark (FNV-1a of their names, in order): a list made for other cities is not this one
    nonisolated static func firstKey(_ first: [String]) -> String {
        var h: UInt64 = 14695981039346656037
        for b in first.joined(separator: ",").utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }

    #if DEBUG && targetEnvironment(simulator)
    /// THE DATA SERVER'S READY-MADE ACTIVITIES (debug, Simulator: the test driver's `action build.activities`): every
    /// country's rows worked out by the same code the page uses, written into the server folder on the Mac
    /// (native/activities/<cc>.json, gzipped there after, as the server's files are)
    nonisolated static func buildActivitiesFiles() async {
        guard let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"],
              case .ok(let cd) = await Servers.data.file("countries.json"),
              let cs = try? JSONSerialization.jsonObject(with: cd) as? [[String: Any]] else { return }
        let dir = URL(fileURLWithPath: home + "/Library/Mobile Documents/com~apple~CloudDocs/wya?!/server/public.nosync/v1/native/activities")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var made = 0
        for c in cs {
            guard let cc = c["cc"] as? String, case .ok(let d) = await Servers.data.file("listings/\(cc).json") else { continue }
            var first: [String] = []
            if case .ok(let jd) = await Servers.data.file("country/\(cc).json"),
               let j = try? JSONSerialization.jsonObject(with: jd) as? [String: Any] {
                first = ((j["guide"] as? [String: Any])?["cities"] as? [[String: Any]])?.compactMap { $0["n"] as? String } ?? []
            }
            var things: Data?
            if case .ok(let td) = await Servers.data.file(ThingStore.file(cc)) { things = td }
            // (only a list ranked by the things file and long enough to be the country's, as the page itself keeps)
            guard things != nil else { continue }
            let rows = activityRows(d, things, town: nil, first: first)
            guard rows.count > 50 else { continue }
            let j: [String: Any] = ["first": firstKey(first), "rows": rows.map { [$0.name, $0.wd ?? "", $0.line] }]
            if let out = try? JSONSerialization.data(withJSONObject: j) {
                try? out.write(to: dir.appendingPathComponent("\(cc).json"))
                made += 1
            }
        }
        NSLog("wya activities built: %d countries", made)
    }
    #endif

    /// A ROW PUT UNDER THE GUIDE THAT LISTED IT, NOT WHERE IT IS (a big city's guide lists its day trips): a row whose
    /// thing stands more than 70 km from the city it names (the nearest city of that name) takes the country's nearest
    /// city within 40 km of the thing, else, past 100 km, no place. Kept as the guide has it: a thing whose own words
    /// name the town (some countries' cities are whole prefectures); one over 300 km off, a namesake town the cities
    /// file lacks. A river's or a range's point is anywhere along it: no town, only none
    static func placedNear(_ acts: [Activity], cities: [Inside], things: [ThingStore.Thing]) -> [Activity] {
        let byID = Dictionary(things.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var cityAt: [String: [SIMD2<Float>]] = [:]
        for c in cities { if let at = c.at { cityAt[c.name.townFolded, default: []].append(at) } }
        func km(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Double {
            let p = EqualEarth.unproject(SIMD2(Double(a.x), Double(a.y))), q = EqualEarth.unproject(SIMD2(Double(b.x), Double(b.y)))
            let r = Double.pi / 180, dla = (q.lat - p.lat) * r, dlo = (q.lon - p.lon) * r
            let h = sin(dla / 2) * sin(dla / 2) + cos(p.lat * r) * cos(q.lat * r) * sin(dlo / 2) * sin(dlo / 2)
            return 6371 * 2 * asin(min(1, sqrt(h)))
        }
        return acts.map { a in
            guard let q = a.wd, let t = byID[q] else { return a }
            let parts = a.line.components(separatedBy: " \u{00B7} ")
            guard parts.count > 1 || !parts[0].hasSuffix(".") else { return a }
            let head = parts[0].replacingOccurrences(of: #"\s+\([^()]+\)$"#, with: "", options: .regularExpression)
            guard let named = cityAt[head.townFolded], !(t.name + " " + t.line).townFolded.contains(head.townFolded) else { return a }
            let d = named.map { km(t.at, $0) }.min() ?? 0
            let spread = t.kindName == "water" || t.kindName == "mountain"
            guard d > 70, d <= 300 || spread else { return a }
            let rest = parts.dropFirst().joined(separator: " \u{00B7} ")
            let near = cities.compactMap { c in c.at.map { (c.name, km(t.at, $0)) } }.min { $0.1 < $1.1 }
            if !spread, let near, near.1 <= 40 {
                return Activity(name: a.name, line: rest.isEmpty ? near.0 : near.0 + " \u{00B7} " + rest, wd: a.wd)
            }
            guard spread || d > 100 else { return a }
            // (the guide's sentence kept for the page's search; a short word left after it would read as a place)
            return Activity(name: a.name, line: rest.hasSuffix(".") ? rest : "", wd: a.wd)
        }
    }
    /// ONE ROW FOR ONE PLACE (26 Nov: France listed "Monsoreau Chateau" and "Château de Montsoreau-Musée d'art
    /// contemporain", one castle under two Wikidata ids and a misspelling): a row whose thing stands within 120 m of an
    /// earlier row's and shares a distinctive word with it (its name or its thing's; a letter's slip allowed in a long
    /// word) is that place again, and goes (120 m: St Peter's Basilica and its square, 250 m apart, both stay)
    static func oneEach(_ acts: [Activity], things: [ThingStore.Thing]) -> [Activity] {
        let generic: Set<String> = ["chateau", "castle", "museum", "musee", "museo", "church", "eglise", "iglesia", "chiesa",
                                    "cathedral", "cathedrale", "basilica", "basilique", "palace", "palais", "palazzo", "abbey",
                                    "abbaye", "saint", "sainte", "notre", "national", "garden", "jardin", "tower", "bridge",
                                    "square", "place", "street", "river", "temple", "mosque", "monastery", "house", "maison",
                                    "contemporain", "contemporary", "modern", "moderne", "historic", "royal", "grand", "great"]
        let byID = Dictionary(things.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func words(_ s: String) -> Set<String> {
            Set(s.townFolded.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 5 && !generic.contains($0) })
        }
        func alike(_ a: String, _ b: String) -> Bool {
            if a == b { return true }
            guard min(a.count, b.count) >= 7, abs(a.count - b.count) <= 1 else { return false }
            // one letter added, dropped or changed
            let x = Array(a), y = Array(b)
            var i = 0, j = 0, slips = 0
            while i < x.count && j < y.count {
                if x[i] == y[j] { i += 1; j += 1; continue }
                slips += 1
                if slips > 1 { return false }
                if x.count > y.count { i += 1 } else if y.count > x.count { j += 1 } else { i += 1; j += 1 }
            }
            return slips + (x.count - i) + (y.count - j) <= 1
        }
        var kept: [(lat: Double, lon: Double, words: Set<String>)] = []
        var out: [Activity] = []
        for a in acts {
            guard let q = a.wd, let t = byID[q] else { out.append(a); continue }
            let p = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
            let w = words(a.name).union(words(t.name))
            let again = kept.contains { k in
                let dy = (k.lat - p.lat) * 111.2, dx = (k.lon - p.lon) * 111.2 * cos(p.lat * .pi / 180)
                return dx * dx + dy * dy < 0.12 * 0.12 && k.words.contains { kw in w.contains { alike(kw, $0) } }
            }
            if again { continue }
            kept.append((p.lat, p.lon, w))
            out.append(a)
        }
        return out
    }
    /// a country's best known sights first, in the order they are known: the rows of the best known sights (fame 3)
    /// by their place in the things file, no more than two from one town before every other town's; the rest as they were
    static func knownFirst(_ acts: [Activity], things: [ThingStore.Thing], perTown: Int = 2,
                           near: (lat: Double, lon: Double, km: Double)? = nil) -> [Activity] {
        var at: [String: Int] = [:], what: [String: String] = [:]
        for (i, t) in things.enumerated() where t.fame >= 3 && at[t.id] == nil { at[t.id] = i; what[t.id] = t.line }
        // (never a place of study, a ground or a border marker lifted to the top for being well known, 26 Nov:
        // Thailand's opened on Chulalongkorn University again, Italy's second was a match at San Siro, Brazil's had its
        // Triple Point; they keep the later places the traveller's order gave them)
        let top = acts.enumerated().compactMap { e -> (i: Int, at: Int, a: Activity)? in
            // (by what the sight is too: Borussia Dortmund and Schalke 04 are "German football club")
            guard let wd = e.element.wd, let a = at[wd], push(e.element) == 0, !isVenue(e.element.name, what[wd] ?? ""),
                  (what[wd] ?? "").range(of: #"\b(football club|sports club|association football|university|basketball|hockey team|film festival)\b"#, options: [.regularExpression, .caseInsensitive]) == nil,
                  e.element.name.range(of: #"\b(triple point|tripoint|border|boundary)\b"#, options: [.regularExpression, .caseInsensitive]) == nil,
                  // (never a place that is gone: Paris's page led with La Bastille, a fortress torn down in 1789, 26 Nov walk)
                  (what[wd] ?? "").range(of: #"\b(former|demolished|destroyed|defunct)\b"#, options: [.regularExpression, .caseInsensitive]) == nil,
                  // (nor a whole river, too long to be a place to go: India's second was the Godavari River, its
                  // listing one town's name and nothing more; a waterfall on a river is still lifted)
                  (what[wd] ?? "").range(of: #"^(river|tributary)\b"#, options: [.regularExpression, .caseInsensitive]) == nil,
                  // (a town's page lifts only what is in the town: London's led with Windsor Castle, 35 km out, 26 Nov walk)
                  near.map({ n in
                      let p = EqualEarth.unproject(SIMD2(Double(things[a].at.x), Double(things[a].at.y)))
                      let dy = (p.lat - n.lat) * 111.2, dx = (p.lon - n.lon) * 111.2 * cos(n.lat * .pi / 180)
                      return dx * dx + dy * dy <= n.km * n.km
                  }) ?? true
            else { return nil }
            return (e.offset, a, e.element)
        }.sorted { $0.at != $1.at ? $0.at < $1.at : $0.i < $1.i }
        guard top.count > 1 else { return acts }
        let town = { (a: Activity) in a.line.components(separatedBy: " \u{00B7} ").first ?? a.line }
        var n: [String: Int] = [:], lead: [Activity] = [], later: [Activity] = []
        // (one tower or skyscraper among them, the rest later: Japan's first three were Tokyo Skytree, Tokyo Tower and
        // the Abeno Harukas, 26 Nov walk)
        var towers = 0
        for t in top {
            let c = town(t.a)
            let tower = (t.a.name + " " + (t.a.wd.flatMap { what[$0] } ?? ""))
                .range(of: #"\b(tower|skyscraper|skytree)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            if n[c, default: 0] < perTown, !(tower && towers >= 1) {
                lead.append(t.a); n[c, default: 0] += 1; if tower { towers += 1 }
            } else { later.append(t.a) }
        }
        let used = Set(top.map(\.i))
        return lead + later + acts.enumerated().filter { !used.contains($0.offset) }.map(\.element)
    }
    /// a place to eat or drink by its line (a burger restaurant, a pub): after a town's other sights, as a stadium
    /// is; a famous café still comes, later
    nonisolated static func isEatery(_ line: String) -> Bool {
        let l = line.prefix(1).lowercased() + line.dropFirst()
        return matches(eateryRx, l)
    }
    nonisolated private static let eateryRx = try! NSRegularExpression(pattern: #"^([a-z-]+ ){0,2}(restaurant|café|cafe|coffeehouse|bakery|pub|bar|nightclub|diner|pizzeria|steakhouse)\b"#)

    /// a sports ground (its name or Wikidata's line says so): as well known as a cathedral it still comes after it,
    /// as a sight to travel for A LIST OF THINGS TO DO IN A TRAVELLER'S ORDER: each venue six places further down,
    /// and a place of study or a visitors' office twenty
    nonisolated static func settled(_ acts: [Activity]) -> [Activity] {
        // (each row's place worked out once, not again in every comparison of the sort: France's page held the
        // screen still as it opened)
        let keys = acts.enumerated().map { $0.offset + push($0.element) }
        return acts.indices.sorted { a, b in keys[a] != keys[b] ? keys[a] < keys[b] : a < b }.map { acts[$0] }
    }
    nonisolated static func push(_ a: Activity) -> Int {
        // (a border marker too, 26 Nov: Brazil's seventh thing to do was its Triple Point)
        if isStudy(a.name) || matches(borderRx, a.name) { return 20 }
        return isVenue(a.name, a.line) ? 6 : 0
    }
    /// a place of study or a visitors' office: not what a traveller comes for
    nonisolated static func isStudy(_ name: String) -> Bool { matches(studyRx, name) }
    // (each pattern made once: given as a string to range(of:), it was made again on every call, and the Nearby
    // sort's comparisons asked hundreds of times as a page opened, 26 Nov)
    nonisolated private static let studyRx = try! NSRegularExpression(pattern: #"\b(university|universit[äéàa]\w*|universidad|universidade|college|school|academy|institute of technology|campus|welcome cent(er|re)|visitor cent(er|re)|visitors' cent(er|re))\b"#, options: [.caseInsensitive])
    nonisolated private static let borderRx = try! NSRegularExpression(pattern: #"\b(triple point|tripoint|border marker|boundary marker)\b"#, options: [.caseInsensitive])
    nonisolated private static let oldArenaRx = try! NSRegularExpression(pattern: #"amphithea|roman|ancient|antique|historic"#, options: [.caseInsensitive])
    nonisolated private static let venueRx = try! NSRegularExpression(pattern: #"\b(stadium|stadio|estadio|estádio|stade|stadion|arena|sports venue|multisports venue|racecourse|race track|racetrack|circuit|aut[oó]dromo|speedway|ballpark|football club|soccer club|football ground|f\.?c\.?|villa park|anfield|old trafford)\b"#, options: [.caseInsensitive])
    nonisolated private static let ticketRx = try! NSRegularExpression(pattern: #"(\bpass|\bpasses|citypass|city ?card|\bcard)$"#, options: [.caseInsensitive])
    nonisolated private static func matches(_ rx: NSRegularExpression, _ s: String) -> Bool {
        rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    nonisolated static func isVenue(_ name: String, _ line: String) -> Bool {
        let both = name + " " + line
        if matches(oldArenaRx, both) { return false }
        // (and a club or its ground by name)
        return matches(venueRx, both)
    }
    /// a pass or a city card (,,): a ticket, not a thing to see or do
    nonisolated static func isTicket(_ name: String) -> Bool {
        // (and, one word)
        matches(ticketRx, name)
    }

    /// the activities' rows (name as the source writes it, cleaned; its Wikidata id; its line), in their order
    nonisolated static func activityRows(_ d: Data, _ things: Data?, town: String?, first: [String],
                                         near: (lat: Double, lon: Double, km: Double)? = nil, others: [String] = [],
                                         parent: [String: String] = [:]) -> [(name: String, wd: String?, line: String)] {
        guard let all = try? JSONSerialization.jsonObject(with: d) as? [String: [[String: Any]]] else { return [] }
        // the country's things: Wikidata id -> (fame, place in the file)
        var fame: [String: (fame: Int, at: Int)] = [:]
        // each thing's own line (Wikidata's), for a listing whose words are only how to get there
        var wdLine: [String: String] = [:]
        // each thing's place, for a town's listing that gives none of its own
        var spot: [String: (lat: Double, lon: Double)] = [:]
        // each thing by its name, for a town's listing the guide gives no Wikidata id (3 Dec walk: Bangkok's Grand Palace,
        // Wat Pho and Wat Arun, in its Rattanakosin district's guide, have none, and its Activities opened on the
        // National Museum and two parks without them)
        var named: [String: [(q: String, lat: Double, lon: Double, kind: Int, fame: Int)]] = [:]
        var waterBy = Set<String>()
        if let td = things, let rows = try? JSONSerialization.jsonObject(with: td) as? [[Any]] {
            // (a sports ground after the rest of its tier: Rome's Olympic Stadium stood third)
            for (i, r) in rows.enumerated() where r.count > 6 {
                if town != nil, let q = r[0] as? String, spot[q] == nil, let la = (r[3] as? NSNumber)?.doubleValue,
                   let lo = (r[4] as? NSNumber)?.doubleValue {
                    spot[q] = (la, lo)
                    if let n = r[1] as? String {
                        named[n.townFolded, default: []].append((q, la, lo, (r[2] as? NSNumber)?.intValue ?? 11, (r[5] as? NSNumber)?.intValue ?? 0))
                    }
                }
                if let q = r[0] as? String, let l = r[6] as? String, !l.isEmpty, wdLine[q] == nil { wdLine[q] = l }
                // (a river or harbour the town stands by is no sight to rank first: Granada's opened on the Genil)
                if let q = r[0] as? String, (r[2] as? NSNumber)?.intValue == 4, let l = (r[6] as? String)?.lowercased(),
                   l.range(of: #"^((natural|major|longest) )?(river|tributary|harbou?r|bay|estuary|strait|sound)\b"#, options: .regularExpression) != nil {
                    waterBy.insert(q)
                }
                if let q = r[0] as? String, let f = (r[5] as? NSNumber)?.intValue, fame[q] == nil {
                    let venue = isVenue(r[1] as? String ?? "", r[6] as? String ?? "")
                    fame[q] = (f, (venue ? 1_000_000 : 0) + i)
                }
            }
        }
        let city = { (k: String) in k.split(separator: "/", maxSplits: 1).first.map(String.init) ?? k }
        // each city's listings: its own article's first, then its districts' in their order
        var byCity: [String: [[String: Any]]] = [:]
        for k in all.keys.sorted(by: { ($0.contains("/") ? 1 : 0, $0) < ($1.contains("/") ? 1 : 0, $1) }) {
            byCity[city(k), default: []] += all[k] ?? []
        }
        // one place, or a guide to many (its listings more than 400 km apart)
        let wide = { (ls: [[String: Any]]) -> Bool in
            let pts = ls.compactMap { ($0["ll"] as? [NSNumber]).flatMap { $0.count == 2 ? ($0[0].doubleValue, $0[1].doubleValue) : nil } }
            guard pts.count > 1, let la0 = pts.map(\.0).min(), let la1 = pts.map(\.0).max(),
                  let lo0 = pts.map(\.1).min(), let lo1 = pts.map(\.1).max() else { return false }
            let ns = (la1 - la0) * 111, ew = (lo1 - lo0) * 111 * cos((la0 + la1) / 2 * .pi / 180)
            return max(ns, ew) > 400
        }
        let rest = byCity.keys.sorted().filter { !first.contains($0) }
        let wideOnes = town == nil ? Set(rest.filter { wide(byCity[$0] ?? []) }) : []
        // (a town's own guide, then the guides whose listings' middle lies within its reach, the nearest first:
        // Brooklyn's and Manhattan's for New York)
        // ONLY THE TOWN'S OWN: a guide within reach counts when it is the town's own under another name (its other
        // names, its name with "City", or its name followed by a comma), or when the guide index files it under the
        // town (a borough under its city). A neighbouring city's guide, a topic or a route does not count.
        let ownName = { (c: String) -> Bool in
            guard let town else { return false }
            let f = c.townFolded, n = town.townFolded
            let base = f.components(separatedBy: " (").first ?? f
            return f == n || base == n || base == n + " city" || f.hasPrefix(n + ", ") || others.contains(base)
        }
        let around: [String] = {
            guard let town, let near else { return [] }
            return byCity.keys.filter { $0 != town && (ownName($0) || parent[$0].map(ownName) == true) }.compactMap { c -> (String, Double)? in
                let pts = (byCity[c] ?? []).compactMap { ($0["ll"] as? [NSNumber]).flatMap { $0.count == 2 ? ($0[0].doubleValue, $0[1].doubleValue) : nil } }
                guard !pts.isEmpty else { return nil }
                // (the middle one, not the average: one listing of Queenstown's guide stands at 45° north, its sign
                // lost, and took the average 346 km off)
                let la = pts.map(\.0).sorted()[pts.count / 2], lo = pts.map(\.1).sorted()[pts.count / 2]
                let dy = (la - near.lat) * 111.2, dx = (lo - near.lon) * 111.2 * cos(near.lat * .pi / 180)
                let km = (dx * dx + dy * dy).squareRoot()
                return km <= near.km ? (c, km) : nil
            }
            .sorted { $0.1 < $1.1 }.map(\.0)
        }()
        let cities = town.map { [$0] + around } ?? (first.filter { byCity[$0] != nil } + rest.filter { !wideOnes.contains($0) } + rest.filter { wideOnes.contains($0) })
        var seen = Set<String>()
        // ranks[r][c]: city c's rows of rank r with their place in the things' file
        typealias Row = (name: String, wd: String?, line: String)
        var ranks = [[[(at: Int, row: Row)]]](repeating: [[(at: Int, row: Row)]](repeating: [], count: cities.count), count: 10)
        var raw: [String: (desc: String, city: String)] = [:]
        for (ci, c) in cities.enumerated() {
            for l in byCity[c] ?? [] {
                // (and a map marker the guide puts on a famous sight it only writes about, Wat Pho and Wat Arun: as a sight,
                // where it is one of the things by its name, a landmark, a mountain, water, nature or a spot of fame 2 or 3)
                guard var k = l["k"] as? String, k == "see" || k == "do" || (k == "marker" && town != nil && l["wd"] == nil),
                      let n = l["n"] as? String else { continue }
                var q = l["wd"] as? String
                // (spelling corrected on the main thread afterwards, by its Wikidata label)
                let name = plain(n)
                // (no id: the thing of the same name near it, within 3 km of its own place, or in the town's reach)
                if q == nil, town != nil, let cands = named[name.townFolded] {
                    let at = (l["ll"] as? [NSNumber]).flatMap { $0.count == 2 ? (lat: $0[0].doubleValue, lon: $0[1].doubleValue, km: 3.0) : nil }
                        ?? near.map { (lat: $0.lat, lon: $0.lon, km: $0.km * 1.5) }
                    if let at {
                        let c = cands.first { c in
                            let dy = (c.lat - at.lat) * 111.2, dx = (c.lon - at.lon) * 111.2 * cos(at.lat * .pi / 180)
                            return dx * dx + dy * dy <= at.km * at.km
                        }
                        q = c?.q
                        if k == "marker", let c, (2 ... 6).contains(c.kind), c.fame >= 2 { k = "see" }
                    }
                }
                guard k != "marker" else { continue }
                guard !isTicket(name) else { continue }
                guard !name.isEmpty, !seen.contains(name.lowercased()), q.map({ !seen.contains($0) }) ?? true else { continue }
                seen.insert(name.lowercased())
                if let q { seen.insert(q) }
                let known = q.flatMap { waterBy.contains($0) ? nil : fame[$0] }
                // A DAY TRIP AFTER THE TOWN'S OWN (3 Dec walk: Nairobi's Activities opened on rafting the Tana River and
                // Hell's Gate, 70 km out, its own national park and museums after them): a town's listing more than
                // 30 km out (three times its reach for a big city), by its own place or its thing's, goes with the last
                let where_ = (l["ll"] as? [NSNumber]).flatMap { $0.count == 2 ? (lat: $0[0].doubleValue, lon: $0[1].doubleValue) : nil }
                    ?? q.flatMap { spot[$0] }
                let away = near.flatMap { n in where_.map { w in
                    let dy = (w.lat - n.lat) * 111.2, dx = (w.lon - n.lon) * 111.2 * cos(n.lat * .pi / 180)
                    return (dx * dx + dy * dy).squareRoot() > max(30, n.km * 3)
                } } ?? false
                let r: Int
                if town != nil, away { r = k == "see" ? 8 : 9 }
                else if let known { r = (known.fame >= 3 ? 0 : known.fame == 2 ? 2 : 4) + (k == "see" ? 0 : 1) }
                else if q != nil || l["wp"] != nil { r = k == "see" ? 6 : 7 }
                else { r = k == "see" ? 8 : 9 }
                raw[name.lowercased()] = ((l["d"] as? String) ?? "", c)
                ranks[r][ci].append((known?.at ?? Int.max, (name: name, wd: q, line: "")))
            }
        }
        var out: [Row] = []
        for byCityRows in ranks {
            let lists = byCityRows.map { $0.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element.row) }
            // a town's: the rank whole; a country's: one from each city in turn (the first rows were all one city's)
            var i = 0
            while lists.contains(where: { i < $0.count }) {
                for list in lists where i < list.count { out.append(list[i]) }
                i += 1
            }
        }
        // the best 400 (five show, ten more a tap, the page's search goes through them), each line cleaned now
        return out.prefix(400).map { r in
            let w = raw[r.name.lowercased()] ?? ("", "")
            var desc = w.desc.isEmpty ? "" : withoutHoles(plain(w.desc))
            if desc.isEmpty || desc.count < 90 && desc.range(of: #"\b(exit|station|lines? to|bus|metro|subway|take the|tram)\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
               let l = r.wd.flatMap({ wdLine[$0] }) {
                desc = l.prefix(1).uppercased() + l.dropFirst()
            }
            // (the guide's name without its tag)
            let at = w.city.replacingOccurrences(of: #"\s*\([^)]*\)$"#, with: "", options: .regularExpression)
            let line = brief(town != nil || wideOnes.contains(w.city) ? desc : (desc.isEmpty ? at : "\(at) · \(desc)"), 112)
            return (name: r.name, wd: r.wd, line: line)
        }
    }

    /// A LISTING'S WORDS WITHOUT THE SENTENCES THE GUIDE'S MARKUP LEFT HOLES IN: a number or a link taken out leaves
    /// "with an elevation of .", "listed as a .", "in Teotihuacan at, and", or a sentence whose subject was the link
    /// ("depict the stories of Buddhism…", "– 20 km."); a sentence that is only a street address ("11 The Precincts.")
    /// says nothing either. Such sentences go, wherever they stand (the shown line's `mended` cuts at the first hole);
    /// "" when none is left (Wikidata's line is then taken)
    /// a name with its first letter a capital, unless its second is one already: iSimangaliso, eThekwini keep their own
    /// THE TEXT WITHOUT A FIRST SENTENCE THE LINE UNDER THE NAME ALREADY SAYS (a page never says one thing twice): the
    /// sentence goes when most of the line's words are in it and enough is left to read on its own; else the text stays whole
    nonisolated static func unrepeated(_ text: String, line: String, name: String) -> String {
        let words = { (x: String) in Set(x.townFolded.split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 }) }
        let said = words(line)
        guard said.count >= 3,
              let r = text.range(of: #"^.{30,}?[.!?](?=\s+[A-Z\p{Lu}])"#, options: .regularExpression) else { return text }
        let first = String(text[r]), rest = text[r.upperBound...].trimmingCharacters(in: .whitespaces)
        guard rest.count >= 80 else { return text }
        let shared = said.intersection(words(first)).count
        guard Double(shared) / Double(said.count) >= 0.6 else { return text }
        // (what is left starting with "It" takes the name instead)
        if rest.hasPrefix("It "), !name.isEmpty { return name + rest.dropFirst(2) }
        return rest
    }
    nonisolated static func upFirst(_ n: String) -> String {
        let a = Array(n)
        if a.count > 1, a[0].isLowercase, a[1].isUppercase { return n }
        return n.prefix(1).uppercased() + n.dropFirst()
    }
    nonisolated static func withoutHoles(_ d0: String) -> String {
        // (a height taken out mid-sentence, the rest of the sentence sound: only the words that held the number go)
        let d = d0.replacingOccurrences(of: #"(\s*,?\s*(at|with|reaching)\s+(an?\s+)?(altitude|elevation|height)\s+of)?\s+(at|of|about|reaching|over|around|some|nearly|almost|approximately|roughly|to)\s+(above|below) sea level\b"#,
                                        with: "", options: .regularExpression)
            // (a distance taken out before a direction: the direction kept, the leftover word gone)
            .replacingOccurrences(of: #"\b(some|about|around|approximately|roughly|nearly|almost) (?=((north|south)[ -]?(east|west)?|east|west) of\b|away from\b)"#,
                                  with: "", options: .regularExpression)
            // (a first sentence that is only a height or a distance, or only the way there: the rest kept)
            .replacingOccurrences(of: #"^\s*[\d,.]+\s*(ft|feet|m|metres|meters|km|mi)\.\s+(?=[A-Z])"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*(Nearest|Closest) (railway |train |metro |MRT |LRT |subway |bus |tram )?(station|stop)s?\b[^.]*\.\s+(?=[A-Z])"#,
                                  with: "", options: .regularExpression)
            // (and a height taken out at the very start)
            .replacingOccurrences(of: #"^(above|below) sea level,?\s*(and\s+)?"#, with: "", options: [.regularExpression, .caseInsensitive])
            // (a height removed straight after the noun it measured: the noun kept; "below" kept, as a place below the
            // sea is described without a number)
            .replacingOccurrences(of: #"\b(basin|lake|peak|walkway|stratovolcano|volcano|mountains?|hills?|cliff|plateau|summit)\s+above sea level\b"#,
                                  with: "$1", options: .regularExpression)
            // (a link removed at the very start: a leading stop, or an article left before a comma)
            .replacingOccurrences(of: #"^\s*[.;:]\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^(A|An|The)\s*,\s+"#, with: "", options: .regularExpression)
        let marked = d.replacingOccurrences(of: #"(?<=[.!?])\s+(?=[A-Z0-9–\-"“(])"#, with: holeSplit, options: .regularExpression)
        let parts = marked.components(separatedBy: holeSplit)
        let kept = parts.filter { p in
            let t = p.trimmingCharacters(in: .whitespaces)
            guard let c = t.first, c != "–", c != "-", c != "," else { return false }
            return !matches(lostSubjectRx, t) && !matches(holeRx, t) && !matches(addressRx, t)
        }
        let out = kept.count == parts.count ? d : kept.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        // (a phrase the guide starts small, "country house and walled park", as a sentence)
        return out.prefix(1).uppercased() + out.dropFirst()
    }
    /// a ready-made row's line ("Canterbury (England) · 11 The Precincts.") as a worked-out one is: its place without
    /// the guide's tag, its words without the sentences with holes, Wikidata's line where none is left
    @MainActor static func readyLine(_ line: String, wd: String, places: Set<String> = []) -> String {
        let parts = line.components(separatedBy: " · ")
        let head = parts.count > 1 ? parts[0].replacingOccurrences(of: #"\s*\([^)]*\)$"#, with: "", options: .regularExpression) : nil
        // (a guide that is no place, a topic, puts no title on its rows)
        if let h = head, !places.isEmpty, !places.contains(h), !places.contains(parts[0]) {
            return readyLine(parts.dropFirst().joined(separator: " · "), wd: wd)
        }
        // (a row whose guide had no words for it carries only the guide's title: a topic's says nothing)
        if head == nil, !places.isEmpty, !places.contains(line), !line.contains("."),
           line.range(of: #"\b(tourism|with children|itinerary|cuisine|nightlife|shopping|festivals|travel)$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return readyLine("", wd: wd)
        }
        // (a row that is only its town, the guide having no words for it: the town, then the thing's own line)
        if head == nil, !places.isEmpty, places.contains(line) {
            let town = line.replacingOccurrences(of: #"\s*\([^)]*\)$"#, with: "", options: .regularExpression)
            guard !wd.isEmpty, let t = ThingStore.shared.thing("wd:" + wd)?.thing, !t.line.isEmpty else { return town }
            return town + " · " + t.line.prefix(1).uppercased() + t.line.dropFirst()
        }
        var text = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : line
        // (a ready-made row is cut at the guide's first ". ", which may be an abbreviation's: an "e.g." clause goes, its
        // sentence kept; a line ending on any other short form keeps only the whole sentences before it, else none, so
        // the thing's own line shows)
        text = text.replacingOccurrences(of: #"\s*(\s[–—-]|,|\()\s*(e\.g|i\.e)\.$"#, with: ".", options: .regularExpression)
        if text.range(of: #"(\s(St|Mt|Dr|Mr|Mrs|Prof|No|ca|approx|incl|e\.g|i\.e|[A-HJ-UW-Z]))\.$"#, options: .regularExpression) != nil {
            // (the last stop that ends a sentence, not another short form's)
            let ends = (try? NSRegularExpression(pattern: #"(?<!\b(St|Mt|Dr|Mr|Mrs|No|ca|[A-Z]))\.\s"#))?
                .matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
            text = ends.last.flatMap { Range($0.range, in: text) }.map { String(text[..<$0.lowerBound]) + "." } ?? ""
        }
        // (a row with no place is a guide's own words, which may start small where its link was: "depict the stories…")
        var desc = withoutHoles(text)
        if desc.isEmpty, !wd.isEmpty, let t = ThingStore.shared.thing("wd:" + wd)?.thing, !t.line.isEmpty { desc = t.line.prefix(1).uppercased() + t.line.dropFirst() }
        guard let head else { return desc }
        return desc.isEmpty ? head : head + " · " + desc
    }
    /// the titles of a country's guides that are places (towns, regions, parks), each also without its tag; empty where
    /// the guide index has none
    static func placeTitles(_ cc: String) async -> Set<String> {
        var out = Set<String>()
        for file in cc == "gb" ? ["gb", "gb-eng", "gb-sct", "gb-wls", "gb-nir"] : [cc] {
            guard case .ok(let pd) = await Servers.data.file("placeindex/\(file).json"),
                  let rows = try? JSONSerialization.jsonObject(with: pd) as? [[Any]] else { continue }
            for r in rows { if let t = r.first as? String {
                out.insert(t); out.insert(t.replacingOccurrences(of: #"\s*\([^)]*\)$"#, with: "", options: .regularExpression))
            } }
        }
        return out
    }
    /// the mark sentences are split at (after . ! ? and a space, before a capital, a digit or a dash)
    nonisolated private static let holeSplit = "\u{1F}"
    /// a sentence whose subject was the link taken out: "is an older, indoor thermal bath", "depict the stories of…"
    nonisolated private static let lostSubjectRx = try! NSRegularExpression(pattern: #"^(is|are|was|were|has|have|had|depicts?|showcases?|features|offers|contains|it|its)\b"#)
    /// a word left without what followed it ("of .", "a ;", "at, and", "spectacular , roughly", "( )"); small words
    /// only, so an initial ("Frank A. Vanderlip") and a sentence's own end ("not much to look at.") stay
    /// (and an article straight before a small word, the name between them removed; not when the article is part of a
    /// hyphenated or apostrophed word)
    nonisolated private static let holeRx = try! NSRegularExpression(pattern: #"(\b(a|an|the|of|and|or)\s*[.;:](\s|$)|\b(a|an|the|of|at|approximately)\s*,|\s,|\(\s*\)|\b(in|of|at|on) the (is|are|was|were)\b|(?<![-'’\w])(a|an|the) (in|of|by|from|with|and|or|is|are|was|were)\b(?![-'’]))"#)
    nonisolated private static let addressRx = try! NSRegularExpression(pattern: #"^\d{1,3}[a-z]?,? [A-Z][\w'’-]*( [A-Z][\w'’-]*){0,3}\.?$"#)

    /// "90" ->; the rest as they are written
    /// WHAT A PASSPORT NEEDS, in words (critic 18 Dec: the data's own words were shown raw, "Eta", "E-visa", "no entry"
    /// in small letters, and Schengen's 90 days without the 180 they are counted in)
    static func visa(_ v: String, to cc: String = "") -> String {
        if let d = Int(v) {
            if d < 0 { return "No entry" }
            return d == 90 && schengen.contains(cc) ? "Visa free, 90 days in any 180" : "Visa free for \(d) days"
        }
        switch v {
        case "visa required": return "Visa required"
        case "visa free": return "Visa free"
        case "visa on arrival": return "Visa on arrival"
        case "e-visa": return "eVisa, applied for online"
        case "eta": return "Travel authorisation (ETA), applied for online"
        case "no admission": return "No entry"
        default: return v.prefix(1).uppercased() + v.dropFirst()
        }
    }
    /// the Schengen area, where a stay is counted as 90 days in any 180 (Monaco, San Marino and the Vatican are entered
    /// through it and counted in it, critic 19 Dec)
    static let schengen: Set<String> = ["mc", "sm", "va", "at", "be", "bg", "ch", "cz", "de", "dk", "ee", "es", "fi", "fr", "gr", "hr", "hu", "is", "it",
                                        "li", "lt", "lu", "lv", "mt", "nl", "no", "pl", "pt", "ro", "se", "si", "sk"]
    /// THE VISA DATA'S OWN NAME for a country where it is not the page's (critic 18 Dec: the US, the UK, Korea, Czechia,
    /// Ivory Coast, both Congos, the Vatican and others had no visa line, looked up by a name the data does not use)
    static let visaName: [String: String] = [
        "us": "States", "gb": "Britain", "gb-eng": "Britain", "gb-sct": "Britain", "gb-wls": "Britain", "gb-nir": "Britain",
        "kr": "Korea", "cz": "Czechia", "ci": "C\u{00F4}te d'Ivoire", "cd": "Congo (Kinshasa)", "cg": "Congo (Brazzaville)",
        "va": "Vatican", "cn": "China", "bs": "Bahamas", "gm": "Gambia", "tl": "East Timor", "fm": "Micronesia", "nl": "Netherlands"]
    /// a country as a sentence says it: "the United States", "the Netherlands", "Japan"
    static func countryInSentence(_ n: String) -> String {
        let the = ["United", "Republic", "Kingdom", "Islands", "Emirates", "Federation", "States"].contains { n.contains($0) }
            || ["Netherlands", "Philippines", "Maldives", "Comoros", "Seychelles", "Bahamas", "Gambia", "Vatican City"].contains(n)
        return n.hasPrefix("The ") ? "the " + n.dropFirst(4) : (the ? "the " + n : n)
    }
    /// a checked date as where it can be read, else as it is
    static func day(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "" }
        for f in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "EEE, dd MMM yyyy"] {
            let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = f
            if let d = df.date(from: String(s.prefix(f.count + 2)).trimmingCharacters(in: .whitespaces)) ?? df.date(from: s) {
                return d.formatted(.dateTime.day().month(.abbreviated).year().locale(Dates.locale))
            }
        }
        return s
    }

    /// the source's HTML entities as the characters they stand for THE SOURCE'S SPELLING CORRECTED, never simplified
    /// (F147, the data rule): Wikivoyage writes where the name is Théâtre. A name with a Wikidata id takes the label
    /// our things carry for it when the two differ only in accents and case (Wikidata's is the checked spelling);
    /// others go through the table of corrections made by hand AN ACTIVITY, ITS NAME CORRECTED AND A GUIDE'S ASIDE
    /// MOVED UNDER IT: ran off its row as. The name is the name; the aside leads the line under it, where it still
    /// says something (,; 372 of 33,356 listings)
    static func activity(_ name: String, line: String, wd: String?) -> Activity {
        var t = corrected(name, wd: wd), l = line
        // (two names run together by a slash, the first is the place: "Windsor Castle/Queen Mary's Dollhouses", 26 Nov
        // walk; never a slash between figures, "24/7")
        if let sl = t.range(of: "/"), sl.lowerBound > t.startIndex, sl.upperBound < t.endIndex,
           !t[t.index(before: sl.lowerBound)].isNumber, !t[sl.upperBound].isNumber,
           case let head = t[..<sl.lowerBound].trimmingCharacters(in: .whitespaces), head.count >= 6 { t = head }
        if t.hasSuffix(")"), let open = t.range(of: " (", options: .backwards), open.lowerBound > t.startIndex {
            var aside = String(t[t.index(open.lowerBound, offsetBy: 2)..<t.index(before: t.endIndex)]).trimmingCharacters(in: .whitespaces)
            t = String(t[..<open.lowerBound]).trimmingCharacters(in: .whitespaces)
            if let c = aside.first, c.isLowercase { aside = c.uppercased() + aside.dropFirst() }
            // (never the name's own initials, which say nothing: Marseille's history museum's line read only "MHM",
            // 3 Dec; 437 of the 8,184 bracketed names, "RCMP", "SFMOMA", "WPI")
            if isInitials(aside, of: t) { aside = "" }
            if !aside.isEmpty, !l.localizedCaseInsensitiveContains(aside) { l = l.isEmpty ? aside : "\(aside) · \(l)" }
        }
        return Activity(name: t, line: l, wd: wd)
    }
    /// one word that is the first letters of a name's words, of all of them or of its capitalised ones ("MoMA",
    /// "SFMOMA", "MHM")
    static func isInitials(_ aside: String, of name: String) -> Bool {
        guard !aside.contains(" ") else { return false }
        let a = aside.filter { $0.isLetter || $0.isNumber }.uppercased()
        guard a.count >= 2 else { return false }
        let words = name.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "\u{2019}" }
        let all = String(words.compactMap(\.first)).uppercased()
        let capitals = String(words.compactMap(\.first).filter(\.isUppercase)).uppercased()
        return a == all || a == capitals
    }
    static func corrected(_ name: String, wd: String?) -> String {
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        if let wd, let label = ThingIndex.shared.hit(wd)?.name, label != name, fold(label) == fold(name) { return label }
        var t = name
        for (wrong, right) in fixes where t.contains(wrong) { t = t.replacingOccurrences(of: wrong, with: right) }
        // a name the source began in small letters  begins with its capital, as a name does; never an article's
        // elision ( is how the French write it)
        if let c = t.first, c.isLowercase, !t.hasPrefix("l'"), !t.hasPrefix("l\u{2019}"), !t.hasPrefix("d'") {
            t = c.uppercased() + t.dropFirst()
        }
        return t
    }
    /// our corrections over the source's text, word for word (added as they are found)
    static let fixes: [(String, String)] = [
        // (only whole spellings that are wrong wherever they appear: is that hotel's own name)
        ("Théatre", "Théâtre"),
    ]

    nonisolated static let namedMark = try? NSRegularExpression(pattern: "&([A-Za-z][A-Za-z0-9]{1,7});")
    nonisolated static let numberedMark = try? NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]+);")

    /// `name`: the place the text is about, so a picture's caption left in front of it can be told from its first
    /// words THE GUIDES' DISAMBIGUATION LINES OFF THE FRONT:,,, at the start of the text are dropped
    nonisolated static func withoutHatnote(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let heads = [#"^If you (were|are) looking for [^,.]*, (look|go|see) (here|there)[:.]?\s*"#,
                     #"^(For|For the|For other) [^.]{0,120}?, see [^.]*\.\s*"#,
                     #"^Not to be confused with [^.]*\.\s*"#,
                     #"^This (article|page) is about [^.]*\.\s*"#,
                     #"^See (the )?(main )?[^.]{0,80}? (article|page)( for [^.]*)?\.\s*"#]
        var changed = true
        while changed {
            changed = false
            for h in heads {
                if let r = t.range(of: h, options: [.regularExpression, .caseInsensitive]), r.lowerBound == t.startIndex {
                    t.removeSubrange(r); changed = true
                }
            }
        }
        return t.isEmpty ? s : t
    }

    /// a city's key: its GeoNames id, else its name
    /// (ONE KEY EACH FOR TOWNS OF ONE NAME: Maine's Portland was keyed "us/Portland" like Oregon's, showed Oregon's
    /// people, time and climate, and stamping one stamped the other, critic 17 Dec. The most peopled of a name keeps the
    /// plain key, so what was stamped before stays; the others carry their region, "us/Portland|Maine")
    nonisolated static func cityKey(_ cc: String, _ t: [String: Any], name: String, biggest: [String: Int] = [:]) -> PlaceKey {
        if let gid = (t["gid"] as? NSNumber)?.intValue { return PlaceKey(.town, "\(cc)/\(gid)") }
        if let top = biggest[name], top != ((t["p"] as? NSNumber)?.intValue ?? 0), let r = t["r"] as? String, !r.isEmpty {
            return PlaceKey(.town, "\(cc)/\(name)|\(r)")
        }
        return PlaceKey(.town, "\(cc)/\(name)")
    }
    /// each name's most peopled count, among the cities with no id (cityKey's)
    nonisolated static func biggest(_ all: [[String: Any]]) -> [String: Int] {
        var out: [String: Int] = [:]
        for t in all where t["gid"] == nil {
            guard let n = t["n"] as? String else { continue }
            out[n] = max(out[n] ?? 0, (t["p"] as? NSNumber)?.intValue ?? 0)
        }
        return out
    }
    /// a fact that is a local time is kept as this and its zone's name
    nonisolated static let zoneMark = "\u{1}tz:"
    /// the time in that zone, the phone's own way (12 or 24 hours)
    nonisolated static func clock(_ tz: TimeZone, at d: Date) -> String {
        // (in the app's language with the phone's clock, as every time in it: the phone's own words, "2:00 午後", stood
        // among English facts, 19 Dec)
        let f = DateFormatter(); f.timeZone = tz; f.locale = Dates.locale; f.setLocalizedDateFormatFromTemplate("jmm")
        return f.string(from: d)
    }
    /// A BIG CITY'S OWN DISTRICTS OUT (26 Nov walk: Île-de-France's cities were Paris, then "Paris 15 Vaugirard" and
    /// "Paris 20 Ménilmontant", and further down quarters called "Gare" and "Salpêtrière"): a name that is a big city's
    /// and a number ("Marseille 08"), or a plain place a fifth of a big city's size or less within 3.5 km of its middle
    nonisolated static func withoutDistricts(_ all: [[String: Any]]) -> [[String: Any]] {
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let big: [(n: String, p: Double, lat: Double, lon: Double)] = all.compactMap { t in
            guard let n = t["n"] as? String, let p = (t["p"] as? NSNumber)?.doubleValue, p >= 300_000,
                  let ll = t["ll"] as? [NSNumber], ll.count == 2 else { return nil }
            return (fold(n), p, ll[0].doubleValue, ll[1].doubleValue)
        }
        guard !big.isEmpty else { return all }
        // a capital that is its own region (Mexico City, Hanoi, Kuala Lumpur): its region's region is the city itself
        let capitals: [(r: String, p: Double, lat: Double, lon: Double)] = all.compactMap { t in
            guard (t["fc"] as? String) == "PPLC", let n = t["n"] as? String, let r = t["r"] as? String, fold(r) == fold(n),
                  let p = (t["p"] as? NSNumber)?.doubleValue, let ll = t["ll"] as? [NSNumber], ll.count == 2 else { return nil }
            return (r, p, ll[0].doubleValue, ll[1].doubleValue)
        }
        let km = { (lat: Double, lon: Double, bLat: Double, bLon: Double) -> Double in
            let dy = (lat - bLat) * 111.2, dx = (lon - bLon) * 111.2 * cos(bLat * .pi / 180)
            return (dx * dx + dy * dy).squareRoot()
        }
        return all.filter { t in
            guard let n = t["n"] as? String else { return true }
            let f = fold(n)
            if big.contains(where: { b in
                f != b.n && f.hasPrefix(b.n + " ") && f.dropFirst(b.n.count + 1).first?.isNumber == true
            }) { return false }
            // A BOROUGH BY ITS OTHER NAMES (Mexico's fourth city was Iztapalapa, a borough of Mexico City,
            // with Gustavo A. Madero and Coyoacán further down): a place that another of its names calls a borough,
            // district or ward ("Delegación Iztapalapa", "Khet Bang Khae", "Ota-ku", "Borough of Brooklyn"), next to a
            // city at least twice its size; or a plain place or a district's seat inside a capital that is its own
            // region, within 12 km of its middle and a quarter of its size or less (Coyoacán; Hanoi's Đống Đa and
            // Hoàn Kiếm; Bangkok's Chatuchak; Tokyo's Minato and Nakano). A city of its own beside a bigger one
            // (Niterói, Guarulhos, Omdurman, Amadora, Leganés) has neither.
            let fc = t["fc"] as? String ?? ""
            if !["PPLA", "PPLC"].contains(fc), let ll = t["ll"] as? [NSNumber], ll.count == 2 {
                let p = (t["p"] as? NSNumber)?.doubleValue ?? 0
                let lat = ll[0].doubleValue, lon = ll[1].doubleValue
                if let re = districtName, let alts = t["alt"] as? [String],
                   alts.contains(where: { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }),
                   big.contains(where: { $0.n != f && $0.p >= p * 2 && km(lat, lon, $0.lat, $0.lon) < 20 }) { return false }
                if fc == "PPL" || fc == "PPLA2", let r = t["r"] as? String,
                   capitals.contains(where: { $0.r == r && $0.p >= p * 4 && km(lat, lon, $0.lat, $0.lon) < 12 }) { return false }
            }
            if (t["fc"] as? String) == "PPL", let p = (t["p"] as? NSNumber)?.doubleValue,
               let ll = t["ll"] as? [NSNumber], ll.count == 2 {
                let lat = ll[0].doubleValue, lon = ll[1].doubleValue
                let inside = big.contains { b in
                    guard b.n != f, b.p >= p * 5 else { return false }
                    let dy = (lat - b.lat) * 111.2, dx = (lon - b.lon) * 111.2 * cos(b.lat * .pi / 180)
                    return dx * dx + dy * dy < 3.5 * 3.5
                }
                if inside { return false }
            }
            return true
        }
    }
    nonisolated private static let districtName = try? NSRegularExpression(
        pattern: "^(delegaci[oó]n|alcald[ií]a|distrito|district|bezirk|borough|arrondissement|khet)( de| of| du| d')? \\S|\\S (district|rajons|rayon|район|borough|bezirk|ward)$|^[A-Za-zÀ-ž]+-ku$",
        options: [.caseInsensitive])
    /// a part of a city, or a place that was (GeoNames' PPLX, PPLH, PPLQ, PPLW), not a city of its own: Quarto
    /// Oggiaro, a district of Milan, stood third among Lombardy's cities
    nonisolated static func notACity(_ t: [String: Any]) -> Bool {
        ["PPLX", "PPLH", "PPLQ", "PPLW"].contains(t["fc"] as? String ?? "")
    }

    /// A LINE WITH A HOLE IN IT CUT BEFORE THE HOLE: the guides' text lost what their templates said (,,), about 600
    /// times; a sentence with a word then a space then a mark is cut off with all after it, and a line left with
    /// nothing keeps only its place
    nonisolated static func mended(_ line: String) -> String {
        guard let re = holeMark, re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { return line }
        let parts = line.components(separatedBy: " \u{00B7} ")
        let head = parts.count > 1 ? parts[0] : nil
        let text = parts.count > 1 ? parts.dropFirst().joined(separator: " \u{00B7} ") : line
        var kept = ""
        for piece in text.split(separator: ". ", omittingEmptySubsequences: false).map(String.init) {
            let sentence = piece
            if re.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)) != nil { break }
            kept += (kept.isEmpty ? "" : ". ") + sentence
        }
        if !kept.isEmpty, !kept.hasSuffix("."), !kept.hasSuffix("\u{2026}") { kept += "." }
        if let head { return kept.isEmpty ? head : head + " \u{00B7} " + kept }
        return kept
    }
    nonisolated private static let holeMark = try? NSRegularExpression(
        pattern: "\\b(?:a|an|the|and|of|is|are|was|were|to|in|by|from|with|as|at|on) [,.;:]|\\b(?:a|an|the)[,.;:]", options: [.caseInsensitive])

    nonisolated static func plain(_ s: String, name: String? = nil) -> String {
        var t = Self.withoutHatnote(s)
        for (e, c) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "),
                       ("&mdash;", "\u{2014}"), ("&ndash;", "\u{2013}"), ("&hellip;", "\u{2026}"), ("&rsquo;", "\u{2019}"),
                       ("&lsquo;", "\u{2018}"), ("&ldquo;", "\u{201C}"), ("&rdquo;", "\u{201D}"), ("&eacute;", "é")] {
            t = t.replacingOccurrences(of: e, with: c)
        }
        // every other named mark HTML has (,; "&lrm;" is nothing seen)
        if t.contains("&"), let re = Self.namedMark {
            for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
                guard let r = Range(m.range, in: t), let n = Range(m.range(at: 1), in: t), let c = HTMLEntities.character(String(t[n])) else { continue }
                t.replaceSubrange(r, with: c)
            }
        }
        // numbered ones
        if t.contains("&#"), let re = Self.numberedMark {
            for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
                guard let r = Range(m.range, in: t), let hx = Range(m.range(at: 1), in: t), let num = Range(m.range(at: 2), in: t),
                      let v = UInt32(t[num], radix: t[hx].isEmpty ? 10 : 16), let u = Unicode.Scalar(v) else { continue }
                t.replaceSubrange(r, with: String(Character(u)))
            }
        }
        // a page's own marks that a decoded turns back into: never words
        if t.contains("<") {
            t = t.replacingOccurrences(of: "<maplink\\b[^>]*?\\btext=\"([^\"]*)\"[^>…]*(?:>(?:.*?</maplink>)?)?", with: "$1",
                                       options: [.regularExpression, .caseInsensitive])
            t = t.replacingOccurrences(of: "</?(?:big|small|span|b|i|u|em|strong|sup|sub|br|div|p|font|abbr|nowiki|maplink)\\b[^>]*>", with: "",
                                       options: [.regularExpression, .caseInsensitive])
        }
        // (how a name is said, in a bracket after it, is not part of the sentence)
        t = t.replacingOccurrences(of: #"\s*\((pronounced|pron\.)\s[^()]*\)"#, with: "", options: [.regularExpression, .caseInsensitive])
        // editors' notes left in the source  are not text: taken out, and one left open runs to the end
        if t.contains("<!--") {
            t = t.replacingOccurrences(of: "(?s)<!--.*?-->", with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: "(?s)<!--.*$", with: "", options: .regularExpression)
            t = t.trimmingCharacters(in: .whitespaces)
        }
        // what the source's dropped marks leave behind: an empty bracket, a picture's tail, a bracket opening on a
        // comma, a space before a comma
        if t.contains(" )") || t.contains("( ") || t.contains(" ,") || t.contains("px]]") {
            t = t.replacingOccurrences(of: "\\s*\\((?:\\p{Lu}[\\p{L} ]{1,24}:)?[\\s,;]*\\)", with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: "\\s*\\|?\\d+(?:x\\d+)?px\\]\\]", with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: "\\(\\s*,\\s*", with: "(", options: .regularExpression)
            t = t.replacingOccurrences(of: "(\\w) ,", with: "$1,", options: .regularExpression)
        }
        // A PICTURE'S MARKS LEFT IN THE TEXT. At the start: its options go, and its caption goes up to where the text
        // starts with its own name; with no such start the caption stays, so it never takes a real sentence with it.
        // Anywhere else: from its options to the end of its caption's sentence. A template  is never words.
        let o = "(?:thumb|thumbnail|frame|frameless|border|left|right|center|none|upright(?:=[0-9.]+)?|[0-9]+(?:x[0-9]+)?px)"
        let firstWord = String(t.drop(while: \.isWhitespace).prefix { $0 != " " && $0 != "|" })
        let pictureFirst = ["thumb", "thumbnail", "frame", "frameless", "border", "left", "right", "center", "none"].contains(firstWord)
            || firstWord.hasPrefix("upright") || firstWord.hasSuffix("px")
        if pictureFirst, let r = t.range(of: "^\\s*(?:\(o)\\|)*\(o)(?:\\||\\s)", options: .regularExpression) {
            t.removeSubrange(r)
            if let name, let start = Self.articleStart(t, name) { t.removeSubrange(t.startIndex ..< start) }
            t = t.trimmingCharacters(in: .whitespaces)
        }
        if t.contains("|") {
            t = t.replacingOccurrences(of: "\\s*(?:\(o)\\|)+\(o)?[^.|]*(?:\\.|$)", with: "", options: .regularExpression)
        }
        if t.contains("{{") {
            t = t.replacingOccurrences(of: "\\{\\{[^}]*\\}+\\s*", with: "", options: .regularExpression)
        }
        // A LINK OUT: its words, never its address
        if t.contains("[http") {
            t = t.replacingOccurrences(of: "\\[https?://\\S+\\s+([^\\]]+)\\]", with: "$1", options: .regularExpression)
            t = t.replacingOccurrences(of: "\\[https?://\\S+\\]", with: "", options: .regularExpression)
        }
        let lead = String(t.prefix(450))
        let notes = lead.contains("redirects here") || lead.contains("This article") || lead.contains("This page")
            || t.drop(while: \.isWhitespace).hasPrefix("For ")
        if notes, let r = lead.range(of: "\"?[^\".]{1,14}\"? redirects here\\.|This (?:article|page) is about", options: .regularExpression) {
            t.removeSubrange(t.startIndex ..< r.lowerBound)
        }
        if !notes { t = t.trimmingCharacters(in: .whitespaces) }
        for _ in 0 ..< (notes ? 4 : 0) {
            t = t.trimmingCharacters(in: .whitespaces)
            if let r = t.range(of: "^\"?[^\".]{1,14}\"? redirects here\\.\\s*", options: .regularExpression)
                ?? t.range(of: "^This (?:article|page) is about[^.]*\\.\\s*", options: .regularExpression) {
                t.removeSubrange(r); continue
            }
            // (a full stop after a lone capital,, ends no sentence)
            if let r = t.range(of: "^For (?:the|a|an|other|information|more|details)\\b(?:[^.]|(?<=\\b[A-Z])\\.)*?\\bsee\\b(?:[^.]|(?<=\\b[A-Z])\\.)*(?<!\\b[A-Z])\\.\\s*",
                                options: .regularExpression) {
                if let name, let see = t.range(of: " see "), let st = Self.articleStart(t, name), st > see.lowerBound, st < r.upperBound {
                    t.removeSubrange(t.startIndex ..< st)
                } else {
                    t.removeSubrange(r)
                }
                continue
            }
            break
        }
        // a bracket opening on nothing, or closing on a space
        if t.contains("( ") || t.contains(" )") {
            t = t.replacingOccurrences(of: "\\(\\s*[;,]?\\s+", with: "(", options: .regularExpression)
            t = t.replacingOccurrences(of: "\\s+\\)", with: ")", options: .regularExpression)
            t = t.replacingOccurrences(of: "\\s*\\(\\)", with: "", options: .regularExpression)
        }
        // a picture's or link's closing marks left with nothing before them, and a link's opening ones with nothing
        // after: never words
        if t.contains("]]") || t.contains("[[") {
            t = t.replacingOccurrences(of: "^[\\s\\]|]+", with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: "\\[\\[|\\]\\]", with: "", options: .regularExpression)
        }
        // ITS NAME IN OTHER LANGUAGES before it says what it is (:;): a bracket in the opening words that names a
        // language  or is written in another script goes; one in plain English stays
        if let open = t.prefix(240).firstIndex(of: "(") {
            var out = String(t[..<open]), rest = Substring(t[open...]), cut = false
            while let o = rest.firstIndex(of: "("), rest.distance(from: rest.startIndex, to: o) < 240 - out.count,
                  let c = rest[o...].firstIndex(of: ")") {
                let inner = rest[rest.index(after: o) ..< c]
                let named = inner.range(of: "^\\p{Lu}[\\p{L} ]{1,24}:", options: .regularExpression) != nil
                let letters = inner.unicodeScalars.filter { CharacterSet.letters.contains($0) }
                let other = letters.filter { $0.value > 0x24F }.count
                let foreign = other >= 2 || (!letters.isEmpty && other * 2 > letters.count)
                if named || foreign {
                    out += rest[..<o]
                    while out.hasSuffix(" ") { out.removeLast() }
                    rest = rest[rest.index(after: c)...]
                    cut = true
                } else {
                    out += rest[...c]
                    rest = rest[rest.index(after: c)...]
                }
            }
            if cut { t = out + rest }
        }
        if let name, !name.isEmpty, t.hasPrefix(name + ", ") {
            let after = t.dropFirst(name.count + 2)
            if ["is ", "are ", "was ", "were "].contains(where: { after.hasPrefix($0) }) { t = name + " " + after }
        }
        // A NOTE'S NUMBER LEFT STANDING: a raised figure that follows no word or number is the source's footnote
        // mark, never text ("km²" keeps its own)
        if t.unicodeScalars.contains(where: { "\u{00B9}\u{00B2}\u{00B3}\u{2070}\u{2074}\u{2075}\u{2076}\u{2077}\u{2078}\u{2079}".unicodeScalars.contains($0) }) {
            t = t.replacingOccurrences(of: "(^|(?<=[\\s(]))[\u{00B9}\u{00B2}\u{00B3}\u{2070}\u{2074}-\u{2079}]+\\s*", with: "", options: .regularExpression)
        }
        // A WORD LEFT OUT BETWEEN TWO COMMAS (2 Dec: Macau's "also spelled Macao, , Oumún"): one comma
        if t.contains(", ,") {
            t = t.replacingOccurrences(of: ",(?:\\s*,)+", with: ",", options: .regularExpression)
        }
        // A PART OF A SENTENCE ENDING ON A HOLE (2 Dec: Lesotho's "Its lowest point is above sea level; no other
        // country in the world has its lowest point above ."; "buildings, and a ."): the source's figure was a template
        // that never came; from the comma or semicolon before it, the part goes and the sentence ends there
        if t.contains(" .") {
            t = t.replacingOccurrences(
                of: "\\s*[;,][^.;,]*\\b(?:a|an|the|and|of|is|are|was|were|to|in|by|from|with|as|at|on|above|below|than|about|over|under|around)\\s+\\.(?!\\.)",
                with: ".", options: [.regularExpression, .caseInsensitive])
        }
        return t
    }

    /// A SIGHT'S FACTS FROM WIKIDATA: its height (P2048, in metres or feet), the year it was built (P571), its
    /// architect (P84) and visitors a year (P1174), as rows; kept for the app's run; nil when there is nothing
    static var wikidataKept: [String: [(String, String)]] = [:]
    static func wikidataFacts(_ wd: String, landmark built: Bool, low: Bool = false, founded: Bool = false) async -> [(String, String)]? {
        guard wd.hasPrefix("Q") else { return nil }
        if let had = wikidataKept[wd] { return had.isEmpty ? nil : had }
        func get(_ q: [URLQueryItem]) async -> [String: Any]? {
            var c = URLComponents(string: "https://www.wikidata.org/w/api.php")!
            c.queryItems = [.init(name: "action", value: "wbgetentities"), .init(name: "format", value: "json")] + q
            guard let u = c.url else { return nil }
            var r = URLRequest(url: u); r.timeoutInterval = 4
            guard let (d, _) = try? await URLSession.shared.data(for: r),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            return j["entities"] as? [String: Any]
        }
        guard let e = await get([.init(name: "ids", value: wd), .init(name: "props", value: "claims")])?[wd] as? [String: Any],
              let claims = e["claims"] as? [String: Any] else { return nil }
        // a property's preferred value, else its first
        func value(_ p: String) -> Any? {
            guard let all = claims[p] as? [[String: Any]], !all.isEmpty else { return nil }
            let pick = all.first { ($0["rank"] as? String) == "preferred" } ?? all.first { ($0["rank"] as? String) != "deprecated" }
            return ((pick?["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"]
        }
        var out: [(String, String)] = []
        if let h = value("P2048") as? [String: Any], let a = h["amount"] as? String, var m = Double(a.replacingOccurrences(of: "+", with: "")), m > 0 {
            if (h["unit"] as? String)?.hasSuffix("/Q3710") == true { m *= 0.3048 }
            if !(low && m > 170) { out.append(("Height", Units.height(m: m))) }
        }
        if let t = value("P571") as? [String: Any], let time = t["time"] as? String {
            let bc = time.hasPrefix("-")
            let year = time.dropFirst().prefix { $0 != "-" }.drop { $0 == "0" }
            // (a year under a thousand says it is one: the Colosseum's read "82", 26 Nov walk)
            // (AS EXACT AS IT IS KNOWN: Wikidata's precision, 9 a year, 8 a decade, 7 a century, 6 a millennium; a castle
            // dated "13th century" read "Built 1200", critic 17 Dec)
            let precision = t["precision"] as? Int ?? 9
            let said: String = {
                guard let y = Int(year), y > 0 else { return "" }
                func nth(_ n: Int) -> String {
                    let tail = (11 ... 13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
                    return "\(n)\(tail)"
                }
                switch precision {
                case ...6: return nth((y + 999) / 1000) + " millennium" + (bc ? " BC" : "")
                case 7: return nth((y + 99) / 100) + " century" + (bc ? " BC" : "")
                case 8: return bc ? "\(y / 10 * 10)s BC" : "\(y / 10 * 10)s"
                default: return bc ? "\(y) BC" : y < 1000 ? "AD \(y)" : String(y)
                }
            }()
            if !said.isEmpty { out.append((founded ? "Founded" : built ? "Built" : "Established", said)) }
        }
        // (visitors: the newest year's count, not the one marked first; 2020 and 2021, the years museums stood shut, only
        // when no other year is given)
        let visitors: Double? = {
            let all = (claims["P1174"] as? [[String: Any]] ?? []).filter { ($0["rank"] as? String) != "deprecated" }
            let counted: [(year: Int, n: Double)] = all.compactMap { c in
                guard let v = ((c["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any],
                      let a = v["amount"] as? String, let n = Double(a.replacingOccurrences(of: "+", with: "")) else { return nil }
                let t = (((c["qualifiers"] as? [String: Any])?["P585"] as? [[String: Any]])?.first?["datavalue"] as? [String: Any])?["value"] as? [String: Any]
                let year = (t?["time"] as? String).flatMap { Int($0.dropFirst().prefix(4)) } ?? 0
                return (year, n)
            }
            guard !counted.isEmpty else { return nil }
            let open = counted.filter { !(2020 ... 2021).contains($0.year) }
            let pool = open.isEmpty ? counted : open
            // (a year given twice by two sources: the larger)
            let newest = pool.map(\.year).max() ?? 0
            if newest == 0, let v = value("P1174") as? [String: Any], let a = v["amount"] as? String { return Double(a.replacingOccurrences(of: "+", with: "")) }
            return pool.filter { $0.year == newest }.map(\.n).max()
        }()
        if let n = visitors, n >= 1000 {
            out.append(("Yearly visitors", PlacePageState.big(n)))
        }
        // (its architect where Wikidata names one or two, or marks one or two first; not one picked from many: a cathedral
        // built over six centuries may list twenty)
        let architects: [String] = {
            let all = (claims["P84"] as? [[String: Any]] ?? []).filter { ($0["rank"] as? String) != "deprecated" }
            func id(_ c: [String: Any]) -> String? { (((c["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any])?["id"] as? String }
            let preferred = all.filter { ($0["rank"] as? String) == "preferred" }
            let pick = (1 ... 2).contains(preferred.count) ? preferred : all.count <= 2 ? all : Array(all.prefix(30))
            return pick.compactMap(id)
        }()
        if !architects.isEmpty,
           let ls = await get([.init(name: "ids", value: architects.joined(separator: "|")), .init(name: "props", value: "labels|sitelinks"), .init(name: "languages", value: "en")]) {
            func label(_ q: String) -> String? { (((ls[q] as? [String: Any])?["labels"] as? [String: Any])?["en"] as? [String: Any])?["value"] as? String }
            if architects.count <= 2 {
                let names = architects.compactMap(label)
                if names.count == architects.count { out.append((names.count > 1 ? "Architects" : "Architect", names.joined(separator: " and "))) }
            } else {
                // (of many, the one twice as written about as any other, by its Wikipedias: the Burj Khalifa's Adrian
                // Smith of three; Cologne's twenty have none such)
                let known = architects.map { q in (q, ((ls[q] as? [String: Any])?["sitelinks"] as? [String: Any])?.count ?? 0) }.sorted { $0.1 > $1.1 }
                if known.count > 1, known[0].1 >= max(4, known[1].1 * 2), let n = label(known[0].0) { out.append(("Architect", n)) }
            }
        }
        wikidataKept[wd] = out
        return out.isEmpty ? nil : out
    }
    /// a thing's own words from the country's guide listings: the listing with its Wikidata id, else the first with
    /// its name (any case and accents); only a description of some length (a line of directions is not one) the
    /// guide's article that lists a thing (by its Wikidata id), or nil WIKIPEDIA'S OPENING: English Wikipedia's first
    /// paragraph for a Wikidata item (its article's title from Wikidata, then the article's summary), else for its
    /// name where that article stands within 150 km of it (a World Heritage record has no article of its own:
    /// Angkor's and the Great Wall's are the place's), without the bracket of other names and sounds after its name;
    /// kept for the app's run, a miss as ""
    static var wikipedia: [String: String] = [:]
    static func wikipediaIntro(wd: String?, name: String, lat: Double, lon: Double, within: [String] = []) async -> String? {
        let key = (wd ?? "") + "|" + name + "|" + within.joined(separator: "|")
        if let had = wikipedia[key] { return had.isEmpty ? nil : had }
        // (NOTHING IS REMEMBERED FROM A DEAD NETWORK: a sight opened offline was kept as having no article for the
        // whole run, its page without words after the wifi came back, critic 17 Dec; only an answer that came is kept)
        var offline = false
        func fetch(_ u: URL) async -> Data? {
            guard let (d, r) = try? await URLSession.shared.data(from: u) else { offline = true; return nil }
            if let h = r as? HTTPURLResponse, h.statusCode >= 500 || h.statusCode == 429 { offline = true }
            return d
        }
        var titles: [(String, Bool)] = []
        if let wd, wd.hasPrefix("Q") {
            var c = URLComponents(string: "https://www.wikidata.org/w/api.php")!
            c.queryItems = [.init(name: "action", value: "wbgetentities"), .init(name: "format", value: "json"), .init(name: "ids", value: wd),
                            .init(name: "props", value: "sitelinks"), .init(name: "sitefilter", value: "enwiki")]
            if let u = c.url, let d = await fetch(u),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let e = (j["entities"] as? [String: Any])?[wd] as? [String: Any],
               let t = ((e["sitelinks"] as? [String: Any])?["enwiki"] as? [String: Any])?["title"] as? String { titles.append((t, false)) }
        }
        if titles.isEmpty {
            titles.append((name, true))
            if name.hasPrefix("The ") { titles.append((String(name.dropFirst(4)), true)) }
            // (a town's article by its name and its region or country, as Wikipedia titles one of many of that name,
            // 26 Nov: "Barcelona, Venezuela", "Chekhov, Moscow Oblast")
            for w in within where !w.isEmpty { titles.append((name + ", " + w, true)) }
        }
        for (title, check) in titles {
            guard let path = title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?
                    .replacingOccurrences(of: "/", with: "%2F"),
                  let su = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/" + path),
                  let sd = await fetch(su),
                  let sj = try? JSONSerialization.jsonObject(with: sd) as? [String: Any],
                  (sj["type"] as? String) == "standard", var x = sj["extract"] as? String, x.count > 60 else { continue }
            // (its lead image's file, for a page with no photo of its own: wikipediaPhoto)
            // (a large one comes as a resized copy, ".../thumb/a/ab/File.jpg/3840px-File.jpg": its file is the part
            // before the size)
            let img = ((sj["originalimage"] as? [String: Any])?["source"] as? String).flatMap { u -> String? in
                guard let parts = URL(string: u)?.pathComponents, let last = parts.last else { return nil }
                let file = parts.contains("thumb") && parts.count >= 2 ? parts[parts.count - 2] : last
                return file.removingPercentEncoding?.replacingOccurrences(of: "_", with: " ")
            }
            if check {
                guard let co = sj["coordinates"] as? [String: Any], let la = (co["lat"] as? NSNumber)?.doubleValue,
                      let lo = (co["lon"] as? NSNumber)?.doubleValue else { continue }
                let dy = (la - lat) * 111.2, dx = (lo - lon) * 111.2 * cos(lat * .pi / 180)
                guard dx * dx + dy * dy <= 150 * 150 else { continue }
            }
            // (the brackets in its first sentence that give other names, sounds or dates:)
            if let dot = x.range(of: ". ") {
                var head = String(x[..<dot.lowerBound])
                head = head.replacingOccurrences(of: #"\s*\([^()]*[:;/][^()]*\)"#, with: "", options: .regularExpression)
                x = head + x[dot.lowerBound...]
            }
            // (and a source's or an editor's note in square brackets)
            x = x.replacingOccurrences(of: #"\s*\[[^\[\]]{1,30}\]"#, with: "", options: .regularExpression)
            wikipedia[key] = x
            // (only an article that passed the place's own check above: a town's, never a namesake's)
            wikipediaImage[key] = img ?? ""
            wikipediaTitle[key] = title
            return x
        }
        if !offline { wikipedia[key] = "" }
        return nil
    }
    static var wikipediaImage: [String: String] = [:]
    static var wikipediaTitle: [String: String] = [:]
    static var wikipediaOther: [String: String] = [:]
    /// A PLACE'S PHOTO FROM ITS WIKIPEDIA ARTICLE (26 Nov: Hallstatt, which the data has no photo of, opened on its
    /// museum's): the article's lead image, through the pages' own photo rule; the article found as wikipediaIntro finds it
    static func wikipediaPhoto(wd: String?, name: String, lat: Double, lon: Double, within: [String] = []) async -> String? {
        _ = await wikipediaIntro(wd: wd, name: name, lat: lat, lon: lon, within: within)
        let key = (wd ?? "") + "|" + name + "|" + within.joined(separator: "|")
        if let f = wikipediaImage[key], !f.isEmpty, let p = photo(f), !(await Montage.isMontage(p)) { return p }
        return await wikipediaNextPhoto(key, lead: wikipediaImage[key])
    }
    /// AN ARTICLE WHOSE LEAD IMAGE IS A MONTAGE, A MAP OR A FLAG: its next photo, in the article's own order (the
    /// first photos of a town's article are of the town; a city's row stood as a letter): of the first three photos
    /// that pass the photo rule, the first that is no montage and loads
    static func wikipediaNextPhoto(_ key: String, lead: String?) async -> String? {
        if let had = wikipediaOther[key] { return had.isEmpty ? nil : had }
        guard let title = wikipediaTitle[key] else { return nil }
        var c = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "parse"), .init(name: "page", value: title), .init(name: "prop", value: "images"),
                        .init(name: "redirects", value: "1"), .init(name: "format", value: "json"), .init(name: "formatversion", value: "2")]
        var got: String?
        var answered = false
        if let u = c.url, let (d, _) = try? await URLSession.shared.data(from: u), { answered = true; return true }(),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let files = (j["parse"] as? [String: Any])?["images"] as? [String] {
            let shown = files.map { $0.replacingOccurrences(of: "_", with: " ") }.filter { f in
                f != lead && photo(f) == f && f.range(of: #"\.(jpe?g|webp)$"#, options: [.regularExpression, .caseInsensitive]) != nil
            }
            for f in shown.prefix(3) {
                guard !(await Montage.isMontage(f)), let url = SetPlaceThumb.commons(f), PagePhoto.cached(url) != nil else { continue }
                got = f; break
            }
        }
        if got != nil || answered { wikipediaOther[key] = got ?? "" }   // (never kept from a dead network)
        return got
    }
    static func listingArticle(_ cc: String, wd: String?) async -> String? {
        guard let wd, case .ok(let d) = await Servers.data.file("listings/\(cc).json"),
              let all = try? JSONSerialization.jsonObject(with: d) as? [String: [[String: Any]]] else { return nil }
        return all.keys.sorted().first { k in (all[k] ?? []).contains { ($0["wd"] as? String) == wd } }
    }
    /// A NOTICE FIRST: a guide's listing whose first words are about tickets, booking, hours or being closed rather
    /// than what the place is ("Open daily May to October", "Admission prices run about $17", "Temporarily closed")
    static let noticeStart = try! NSRegularExpression(pattern:
        "^(strictly limited|limited numbers? of|tickets?\\b|ticket prices|admission\\b|entry (is|fee|costs|to)\\b|entrance (is|fee|costs)\\b|"
        + "(advance )?booking\\b|book (online|ahead|in advance|tickets)|reservations?\\b|opening hours|"
        + "open (daily|every|from|year|mon|tue|wed|thu|fri|sat|sun)|closed (on|for|until|since|due|mon|tue|wed|thu|fri|sat|sun)|"
        + "(currently|temporarily) closed|note:|visits? (are|is|must|by)\\b|(guided )?tours? (only|are|is|must|run|leave)\\b|"
        + "you (must|need|have to|can only|will need) (book|buy|reserve|pay|register))", options: [.caseInsensitive])
    static func isNotice(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces)
        return noticeStart.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    static func leadsWithNotice(_ t: String) -> Bool { isNotice(t) }
    /// FROM ELSEWHERE: a listing whose first sentence is the way there from the guide's own town ("a 30-minute drive
    /// from Griffith", "about an hour away by train"), true only seen from that town
    static let elsewhere = try! NSRegularExpression(pattern:
        "\\b((an?|one|half an?|\\d+(\\.\\d+)?|a few|several|two|three|four|five|ten|twenty|thirty)[ -](hours?|minutes?|mins?|km|kilomet(re|er)s?|miles?)"
        + "( and a half)?\\b[^.]{0,25}\\b(away|from (here|town|the (town|city|centre|center|station|village))|by (train|bus|car|boat|taxi|ferry|foot)|"
        + "(walk|drive|ride) (from|away))|from (here|the (city|town) (centre|center)))", options: [.caseInsensitive])
    /// AS A TIP: a listing that opens talking to the reader ("If you have a car, it is worth driving up", "Take a stroll
    /// around this park", "You can find out about"), a guide's advice rather than what the place is (346 of 57,818)
    /// (and one that opens on the reader's own budget or plans)
    static let tip = try! NSRegularExpression(pattern:
        "^(if (you|your|you're|you've)\\b|you\\b|you'll\\b|you're\\b|your\\b|visitors (can|may|should|must)\\b|don't\\b|do not\\b|make sure\\b|be sure\\b|try\\b|"
        + "take (the|a|bus)\\b|get there\\b)", options: [.caseInsensitive])
    /// A PRICE LIST, not words about the place (a refuge's page read "Serves French fries (€5), ice cream (€5), dinner
    /// (€20)..."): three prices or more
    private static let price = try! NSRegularExpression(pattern: #"([€$£¥₹]\s?\d)|(\bS/\.?\s?\d)|(\d\s?(€|EUR|USD|GBP|CHF|eur|euros?|dollars?)\b)|\b(EUR|USD|GBP|CHF)\s?\d"#)
    /// ABOUT THE COST OR THE WAY: a listing whose first two sentences are what it costs or how to get there (26 Nov walk:
    /// Machu Picchu's page began with the bus fare from Aguas Calientes)
    // (a fare's own words only: a price alone or "cost" caught "low-cost airline", "said to have cost a boatload of
    // silver" and "this $49-million dam"; measured over the 3,715 best-known sights' listings, 6 caught)
    private static let cost = try! NSRegularExpression(pattern: #"(?<!low[- ])\bcosts\b|\b(per person|return trip|one[- ]way|entrance fee|admission fee|round[- ]trip)\b"#, options: [.caseInsensitive])
    static func leadsWithCost(_ t: String) -> Bool {
        let head = t.components(separatedBy: ". ").prefix(2).joined(separator: ". ")
        return cost.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)) != nil
    }
    /// THE FIGURES ITS TEXT GIVES ALREADY, not again under it in another count: the rows without Area or People
    /// where the words shown above More give that figure
    nonisolated static func shownRows(_ f: Facts) -> [(String, String)] {
        let seen = PageOpening.opening(curled(f.prose), 240)
        guard !seen.isEmpty else { return f.rows }
        let area = seen.range(of: #"\d[\d,.]*\s*(km2|km²|square kilomet|sq\.? km|square mile)"#, options: [.regularExpression, .caseInsensitive]) != nil
        let people = seen.range(of: #"\d[\d,.]*\s*(million|billion)?\s*(inhabitants|people|residents)\b|\bpopulation\s*\(\s*(about |around |over |nearly |some |approximately |roughly )?\d|\bpopulation (of|was|is|stood at|reached)\s+(about |around |over |nearly |some |approximately |roughly )?\d"#,
                                options: [.regularExpression, .caseInsensitive]) != nil
        // (a height too)
        let height = seen.range(of: #"\b(elevation|altitude) of (about |around |some |approximately |roughly )?\d[\d,.]*\s*(m|metres|meters|ft|feet)\b|\d[\d,.]*\s*(m|metres|meters|ft|feet) above sea level"#,
                                options: [.regularExpression, .caseInsensitive]) != nil
        // (and what it is the capital of)
        let capital = f.rows.first { $0.0 == "Capital of" }.map { r in
            seen.range(of: #"\bcapital (city )?of (the )?"# + NSRegularExpression.escapedPattern(for: r.1) + #"\b"#,
                       options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]) != nil
        } ?? false
        return f.rows.filter { !(area && $0.0 == "Area") && !(people && $0.0 == "People") && !(height && $0.0 == "Elevation")
            && !(capital && $0.0 == "Capital of") }
    }
    /// whether a text's first sentence says it is a town ("X is a town in", "X is a small city"): not "a castle in the
    /// town of"
    static func saysTown(_ t: String) -> Bool {
        let first = t.components(separatedBy: ". ").first ?? t
        return first.range(of: #"\b(is|was) (a|an|the) ((?!(in|of|on|near|at|by)\b)[\w-]+ ){0,3}(town|city|village|municipality|commune|township)\b"#,
                           options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// a listing's sentences that name no price and no fare, or nil where under 60 characters are left
    static func withoutPrices(_ t: String) -> String? {
        let kept = t.components(separatedBy: ". ").filter { s in
            price.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) == nil
                && cost.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) == nil
        }
        var out = kept.joined(separator: ". ").trimmingCharacters(in: .whitespaces)
        if !out.isEmpty, !out.hasSuffix("."), !out.hasSuffix("!"), !out.hasSuffix("?") { out += "." }
        return out.count >= 60 ? out : nil
    }
    static func isPriceList(_ t: String) -> Bool {
        price.numberOfMatches(in: t, range: NSRange(t.startIndex..., in: t)) >= 3
    }
    static func leadsAsTip(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces)
        return tip.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    /// a listing that opens on a pronoun with nothing named before it (a plain "It is" reads as the page's own name,
    /// and stays)
    static func leadsWithoutSubject(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces)
        if s.range(of: #"^(Its|They|Their|These|Those|He|She|His|Her)\b"#, options: .regularExpression) != nil { return true }
        let first = s.components(separatedBy: ". ").first ?? s
        return first.range(of: #"^(It|This|The [a-z]+) (also|too)\b"#, options: .regularExpression) != nil
    }
    static func leadsFromElsewhere(_ t: String) -> Bool {
        let first = t.components(separatedBy: ". ").first ?? t
        return elsewhere.firstMatch(in: first, range: NSRange(first.startIndex..., in: first)) != nil
    }
    /// the listing's sentences with the notices it opens on moved after the rest; all notices: as it was. An "It" it
    /// now opens on is its name ("It contains the Great Bell" is "Big Ben contains the Great Bell")
    static func noticeLast(_ t: String, name: String) -> String {
        let ends = try! NSRegularExpression(pattern: "([.!?])\\s+(?=[A-Z0-9\"“(])")
        let marked = ends.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "$1\u{1}")
        let parts = marked.split(separator: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.firstIndex(where: { !isNotice($0) }), first > 0 else { return t }
        var out = (parts[first...] + parts[..<first]).joined(separator: " ")
        if out.hasPrefix("It "), let c = out.dropFirst(3).first, c.isLowercase { out = name + out.dropFirst(2) }
        return out
    }

    static func listingText(_ cc: String, wd: String?, name: String) async -> String? {
        // (read and searched off the main thread: a country's whole listings file, Britain's for Big Ben, parsed and
        // walked on it held the page still as it opened, 26 Nov)
        await Task.detached(priority: .userInitiated) { await Self.listingWork(cc, wd: wd, name: name) }.value
    }
    nonisolated private static func listingWork(_ cc: String, wd: String?, name: String) async -> String? {
        guard case .ok(let d) = await Servers.data.file("listings/\(cc).json"),
              let all = try? JSONSerialization.jsonObject(with: d) as? [String: [[String: Any]]] else { return nil }
        var byID: [String] = [], byName: [String] = []
        for k in all.keys.sorted() {
            for l in all[k] ?? [] {
                guard let t = l["d"] as? String, t.count > 60 else { continue }
                if let wd, (l["wd"] as? String) == wd { byID.append(t) }
                // (by name only a sight or a thing to do, never a restaurant, a bar, a hotel or a shop of that name, 26 Nov:
                // the Alhambra had read as a restaurant in Pamplona)
                else if let n = l["n"] as? String, n.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame,
                        ["see", "do", nil].contains(l["k"] as? String) { byName.append(t) }
            }
        }
        let short = name.replacingOccurrences(of: "^(Mount|Mt\\.?|Lake|The) ", with: "", options: .regularExpression)
        func score(_ t: String) -> Int { (t.localizedCaseInsensitiveContains(short) ? 10_000 : 0) + t.count }
        guard var best = (byID.isEmpty ? byName : byID).max(by: { score($0) < score($1) }) else { return nil }
        for (it, verb) in [("It is ", "is "), ("It's ", "is "), ("It was ", "was ")] where best.hasPrefix(it) {
            best = name + " " + verb + best.dropFirst(it.count)
        }
        // (a listing that goes on from its name, as Corfu's did: its name and "is" before it,
        // 26 Nov: Corfu's page began in the middle of a sentence; any other small first letter made capital)
        if let c = best.first, c.isLowercase {
            if best.range(of: #"^(the|a|an|one of) "#, options: .regularExpression) != nil { best = name + " is " + best }
            else { best = c.uppercased() + best.dropFirst() }
        }
        return best
    }

    /// A PAGE'S PHOTO: the first of the place's pictures that is a photo of it as you would see it there; never the
    /// place seen from space (satellite, Landsat, MODIS, Sentinel, the Blue Marble), a map (locator, location, relief,
    /// topographic) or a drawing (any .svg). None left: the page has no photo.
    /// A COUNTRY'S BEST-KNOWN SIGHT'S PHOTO: its things, famous first, the first that is a sight of its own (a
    /// landmark, a mountain, water, nature or a spot) with a photo of it as you would see it there; never one on a
    /// border, a school, a stadium, an airport, a museum's building, a place of mourning, or a picture from above
    static func bestSightPhoto(_ cc: String) async -> String? {
        guard case .ok(let d) = await Servers.data.file(ThingStore.file(cc)),
              let rows = try? JSONSerialization.jsonObject(with: d) as? [[Any]] else { return nil }
        let skip = "border|between|universit|college|school|stadium|arena|airport|station|territory|museum|concentration|camp\\b|memorial|genocide|cemetery|prison|place name"
        let fromAbove = "\\b[0-9]+\\.[0-9]+[NSEW]\\b|^A[0-9]+\\.[0-9]+|aerial image|\\bISS\\b"
        for r in rows {
            guard r.count > 7, let kind = (r[2] as? NSNumber)?.intValue, (2...6).contains(kind),
                  let name = r[1] as? String, let file = r[7] as? String, !file.isEmpty else { continue }
            let what = ((r[6] as? String) ?? "") + " " + name
            if what.range(of: skip, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            if file.range(of: fromAbove, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            if let f = photo(file) { return f }
        }
        return nil
    }

    /// A CITY'S BEST KNOWN SIGHT WITH A PHOTO within 10 km (its landmarks, nature and spots, never a station or an
    /// airport): its id, for a city row whose own photo is a map or a montage. Once per city
    static var sightsNear: [PlaceKey: String] = [:]
    /// regions' outlines (longitude, latitude), as their country's page loaded them
    static var regionRings: [PlaceKey: [[SIMD2<Double>]]] = [:]
    /// A REGION WITH NO PHOTO (2 Dec: Peru's Lima Department stood as an empty space among pictured rows, no city of
    /// it having a photo of its own, its capital Huacho no sight near): the best known sight inside its outline, as a
    /// city takes its best known sight's
    static func sightIn(_ r: Inside, cc: String) -> String? {
        if let k = sightsNear[r.key] { return k.isEmpty ? nil : k }
        guard let rings = regionRings[r.key], let all = ThingStore.shared.things(cc.lowercased()) else { return nil }
        var box = (lo: SIMD2<Double>(repeating: .infinity), hi: SIMD2<Double>(repeating: -.infinity))
        for ring in rings { for p in ring { box.lo = simd_min(box.lo, p); box.hi = simd_max(box.hi, p) } }
        let inside = { (q: SIMD2<Double>) -> Bool in
            guard q.x >= box.lo.x, q.x <= box.hi.x, q.y >= box.lo.y, q.y <= box.hi.y else { return false }
            var odd = false
            for ring in rings where ring.count > 2 {
                var j = ring.count - 1
                for i in ring.indices {
                    let a = ring[i], b = ring[j]
                    if (a.y > q.y) != (b.y > q.y), q.x < (b.x - a.x) * (q.y - a.y) / (b.y - a.y) + a.x { odd.toggle() }
                    j = i
                }
            }
            return odd
        }
        // (none inside, as Lima Department, which surrounds Lima's own region and holds none of the country's listed
        // sights: the best known within its bounds, the place it wraps round)
        // (nor a sight the page already shows in its own rows above: Tbilisi's would have been Sameba Cathedral again)
        let shown = shownSights()
        // (nor the very photo another region shows as its own: Buenos Aires Province took the Congress, whose photo is
        // the city of Buenos Aires's own, the two rows one picture)
        // nor a sight another region of the page took already: the city of Buenos Aires, its own photo given to the
        // Cities row, borrowed the same sight the province round it had)
        let regions = PlacePageState.shared.facts?.regions ?? []
        let rowPhotos = Set(regions.map { $0.photo.replacingOccurrences(of: "_", with: " ") }.filter { !$0.isEmpty })
        let taken = Set(regions.filter { $0.key != r.key }.compactMap { sightsNear[$0.key] }.filter { !$0.isEmpty })
        let ranked = all.filter { !$0.photo.isEmpty && (2...6).contains($0.kind) && !shown.contains($0.id) && !taken.contains($0.id)
                                  && !rowPhotos.contains($0.photo.replacingOccurrences(of: "_", with: " ")) }
            .sorted { $0.fame > $1.fame }
            .map { t -> (String, SIMD2<Double>) in
                let ll = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
                return (t.id, SIMD2(ll.lon, ll.lat))
            }
        let inBox = { (q: SIMD2<Double>) in q.x >= box.lo.x && q.x <= box.hi.x && q.y >= box.lo.y && q.y <= box.hi.y }
        let best = ranked.first { inside($0.1) }?.0 ?? ranked.first { inBox($0.1) }?.0 ?? ""
        sightsNear[r.key] = best
        return best.isEmpty ? nil : best
    }
    /// the sights the page's own rows show first (its Highlights and Activities before Show more): a row lower down
    /// never borrows one of their photos (Japan's Osaka stood with Osaka Castle's, the third Activity's)
    static func shownSights() -> Set<String> {
        let f = PlacePageState.shared.facts
        // (Activities leaves out what Highlights already has, as the page draws it)
        let lights = Set(f?.highlights.map(\.id) ?? [])
        let acts = f?.activities.filter { $0.wd.map { !lights.contains($0) } ?? true } ?? []
        let ids = acts.prefix(rowsFirst).compactMap(\.wd) + (f?.highlights.prefix(rowsFirst).map(\.id) ?? [])
        return Set(ids.map { $0.hasPrefix("wd:") ? String($0.dropFirst(3)) : $0 })
    }
    /// those sights' photos (Osaka's own photo is the very file of Osaka Castle, the third Activity)
    static func shownPhotos(cc: String) -> Set<String> {
        let ids = shownSights()
        let things = ThingStore.shared.things(cc.lowercased())?.filter { ids.contains($0.id) }.map(\.photo) ?? []
        let lights = PlacePageState.shared.facts?.highlights.prefix(rowsFirst).compactMap(\.photo) ?? []
        return Set((things + lights).filter { !$0.isEmpty }.map { $0.replacingOccurrences(of: "_", with: " ") })
    }
    static func sightNear(_ r: Inside, cc: String) -> String? {
        if let k = sightsNear[r.key] { return k.isEmpty ? nil : k }
        guard let at = r.at, let all = ThingStore.shared.things(cc.lowercased()) else { return nil }
        let shown = shownSights()
        let me = EqualEarth.unproject(SIMD2(Double(at.x), Double(at.y)))
        let k = cos(me.lat * .pi / 180)
        let near = all.filter { t in
            guard !t.photo.isEmpty, (2...6).contains(t.kind), t.fame >= 2, !shown.contains(t.id) else { return false }
            let ll = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
            let dx = (ll.lon - me.lon) * k * 111.2, dy = (ll.lat - me.lat) * 111.2
            return dx * dx + dy * dy < 100
        }
        let best = near.max { $0.fame < $1.fame }?.id ?? ""
        sightsNear[r.key] = best
        return best.isEmpty ? nil : best
    }
    /// A COUNTRY'S LANGUAGES as a traveller means them: the official ones, three at most, by their usual names (
    /// Mandarin, Greek, Kurdish), without sign languages or; with none, the most used one (Uruguay, Guadeloupe); and
    /// by hand where the record is wrong for a traveller (the United States' were its territories', Azerbaijan's its
    /// sign language, the United Kingdom's nations had none)
    static func languages(_ official: Any?, used: Any?, cc: String) -> String? {
        let byHand = ["us": "English", "az": "Azerbaijani", "gb-eng": "English", "gb-sct": "English, Scots, Scottish Gaelic",
                      "gb-wls": "Welsh, English", "gb-nir": "English, Irish",
                      "za": "Zulu, Xhosa, Afrikaans, English", "no": "Norwegian, Sámi", "ml": "Bambara, French",
                      "ch": "German, French, Italian, Romansh"]
        if let v = byHand[cc] { return v }
        let names = ["Putonghua": "Mandarin", "Modern Greek": "Greek", "Kurdish language": "Kurdish",
                     "North Korean standard language": "Korean", "British English": "English", "Standard Chinese": "Mandarin",
                     "Standard Taiwanese Mandarin": "Mandarin", "Jersey Legal French": "French", "Grenadian Creole English": "English",
                     "Standard Algerian Berber": "Berber", "Standard Moroccan Tamazight": "Tamazight"]
        func clean(_ any: Any?) -> [String] {
            let all = (any as? [String]) ?? (any as? String).map { [$0] } ?? []
            var seen = Set<String>()
            return all.compactMap { n -> String? in
                guard !n.localizedCaseInsensitiveContains("sign language"), !n.hasPrefix("languages of") else { return nil }
                return names[n] ?? n
            }.filter { seen.insert($0).inserted }
        }
        let own = clean(official)
        let list = own.isEmpty ? Array(clean(used).prefix(1)) : Array(own.prefix(3))
        return list.isEmpty ? nil : list.joined(separator: ", ")
    }
    /// a country by the map's own name ("China",), else the system's
    static func countryName(_ cc: String) -> String {
        if let w = AIContext.map?.world, let i = w.placeIndex[cc.lowercased()] ?? w.placeIndex[cc.uppercased()] { return w.places[i].n }
        return Locale(identifier: "en_GB").localizedString(forRegionCode: cc.uppercased()) ?? ""
    }
    nonisolated static func photo(_ any: Any?) -> String? {
        let all = (any as? [String]) ?? (any as? String).map { [$0] } ?? []
        // (each answer kept: the page's body asked again for every card on every pass, the pattern run each time, a
        // tenth of a second of a page's opening)
        let key = all.joined(separator: "\u{1}")
        photoLock.lock(); let seen = photoSeen[key]; photoLock.unlock()
        if let seen { return seen.isEmpty ? nil : seen }
        let found = all.first { n in
            !n.lowercased().hasSuffix(".svg") && !notPhotos.contains(n) && notAPhoto.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) == nil
        }
        photoLock.lock(); photoSeen[key] = found ?? ""; photoLock.unlock()
        return found
    }
    nonisolated private static let photoLock = NSLock()
    nonisolated(unsafe) private static var photoSeen: [String: String] = [:]
    /// files that are maps or drawings though their names say nothing of it, added as they are found (3 Dec walk:
    /// Madeira's row on Portugal's page was a printed map of the island)
    nonisolated private static let notPhotos: Set<String> = ["Madeira 71.jpg"]
    /// (made once: the pattern was built again for every name tried, many times a page, and opening Big Ben's page held
    /// the screen still for 1.4 s, 26 Nov)
    nonisolated private static let notAPhoto = try! NSRegularExpression(
        pattern: "satellite|satview|\\bnasa\\b|\\besa[0-9]*\\b|cloud-free|copernicus|envisat|eumetsat|\\bterra\\b|landsat|\\bmodis\\b|sentinel-?[0-9]|blue marble|from space|\\biss[0-9]*\\b|\\borbit|relief|topograph|\\bsrtm\\b|locator|location map|\\bmap\\b|\\bkarte\\b|\\bcarte\\b|\\bharta\\b|\\bmapa\\b|\\bkaart\\b|montage|montaje|montagem|mosaico|collage|\\bflag\\b|\\bbandera\\b|\\bbandeira\\b|\\bescudo\\b|bras[aã]o|wappen|blason|stemma|\\bherb\\b|\\bseal of\\b|dannebrog|coat of arms|\\bemblem\\b|quarantine|cuarentena|covid|\\.png$|\\d+\\.\\d+\\s?[NSEW]\\b|\\b[ns][0-9]+[ew][0-9]+\\b|\\.a[0-9]{7}\\.|\\bwms\\b|labell?ed|\\beo\\b|[0-9]utc\\b|[0-9]px-(250|500)m\\b|(real|true)[ -]colou?r"
            // (a road sign is not a picture of the place, 2 Dec: Occitania's was an airport's "Occitanie - La Région"
            // panel, Minnesota's a welcome sign, Sverdlovsk's and Smolensk's border signs, hundreds of towns' alike)
            + "|panneau|road ?sign|border sign|welcomes? you|welcome sign|\\bborder\\.jpe?g$|ortsschild|ortstafel|ortseingang|town sign|city sign|entrance sign|city limits",
        options: [.caseInsensitive])

    /// where a text starts with its own name and then says what it is (,,) in its first 220 characters, any case and
    /// accents; nil when it never does
    nonisolated static func articleStart(_ t: String, _ name: String) -> String.Index? {
        let head = t.prefix(220)
        var from = head.startIndex
        while let r = head.range(of: name, options: [.caseInsensitive, .diacriticInsensitive], range: from ..< head.endIndex) {
            let after = head[r.upperBound...]
            if [" is", " was", " are", " has", " lies", " sits", " (", ","].contains(where: { after.hasPrefix($0) }) {
                return r.lowerBound
            }
            from = r.upperBound
        }
        return nil
    }

    /// a text that stops mid-sentence (a listing kept to its first few hundred characters:) back to its last whole
    /// sentence; one with no whole sentence stays as it is
    static func whole(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let last = t.last, !".!?\"\u{201D})".contains(last),
              let r = t.range(of: ". ", options: .backwards) else { return t }
        return String(t[..<r.lowerBound]) + "."
    }

    /// THE PROSE'S QUOTES AND APOSTROPHES AS TYPE SETS THEM (3 Dec: Annecy's page read 'is called "the Venice of
    /// Savoie"' in typewriter marks): a quote after a space or a bracket opens, any other closes; an apostrophe inside
    /// or after a word is the closing one. Only where it is drawn: the stored words stay as written, as they are matched
    nonisolated static func curled(_ s: String) -> String {
        // (a hyphen standing between spaces is the writer's dash, typed on a keyboard without one)
        let s = s.contains(" - ") ? s.replacingOccurrences(of: " - ", with: " \u{2013} ") : s
        guard s.contains("\"") || s.contains("'") else { return s }
        var t = s.replacingOccurrences(of: "(^|[\\s(\\[\u{2013}\u{2014}])\"", with: "$1\u{201C}", options: .regularExpression)
        t = t.replacingOccurrences(of: "\"", with: "\u{201D}")
        // (never the Dutch elision a name starts with, "'s-Hertogenbosch", "'t Hooft": that is an apostrophe)
        t = t.replacingOccurrences(of: "(^|[\\s(\\[\u{201C}])'(?![st][\\s-])(?=\\p{L})", with: "$1\u{2018}", options: .regularExpression)
        return t.replacingOccurrences(of: "'", with: "\u{2019}")
    }
    /// up to n characters, cut at a whole sentence (16.4: prose)
    static func cut(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        let head = String(s.prefix(n))
        if let r = head.range(of: ". ", options: .backwards) { return String(head[..<r.lowerBound]) + "." }
        return head
    }
    /// a country's name after "of" or "in" standing alone, with "the" where English says it; after a comma it
    /// goes without
    nonisolated static func withThe(_ n: String) -> String {
        n.range(of: #"^(United |Republic |Democratic Republic|Czech Republic|Dominican Republic|Central African|Netherlands|Philippines|Bahamas|Gambia|Maldives|Comoros|Seychelles|Marshall Islands|Solomon Islands|Cayman Islands|Falkland Islands|Faroe Islands|British Virgin|Virgin Islands|Cook Islands|Turks and Caicos|Northern Mariana|Cocos|Isle of Man|Gaza Strip|West Bank|Holy See|Vatican)"#,
                options: .regularExpression) != nil ? "the " + n : n
    }
    /// A CARD'S LINE: its thing's words to their last whole phrase within two lines, capitalised; where they have none
    /// to end on and would end in dots, where it is instead, its town and region (a line that does not fit is
    /// changed, never cut)
    static func cardLine(_ o: ThingStore.Thing) -> String {
        let l = phrase(o.line, 76)
        if !l.hasSuffix("\u{2026}") { return l.prefix(1).uppercased() + l.dropFirst() }
        let p = EqualEarth.unproject(SIMD2(Double(o.at.x), Double(o.at.y)))
        guard let t = TownIndex.shared.nearest(lat: p.lat, lon: p.lon, km: 30) else { return "" }
        let r = t.region.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return r.isEmpty || r.townFolded == t.name.townFolded ? t.name : t.name + ", " + r
    }
    /// A line held to n letters (76: two lines of a Highlights card) by ending at its last whole phrase rather than
    /// cutting it mid-way; only a line with no phrase to end at goes to brief.
    nonisolated static func phrase(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        let head = String(s.prefix(n))
        for sep in [". ", ", ", " – ", " - ", " (", " located ", " which ", " that "] {
            if let r = head.range(of: sep, options: .backwards), head.distance(from: head.startIndex, to: r.lowerBound) >= n / 3 {
                return String(head[..<r.lowerBound])
            }
        }
        // (then, past half the line, before the phrase that says where or when; never right after a word ending in
        // -ed, which needs the phrase that follows it)
        for sep in [" in ", " on ", " off ", " from ", " along ", " during ", " serving ", " between ", " traditionally ", " and "] {
            var end = head.endIndex
            while let r = head.range(of: sep, options: .backwards, range: head.startIndex ..< end),
                  head.distance(from: head.startIndex, to: r.lowerBound) >= n / 2 {
                let before = String(head[..<r.lowerBound])
                if !before.hasSuffix("ed") { return before }
                end = r.lowerBound
            }
        }
        return brief(s, n)
    }
    /// A ROW'S LINE CUT TO WHAT TWO LINES HOLD, AT A SENTENCE OR A WORD (the row cut it itself, in the middle of a
    /// word:): whole sentences while they fit; a first sentence too long is cut at its last whole word, with the mark
    /// of more
    nonisolated static func brief(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        let head = String(s.prefix(n))
        if let r = head.range(of: ". ", options: .backwards), head.distance(from: head.startIndex, to: r.lowerBound) >= n / 3 {
            return String(head[..<r.lowerBound]) + "."
        }
        guard let sp = head.lastIndex(of: " ") else { return head }
        return String(head[..<sp]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:\u{2013}\u{2014}-(")) + "\u{2026}"
    }
    /// a region's name without its level's word at its end, when that leaves a name
    /// a folded region name without the words for its level (before or after the name)
    nonisolated static func bareRegion(_ folded: String) -> String {
        folded.replacingOccurrences(of: "đ", with: "d")
            // (a compass point as a name or its adjective, "Northeast" and "Northeastern Region")
            .replacingOccurrences(of: #"\b(north|south|east|west|northeast|northwest|southeast|southwest)ern\b"#, with: "$1", options: .regularExpression)
            // (Saint, Sankt and St. as one)
            .replacingOccurrences(of: #"\b(saint|sankt|sint|st\.?)\s+"#, with: "st ", options: .regularExpression)
            // (Korea's provinces as the towns file has them: -buk-do north, -nam-do south)
            .replacingOccurrences(of: #"^(.+?)-?buk-?do$"#, with: "north $1", options: .regularExpression)
            .replacingOccurrences(of: #"^(.+?)-?nam-?do$"#, with: "south $1", options: .regularExpression)
            .replacingOccurrences(of: #"-do$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^(region|province|state|department|prefecture|county|district)\s+(of\s+|de\s+la\s+|del\s+|de\s+)?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+(region|province|state|department|prefecture|county|district|city)$"#, with: "", options: .regularExpression)
            // (one name written as one word or two)
            .replacingOccurrences(of: #"[\s\-]"#, with: "", options: .regularExpression)
    }
    /// A REGION RECORD'S NAME, or nil where the record is no name for it: a code, or something else of the place's
    /// name (a park, a mountain); a list's title gives the place it names, and a canton is said without "Canton of"
    nonisolated static func recordName(_ r: [String: Any]) -> String? {
        guard recordSound(r), let n0 = r["n"] as? String, !n0.isEmpty, !n0.hasPrefix("ISO 3166") else { return nil }
        return n0.replacingOccurrences(of: #"^(Administrative (and municipal )?divisions of |Canton of (the )?(?=\p{Lu}))"#, with: "", options: .regularExpression)
    }
    /// whether a region record is the region's (not a park, a mountain, a river… of its name): its words and photo
    /// may be used
    nonisolated static func recordSound(_ r: [String: Any]) -> Bool {
        (r["d"] as? String)?.range(of: #"^(national park|protected area|nature reserve|mountain|river|lake|glacier)\b"#,
                                   options: [.regularExpression, .caseInsensitive]) == nil
    }
    nonisolated static func commaBelow(_ s: String) -> String {
        s.replacingOccurrences(of: "ş", with: "ș").replacingOccurrences(of: "ţ", with: "ț")
            .replacingOccurrences(of: "Ş", with: "Ș").replacingOccurrences(of: "Ţ", with: "Ț")
    }
    nonisolated static func withoutLevel(_ name: String, _ word: String) -> String {
        // (its accent aside)
        let w = " " + word
        guard name.count > w.count + 1,
              let r = name.range(of: w, options: [.caseInsensitive, .diacriticInsensitive, .anchored, .backwards]) else { return name }
        let rest = String(name[..<r.lowerBound])
        // (never down to a word that names nothing alone: a compass point, the capital's, the centre's)
        if rest.range(of: #"^(((north|south)[ -]?)?(east|west|central)|north|south|east|west|central|capital|national capital|upper|lower|middle|inner|outer|greater)(ern)?$"#,
                      options: [.regularExpression, .caseInsensitive]) != nil { return name }
        return rest
    }
    static func big(_ v: Double) -> String {
        if v >= 1_000_000_000 { return String(format: "%.1f billion", v / 1e9) }
        if v >= 1_000_000 { return String(format: "%.1f million", v / 1e6) }
        return Int(v).formatted()
    }
    /// the rows a list shows before its Show more
    static let rowsFirst = 5
    /// A ROW'S PEOPLE, two figures as every row of its list ("1.3 million" over "510,000", never "510,741": a country's
    /// regions read the two forms in one column)
    static func rowPeople(_ v: Double) -> String {
        if v >= 1_000_000 { return big(v) }
        guard v >= 100 else { return Int(v).formatted() }
        let step = pow(10, floor(log10(v)) - 1)
        let r = (v / step).rounded() * step
        // (995,000 rounds up into the millions' form)
        return r >= 1_000_000 ? big(r) : Int(r).formatted()
    }
    static func area(_ v: Any?, cc: String) -> String? {
        // (Norway without Svalbard and Jan Mayen, each a place of its own here: the Nordic Council's figure; the
        // Netherlands in Europe with its lakes and rivers, without the sea: Wikidata's gave its waters too)
        let own: [String: Double] = ["fr": 543_940, "mo": 33.3, "no": 323_781, "nl": 41_543]
        let all = (v as? [NSNumber])?.map(\.doubleValue) ?? (v as? NSNumber).map { [$0.doubleValue] } ?? []
        guard let a = own[cc] ?? all.max(), a > 0 else { return nil }
        return areaWords(a)
    }
    /// an area with its unit in the phone's measures (Settings' Units): "543,940 km²", "17.1 million km²", "2.1 km²";
    /// "210,026 sq mi" where areas are read in square miles (it was written "km²" by hand for everyone)
    static func areaWords(_ km2: Double) -> String {
        let v = Units.us ? km2 * 0.386102 : km2
        return (v < 10 ? String(format: "%.1f", v) : big(v)) + (Units.us ? " sq mi" : " km²")
    }
    /// THE TIME ZONES ROW: offsets only, each once, in order; more than three as a span. A place's zones are the time
    /// zone database's own for it (zone.tab, bundled as place-zones.json: 247 places, 417 zones; public domain), each
    /// as its clock stands now, so the row is right through summer time and when a country changes its clocks. The
    /// server's list is Wikidata's and was wrong where it mattered most: Russia read, Australia, the United States,
    /// India and Chile nothing, Bosnia its winter and summer offsets as two zones. It answers only for a place the
    /// database does not list (Kosovo, the parts of the United Kingdom): where that place's own zones are named by
    /// id, theirs; else the offsets written.
    private static let placeZones: [String: [String]] = {
        guard let u = Bundle.main.url(forResource: "place-zones", withExtension: "json"), let d = try? Data(contentsOf: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: [String]] else { return [:] }
        return j
    }()
    static func zones(_ raw: Any?, cc: String) -> (String, String)? {
        // (short, as a traveller reads it: "UTC+1", "UTC+5:30", and a range or a list "UTC\u{2212}10 to \u{2212}5", 25 Nov:
        // "UTC-10:00 to UTC-05:00" wrapped onto two lines in the United States' table)
        func off(_ m: Int) -> String {
            (m < 0 ? "\u{2212}" : "+") + "\(abs(m) / 60)" + (abs(m) % 60 == 0 ? "" : String(format: ":%02d", abs(m) % 60))
        }
        func text(_ m: Int) -> String { "UTC" + off(m) }
        func minutes(_ s: String) -> Int? {
            guard s.hasPrefix("UTC") else { return nil }
            let rest = s.dropFirst(3)
            guard let sign = rest.first else { return 0 }
            let n = rest.dropFirst().split(separator: ":").compactMap { Int($0) }
            guard let h = n.first else { return nil }
            let m = h * 60 + (n.count > 1 ? n[1] : 0)
            return sign == "-" || sign == "\u{2212}" ? -m : m
        }
        let every = (raw as? [String]) ?? (raw as? String).map { [$0] } ?? []
        let known = (placeZones[cc] ?? []).compactMap { TimeZone(identifier: $0) }
        let own = known.isEmpty ? every.filter { $0.contains("/") }.compactMap { TimeZone(identifier: $0) } : known
        let named = Set(own.map { ($0.secondsFromGMT() - Int($0.daylightSavingTimeOffset())) / 60 })
        let m = (named.isEmpty ? Set(every.compactMap(minutes)) : named).sorted()
        guard let first = m.first, let last = m.last else {
            // (words only, for a place the database does not list: the words)
            return every.isEmpty ? nil : (every.count == 1 ? "Time zone" : "Time zones", every.prefix(3).joined(separator: ", "))
        }
        if m.count == 1 { return ("Time zone", text(first)) }
        // (UTC itself after a minus offset is written whole, so a bare "+0" never follows a minus)
        let next = { (m: Int) in m == 0 ? text(0) : off(m) }
        return ("Time zones", m.count <= 3 ? text(first) + ", " + m.dropFirst().map(next).joined(separator: ", ") : "\(text(first)) to \(next(last))")
    }
    /// THE PLUGS BY THEIR LETTERS, as travellers and adapters name them. The server's words are Wikidata's labels, a
    /// mix of trade names and standards ( on Monaco's page). The British family's label alone is the old round-pin D
    /// (Monaco, Senegal, Madagascar, Chad: C, D, E... in the published lists); beside a British standard of its own
    /// it adds nothing.
    static func plugs(_ v: Any?) -> String? {
        let names = (v as? [String]) ?? (v as? String).map { [$0] } ?? []
        let british = names.contains("BS 1363") || names.contains("BS 546")
        var letters = Set<String>()
        for n in names {
            switch n {
            case "NEMA 1-15": letters.insert("A")
            case "NEMA 5-15": letters.insert("B")
            case "Europlug": letters.insert("C")
            case "BS 546": letters.insert("D")
            case "Schuko": letters.insert("F")
            case "BS 1363": letters.insert("G")
            case "AS/NZS 3112": letters.insert("I")
            case "SN 441011": letters.insert("J")
            case "IEC 60906-1": letters.insert("N")
            case "AC power plugs and sockets: British and related types": if !british { letters.insert("D") }
            default: if n.hasPrefix("Type "), n.count == 6, let l = n.last { letters.insert(String(l)) }
            }
        }
        return letters.isEmpty ? nil : "Type " + letters.sorted().joined(separator: ", ")
    }
}

/// THE PAGE (16.3, 16.4)
struct PlacePageView: View {
    let map: MapController
    let water: Water
    @State private var stack = PlacePageState.shared
    /// the water's stop before the page came (it goes back there when the page closes)
    @State private var before: Water.Stop?

    var body: some View {
        // every page of the stack, the top one last (the ones under it stay as they were, scrolled where they were)
        ZStack {
            ForEach(stack.pages) { page in
                PageLayer(map: map, water: water, page: page, top: page === stack.top)
                    // (VoiceOver on the page that is up only: its last words were followed by the rows of the page under it)
                    .accessibilityHidden(page !== stack.top)
            }
        }
        // (from the moment the last page starts closing, not once it has gone: what closed it may move the water
        // itself, a search pick or the Map tab, and the page's stop must not undo that)
        .onChange(of: stack.standing) { _, open in
            if open { water.pageUp = true; before = water.stop; water.go(.closed); return }
            let sheet = water.pageSheet
            water.pageSheet = false
            let b = before
            before = nil
            let down = {
                water.pageUp = false
                // back to where it was only if nothing else has moved the water since (the page put it at the capsule,
                // or its own sheet had it at 50%)
                if let b, water.stop == .closed || sheet { water.go(b) }
            }
            // (over Regions' list or the stamped list: the water rises with its rows once the page is back in its row's spot; risen at
            // once, the rows rode up across the shrinking page, its words and theirs over each other)
            if water.regions || water.stampedList, !sheet, !Motion.reduce {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if !stack.standing { down() } }
            } else { down() }
        }
        // THE PAGE'S OWN SHEET (16.6): the water pulled up from the tab capsule, or Sources tapped, comes to 50% holding
        // the page's sheet; back down to the capsule, the sheet goes
        .onChange(of: water.stop) { _, s in
            guard stack.standing else { return }
            if s == .closed { water.pageSheet = false; return }
            if !water.pageSheet { water.pageSheet = true }
            if s == .quarter { water.go(.half) }
        }
        .onChange(of: stack.sheetAsked) { _, _ in
            guard stack.standing else { return }
            water.pageSheet = true
            water.go(.half)
        }
    }
}

/// ONE PAGE of the stack, grown from its origin
private struct PageLayer: View {
    /// "Your record"'s numbers: big, and growing with the phone's text size as a large title does
    @ScaledMetric(relativeTo: .largeTitle) private var recordBig: CGFloat = 64
    let map: MapController
    let water: Water
    let page: PlacePageState.OnePage
    let top: Bool
    init(map: MapController, water: Water, page: PlacePageState.OnePage, top: Bool) {
        self.map = map; self.water = water; self.page = page; self.top = top
        let c = Self.rgb(page.country)
        _groundRGB = State(initialValue: c)
        _ground = State(initialValue: c.map(Self.color))
    }
    @State private var ground: [Color] = []
    /// the same colours as the shader takes them (sRGB, 0 to 1)
    @State private var groundRGB: [SIMD3<Double>] = []
    /// how far the page is pulled down past its top: the top photo grows into it, so above the page is always the photo
    @State private var pull: CGFloat = 0
    /// how far the page's end is below the screen's bottom (the white under the capsule gives way to the ground there)
    @State private var endBelow: CGFloat = .infinity
    @GestureState private var headerLive = false
    /// where the long lists start in the page (the head's search takes the page there), and the scroll's place
    @State private var listsY: CGFloat?
    @State private var spot = ScrollPosition(edge: .top)
    /// words have gone up under the head (the top edge's blur is on)
    @State private var under = false
    /// THE PAGE'S LOADING: the page shows once its facts and its top photo are both in (the facts waited for up to 8
    /// s, the photo up to 2.5 s after them), all at once; until then the ground and the logo. The logo only a
    /// quarter second after the page has grown, so a quick page never flashes it.
    @State private var shown = false
    @State private var waited = false
    /// where the name stands on the photo's dissolve (in the page's own space)
    @State private var nameAt: CGRect?
    /// how much taller the name and its line stand than one line each at the standard text size (a larger text size,
    /// a name on two lines): the photo's room grows by it, so the words grow down into the page, never up over the photo
    @State private var nameExtra: CGFloat = 0
    /// the top photo's band under the status bar is dark, and the photo is still under the bar (StatusInk)
    @State private var photoDark = false
    @State private var photoUnderBar = true
    static let nameBase: CGFloat = {
        let t = UITraitCollection(preferredContentSizeCategory: .large)
        return UIFont.preferredFont(forTextStyle: .largeTitle, compatibleWith: t).lineHeight + 12
            + UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: t).lineHeight + 8
    }()

    var body: some View { pageBody }

    @ViewBuilder private var pageBody: some View {
        let L = water.layout
        do {
            let key = page.key
            let full = CGRect(x: 0, y: 0, width: L.W, height: L.H)
            let p = page.p * (1 - min(0.6, page.drag / (L.H * 1.2)))
            let below = page.origin.isEmpty
            // (under Reduce Motion it fades in where it stands)
            let from = below ? full.offsetBy(dx: 0, dy: Motion.reduce ? 0 : L.H) : page.origin
            let r = CGRect(x: from.minX + (full.minX - from.minX) * p,
                           y: from.minY + (full.minY - from.minY) * p + page.drag * 0.5,
                           width: from.width + (full.width - from.width) * p,
                           height: from.height + (full.height - from.height) * p)
            // (at full, the screen's own corner: a fixed 55 left triangles of map at the corners of phones rounded less)
            // (out of a card's photo: from its square corners, as the photo is drawn)
            let c0 = below ? L.screenCorner : page.fromPhoto != nil ? 0 : min(from.height / 2, 22)
            let corner = c0 + (L.screenCorner - c0) * p
            // what is under the page dims a little as it grows, and the page itself fades over its first and last
            // stretch, so it never lands as a small card on the map where it opened from (the camera may have moved
            // since)
            Color.black.opacity(0.12 * Double(p))
                .frame(width: L.W, height: L.H)
                .allowsHitTesting(false)
            // THE CARD'S PHOTO IN THE SHAPE: a page grown out of a card's photo is one shape all the way, the photo
            // growing with the page coming in over it; closing, the page goes out of it and the shape lands as the
            // photo itself, its plus where the card's is (never the page see-through over the card standing under it)
            if let u = page.fromPhoto {
                PagePhoto(url: u)
                    .frame(width: r.width, height: r.height)
                    .overlay(alignment: .topTrailing) {
                        Icon5(key: "plus", ink: Palette.ink, size: 22)
                            .frame(width: 44, height: 44)
                            .glassEffect(MarkStore.shared.state(key).wished ? PageGlass.control.tint(Palette.blue) : PageGlass.control, in: .circle)
                            .padding(8)
                            // (the card's, so only near the card's size: at full size it stood on the page's Share)
                            .opacity(max(0, 1 - Double(p) / 0.3))
                    }
                    // (and the turning logo on it while the page is fetched, as on a page's own ground: the photo alone
                    // at full size said nothing of a page coming)
                    .overlay {
                        if !shown && page.p > 0.98 {
                            TimelineView(.animation(paused: Motion.reduce || !waited)) { ctx in
                                let t = ctx.date.timeIntervalSinceReferenceDate
                                LogoMark(phase: LogoMark.rest + (Motion.reduce ? 0 : t.truncatingRemainder(dividingBy: 2.4) / 2.4 * 2 * .pi))
                            }
                            .frame(width: 88, height: 88)
                            .opacity(waited ? 1 : 0)
                            .transition(.identity)
                            .animation(Motion.quick, value: waited)
                            .accessibilityLabel("Loading")
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                    .offset(x: r.minX, y: r.minY)
                    .frame(width: L.W, height: L.H, alignment: .topLeading)
                    .allowsHitTesting(false)
            }
            content(key, L: L)
                .frame(width: L.W, height: L.H)
                // one scale for both sides (the way Apple's zoom grows a view): the page is never squeezed or
                // stretched on the way; the rounded rectangle growing from what opened it shows as much of it as fits
                .scaleEffect(r.width / L.W, anchor: .topLeading)
                .offset(x: r.minX, y: r.minY)
                .frame(width: L.W, height: L.H, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous).offset(x: r.minX, y: r.minY).size(r.size))
                // (out of a card's photo: the photo grows on its own until the page is ready, then the page is there
                // over it, never its bare ground and the turning logo in the photo's place first)
                // (from below it is whole all the way, never faint)
                .opacity(page.fromPhoto != nil && !shown ? 0 : below ? (Motion.reduce ? Double(p) : 1) : min(1, Double(p) / 0.3))
                .allowsHitTesting(top && page.p > 0.98)
                .onAppear {
                    groundRGB = Self.rgb(page.country); ground = groundRGB.map(Self.color)
                    if page.p == 0, !page.closing {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.017) {
                            guard page.p == 0, !page.closing else { return }
                            page.grewFrom = CACurrentMediaTime()
                            withAnimation(Motion.reduce ? Motion.tight : .spring(response: 0.5, dampingFraction: 1)) { page.p = 1 } completion: {
                                // (the map rests under a page that covers it whole: it drew 30 times a second under it)
                                guard page.p == 1, !page.closing, PlacePageState.shared.standing, !MapLayer.resting else { return }
                                MapLayer.rest(true); PlacePageState.shared.restedMap = true
                            }
                        }
                    }
                }
                .onChange(of: page.country) { _, c in groundRGB = Self.rgb(c); ground = groundRGB.map(Self.color) }
                // white clock over a dark photo, only for the top page at full size
                .onChange(of: top && page.p > 0.98 && shown && photoDark && photoUnderBar, initial: true) { _, w in
                    StatusInk.set(w, for: "\(ObjectIdentifier(page).hashValue)")
                }
                .onDisappear { StatusInk.set(false, for: "\(ObjectIdentifier(page).hashValue)") }
        }
    }


    /// the head's height over a page: the circles and 8 pt under them
    static func headBar(_ L: Layout) -> CGFloat { L.headBottom + 8 }

    @ViewBuilder private func content(_ key: PlaceKey, L: Layout) -> some View {
        ScrollViewReader { reader in
        ScrollView {
            VStack(spacing: 32) {
                // THE PHOTO AT THE TOP: the screen's whole width, from its top edge under the head, no box; its lower
                // part dissolves into the page's gradient (a gradient edge, never a cut), and the name stands on that
                // dissolve with the buttons straight under it. No flag over a photo.
                let hero = page.facts?.photo.flatMap { Self.commons($0, width: 1400) }
                if let u = hero {
                    // (wider than the page's margins by drawing past them: the margins of everything under it stay)
                    Color.clear
                        .frame(height: Self.heroH(L) + nameExtra + pull)
                        .overlay(alignment: .bottom) {
                            PagePhoto(url: u, stand: page.facts?.photo.flatMap { Self.commons($0, width: 800) }) { img in
                                if let cg = img.cgImage {
                                    photoDark = StatusInk.darkTop(cg, width: L.W, height: Self.heroH(L), band: L.safeTop)
                                }
                                // a town's or a thing's gradient is its photo's colour; a country's stays its flag's
                                guard key.kind != .country, let cg = img.cgImage else { return }
                                let c = Self.rgb(cg, photo: true)
                                if !c.isEmpty { groundRGB = c; withAnimation(Motion.quick) { ground = c.map(Self.color) } }
                            }
                            // DEPTH AS YOU SCROLL: the photo goes up at two thirds of the page's pace, so the words
                            // pass over a picture further away (pulled down, it grows instead)
                            .visualEffect { [bar = Self.headBar(L), reduce = Motion.reduce] c, g in
                                // (measured from the screen's top: the head's bar makes the scroll's own top lower)
                                let y = g.frame(in: .scrollView(axis: .vertical)).minY + bar
                                return c.offset(y: y < 0 && !reduce ? -y * 0.35 : 0)
                            }
                            // (a picture of the place, under its name: nothing more for VoiceOver to say)
                            .accessibilityHidden(true)
                        }
                        .clipped()
                        // its lower third dissolves into the page along a soft, uneven line, never a straight one (P05 §2)
                        // pulled down past the top, the photo grows up into the gap (never the ground above it);
                        // the dissolve keeps its own height at the bottom
                        .mask {
                            VStack(spacing: 0) {
                                Rectangle().frame(height: pull)
                                // (the dissolve keeps the photo's own height; the name's extra room under it is page)
                                PhotoDissolve(seed: page.name).frame(height: Self.heroH(L))
                                Color.clear.frame(height: nameExtra)
                            }
                        }
                        // the name on the photo's dissolve, inside its height (the buttons follow the photo at once)
                        .overlay(alignment: .bottom) {
                            top(key, L: L, under: true).padding(.horizontal, 16).padding(.bottom, 8)
                                // (where it stands, so it can be drawn there while the photo is fetched)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pageContent")) } action: {
                                    nameAt = $0
                                    let extra = max(0, ($0.height - Self.nameBase).rounded())
                                    if abs(extra - nameExtra) > 0.5 { nameExtra = extra }
                                }
                        }
                        .padding(.horizontal, -16)
                        .padding(.bottom, -12)
                        .padding(.top, -pull)
                } else {
                    top(key, L: L)
                }
                marking(key)
                if let f = page.facts, !f.prose.isEmpty { PageOpening(text: PlacePageState.curled(f.prose)).id(f.prose) }
                if let f = page.facts, case let rows = PlacePageState.shownRows(f), !rows.isEmpty { factsGrid(rows) }
                if let f = page.facts, !f.visa.isEmpty || !f.advice.isEmpty { forYou(f) }
                // (a card with the page's own top photo goes to the row's end, so the row opens on something new: Japan's
                // first card was the same Mount Fuji photo as right above it, 26 Nov walk)
                // (and a card of the sight the top photo is of, another photo of it: a city's top photo of its cathedral
                // was followed by a first card of the same cathedral)
                // (the very same photo to the end; one only named in the top photo's file second, after one new card, 3 Dec:
                // Barcelona's top photo is filed as an aerial view of the Sagrada Família, a speck in a view of the city,
                // and its best known sight went to the end of the row)
                if let f = page.facts, !f.highlights.isEmpty {
                    let same = { (h: PlacePageState.Highlight) in f.photo != nil && PlacePageState.photo(h.photo) == f.photo }
                    let named = { (h: PlacePageState.Highlight) in f.photo != nil && !same(h) && Self.pictures(f.photo!, h.name, page: page.name) }
                    let fresh = f.highlights.filter { !same($0) && !named($0) }
                    highlights(Array(fresh.prefix(1)) + f.highlights.filter(named) + fresh.dropFirst() + f.highlights.filter(same),
                               title: f.highlightsTitle, L: L).id("highlights")
                }
                // ("lists": where the head's search takes the page, the first of its long lists) (where the first
                // long list starts: the head's search brings its title under the field)
                // (by its name too, where the guide's listing carries no id, 3 Dec: Sapporo's page showed the Sapporo TV
                // Tower as its first card and again as its fourth Activity)
                if let f = page.facts, case let shown = Set(f.highlights.map(\.id)),
                   case let shownNames = Set(f.highlights.map { PlacePageState.fold($0.name) }),
                   case let left = f.activities.filter({ ($0.wd.map { !shown.contains($0) } ?? true) && !shownNames.contains(PlacePageState.fold($0.name)) }),
                   // (a venue's six places down counted again among the rows left: its push was counted among rows the
                   // cards then took away; the first forty only)
                   case let acts = PlacePageState.settled(Array(left.prefix(40))) + left.dropFirst(40),
                   !acts.isEmpty {
                    ActivitiesList(all: acts, country: page.country)
                        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named("page")).minY }) { listsY = $0 }
                }
                if let f = page.facts, !f.regions.isEmpty {
                    // (under the country's own word for them: Germany's Länder, Switzerland's cantons, Japan's prefectures)
                    insideList(RegionCatalog.shared.partsTitle(page.country), f.regions)
                        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named("page")).minY }) { y in
                            if f.activities.isEmpty { listsY = y }
                        }
                }
                if let f = page.facts, !f.cities.isEmpty { insideList("Cities", f.cities) }
                // NOTHING ON THE PAGE MATCHES what is typed in the head's field: every long list went and the page said
                // nothing, the search seeming dead (2 Dec walk, "lisbon" on Austria's page); the results box's own words,
                // in the ink, where the lists start
                if let f = page.facts, case let q = PlacePageState.fold(PlacePageState.shared.filter.trimmingCharacters(in: .whitespaces)), !q.isEmpty,
                   case let shown = Set(f.highlights.map(\.id)),
                   !f.activities.contains(where: { a in (a.wd.map { !shown.contains($0) } ?? true) && PlacePageState.fold(a.name + " " + a.line).contains(q) }),
                   !(f.regions + f.cities).contains(where: { PlacePageState.fold($0.name).contains(q) }) {
                    Text("No results")
                        .font(.body)
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 0) {
                    if MapSettingsStore.shared.value.ai { suggestions() }
                    VStack(alignment: .leading, spacing: 32) {
                        // (NOTHING CAME: said, with another try; a failed load was a name, Stamp | Wishlist and empty
                        // ground, critic 17 Dec, where Apple Maps says it is offline and offers again)
                        CantLoadRow(page: page)
                        if MarkStore.shared.state(key).stamped { record(key) }
                        // (only when the page drew on something: a page whose facts came back empty, offline or
                        // unknown to the server, showed a lone "Sources" over nothing)
                        if let f = page.facts, !f.prose.isEmpty || f.photo != nil || !f.rows.isEmpty || !f.activities.isEmpty
                            || !f.highlights.isEmpty || !f.regions.isEmpty || !f.cities.isEmpty || !f.visa.isEmpty || !f.advice.isEmpty {
                            SourcesRow(facts: f, kind: key.kind)
                        }
                    }
                }
                Color.clear.frame(height: 140).id("end")
            }
            .padding(.horizontal, 16)
            .coordinateSpace(.named("page"))
            // (the photo still from the screen's top edge: the bar below makes room the page does not want)
            .padding(.top, -Self.headBar(L))
        }
        // THE TOP EDGE, scrolled, IS APPLE'S SOFT EDGE (9 Dec): a bar the head's height that is there and not seen, so
        // words and photos blur and fade as they go up under the circles, as on the Lists and the Profile's pages;
        // the page's own fade ended them in a line under the circles (critic 9 Dec, Matterhorn's Stamp and Wishlist)
        .safeAreaBar(edge: .top, spacing: 0) {
            Rectangle().fill(Palette.white.opacity(0.002)).frame(height: Self.headBar(L)).frame(maxWidth: .infinity)
                .padding(.horizontal, -40).allowsHitTesting(false)
        }
        .scrollBlur()
        .scrollIndicators(.hidden)
        .scrollPosition($spot)
        #if DEBUG
        // (the test driver's `scrolltest <y>`: the page that far down)
        .onChange(of: ScrollTest.shared.y) { _, y in spot.scrollTo(y: y) }
        #endif
        .opacity(shown ? 1 : 0)
        .coordinateSpace(.named("pageContent"))
        // at the bottom, under the tabs' capsule, the rows fade out over the ground; none at the end
        .mask {
            let f = Double(min(1, max(0, (endBelow - 40) / 220)))
            VStack(spacing: 0) {
                // THE TOP EDGE, scrolled (Apple's soft scroll edge, which never reaches this page drawn over the whole
                // screen, 25 Nov: "Toulouse" read under the search circle and a row's plus under the share circle): the
                // rows fade out as they go up under the head's circles; at the top nothing is faded (the photo stays whole).
                // Gone the whole height of the circles: the fade started inside them, so a row's plus circle stood half
                // drawn under the share circle, glass on glass, and a photo under the search circle (critic 3 Dec)
                // (now Apple's soft edge under the head's bar, above: nothing of the page's own at the top)
                Color.black
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(1 - f), location: 0.55),
                                       .init(color: .black.opacity(1 - f), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: L.H - L.capsule.minY + 64)
            }
        }
        .onChange(of: PlacePageState.shared.toEnd) { _, n in reader.scrollTo(n == 1 ? "highlights" : "end", anchor: .top) }
        // what is typed in the head's field narrows the long lists: the page goes to them as the first letter comes
        // (they were under the photo and the prose, out of sight, while they changed)
        .onChange(of: PlacePageState.shared.filter.isEmpty) { _, empty in
            guard top, !empty, let y = listsY else { return }
            // (the list's title 130 pt down, under the head's field)
            withAnimation(Motion.chrome) { spot.scrollTo(y: max(0, y - 130)) }
        }
        // THE TABS DRAW IN as the page goes down (past its top), and open again as it comes back up (F141; Apple's
        // minimising tab bar)
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { old, new in
            guard top else { return }
            let want: CGFloat = new > 60 && new > old + 2 ? 1 : (new < old - 6 || new <= 60) ? 0 : water.mini
            water.setMini(want)
        }
        .onDisappear { if top { water.setMini(0) } }
        // THE TOP EDGE (Apple's scroll edge under a bar; the system's never reaches this page, laid out over the whole
        // screen): once words go up under the head they blur and fade into it, never read through its glass
        .onScrollGeometryChange(for: CGFloat.self, of: { max(0, -($0.contentOffset.y + $0.contentInsets.top)) }) { _, v in
            if v != pull { pull = v }
        }
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.height + $0.contentInsets.bottom - $0.contentOffset.y - $0.containerSize.height }) { _, v in
            let r = v.rounded()
            if r != endBelow { endBelow = r }
        }
        // (the photo goes up at two thirds of the page's pace and dissolves over its lower third: under the status bar
        // until about there)
        .onScrollGeometryChange(for: Bool.self, of: {
            0.65 * ($0.contentOffset.y + $0.contentInsets.top) + L.safeTop < Self.heroH(L) * 0.62
        }) { _, u in if u != photoUnderBar { photoUnderBar = u } }
        .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y + $0.contentInsets.top > 4 }) { _, u in
            if u != under { withAnimation(Motion.quick) { under = u } }
        }
        }
        .overlay {
            // THE NAME YOU TAPPED, while the page's photo is fetched: drawn where it will stand on the photo's dissolve,
            // so it is there before the photo and the rest arrive round it in one frame (Bretagne's page stood a second
            // as the turning logo alone, the name gone)
            if !shown, page.settled || page.headReady, page.facts?.photo != nil, let r = nameAt {
                VStack(spacing: 12) {
                    Text(PlacePageState.curled(page.name)).font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    if !page.what.isEmpty {
                        Text(PlacePageState.curled(page.shownWhat)).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(width: r.width)
                .position(x: r.midX, y: r.midY)
                .allowsHitTesting(false)
                .transition(.identity)
            }
        }
        .overlay {
            if !shown {
                // (the logo's own animation: its light turning round the line, a turn in 2.4 s; still with Reduce Motion)
                TimelineView(.animation(paused: Motion.reduce || !waited)) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    LogoMark(phase: LogoMark.rest + (Motion.reduce ? 0 : t.truncatingRemainder(dividingBy: 2.4) / 2.4 * 2 * .pi))
                }
                    .frame(width: 88, height: 88)
                    .opacity(waited ? 1 : 0)
                    .transition(.identity)
                    .animation(Motion.quick, value: waited)
                    .accessibilityLabel("Loading")
            }
        }
        // (the facts' photo fetched before the page shows, so it never pops in over a page already laid out)
        .task(id: page.settled || page.headReady) {
            guard !shown, page.settled || page.headReady else { return }
            // (not while it is still growing: switched on without animation mid-growth, the growing jumped to full size
            // in one frame, filmed 11 Dec; the spring's half second and a frame)
            let left = page.grewFrom + 0.55 - CACurrentMediaTime()
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            guard !shown else { return }
            // (its photo already on the phone, or none: the page's words are there from its first frame and grow with
            // it, never faded in over a blank page once it has opened)
            let u = page.facts?.photo.flatMap({ Self.commons($0, width: 1400) })
            var t = Transaction(); t.disablesAnimations = true
            // (or its 800 copy, a card's, kept: drawn until its own comes, so a card's page is there without the wait)
            let card = page.facts?.photo.flatMap({ Self.commons($0, width: 800) })
            if u.map({ PagePhoto.cached($0) != nil }) ?? true || card.map({ PagePhoto.cached($0) != nil }) == true {
                withTransaction(t) { shown = true }; return
            }
            // (kept on the phone from before: read in, a moment, then there at once as well)
            if let u, FileManager.default.fileExists(atPath: PagePhoto.disk(u).path) {
                await PagePhoto.prefetch(u)
                withTransaction(t) { shown = true }
                return
            }
            if let u {
                await withTaskGroup(of: Void.self) { g in
                    g.addTask { await PagePhoto.prefetch(u) }
                    g.addTask { try? await Task.sleep(for: .seconds(2.5)) }
                    await g.next()
                    g.cancelAll()
                }
            }
            // (and fetched while the page stood with the logo: the page there in one frame, as from the phone; it
            // faded in over a quarter second, Provence's page filmed 2 Dec; nothing fades)
            withTransaction(t) { shown = true }
        }
        .task {
            await page.grown()
            try? await Task.sleep(for: .milliseconds(250))
            waited = true
            // (a page whose facts never come is shown as it is after 8 s; at 2.5 s a slow answer came after the page
            // was up and filled it in front of the eye, 15 Nov)
            try? await Task.sleep(for: .milliseconds(7200))
            if !shown { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { shown = true } }
        }
        // THE GROUND: the app's moving gradient behind the whole page, in the flag's or the photo's colours, still
        // while the page scrolls over it; under it white, so the colours stay light behind the words
        .background {
            ZStack {
                Palette.white
                // (only the page on top moves: those under it are still, never running unseen)
                // (washed as the app's quiet grounds, most of the way to cream: Switzerland's stood in loud salmon cut by
                // a white streak, the ground louder than the words on it and its two pills two whites, critic 11 Dec;
                // the flag's colour stays as a hint that breathes)
                LivingField(custom: groundFour, paused: !top, saturation: 1.16, power: 2.0, wash: LivingField.quiet().wash).opacity(0.7)
            }
            .ignoresSafeArea()
        }
    }

    /// THE TOP (16.4.1): a country's flag (4:3, 64 pt tall) centred 24 pt under the head's foot, its name under it; any
    /// other place its country's flag small and its line of what it is. Pulling it down closes the page (A16.1)
    /// `under`: the photo is above it, so it sits under the photo, not under the head
    private func top(_ key: PlaceKey, L: Layout, under: Bool = false) -> some View {
        VStack(spacing: 12) {
            if under {
                // (a photo above: no flag)
            } else if key.kind == .country, let f = Flags.wide(page.country) {
                f.resizable().aspectRatio(4 / 3, contentMode: .fit).frame(height: 64)
            } else if let f = Flags.square(page.country) {
                f.resizable().frame(width: 29, height: 29)
            }
            Text(PlacePageState.curled(page.name)).font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                // THE NAME'S HOLD MENU (16.7), the same actions as the page's sheet: Show in passport (a stamped country),
                // Share (Its book and Add to a list wait for the books and Lists)
                .contextMenu {
                    Section(page.name) {
                        if key.kind == .country, MarkStore.shared.state(key).stamped {
                            Button("Show in passport") {
                                PlacePageState.shared.closeAll()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { BookState.shared.open(showing: key.id) }
                            }
                        }
                        if let u = PlaceShare.url(name: page.name, key: key, cc: page.country) {
                            ShareLink(item: u, subject: Text(page.name), message: Text(page.name)) { Text("Share") }
                        }
                    }
                }
            if !page.what.isEmpty {
                // (centred under the centred name: a long line wrapped left-aligned under it, 26 Nov)
                Text(PlacePageState.curled(page.shownWhat)).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, under ? 0 : L.headBottom + 24)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($headerLive) { _, live, _ in live = true }
            .onChanged { v in
                page.drag = max(0, v.translation.height)
                // (the map shows again round the page pulled down)
                if PlacePageState.shared.restedMap { PlacePageState.shared.restedMap = false; MapLayer.rest(false) }
            }
            .onEnded { v in
                if v.translation.height > 120 || v.predictedEndTranslation.height > 260 { PlacePageState.shared.close() }
                else { withAnimation(.spring(response: 0.42, dampingFraction: 1)) { page.drag = 0 } }
            })
        .onChange(of: headerLive) { _, live in
            if !live, page.drag > 0, page.p > 0.5 { withAnimation(.spring(response: 0.42, dampingFraction: 1)) { page.drag = 0 } }
        }
    }

    /// THE MARKING BLOCK (16.4.2): the stamping card's own buttons
    private func marking(_ key: PlaceKey) -> some View {
        let s = MarkStore.shared.state(key)
        // a place in a country stamps its country too; a country's own page leaves it to the store (its territories'
        // sovereign rule)
        let cc = key.kind == .country ? "" : page.country
        return HStack(spacing: 12) {
            Button {
                Task {
                    if s.stamped { Feel.lift(); await MarkStore.shared.unstamp(key, name: page.name) }
                    else { Feel.stamp(); await MarkStore.shared.stamp(key, name: page.name, cc: cc) }
                }
            } label: {
                // (the app's black with white words, in one frame, as on every card: lime was left here, 25 Dec)
                Text(s.stamped ? "Stamped" : "Stamp").font(.body.weight(.semibold))
                    .foregroundStyle(s.stamped ? Palette.white : Palette.ink).lineLimit(1)
                    .contentTransition(.identity)
                    .frame(maxWidth: .infinity).padding(.vertical, 10).frame(minHeight: 44)
                    .animation(nil) { $0.background { Capsule().fill(s.stamped ? Palette.ink : .clear) } }
                    .glassEffect(PageGlass.control, in: .capsule)
            }
            Button {
                guard !s.stamped else { Feel.refuse(); return }
                Feel.tap()
                Task {
                    if s.wished { await MarkStore.shared.unwish(key, name: page.name) }
                    else { await MarkStore.shared.wish(key, name: page.name, cc: cc) }
                }
            } label: {
                Text("Wishlist").font(.body.weight(.semibold)).foregroundStyle(s.wished ? Palette.white : Palette.ink.opacity(s.stamped ? 0.5 : 1)).lineLimit(1)
                    .frame(maxWidth: .infinity).padding(.vertical, 10).frame(minHeight: 44)
                    .glassEffect(s.wished ? PageGlass.control.tint(Palette.blue) : PageGlass.control, in: .capsule)
            }
        }
        .buttonStyle(.plain)
    }

    /// HIGHLIGHTS (16.4.6): a sideways row, one card wide with the next peeking 24 pt; the photo fills the card's top
    /// (square corners, 16:10; real photos from Wikimedia Commons, credited in Sources), its name 17 pt semibold and one
    /// line 15 pt black 50% under it; the plus at the photo's top right wishes it
    /// whether a photo's file name names a sight: every word of the sight's name of four letters or more, but the page's
    /// own name's (a city's cathedral named after the city is "cathedral"), is in the file's name
    /// a name as a guide's and a town's are compared: no accents, no case, its words only
    nonisolated static func guideForm(_ s: String) -> String {
        s.townFolded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
    /// whether a guide's city name is this town under another spelling: one of its other names, or one that ends in it
    /// after words that only say it is a town, or its own name a letter off where the name is five letters or more
    nonisolated static func sameGuideCity(_ g: String, name: String, alts: [String]) -> Bool {
        if alts.contains(g) { return true }
        let gw = g.split(separator: " ")
        for a in alts {
            let aw = a.split(separator: " ")
            guard aw.count > gw.count, Array(aw.suffix(gw.count)) == gw else { continue }
            if aw.dropLast(gw.count).allSatisfy({ guideFiller.contains(String($0)) }) { return true }
        }
        guard g.count >= 5, g.first == name.first, abs(g.count - name.count) <= 1, g != name else { return false }
        let x = Array(g), y = Array(name)
        if x.count == y.count { return zip(x, y).filter { $0 != $1 }.count == 1 }
        let (short, long) = x.count < y.count ? (x, y) : (y, x)
        return long.indices.contains { i in Array(long[..<i] + long[(i + 1)...]) == short }
    }
    nonisolated private static let guideFiller: Set<String> = ["al", "el", "ar", "as", "ash", "at", "ad", "az", "an", "de", "del",
        "la", "le", "les", "los", "las", "the", "of", "city", "ciudad", "town", "madinat", "cidade", "villa", "ville"]

    nonisolated static func pictures(_ file: String, _ sight: String, page: String) -> Bool {
        let words = { (s: String) in Set(s.townFolded.split { !$0.isLetter }.map(String.init)) }
        let own = words(page), have = words((file as NSString).deletingPathExtension)
        let need = words(sight).subtracting(own).filter { $0.count >= 4 }
        return !need.isEmpty && need.isSubset(of: have)
    }

    private func highlights(_ all: [PlacePageState.Highlight], title: String = "Highlights", L: Layout) -> some View {
        let w = L.W - 32 - 24
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                .risesWhenSeen()
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(all, id: \.self) { h in
                        highlightCard(h, w: w)
                            .scrollTransition(.interactive, axis: .horizontal) { [reduce = Motion.reduce] c, phase in
                                c.rotation3DEffect(.degrees(reduce ? 0 : phase.value * -26), axis: (x: 0, y: 1, z: 0),
                                                   anchor: phase.value > 0 ? .leading : .trailing, perspective: 0.55)
                                    .scaleEffect(reduce ? 1 : 1 - abs(phase.value) * 0.07)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
    private func highlightCard(_ h: PlacePageState.Highlight, w: CGFloat) -> some View {
        // (its key as a thing's: `m:wd:Q…`, the same mark as the thing on the map)
        let key = PlaceKey(.thing, "wd:" + h.id)
        let st = MarkStore.shared.state(key)
        // (its page grown out of its photo is up: the photo is in that page's shape, not here as well; only the page
        // pushed from this page, so the same place's card on a page further up the stack stays)
        let stack = PlacePageState.shared.pages
        let up = stack.firstIndex { $0 === page }.map { i in i + 1 < stack.count && stack[i + 1].key == key && stack[i + 1].fromPhoto != nil } ?? false
        // its page, pushed on top, growing out of the card (16.7)
        let openIt = {
            ThingStore.shared.load(page.country)
            // (WHAT IT IS, its own line: a card's line can be about this page, "1.2 km away" from Nearby or "World
            // Heritage since 1984", and was the pushed page's subtitle, critic 17 Dec)
            let own = ThingStore.shared.thing(h.id)?.thing.cardLine("")
            let about = h.line.hasSuffix(" away") || h.line.hasPrefix("World Heritage")
            PlacePageState.shared.push(key, name: h.name, what: own ?? (about ? "" : h.line), country: page.country,
                                       from: cardFrames.at[h.id] ?? .zero, photo: h.photo,
                                       fromPhoto: h.photo.flatMap { Self.commons($0, width: 800) })
        }
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let f = h.photo, let u = Self.commons(f, width: 800) {
                        PagePhoto(url: u)
                    } else { Palette.cream }
                }
                .frame(width: w, height: w * 10 / 16)
                .clipped()
                // (its name under it says what it is)
                .accessibilityHidden(true)
                Button {
                    Feel.tap()
                    Task {
                        if st.wished { await MarkStore.shared.unwish(key, name: h.name) }
                        else { await MarkStore.shared.wish(key, name: h.name, cc: page.country) }
                    }
                } label: {
                    Icon5(key: "plus", ink: Palette.ink, size: 22)
                        .frame(width: 44, height: 44)
                        .glassEffect(st.wished ? PageGlass.control.tint(Palette.blue) : PageGlass.control, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(st.wished ? "Remove \(h.name) from your wishlist" : "Add \(h.name) to your wishlist")
                .padding(8)
            }
            .opacity(up ? 0 : 1)
            .transaction { $0.animation = nil }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [cardFrames] f in cardFrames.at[h.id] = f }
            VStack(alignment: .leading, spacing: 4) {
                Text(PlacePageState.curled(h.name)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                // (without where this page already is)
                Text(PlacePageState.curled(PlacePageState.lineHere(h.line, [page.name, page.key.kind == .country ? "" : (map.world?.placeIndex[page.country].map { map.world!.places[$0].n } ?? "")])))
                    .font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
            }
            // (the card read as one button, its name and line, before its wishlist plus)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openIt() }
            .accessibilitySortPriority(1)
        }
        .frame(width: w, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { openIt() }
        .accessibilityElement(children: .contain)
    }
    /// each highlight card's frame on screen (a plain box: scrolling redraws nothing)
    @State private var cardFrames = CardFrames()
    final class CardFrames { var at: [String: CGRect] = [:] }
    /// a Commons file at a width (Special:FilePath)
    static func commons(_ file: String, width: Int) -> URL? {
        let name = file.replacingOccurrences(of: " ", with: "_")
        guard let e = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://commons.wikimedia.org/wiki/Special:FilePath/\(e)?width=\(width)")
    }

    /// WHAT IS IN IT (16.4.8): a list with its own search field, five rows (the most peopled), then Show more; a row is a
    /// flag, its name and one line; its plus stamps it; a tap opens its page
    private func insideList(_ title: String, _ all: [PlacePageState.Inside]) -> some View {
        InsideList(title: title, all: all, country: page.country, countryName: page.key.kind == .country ? page.name : (map.world?.placeIndex[page.country].map { map.world!.places[$0].n } ?? ""), map: map)
    }

    /// FOR YOU (16.4.9): what your passports need here (Profile's nationalities), then each government's advice, who
    /// says it and when. (Fetched and never shown, while Sources credited the governments and Map settings promised the
    /// advice, critic 17 Dec.) A row as every page row: its words semibold over a grey line
    private func forYou(_ f: PlacePageState.Facts) -> some View {
        var rows: [(String, String)] = []
        for v in f.visa {
            let parts = v.components(separatedBy: "\n")
            let head = parts.first ?? ""
            rows.append((head.prefix(1).uppercased() + head.dropFirst(), parts.dropFirst().joined(separator: " ")))
        }
        for a in f.advice {
            // (who says it and when: "Canada, 12 Dec 2026")
            rows.append((a.text, a.when.isEmpty ? a.who : "\(a.who), \(a.when)"))
        }
        return VStack(alignment: .leading, spacing: 12) {
            Text("For you").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                .risesWhenSeen()
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(PlacePageState.curled(r.0)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(r.1).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// YOUR RECORD (16.4.10, only when stamped): big numbers in the Profile's style (64 pt rounded over 15 pt
    /// labels): the visits; on a country its regions  and cities. The month waits for the visits' dates (Part 9.9)
    private func record(_ key: PlaceKey) -> some View {
        let st = MarkStore.shared.state(key)
        var items: [(String, String)] = []
        if st.visits > 0 { items.append(("\(st.visits)", st.visits == 1 ? "visit" : "visits")) }
        if key.kind == .country, let f = page.facts {
            if !f.regions.isEmpty {
                let n = f.regions.filter { MarkStore.shared.state($0.key).stamped }.count
                items.append(("\(n)", "of \(f.regions.count) " + RegionCatalog.shared.partsWord(page.country)))
            }
            let cc = page.country + "/"
            let towns = MarkStore.shared.marks.filter { $0.key.kind == .town && $0.value.stamped && $0.key.id.hasPrefix(cc) }.count
            items.append(("\(towns)", towns == 1 ? "city" : "cities"))
        }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Your record").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 24) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    VStack(spacing: 0) {
                        Text(it.0).font(.system(size: recordBig, weight: .semibold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(Palette.ink).contentTransition(.numericText())
                            .animation(Motion.quick, value: it.0)
                        // (a country's own word for its parts can be long, Malaysia's states and federal territories:
                        // at large text it wraps, under its number)
                        Text(it.1).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// SUGGESTIONS: PageSuggestions
    private func suggestions() -> some View {
        let all = (page.facts?.regions ?? []) + (page.facts?.cities ?? [])
        return PageSuggestions(place: page.name, pageKey: page.key.description, all: all, country: page.country,
                               countryName: page.key.kind == .country ? page.name : (map.world?.placeIndex[page.country].map { map.world!.places[$0].n } ?? ""))
    }

    /// FACTS (16.4.5): two columns, each value 17 pt semibold over its label 15 pt black 50%, a thin line between rows
    private func factsGrid(_ given: [(String, String)]) -> some View {
        // (a year's high and its low side by side, one row; the fact before them goes after them instead)
        var r = given
        if let h = r.firstIndex(where: { $0.0.hasPrefix("High in ") }), h % 2 == 1, h + 1 < r.count,
           r[h + 1].0.hasPrefix("Low in ") {
            let x = r.remove(at: h - 1)
            r.insert(x, at: h + 1)
        }
        let rows = r
        let pairs = stride(from: 0, to: rows.count, by: 2).map { (rows[$0], $0 + 1 < rows.count ? rows[$0 + 1] : nil) }
        return VStack(spacing: 0) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { n, pair in
                if n > 0 { Rectangle().fill(Palette.ink.opacity(0.5)).frame(height: 0.5) }
                HStack(alignment: .top, spacing: 16) {
                    fact(pair.0)
                    // (an odd last fact keeps its column, so the grid stays two columns; a page with one fact alone
                    // has no columns to keep, and its half width broke "London, United Kingdom" over two lines)
                    if let b = pair.1 { fact(b) } else if rows.count > 1 { Color.clear.frame(maxWidth: .infinity) }
                }
                .padding(.vertical, 12)
            }
        }
    }
    private func fact(_ f0: (String, String)) -> some View {
        // (a local time is kept as its zone and drawn as a clock, to the minute)
        let zone = f0.1.hasPrefix(PlacePageState.zoneMark) ? TimeZone(identifier: String(f0.1.dropFirst(PlacePageState.zoneMark.count))) : nil
        let f = (f0.0, zone.map { PlacePageState.clock($0, at: Date()) } ?? f0.1)
        return VStack(alignment: .leading, spacing: 2) {
            if let zone {
                TimelineView(.everyMinute) { c in
                    Text(PlacePageState.clock(zone, at: c.date)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                }
            } else {
                // (set as type, as the rows' names are: never the typewriter's apostrophe)
                Text(PlacePageState.curled(f.1)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            Text(f.0).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        // (read as one element, its name then its value, not as two loose words in the grid order)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(f.0)
        .accessibilityValue(PlacePageState.curled(f.1))
        // A FACT HELD (11.5): Copy (its value) · Report a mistake (the page's sheet at Report a mistake, Wrong
        // number picked, 16.6)
        .contextMenu {
            Section(f.0) {
                Button("Copy") { UIPasteboard.general.string = f.1 }
                Button("Report a mistake") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        // (Wrong number only for a number: Capital, Languages, Plugs had it picked, critic 17 Dec)
                        PlacePageState.shared.reportAsked = f.1.contains(where: \.isNumber) ? "Wrong number" : ""
                        PlacePageState.shared.sheetAsked += 1
                    }
                }
            }
        }
    }

    /// the top photo's height: three quarters of the screen's width
    static func heroH(_ L: Layout) -> CGFloat { (L.W * 0.75).rounded() }

    /// the ground's four colours: the flag's or the photo's (cream with neither)
    private var groundFour: [SIMD3<Double>] {
        let c = groundRGB.isEmpty ? [Palette.named["cream"] ?? SIMD3(0.98, 0.96, 0.94)] : groundRGB
        return (0 ..< 4).map { c[$0 % c.count] }
    }

    /// a flag's colours: drawn small, each pixel the nearest of the twelve, the commonest first (white and ink left
    /// out where others exist, so the ground is the flag's own colour)
    static func colours(_ id: String) -> [Color] { rgb(id).map(color) }
    static func rgb(_ id: String) -> [SIMD3<Double>] {
        // (kept: the flag was drawn and read again at every page's opening)
        if let seen = rgbSeen[id] { return seen }
        guard let ui = Flags.wideImage(id), let cg = ui.cgImage else { return [] }
        let v = rgb(cg)
        rgbSeen[id] = v
        return v
    }
    @MainActor private static var rgbSeen: [String: [SIMD3<Double>]] = [:]
    nonisolated static func color(_ v: SIMD3<Double>) -> Color { Color(red: v.x, green: v.y, blue: v.z) }
    /// a colour's hue in degrees (0 red, 120 green, 240 blue)
    static func hue(_ c: SIMD3<Double>) -> Double {
        let mx = c.max(), mn = c.min(), d = mx - mn
        guard d > 0.0001 else { return 0 }
        var h: Double
        if mx == c.x { h = (c.y - c.z) / d } else if mx == c.y { h = (c.z - c.x) / d + 2 } else { h = (c.x - c.y) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }
    static func colours(_ cg: CGImage, photo: Bool = false) -> [Color] { rgb(cg, photo: photo).map(color) }
    /// a picture's colours the same way: a flag's, or (a town's or a thing's page, P05 §2) its photo's
    /// `photo`: a photo's greys and beiges (stone, concrete, haze) are not its colour either
    static func rgb(_ cg: CGImage, photo: Bool = false) -> [SIMD3<Double>] {
        let entries = Array(Palette.named)
        let names: [(Color, SIMD3<Double>)] = entries.map { (Color(red: $0.value.x, green: $0.value.y, blue: $0.value.z), $0.value) }
        let w = photo ? 16 : 48, h = photo ? 12 : 32
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let neutral: Set<String> = ["white", "ink", "cream", "grey", "beige-dark"]
        var count = [Int](repeating: 0, count: names.count)
        for i in 0 ..< w * h {
            let c = SIMD3(Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2])) / 255
            var best = 0, bd = Double.infinity
            for (n, v) in names.enumerated() { let d = simd_length_squared(v.1 - c); if d < bd { bd = d; best = n } }
            // a flag's deep colour (navy, forest green, maroon) is a colour, not black or grey: the coloured one
            // nearest by hue angle
            if !photo, neutral.contains(entries[best].key), (c.max() - c.min()) > 0.18 {
                let hc = Self.hue(c)
                var hb = Double.infinity
                for (n, v) in names.enumerated() where !neutral.contains(entries[n].key) {
                    let d = abs(Self.hue(v.1) - hc), a = min(d, 360 - d)
                    if a < hb { hb = a; best = n }
                }
            }
            count[best] += 1
        }
        // (a flag's colour is one that covers at least a fortieth of it: an emblem's edge pixels are not)
        let least = photo ? 1 : max(1, w * h / 40)
        let order = count.indices.filter { count[$0] >= least }.sorted { count[$0] > count[$1] }
        let plain: Set<String> = photo ? neutral : ["white", "ink", "cream"]
        let coloured = order.filter { !plain.contains(entries[$0].key) }
        var use = coloured.isEmpty ? order : coloured
        // a flag of one colour and white (Switzerland, Japan, Canada): its white stays in, so the ground flows
        // between the two and is never one plain colour
        // (white, never the flag's black: Egypt's third is black, and its page went a dark grey-brown, 3 Dec walk;
        // Albania's and Estonia's the same)
        // (a photo of one colour too, so its ground is never one flat colour)
        if coloured.count == 1, let w = entries.firstIndex(where: { $0.key == "white" }) { use.append(w) }
        return use.prefix(3).map { names[$0].1 }
    }
}

/// one of a page's lists (16.4.8)
private struct InsideList: View {
    let title: String
    let all: [PlacePageState.Inside]
    let country: String
    let countryName: String
    let map: MapController
    @State private var shown = PlacePageState.rowsFirst
    /// each row's frame on screen (the page it pushes grows out of it); a plain box, so scrolling redraws nothing
    @State private var frames = Frames()
    final class Frames { var at: [PlaceKey: CGRect] = [:] }

    var body: some View {
        // (searched by the head's field, one search per screen: typing shows every row that matches)
        let q = PlacePageState.shared.filter.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let rows = q.isEmpty ? all : all.filter { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(q) }
        let limit = q.isEmpty ? shown : rows.count
        // (a list with nothing that matches goes while searching)
        if q.isEmpty || !rows.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                .risesWhenSeen()
            let alike = all.count > 1 && Set(all.map(\.line)).count == 1
            let heads = Set(all.map { $0.line.components(separatedBy: " · ").first ?? "" })
            let sameHead = all.count > 1 && heads.count == 1 && all.contains { $0.line.contains(" · ") }
            let pictured = all.contains { !$0.photo.isEmpty }
            ForEach(rows.prefix(limit), id: \.self) { r in row(r, line: !alike, pictured: pictured, dropHead: sameHead).transition(.identity) }
            if rows.count > limit {
                Button { withAnimation(Motion.quick) { shown += 10 } } label: {
                    Text("Show more").font(.body.weight(.semibold)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // (straight to its new place at the list's foot, under the cut, uncovered last as the list opens: moving
                // with the rows, it passed through the first new one's words)
                .transaction { $0.animation = nil }
            }
        }
        .clipShape(SideOpenRect())
        }
    }

    private func row(_ r: PlacePageState.Inside, line: Bool = true, pictured: Bool = false, dropHead: Bool = false) -> some View {
        let s = MarkStore.shared.state(r.key)
        // (asked again once the country's sights have come: Hyderabad was looked at before them and stayed bare)
        // (a town's too, its own photo checked against the page's first sights once they are in)
        let _ = r.photo.isEmpty || r.key.kind == .town ? ThingStore.shared.version : 0
        // its page, pushed on top, growing out of this row (16.7); closing it goes back into the row
        let openIt = {
            let page = PlacePageState.shared
            page.push(r.key, name: r.name, what: r.key.kind == .town ? (r.line.isEmpty ? "Town in \(PlacePageState.withThe(countryName))" : "Town in \(r.line), \(countryName)") : "\(r.line.components(separatedBy: " · ").first ?? "Region") of \(PlacePageState.withThe(countryName))",
                      country: country, code: r.code, from: frames.at[r.key] ?? .zero)
        }
        return HStack(spacing: 12) {
            if pictured {
                // (a town's own photo that one of the page's first sights shows already: its nearest other sight's)
                let again = r.key.kind == .town && !r.photo.isEmpty
                    && PlacePageState.shownPhotos(cc: country).contains(r.photo.replacingOccurrences(of: "_", with: " "))
                let own = again && PlacePageState.sightNear(r, cc: country) != nil ? "" : r.photo
                let thing = !own.isEmpty ? "" : r.key.kind == .town ? (PlacePageState.sightNear(r, cc: country) ?? "")
                    : r.key.kind == .region ? (PlacePageState.sightIn(r, cc: country) ?? "") : ""
                // (and with none of those: its first letter on the clear glass, as Activities and a list's thing with no
                // place, 3 Dec: Peru's Piura Department stood as an empty space, no sight in it and its towns' photos
                // shown in Cities below)
                SetPlaceThumb(own: own.isEmpty && thing.isEmpty ? r.near : own, thing: thing,
                              cc: country, flag: false, letter: r.name)
            }
            VStack(alignment: .leading, spacing: 1) {
                // (a row's name semibold over its grey line, as Highlights, Regions, Pins and Places, 25 Nov)
                Text(PlacePageState.curled(r.name)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                let said = dropHead ? r.line.components(separatedBy: " · ").dropFirst().joined(separator: " · ") : r.line
                if line, !said.isEmpty { Text(PlacePageState.curled(PlacePageState.mended(said))).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(2) }
            }
            // (its name and line read as one button that opens its page, then its stamp; they were two loose words)
            .accessibilityElement(children: .combine)
            .accessibilityValue(s.stamped ? "Stamped" : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openIt() }
            Spacer(minLength: 8)
            Button {
                Task {
                    if r.key.kind == .town {
                        // a town with its region chain and its country (A16.7, the unstamp rule)
                        if s.stamped { Feel.lift(); await TownStamps.unstamp(r.key, name: r.name, cc: country) }
                        else {
                            Feel.stamp()
                            await TownStamps.stamp(r.key, name: r.name, cc: country, source: .hand,
                                                   place: map.world?.placeIndex[country], at: r.at)
                        }
                    } else if s.stamped { Feel.lift(); await MarkStore.shared.unstamp(r.key, name: r.name) }
                    else { Feel.stamp(); await MarkStore.shared.stamp(r.key, name: r.name, cc: country) }
                }
            } label: {
                // the plus; stamped, the same 44 pt circle filled black, as Stamped is
                if s.stamped {
                    Circle().fill(Palette.ink)
                        .frame(width: 44, height: 44)
                        .glassEffect(PageGlass.control, in: .circle)
                } else {
                    Icon5(key: "plus", ink: Palette.ink, size: 22)
                        .frame(width: 44, height: 44)
                        .glassEffect(PageGlass.control, in: .circle)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.stamped ? "Take the stamp off \(r.name)" : "Stamp \(r.name)")
        }
        // (52 pt, and taller when its words need it: at the largest type a row's grey line stood on the next one's name,
        // and a name on two lines ran over both, 25 Dec; with the list's gap, 12 pt between two rows' words, as Pins')
        .padding(.vertical, 2)
        .frame(minHeight: 52)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [frames] f in frames.at[r.key] = f }
        .onTapGesture { openIt() }
    }
}

/// SOURCES (16.4.11, 16.6): a row at the page's foot; a tap raises the page's own sheet (16.6) to 50%, which lists
/// the sources the page drew on: Wikivoyage's text (CC BY-SA), Wikidata's and GeoNames' facts, each photo with its
/// author and licence from the server's Commons credits, and the governments whose advice is shown. (The visa rules'
/// and the climate figures' own sources are not recorded in the server's data yet, so they are not named.)
struct SourcesRow: View {
    let facts: PlacePageState.Facts
    let kind: PlaceKey.Kind

    var body: some View {
        Button {
            Feel.tap()
            PlacePageState.shared.sheetAsked += 1
        } label: {
            // (a row with Settings' own arrow, as Settings' Sources: in bold alone it read as a heading over a section
            // that had failed to load)
            HStack(spacing: 8) {
                Text("Sources").font(.body).foregroundStyle(Palette.ink)
                Spacer(minLength: 12)
                Icon5(key: "forward", ink: Palette.ink, size: 15)
            }
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: PlacePageState.shared.sourcesTest) { _, _ in PlacePageState.shared.sheetAsked += 1 }
    }

    /// every photo the page credits, in order
    static func photos(_ facts: PlacePageState.Facts?) -> [String] {
        guard let facts else { return [] }
        return facts.highlights.compactMap(\.photo) + (facts.photo.map { [$0] } ?? []) + listPhotos(facts).map(\.1)
    }
    /// THE LISTS' PHOTOS: each as (its place's name, its Commons file)
    static func listPhotos(_ facts: PlacePageState.Facts) -> [(String, String)] {
        var out: [(String, String)] = []
        for a in facts.activities.prefix(40) {
            if let wd = a.wd, let p = ThingStore.shared.thing(wd)?.thing.photo, let f = PlacePageState.photo(p) { out.append((a.name, f)) }
        }
        // (the first forty of each: past them a list is opened ten at a time, and Italy's 663 cities asked Commons for
        // every author at once)
        for r in facts.regions.prefix(40) + facts.cities.prefix(40) where !r.photo.isEmpty { out.append((r.name, r.photo)) }
        // (a city's photo borrowed from its best known sight, credited as that sight's; a region's by its capital's)
        for r in facts.regions.prefix(40) + facts.cities.prefix(40) where r.photo.isEmpty {
            if let wd = PlacePageState.sightsNear[r.key], !wd.isEmpty, let t = ThingStore.shared.thing(wd)?.thing,
               let f = PlacePageState.photo(t.photo) { out.append((t.name, f)) }
            else if !r.near.isEmpty { out.append((r.line, r.near)) }
        }
        return out
    }

    /// the page's sources as (what, who and the licence) pairs, in the page's order
    static func lines(_ facts: PlacePageState.Facts, kind: PlaceKey.Kind, credits: [String: String], id: String = "") -> [(String, String)] {
        var out: [(String, String)] = []
        if facts.proseWikivoyage, !facts.prose.isEmpty { out.append(("Text", "Wikivoyage, CC BY-SA")) }
        else if facts.proseWikipedia, !facts.prose.isEmpty { out.append(("Text", "Wikipedia, CC BY-SA")) }
        else if !facts.prose.isEmpty { out.append(("Text", kind == .thing ? "Wikidata, CC0" : "Wikidata")) }
        // (each photo credited once, where it first shows: Japan's top photo is Mount Fuji's too, and stood twice)
        var credited = Set<String>()
        if let f = facts.photo { credited.insert(f); out.append(("Photo", Self.credit(credits[f]))) }
        if !facts.rows.isEmpty { out.append(("Facts", kind == .town ? "GeoNames, CC BY 4.0" : kind == .thing ? "Wikidata, CC0" : "Wikidata")) }
        for h in facts.highlights {
            guard let f = h.photo, credited.insert(f).inserted else { continue }
            out.append(("Photo of \(h.name)", Self.credit(credits[f])))
        }
        if !facts.activities.isEmpty { out.append(("Activities", "Wikivoyage, CC BY-SA")) }
        for (n, f) in listPhotos(facts) where credited.insert(f).inserted { out.append(("Photo of \(n)", Self.credit(credits[f]))) }
        // (where the page has its regions: the places whose regions, or outline, are geoBoundaries' (gbOpen, CC BY 4.0))
        let cc = id.lowercased()
        if kind == .country, ["sm", "li", "ad", "to", "tv", "fm", "gm"].contains(cc) { out.append(("Regions", "geoBoundaries, CC BY 4.0")) }
        if kind == .country, cc == "va" { out.append(("Outline", "geoBoundaries, CC BY 4.0")) }
        // (who publishes it, by its own name, as every other line names its source: "The Canada government" is not
        // how anyone says it)
        let by = ["Canada": "Global Affairs Canada", "United States": "U.S. Department of State",
                  "United Kingdom": "Foreign, Commonwealth & Development Office"]
        for a in facts.advice { out.append(("Advice", by[a.who] ?? "Government of \(a.who)")) }
        return out
    }

    /// each photo's author and licence from the server's credits (256 shards by the FNV-1a of the file name)
    /// a photo's credit line; one not known yet (offline, or a photo that came after the sheet read them) is Wikimedia
    /// Commons alone, never its raw file name ("Colosseo_2020 (cropped).jpg", critic 17 Dec)
    static func credit(_ c: String?) -> String {
        guard let c, !c.isEmpty else { return "Wikimedia Commons" }
        return c + ", Wikimedia Commons"
    }
    static func credits(_ facts: PlacePageState.Facts) async -> [String: String] {
        var out: [String: String] = [:]
        var shards: [String: [String: Any]] = [:]
        for f in facts.highlights.compactMap(\.photo) + (facts.photo.map { [$0] } ?? []) + listPhotos(facts).map(\.1) {
            let sh = Self.shard(f)
            if shards[sh] == nil, case .ok(let d) = await Servers.data.file("credits/\(sh).json"),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { shards[sh] = j }
            if let c = shards[sh]?[f] as? [String: Any] {
                out[f] = [(c["by"] as? String).map(Self.author), c["lic"] as? String].compactMap { $0 }.joined(separator: ", ")
            }
        }
        // the rest (the World Heritage photos are not in the server's credits) from Commons itself: each file's author and
        // licence short name, in one request
        let missing = (facts.highlights.compactMap(\.photo) + (facts.photo.map { [$0] } ?? []) + listPhotos(facts).map(\.1)).filter { out[$0] == nil }
        for start in stride(from: 0, to: missing.count, by: 50) {
            let batch = Array(missing[start ..< min(missing.count, start + 50)])
            var c = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
            c.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"),
                            .init(name: "prop", value: "imageinfo"), .init(name: "iiprop", value: "extmetadata"),
                            .init(name: "titles", value: batch.map { "File:" + $0 }.joined(separator: "|"))]
            // (a busy or failing Commons, 429 or 5xx, is asked once more after a moment: its answer left the photos credited
            // to Commons alone, no author or licence, which CC BY-SA does not allow, critic 18 Dec)
            var got: Data?
            for attempt in 0 ..< 2 where got == nil {
                if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
                guard let u = c.url, let (d, r) = try? await URLSession.shared.data(from: u) else { continue }
                if let h = r as? HTTPURLResponse, h.statusCode != 200 { continue }
                got = d
            }
            guard let d = got, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let pages = (j["query"] as? [String: Any])?["pages"] as? [String: Any] else { continue }
            for case let pg as [String: Any] in pages.values {
                guard let title = pg["title"] as? String,
                      let meta = ((pg["imageinfo"] as? [[String: Any]])?.first?["extmetadata"]) as? [String: Any] else { continue }
                func v(_ k: String) -> String? { ((meta[k] as? [String: Any])?["value"] as? String).map(Self.text) }
                let file = String(title.dropFirst(5))
                let key = batch.first { $0.replacingOccurrences(of: "_", with: " ") == file } ?? file
                // (an artist's wiki signature keeps its time stamp,: the name alone)
                let artist = v("Artist")?.replacingOccurrences(of: #"\s*\d{1,2}:\d{2},\s*\d{1,2}\s+\p{L}+\s+\d{4}\s*\(UTC\)"#,
                                                               with: "", options: .regularExpression)
                out[key] = [artist.map(Self.author), v("LicenseShortName")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            }
        }
        return out
    }
    /// AN AUTHOR AS A NAME: many Commons authors wrote a note in the field, not a name ("This Photo was taken by Wolfgang
    /// Moroder . Feel free to use my photos ...", "The original uploader was Daniel Case at English Wikipedia .", "No
    /// machine-readable author provided. X assumed ...", "Adam Raoof from London, UK", "Sardaka ( talk ) 09:09, 29 March
    /// 2009 (UTC)", a Flickr address; 1,221 of the server's 14,968 credits): the name the note gives
    static func author(_ s: String) -> String {
        var a = s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "\n", with: " ")
        let re = { (p: String, w: String) in a = a.replacingOccurrences(of: p, with: w, options: .regularExpression) }
        // a wiki signature's time stamp, a leading dash
        re(#"\s*\d{1,2}:\d{2},\s*\d{1,2}\.?\s+\p{L}+\.?\s+\d{4}\s*\((?:UTC|CEST|CET)\)"#, "")
        re(#"^\s*-+\s*"#, "")
        // links and talk pages
        re(#"(?i)\(\s*(?:talk|contribs?|diskussion|discussione|discussion|uploads)\s*\)"#, "")
        re(#"\(?\s*https?://\S+\s*\)?"#, " ")
        re(#"\(\s*\)"#, "")
        re(#"\s+[-–]\s*(?=[.,;]|$)"#, "")
        re(#"(?i),?\s*some rights reserved"#, "")
        re(#"\s+,"#, ",")
        re(#"(?i)^unknown author\b.*"#, "Unknown author")
        re(#"(?i)\(\s*(?:cropped|edited|retouched|derivative|modified)[^)]*\)"#, "")
        // the uploader's sentences: the name they give
        let firsts = [#"(?i)^own work,?\s+by\s+(.+?)(?:[.,;(]|$)"#,
                      #"(?i)^(?:photo|foto|picture|image)\s*:\s*(.+?)(?:[;(]|$)"#,
                      #"(?i)no machine-readable author provided\.\s*(.+?)\s+assumed"#,
                      #"(?i)(?:the\s+)?original\s+uploader\s+was\s+(.+?)\s+at\s+"#,
                      #"(?i)\b(?:taken|made|created|shot|photographed|uploaded)(?:\s+and\s+uploaded)?\s+by\s+(?:participant/team\s+)?(.+?)(?:\s+(?:as|at|on|in)\s|[.,;(]|$)"#,
                      #"(?i)^(?:photo|picture|image)\s+by\s+(.+?)(?:\s+(?:as|at|on|in)\s|[.,;(]|$)"#]
        for p in firsts {
            if let r = a.range(of: p, options: .regularExpression) {
                let m = String(a[r])
                if let g = try? NSRegularExpression(pattern: p), let mm = g.firstMatch(in: m, range: NSRange(m.startIndex..., in: m)),
                   let gr = Range(mm.range(at: 1), in: m) {
                    // (a name runs to five words at most: past that the sentence ran on, "Szater Ten plik ...")
                    let words = m[gr].split(separator: " ")
                    a = words.count > 5 ? String(words[0]) : String(m[gr]); break
                }
            }
        }
        re(#"(?i)^(?:en:|[a-z]{2}:)?user:"#, "")
        re(#"(?i)\b(?:en:|[a-z]{2}:)?user:"#, "")
        // a Flickr name "from" its town: the name
        if let r = a.range(of: #"\s+from\s+[\p{Lu}]"#, options: .regularExpression), a.distance(from: a.startIndex, to: r.lowerBound) <= 30,
           a[..<r.lowerBound].split(separator: " ").count <= 4 { a = String(a[..<r.lowerBound]) }
        // only a Flickr address: its name
        re(#"\s+"#, " ")
        a = a.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".,;:-–")))
        // a name said twice ("Unknown author Unknown author")
        let w = a.split(separator: " ")
        if w.count % 2 == 0, w.count >= 2, w[..<(w.count / 2)] == w[(w.count / 2)...] { a = w[..<(w.count / 2)].joined(separator: " ") }
        // a long note: its first sentence when that is short (a full stop after a word, never after an initial: "Douglas J.
        // McLaughlin", "U.S. Army")
        if a.count > 40, let dot = a.range(of: #"(?<=\p{Ll}{2})\.\s"#, options: .regularExpression), a.distance(from: a.startIndex, to: dot.lowerBound) <= 40 {
            a = String(a[..<dot.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ",;:-–")))
        }
        return a.isEmpty ? s : a
    }
    /// a Commons field's HTML as plain words
    static func text(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// FNV-1a of the file name's UTF-8 bytes, its low byte in hex (the server's shard_of)
    static func shard(_ name: String) -> String {
        var h: UInt32 = 0x811c9dc5
        for b in name.utf8 { h ^= UInt32(b); h = h &* 0x01000193 }
        return String(format: "%02x", h & 0xff)
    }
}

/// ONE GLASS ON A PAGE: everything glass on a place's page (the head's circles and search the whole time the page is
/// up, the marking block, the lists' fields and buttons) is the logically frosted glass, and never changes kind while
/// it moves
enum PageGlass {
    /// TRIAL: Apple's split as asked for, the navigation and the small controls clear, the rest frosted. Set to false
    /// and every glass is as before (all of it frosted while a page is up).
    static let clearControls = true
    /// a page's surfaces and its text fields (frosted, so typed words read over the page)
    static let on: SwiftUI.Glass = .regular
    /// a page's buttons and chips
    @MainActor static var control: SwiftUI.Glass { clearControls ? Glass.see : .regular }
    /// the head's circles (search, the plus and its tools): navigation, clear on the map and over a page
    @MainActor static var head: SwiftUI.Glass { clearControls ? Glass.see : surface }
    /// the water and what rises out of it, search's results box, the map's word capsules: the system's own frosted
    /// glass everywhere, so it follows iOS 27's Liquid Glass slider and its legibility.
    @MainActor static var surface: SwiftUI.Glass { .regular }
}


/// ACTIVITIES (16.4.7; the word chosen, never): its own search field, the first five rows, then Show more; each row
/// its name and one line (Wikivoyage's words, credited in Sources)
private struct ActivitiesList: View {
    /// a row's line down to its place: is "Arles"; a line that is only a sentence is nothing
    static func where_(_ line: String) -> String {
        let parts = line.components(separatedBy: " \u{00B7} ")
        var head = parts[0].trimmingCharacters(in: .whitespaces)
        // (the guide's article for the town, its bracket only telling the guide's same-named towns apart: France's
        // Basilique de Saint-Denis read "Saint-Denis (Île-de-France)"; the page is already the country's)
        if head.hasSuffix(")"), let r = head.range(of: "\\s+\\([^()]+\\)$", options: .regularExpression), r.lowerBound > head.startIndex {
            head.removeSubrange(r)
        }
        if parts.count > 1 { return head }
        let sentence = head.count > 40 || head.hasSuffix(".") || head.contains(", ") && head.count > 28
            || head.split(separator: " ").count > 5
        return sentence ? "" : head
    }
    let all: [PlacePageState.Activity]
    /// the page's country (its things' photos, its flag where a sight has none)
    var country = ""
    @State private var shown = PlacePageState.rowsFirst
    /// each row's frame on screen, for its page to grow out of (a plain box: scrolling redraws nothing)
    @State private var frames = RowFrames()
    final class RowFrames { var at: [String: CGRect] = [:] }

    /// A row that is a known sight opens its page, the same way a
    /// Highlights card, a region or a city pushes its own page: pushed on top, growing out of the row
    private func open(_ a: PlacePageState.Activity) {
        // (a row with no page of its own answers with a refusal, not silence: it looked like the others and did nothing,
        // critic 17 Dec; the country's sights asked for first, so a row whose sight was still coming opens next time)
        ThingStore.shared.load(country)
        guard let wd = a.wd, let t = ThingStore.shared.thing(wd)?.thing else { Water.refuse("No page for it yet"); return }
        let q = wd.hasPrefix("wd:") ? String(wd.dropFirst(3)) : wd
        PlacePageState.shared.push(PlaceKey(.thing, "wd:" + q), name: a.name, what: t.cardLine(""), country: country,
                                   from: frames.at[a.name] ?? .zero, photo: PlacePageState.photo(t.photo))
    }

    var body: some View {
        // (searched by the head's field, one search per screen)
        let q = PlacePageState.shared.filter.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let rows = q.isEmpty ? all : all.filter {
            ($0.name + " " + $0.line).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(q)
        }
        let limit = q.isEmpty ? shown : rows.count
        if q.isEmpty || !rows.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
            Text("Activities").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                .risesWhenSeen()
            // (the photos' column only where at least half the rows shown have a photo, never a column of stand-ins)
            let seen = rows.prefix(limit)
            let pictured = seen.filter { $0.wd.map { SetPlaceThumb.file(own: "", thing: $0) != nil } ?? false }.count * 2 >= max(1, seen.count)
            ForEach(rows.prefix(limit), id: \.self) { a in
                // (beside photos the words centred on the photo, every row the photo's height: Paris's one-line rows had
                // their names at the photo's top and an empty band under them, 26 Nov walk; no photos, from the top)
                HStack(alignment: pictured ? .center : .top, spacing: 12) {
                    if pictured { SetPlaceThumb(own: "", thing: a.wd ?? "", cc: country, flag: false, letter: a.name) }
                    VStack(alignment: .leading, spacing: 2) {
                        // (a row's name semibold over its grey line, as Highlights, Regions, Pins and Places, 25 Nov; a long
                        // name takes a second row, never cut short with an ellipsis)
                Text(PlacePageState.curled(a.name)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if case let at = Self.where_(a.line), !at.isEmpty {
                            Text(PlacePageState.curled(at)).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                        }
                    }
                }
                // (one gap between rows whatever their lines: a row of one line was centred in 52 pt, so the row
                // after a two-line one sat 10 pt nearer than the others)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [frames] f in frames.at[a.name] = f }
                .onTapGesture { open(a) }
                // (one element, its name then its line, not two buttons)
                .accessibilityElement(children: .combine)
                .accessibilityAction { open(a) }
                .accessibilityAddTraits(a.wd != nil ? .isButton : [])
                .transition(.identity)
            }
            if rows.count > limit {
                Button { withAnimation(Motion.quick) { shown += 10 } } label: {
                    Text("Show more").font(.body.weight(.semibold)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // (straight to its new place at the list's foot, under the cut, uncovered last as the list opens: moving
                // with the rows, it passed through the first new one's words)
                .transaction { $0.animation = nil }
            }
        }
        .clipShape(SideOpenRect())
        }
    }
}

/// A PAGE'S PHOTO, fetched once and kept: scrolling a row of them back and forth shows each as it was, never blank
/// again while it reloads
struct PagePhoto: View {
    let url: URL
    /// the same photo at another size, drawn while this one is fetched if it is kept already (a card's copy under its
    /// page's photo: the page is there at once, sharper when its own copy comes)
    var stand: URL? = nil
    /// told the picture once it is there (the page takes its colours from it)
    var onImage: ((UIImage) -> Void)? = nil
    @State private var image: UIImage?
    private static let kept: NSCache<NSURL, UIImage> = { let c = NSCache<NSURL, UIImage>(); c.countLimit = 120; return c }()

    var body: some View {
        let own = image ?? Self.kept.object(forKey: url as NSURL)
        let standing = own == nil ? stand.flatMap { Self.kept.object(forKey: $0 as NSURL) } : nil
        // a kept photo is drawn at once, before any task runs
        if let i = own ?? standing {
            let url = own != nil ? self.url : (stand ?? self.url)
            // filling its frame around what the photo is of, not its middle: the frame centred on the photo's main
            // object as far as the photo reaches, its middle when there is none
            GeometryReader { g in
                // (-1: looked for and none found: its middle)
                let f = Self.focus[url].flatMap { $0.x < 0 ? nil : $0 } ?? CGPoint(x: 0.5, y: 0.5)
                let k = max(g.size.width / max(i.size.width, 1), g.size.height / max(i.size.height, 1))
                let w = i.size.width * k, h = i.size.height * k
                Image(uiImage: i).resizable()
                    .frame(width: w, height: h)
                    .offset(x: min(0, max(g.size.width - w, g.size.width / 2 - f.x * w)),
                            y: min(0, max(g.size.height - h, g.size.height / 2 - f.y * h)))
            }
            .onAppear { onImage?(i) }
            // (its own copy fetched under the stand-in)
            .task(id: standing == nil ? nil : self.url) {
                guard standing != nil else { return }
                await Self.prefetch(self.url)
                image = Self.kept.object(forKey: self.url as NSURL)
            }
        } else {
            Palette.cream.task(id: url) {
                await Self.prefetch(url)
                image = Self.kept.object(forKey: url as NSURL)
            }
        }
    }

    /// a photo already fetched and kept, or nil
    static func cached(_ url: URL) -> UIImage? { kept.object(forKey: url as NSURL) }
    /// the photo fetched, its upper part taken (a standing photo) and made ready to draw, kept for the page; one fetch
    /// per photo at a time (the page's wait and the photo itself asked for it together and it came down twice)
    private static var fetching: [URL: Task<Void, Never>] = [:]
    /// `focus` false (a list's 44 pt thumbnail, drawn filled from its middle): no Vision, the photo kept as fetched
    static func prefetch(_ url: URL, focus wantFocus: Bool = true) async {
        guard kept.object(forKey: url as NSURL) == nil else { return }
        if let t = fetching[url] { await t.value; return }
        let t = Task {
            let file = disk(url)
            if let d = try? Data(contentsOf: file), let i = UIImage(data: d) {
                if wantFocus, keptFocus(url) == nil, let cg = i.cgImage {
                    focus[url] = await Self.mainObjectQueued(cg) ?? CGPoint(x: -1, y: -1)
                }
                kept.setObject(await i.byPreparingForDisplay() ?? i, forKey: url as NSURL)
                return
            }
            guard let (d, _) = try? await URLSession.shared.data(from: url), let i0 = UIImage(data: d) else { return }
            let whole: CGPoint? = if wantFocus, let cg0 = i0.cgImage { await Self.mainObjectQueued(cg0) } else { nil }
            let i = upper(i0, around: whole)
            if wantFocus, let cg = i.cgImage { focus[url] = await Self.mainObjectQueued(cg) ?? CGPoint(x: -1, y: -1) }
            let ready = await i.byPreparingForDisplay() ?? i
            kept.setObject(ready, forKey: url as NSURL)
            if let jpg = i.jpegData(compressionQuality: 0.85) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? jpg.write(to: file, options: .atomic)
            }
        }
        fetching[url] = t
        await t.value
        fetching[url] = nil
    }
}

extension PagePhoto {
    /// where a page photo is kept on the phone the photos kept before "-2", cleared once per launch
    private static var oldGone = false
    static func disk(_ url: URL) -> URL {
        var h: UInt64 = 14695981039346656037
        for b in url.absoluteString.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        if !oldGone { oldGone = true; try? FileManager.default.removeItem(at: caches.appendingPathComponent("page-photos")) }
        let dir = caches.appendingPathComponent("page-photos-2")
        return dir.appendingPathComponent(String(h, radix: 16) + ".jpg")
    }

    /// each photo's main object's middle (0 to 1 from its top left), found once and kept with the photos
    static var focus: [URL: CGPoint] = [:] { didSet { saveFocusSoon() } }
    private static var focusLoaded = false
    private static var focusSaving = false
    private static var focusFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("page-photos-2/focus.json")
    }
    /// the kept answers, read once (a photo's own is looked up before Vision is asked)
    static func keptFocus(_ url: URL) -> CGPoint?? {
        if !focusLoaded {
            focusLoaded = true
            if let d = try? Data(contentsOf: focusFile), let m = try? JSONDecoder().decode([String: [Double]].self, from: d) {
                var f: [URL: CGPoint] = [:]
                for (k, v) in m { if let u = URL(string: k) { f[u] = v.count == 2 ? CGPoint(x: v[0], y: v[1]) : CGPoint(x: -1, y: -1) } }
                focusSaving = true; focus.merge(f) { a, _ in a }; focusSaving = false
            }
        }
        guard let p = focus[url] else { return nil }
        return p.x < 0 ? .some(nil) : .some(p)
    }
    private static func saveFocusSoon() {
        guard !focusSaving else { return }
        focusSaving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            focusSaving = false
            let m = Dictionary(uniqueKeysWithValues: focus.map { ($0.key.absoluteString, $0.value.x < 0 ? [] : [Double($0.value.x), Double($0.value.y)]) })
            if let d = try? JSONEncoder().encode(m) {
                try? FileManager.default.createDirectory(at: focusFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                do { try d.write(to: focusFile, options: .atomic) } catch { NSLog("wya focus not kept: %@", "\(error)") }
            }
        }
    }
    /// A PHOTO'S MAIN OBJECT, as Vision finds it (objectness: a building, a statue, a peak; nil for a view with none,
    /// or one it is unsure of). Its middle, from the top left. VISION ON A QUEUE OF ITS OWN, one photo at a time
    private static let vision = DispatchQueue(label: "wya.page-photo-vision", qos: .utility)
    static func mainObjectQueued(_ cg: CGImage) async -> CGPoint? {
        await withCheckedContinuation { c in vision.async { c.resume(returning: mainObject(cg)) } }
    }
    nonisolated static func mainObject(_ cg: CGImage) -> CGPoint? {
        // (the simulator cannot run it,, and there it may never answer)
        #if targetEnvironment(simulator)
        return nil
        #else
        let r = VNGenerateObjectnessBasedSaliencyImageRequest()
        // (the simulator cannot run it,: there every photo keeps its middle)
        try? VNImageRequestHandler(cgImage: cg).perform([r])
        guard let o = (r.results?.first)?.salientObjects?
                .filter({ $0.confidence >= 0.3 && $0.boundingBox.width * $0.boundingBox.height >= 0.02 })
                .max(by: { $0.confidence < $1.confidence }) else { return nil }
        return CGPoint(x: o.boundingBox.midX, y: 1 - o.boundingBox.midY)
        #endif
    }

    /// A STANDING PHOTO'S UPPER PART: a square from just under its top, where a mountain, a tower or a face is; a
    /// lying photo as it is
    static func upper(_ i: UIImage, around: CGPoint? = nil) -> UIImage {
        guard i.imageOrientation == .up, let cg = i.cgImage, cg.height > cg.width else { return i }
        let w = cg.width
        let top = around.map { max(0, min(cg.height - w, Int($0.y * CGFloat(cg.height)) - w / 2)) } ?? cg.height / 20
        guard let c = cg.cropping(to: CGRect(x: 0, y: top, width: w, height: min(w, cg.height - top))) else { return i }
        return UIImage(cgImage: c, scale: i.scale, orientation: i.imageOrientation)
    }
}

/// A PHOTO'S DISSOLVE INTO ITS PAGE (P05 §2): solid down to its last third, then an uneven edge (a slow wave, the same
/// for a place every time) blurred wide, so the photo melts into the gradient under it with no straight line anywhere
struct PhotoDissolve: View {
    let seed: String
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            // (the wave's phase and size from the place's name: each page its own edge, the same each time it opens)
            let n = Double(seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF })
            let ph = n.truncatingRemainder(dividingBy: 6.283), amp = h * (0.05 + (n.truncatingRemainder(dividingBy: 7)) / 7 * 0.04)
            Path { p in
                let base = h * 0.74
                // (drawn past the top and sides, so the blur softens only the lower edge)
                let out = h * 0.3
                p.move(to: CGPoint(x: -out, y: -out))
                p.addLine(to: CGPoint(x: w + out, y: -out))
                p.addLine(to: CGPoint(x: w + out, y: base))
                for i in stride(from: 40, through: 0, by: -1) {
                    let x = -out + (w + 2 * out) * CGFloat(i) / 40
                    let t = Double(i) / 40 * 6.283
                    let y = base + amp * CGFloat(sin(t * 1.3 + ph) * 0.6 + sin(t * 2.7 + ph * 1.7) * 0.4)
                    p.addLine(to: CGPoint(x: x, y: y))
                }
                p.closeSubpath()
            }
            .fill(.black)
            .blur(radius: h * 0.09)
        }
    }
}


/// SUGGESTIONS ON A PLACE'S PAGE. When the section comes into view, the AI picks up to three of the page's own
/// regions and cities you haven't stamped, each with one line on why it suits you; a pick opens its page as its row
/// does. Nothing it can't stand behind: fewer picks, or none, and the section stays as it was. Kept for a week per
/// page, asked again once your stamps change.
private struct PageSuggestions: View {
    let place: String
    let pageKey: String
    let all: [PlacePageState.Inside]
    let country: String
    let countryName: String
    @State private var picks: [(PlacePageState.Inside, String)] = []
    @State private var asked = false
    @State private var seen = false
    @State private var frame: CGRect = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: 0)
            if !picks.isEmpty {
                Text("Suggestions").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    let pictured = picks.contains { !$0.0.photo.isEmpty }
                    ForEach(picks, id: \.0.key) { r, why in
                        HStack(alignment: .top, spacing: 12) {
                            if pictured { SetPlaceThumb(own: r.photo, thing: "", cc: country, flag: false) }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(PlacePageState.curled(r.name)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                                Text(why).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .contentShape(Rectangle())
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
                        .onTapGesture { open(r) }
                        .accessibilityAddTraits(.isButton)
                    }
                }
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, picks.isEmpty ? 0 : 32)
        // asked once it is on screen (and again if the page's places come after it was first seen)
        .onGeometryChange(for: Bool.self) { [h = Screen.height] g in
            let f = g.frame(in: .global)
            return f.minY < h && f.maxY > 0
        } action: { on in seen = on; if on { load() } }
        .onChange(of: all.count) { _, _ in if seen { load() } }
    }

    private func open(_ r: PlacePageState.Inside) {
        Feel.tap()
        PlacePageState.shared.push(r.key, name: r.name,
            what: r.key.kind == .town ? (r.line.isEmpty ? "Town in \(PlacePageState.withThe(countryName))" : "Town in \(r.line), \(countryName)")
                : "\(r.line.components(separatedBy: " · ").first ?? "Region") of \(PlacePageState.withThe(countryName))",
            country: country, code: r.code, from: frame)
    }

    private func load() {
        guard !asked else { return }
        let open = all.filter { !MarkStore.shared.state($0.key).stamped }
        #if DEBUG
        NSLog("wya suggestions load %@ all %d open %d", pageKey, all.count, open.count)
        #endif
        guard open.count >= 2 else { return }
        asked = true
        let stampedN = MarkStore.shared.marks.values.filter(\.stamped).count
        let byName = Dictionary(open.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        func show(_ ps: [AIService.Pick]) {
            let rows = ps.compactMap { p in byName[p.name.lowercased()].map { ($0, p.why) } }
            withAnimation(Motion.chrome) { picks = rows }
        }
        if let kept = SuggestionsCache.get(pageKey, stamped: stampedN) { show(kept); return }
        let names = Array(open.prefix(60).map(\.name))
        Task {
            let r = await AIService.suggest(place: place, from: names, context: AIContext.current())
            if case .success(let ps) = r {
                SuggestionsCache.put(pageKey, stamped: stampedN, ps)
                show(ps)
            }
        }
    }
}

/// what a page's suggestions were, kept on the phone for a week (asked again when your stamps change)
@MainActor
enum SuggestionsCache {
    struct Entry: Codable { var stamped: Int; var at: Date; var picks: [AIService.Pick] }
    private static var url: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("suggestions.json")
    }
    private static var all: [String: Entry] = {
        guard let u = url, let d = try? Data(contentsOf: u) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: d)) ?? [:]
    }()
    static func get(_ key: String, stamped: Int) -> [AIService.Pick]? {
        guard let e = all[key], e.stamped == stamped, Date().timeIntervalSince(e.at) < 7 * 86400 else { return nil }
        return e.picks
    }
    static func put(_ key: String, stamped: Int, _ picks: [AIService.Pick]) {
        all[key] = Entry(stamped: stamped, at: Date(), picks: picks)
        if let u = url, let d = try? JSONEncoder().encode(all) { try? d.write(to: u, options: .atomic) }
    }
}


/// A PAGE'S OPENING WORDS: its first sentences, about four lines, and "More" in the half ink after them; a tap lays
/// the rest out in place, the page under it moving down to make room
struct PageOpening: View {
    let text: String
    @State private var open = false

    var body: some View {
        let short = Self.opening(text, 240)
        let more = !open && short.count < text.count
        Text("\(Text(more ? short : text).foregroundStyle(Palette.ink))\(Text(more ? "  More" : "").foregroundStyle(Palette.ink.opacity(0.5)))")
            .font(.body)
            .contentTransition(.identity)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .clipShape(SideOpenRect())
            .contentShape(Rectangle())
            .onTapGesture {
                guard more else { return }
                Feel.tap()
                withAnimation(Motion.quick) { open = true }
            }
            .accessibilityAddTraits(more ? .isButton : [])
            .accessibilityHint(more ? "Shows the rest" : "")
    }
}

extension PageOpening {
    /// The opening ends on a whole sentence, however short, from 40 letters on, and never after an abbreviation;
    /// with no whole sentence it is cut as before
    nonisolated static func opening(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        // (one short sentence takes the next with it where that one ends within 400 letters, so an opening is never
        // a single thin line)
        let first = sentences(s, n)
        // (the next one only, not all that fits in 400 letters)
        if first.count < 110, first.hasSuffix("."), first.count < s.count - 2 {
            let rest = String(s.dropFirst(first.count))
            let next = firstEnd(String(rest.prefix(400 - first.count))) ?? (s.count <= 400 ? rest : nil)
            if let next, case let longer = first + next, longer.count > first.count,
               longer.hasSuffix(".") || longer == s { return longer }
        }
        return first
    }
    nonisolated private static func sentences(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        if let whole = lastEnd(String(s.prefix(n))) { return whole }
        // (a first sentence longer than the opening's letters is said whole up to half again as long, never cut with
        // dots)
        if let first = firstEnd(String(s.prefix(n * 3 / 2))) { return first }
        return PlacePageState.brief(s, n)
    }
    /// a sentence's end: past 40 letters, never after an abbreviation
    nonisolated private static func ends(_ head: String, at r: Range<String.Index>) -> Bool {
        let before = head[..<r.lowerBound]
        let word = before.split(separator: " ").last ?? ""
        return head.distance(from: head.startIndex, to: r.lowerBound) >= 40 && !word.contains(".")
            && (word.count > 3 || word.first?.isLowercase == true)
    }
    nonisolated private static func lastEnd(_ head: String) -> String? {
        var end = head.endIndex
        while let r = head.range(of: ". ", options: .backwards, range: head.startIndex ..< end) {
            if ends(head, at: r) { return String(head[..<r.lowerBound]) + "." }
            end = r.lowerBound
        }
        return nil
    }
    nonisolated private static func firstEnd(_ head: String) -> String? {
        var start = head.startIndex
        while let r = head.range(of: ". ", range: start ..< head.endIndex) {
            if ends(head, at: r) { return String(head[..<r.lowerBound]) + "." }
            start = r.upperBound
        }
        return nil
    }
}

/// a rectangle cut at the top and bottom only: open to the sides, so a row's glass circle and its light are never cut
struct SideOpenRect: Shape {
    func path(in r: CGRect) -> Path { Path(r.insetBy(dx: -80, dy: 0)) }
}

extension Array where Element == ThingStore.Thing {
    /// a town's sights with three towers at most, and none named by its street address, before its other sights (an
    /// office tower is a sight in few towns)
    var towersLast: [ThingStore.Thing] {
        var towers = 0, first: [ThingStore.Thing] = [], after: [ThingStore.Thing] = []
        for o in self {
            let tower = o.line.range(of: #"\b(skyscraper|skysracper|tower block|office building|office tower)\b"#,
                                     options: [.regularExpression, .caseInsensitive]) != nil
            guard tower else { first.append(o); continue }
            towers += 1
            if towers > 3 || o.name.first?.isNumber == true { after.append(o) } else { first.append(o) }
        }
        return first + after
    }
}

extension ThingStore.Thing {
    /// a town filed as a sight ("Prague", a spot: "capital city of the Czech Republic")
    var isTownItself: Bool {
        line.range(of: #"^((the )?(capital|largest|former capital|second[- ]largest) )?(city|town|village|municipality|commune)(?=\s+(of|in|on|and|near)\b|\s*,|\s*$)"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// a name with one word longer than a card's line can hold, which a card would cut
    var hasUnbreakableName: Bool { name.split(separator: " ").contains { $0.count > 24 } }
    /// water a place stands on or by rather than a sight of its own: a river, a harbour, a bay, an estuary, a strait or
    /// a sound (lakes, lagoons, waterfalls, reservoirs and canals are sights)
    var isWaterAround: Bool {
        if line.range(of: #"^((natural|major) )?(river|tributary|harbou?r|bay|estuary|strait|sound|watercourse)\b"#,
                      options: [.regularExpression, .caseInsensitive]) != nil { return true }
        return kindName == "water"
            && line.range(of: #"\b(river|bight|inland waterway)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            && line.range(of: #"\b(lake|lagoon|waterfalls?|falls|reservoir|canal)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
    }
}

/// "CAN'T LOAD THIS PAGE" and Try again, at a page's end (critic 17 Dec: a failed load was a name, Stamp | Wishlist and
/// empty ground). Shown once the page has settled with no words, and either nothing else came or the phone has no
/// network (critic 18 Dec: a page pushed from a card always came with its photo, and a sight's Where and Height are
/// worked out on the phone, so it never showed for them). Try again keeps the row, saying it is trying, until the page
/// has settled again, and cannot be tapped twice.
private struct CantLoadRow: View {
    let page: PlacePageState.OnePage
    @State private var retrying = false

    private var cantLoad: Bool {
        guard page.settled else { return false }
        guard let f = page.facts else { return true }
        if !f.prose.isEmpty { return false }
        // (the network as it was when the page settled, critic 19 Dec: read live, the row came on a page that had
        // loaded the moment the phone went offline, and went with nothing reloaded the moment it came back)
        if page.offline { return true }
        let nothing: Bool = f.photo == nil && page.photo == nil && f.rows.isEmpty
        return nothing && f.activities.isEmpty && f.highlights.isEmpty
    }

    var body: some View {
        if retrying || cantLoad {
            HStack(spacing: 12) {
                Text(retrying ? "Trying again" : "Can’t load this page").font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Feel.tap()
                    retry()
                } label: {
                    Text("Try again").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        .padding(.horizontal, 20).frame(height: 44)
                        .glassEffect(PageGlass.control.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .disabled(retrying)
            }
            .accessibilityElement(children: .combine)
            .onChange(of: page.settled) { _, now in if now { retrying = false } }
            // (the network back with the row up: the page tries again by itself, as Safari's does)
            .onChange(of: Online.shared.up) { _, up in if up, cantLoad, !retrying { retry() } }
        }
    }
    private func retry() {
        retrying = true
        page.settled = false
        page.load()
    }
}
