import SwiftUI
import MapKit
import PhotosUI

// PINS. First slice: Apple's map under the head and the water whenever Pins is the mode, the camera taken over from
// our map; hold the map 0.4 s and a pin drops there, named after the finest place it is in; tap a pin and the water
// shows its name and place; hold a pin for its menu. Pins are kept on the phone (pins.json). Still to come (8.5 to
// 8.8): the dock's tools, the pin's sheet at 50%, routes, drawing.

/// ONE PIN
struct Pin: Codable, Identifiable, Hashable {
    var id = UUID()
    var lat: Double
    var lon: Double
    /// the name you gave it; empty: it reads its place
    var name = ""
    /// the finest place it is in, filled once the phone has named it
    var place = ""
    /// the colour you gave it (the picker's own value); nil: the plain black
    var pick: ColourPick? = nil
    /// up to 600 characters
    var note: String? = nil
    var made = Date()
    /// the country our own map has under it (its id), when it is on land
    var cc: String? = nil
    /// its category, one of the twelve kinds a place of your own is filed under; nil: none given
    var kind: String? = nil
    /// its photo's file in Application Support/pin-photos, or nil
    var photo: String? = nil
    /// the map of yours it is in (Map/PinMaps.swift); nil: none (All pins only)
    var map: UUID? = nil
    /// the layer of its map it is in (PinMaps' layers); nil: the map's first
    var layer: UUID? = nil
    /// gamma-encoded P3, or nil for the plain black
    var colour: [Double]? { pick.map { let v = $0.p3; return [v.x, v.y, v.z] } }

    /// A PIN HAS NO NAME UNLESS YOU GIVE IT ONE: your name; else where it is, its region and country; else its
    /// coordinates
    var title: String { !name.isEmpty ? name : !region.isEmpty ? region : coordinates }
    /// its region and country from its place
    var region: String {
        var parts = place.components(separatedBy: ", ").filter { !$0.isEmpty }
        if parts.count >= 3 { parts = Array(parts.suffix(2)) }
        // (its country as our map names it: Apple's beside the map's; shown so, never rewritten)
        if let cc, let ours = Self.countryNames[cc], let last = parts.last, last != ours, Self.appleNames[cc]?.contains(last) == true {
            parts[parts.count - 1] = ours
        }
        return parts.joined(separator: ", ")
    }
    /// our map's name for each country (its id to its name), set once the map is there
    nonisolated(unsafe) static var countryNames: [String: String] = [:]
    /// the country it is in, by our map's name for it (nil off land, or before the map has named countries)
    var countryName: String? { cc.flatMap { Self.countryNames[$0] } }
    /// the names Apple's naming may have given each country (in English and in the phone's language): only those are
    /// swapped, so a place's last part that is a city  stays
    nonisolated(unsafe) static var appleNames: [String: Set<String>] = [:]
    var coordinates: String {
        String(format: "%.4f° %@, %.4f° %@", abs(lat), lat >= 0 ? "N" : "S", abs(lon), lon >= 0 ? "E" : "W")
    }
    /// the pins just dropped whose place is still being asked for (a second or so)
    nonisolated(unsafe) static var naming: Set<UUID> = []
    /// the title as it is drawn: nothing in the second its place is asked for (its coordinates flashed up there and
    /// rolled straight on into the place's name, two changes in half a second, filmed 11 Dec), then its place, or its
    /// coordinates if no place came; never a made-up name
    var shownTitle: String { name.isEmpty && place.isEmpty && Pin.naming.contains(id) ? "" : title }
    /// under its title: where it is, when it has your name; its day
    var line: String {
        let day = Dates.day(made, utc: false)
        let rest = name.isEmpty ? "" : region
        return rest.isEmpty ? day : "\(rest) · \(day)"
    }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// YOUR PINS, kept in Application Support/pins.json
@MainActor
@Observable
final class PinStore {
    static let shared = PinStore()
    private(set) var pins: [Pin] = []
    /// the pin whose sheet is up (its name and place in the water)
    var selected: UUID? {
        willSet { if newValue == nil, let p = pin(selected) { left = p } }
    }
    /// the pin last put away, as it was: its sheet rolls out of the water with its words still on it (24 Dec: it emptied
    /// itself as it left, its rows fading where they stood under the tools coming up)
    @ObservationIgnored private var left: Pin?
    /// what the pin's sheet shows: the pin chosen, or the one it is leaving with
    var sheetPin: Pin? { pin(selected) ?? left }
    /// a pin just dropped: its view falls into place once it is on the map
    @ObservationIgnored var dropping: UUID?
    /// the hold menu's Colour: the chosen pin's sheet opens with the picker out
    var colourAsked = false
    /// a name or a note is being typed (the one time Pins' water goes to full: the keyboard needs the room)
    var typing = false
    /// a test's ask: the chosen pin's sheet scrolled to its end (its last rows filmed)
    var endAsked = 0

    private var url: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("pins.json")
    }
    init() {
        guard let u = url, let d = try? Data(contentsOf: u) else { return }
        if let p = try? JSONDecoder().decode([Pin].self, from: d) { pins = p } else { PinRoutes.putAside(u) }
    }
    private func save() {
        guard let u = url else { return }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(pins) { try? d.write(to: u, options: .atomic) }
    }
    func pin(_ id: UUID?) -> Pin? { id.flatMap { i in pins.first { $0.id == i } } }

    /// a pin dropped at `c`: kept at once, named once the phone knows the place; the undo drop takes it back.
    /// `country`: the country our own map has there, for when Apple's naming gives none (open desert, small islands)
    /// `known`: the place's own name when the pin is dropped on a place found in search (Apple's nearest name for
    /// a town's middle can be a hamlet's)
    func drop(at c: CLLocationCoordinate2D, country: (id: String, name: String)? = nil, known: String? = nil) {
        var p = Pin(lat: c.latitude, lon: c.longitude)
        p.cc = country?.id
        p.map = PinMaps.shared.shown
        p.layer = PinMaps.shared.takeLayer()
        dropping = p.id
        Pin.naming.insert(p.id)
        pins.append(p)
        selected = p.id
        save()
        undoableDrop(p.id)
        Task { await name(p.id, country: country?.name, known: known) }
        if MapSettingsStore.shared.value.pinMarksPlace, let cc = country?.id.lowercased() { markNear(c, cc: cc) }
    }
    /// TRACKING (Map/PinTracker.swift): a pin where you were, in the tracked map, named as any other; never chosen,
    /// never an undo step (nothing was done by hand)
    func track(at c: CLLocationCoordinate2D, map: UUID, when: Date) {
        var p = Pin(lat: c.latitude, lon: c.longitude)
        p.map = map
        p.kind = "tracked"
        p.made = when
        // (into the map's layer for new things, a hidden one left hidden)
        p.layer = PinMaps.shared.newLayer(in: map, show: false)
        // (its country from our own map when the map is there; else the map names it when it next loads)
        if let m = PinsMapState.shared.map { p.cc = PinsMapView.Coordinator.country(m, c)?.id }
        Pin.naming.insert(p.id)
        pins.append(p)
        save()
        Task { await name(p.id, country: nil) }
    }
    /// A PIN NEAR A PLACE MARKS IT (Map settings, Off by default): a pin dropped within 200 m of a thing of the
    /// country (a museum, a lake's point, a station) stamps that thing, the nearest one, as; the pin itself is never
    /// stamped. One undo step of its own.
    private func markNear(_ c: CLLocationCoordinate2D, cc: String) {
        let things = ThingStore.shared
        things.load(cc)
        Task {
            for _ in 0 ..< 50 where things.things(cc) == nil { try? await Task.sleep(for: .milliseconds(100)) }
            let k = cos(c.latitude * .pi / 180)
            var best: (Double, ThingStore.Thing)?
            for t in things.things(cc) ?? [] {
                let ll = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
                var dx = ll.lon - c.longitude
                if dx > 180 { dx -= 360 } else if dx < -180 { dx += 360 }
                // metres, near enough for 200 m
                let d = ((dx * k) * (dx * k) + (ll.lat - c.latitude) * (ll.lat - c.latitude)).squareRoot() * 111_195
                if d <= 200, d < best?.0 ?? .infinity { best = (d, t) }
            }
            guard let t = best?.1, !MarkStore.shared.state(t.key).stamped else { return }
            Feel.stamp()
            await MarkStore.shared.stamp(t.key, name: t.name, cc: cc, source: .pinNear)
        }
    }
    /// DROP A PIN HERE (11.5's town or thing menu): a pin at a place's point, named after it; not chosen, and nothing
    /// else changes until Pins is opened; the undo drop takes it back
    func drop(at c: CLLocationCoordinate2D, named: String, country: (id: String, name: String)?) {
        var p = Pin(lat: c.latitude, lon: c.longitude)
        p.cc = country?.id
        p.map = PinMaps.shared.shown
        p.layer = PinMaps.shared.takeLayer()
        p.place = [named, country?.name ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        pins.append(p)
        save()
        undoableDrop(p.id)
    }
    /// A FILE'S POINTS as pins, all at once (Files' Import): one save and no undo step of their own (the import is one
    /// step), never chosen
    func bringIn(_ items: [(c: CLLocationCoordinate2D, named: String, country: (id: String, name: String)?)], notes: [String] = []) -> [Pin] {
        let made = items.enumerated().map { i, it -> Pin in
            var p = Pin(lat: it.c.latitude, lon: it.c.longitude)
            // (its note, as the file has it: our own file's notes were written out and never read back, critic 18 Dec)
            if i < notes.count, !notes[i].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { p.note = notes[i] }
            p.cc = it.country?.id
            p.map = PinMaps.shared.shown
            p.layer = PinMaps.shared.takeLayer()
            // WHAT A POINT'S NAME IS (critic 17 Dec: our own file brought back gave "Germany, Germany" for "Munich,
            // Germany" and "Home, Germany" with no name on the map for "Home"): a place that already ends in its
            // country ("Munich, Germany", as our files write a pin with no name) is its place; coordinates, nothing;
            // any other word is the name you gave it, shown on the map, its place its country
            let n = it.named.trimmingCharacters(in: .whitespacesAndNewlines)
            let country = it.country?.name ?? ""
            let isCoords = n.range(of: #"^-?[0-9.]+° ?[NS]?,\s*-?[0-9.]+° ?[EW]?$"#, options: .regularExpression) != nil
            // (at sea a pin's place is the water's own name, "South Atlantic Ocean": read back as that, not as a name)
            let water = country.isEmpty && n.range(of: #"\b(Ocean|Sea|Gulf|Bay|Strait|Channel|Sound|Passage|Bight)\b"#, options: .regularExpression) != nil
            if n.isEmpty || isCoords {
                p.place = country
            } else if water {
                p.place = n
            } else if !country.isEmpty, n == country || n.hasSuffix(", " + country) {
                p.place = n
            } else {
                p.name = n
                p.place = country
            }
            return p
        }
        pins.append(contentsOf: made)
        save()
        return made
    }
    /// pins put in a layer of their map (a layer deleted, or brought back)
    func setLayer(_ ids: Set<UUID>, _ l: UUID?) {
        guard !ids.isEmpty else { return }
        for i in pins.indices where ids.contains(pins[i].id) { pins[i].layer = l }
        save()
    }
    /// pins taken away together (an import undone): one save
    func takeAway(_ ids: Set<UUID>) {
        if let s = selected, ids.contains(s) { selected = nil }
        pins.removeAll { ids.contains($0.id) }
        for id in ids { PinRoutes.shared.pinGone(id) }
        save()
    }
    /// pins put back together (an import redone)
    func putBack(_ ps: [Pin]) {
        let have = Set(pins.map(\.id))
        pins.append(contentsOf: ps.filter { !have.contains($0.id) })
        save()
    }
    /// a dropped pin's undo takes it away; its redo puts it back as it was then (named, coloured, routes with it)
    private func undoableDrop(_ id: UUID) {
        let box = UndoBox<(Pin, Int, [PinRoute])>()
        MarkStore.shared.didPin("Pin dropped", back: { [weak self] in
            guard let self, let k = self.pins.firstIndex(where: { $0.id == id }) else { return }
            let p = self.pins[k]
            box.value = (p, k, self.remove(id, undoable: false))
        }, forth: { [weak self] in
            guard let self, let (p, k, routes) = box.value, self.pin(id) == nil else { return }
            self.pins.insert(p, at: min(k, self.pins.count)); self.save()
            PinRoutes.shared.restore(routes)
        })
    }
    /// gives back the routes that went with it
    @discardableResult func remove(_ id: UUID, undoable: Bool = true) -> [PinRoute] {
        guard let k = pins.firstIndex(where: { $0.id == id }) else { return [] }
        let gone = pins.remove(at: k)
        if selected == id { left = gone; selected = nil }
        let routes = PinRoutes.shared.pinGone(id)
        save()
        if undoable {
            MarkStore.shared.didPin("\(gone.title) deleted", made: false, back: { [weak self] in
                guard let self, self.pin(id) == nil else { return }
                self.pins.insert(gone, at: min(k, self.pins.count)); self.save()
                PinRoutes.shared.restore(routes)
            }, forth: { [weak self] in self?.remove(id, undoable: false) })
        }
        return routes
    }
    /// MOVE A PIN (8.4): set down somewhere else by a drag; its place is read again there (a name you gave it stays);
    /// the undo puts it back where it was, with its old place
    func move(_ id: UUID, to c: CLLocationCoordinate2D, country: (id: String, name: String)?) {
        guard let k = pins.firstIndex(where: { $0.id == id }) else { return }
        let was = pins[k]
        pins[k].lat = c.latitude
        pins[k].lon = c.longitude
        pins[k].cc = country?.id
        save()
        let box = UndoBox<Pin>()
        MarkStore.shared.didPin("\(was.title) moved", back: { [weak self] in
            guard let self, let j = self.pins.firstIndex(where: { $0.id == id }) else { return }
            box.value = self.pins[j]
            self.pins[j].lat = was.lat; self.pins[j].lon = was.lon; self.pins[j].cc = was.cc; self.pins[j].place = was.place
            self.save()
            PinRoutes.shared.pinMoved(id)
        }, forth: { [weak self] in
            guard let self, let now = box.value, let j = self.pins.firstIndex(where: { $0.id == id }) else { return }
            self.pins[j].lat = now.lat; self.pins[j].lon = now.lon; self.pins[j].cc = now.cc; self.pins[j].place = now.place
            self.save()
            PinRoutes.shared.pinMoved(id)
        })
        PinRoutes.shared.pinMoved(id)
        Task { await name(id, country: country?.name) }
    }
    func rename(_ id: UUID, _ name: String) {
        guard let k = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[k].name = String(name.prefix(60))
        save()
    }
    /// live while the finger moves in the picker; kept as it changes (no Save)
    func colour(_ id: UUID, _ c: ColourPick?) {
        guard let k = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[k].pick = c
        save()
    }
    /// the picker out for a pin: the colour it had then, so the picker going away makes one undo of all its moves
    @ObservationIgnored private var colourWas: (id: UUID, pick: ColourPick?)?
    func colourStart(_ id: UUID) {
        if colourWas?.id == id { return }
        colourEnd()
        colourWas = (id, pin(id)?.pick)
    }
    func colourEnd() {
        guard let was = colourWas else { return }
        colourWas = nil
        guard let p = pin(was.id), p.pick != was.pick else { return }
        let now = p.pick, id = was.id
        MarkStore.shared.didPin("\(p.title) colour changed", back: { [weak self] in self?.colour(id, was.pick) },
                             forth: { [weak self] in self?.colour(id, now) })
    }
    func note(_ id: UUID, _ n: String) {
        guard let k = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[k].note = n.isEmpty ? nil : String(n.prefix(600))
        save()
    }
    /// PINS NAMED BEFORE THE COUNTRY WAS KEPT (the first days' pins: alone, where a new pin there is): a pin on land
    /// whose place is one name gets the country our map has under it, so every row of the list says where it is. A
    /// pin at sea, or one named as its country, stays as it is.
    func nameCountries(_ country: (CLLocationCoordinate2D) -> (id: String, name: String)?) {
        var changed = false
        // (a pin with no country yet, a tracked one say, gets the one our map has under it)
        for k in pins.indices where pins[k].cc == nil {
            guard let c = country(pins[k].coordinate) else { continue }
            pins[k].cc = c.id
            changed = true
        }
        for k in pins.indices where !pins[k].place.isEmpty && !pins[k].place.contains(", ") {
            guard let c = country(pins[k].coordinate), c.name != pins[k].place else { continue }
            pins[k].place += ", " + c.name
            if pins[k].cc == nil { pins[k].cc = c.id }
            changed = true
        }
        if changed { save() }
    }
    /// its category; nil: none
    func kind(_ id: UUID, _ kind: String?) {
        guard let k = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[k].kind = kind
        save()
    }
    /// its photo: the picture kept beside pins.json, no bigger than 1,600 px on its longer side; nil takes it away. A
    /// pin deleted keeps its file (its undo brings the pin back with it)
    func photo(_ id: UUID, _ data: Data?) {
        guard let k = pins.firstIndex(where: { $0.id == id }), let dir = Self.photos else { return }
        if let old = pins[k].photo {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(old))
            Self.shown.removeObject(forKey: old as NSString)
        }
        pins[k].photo = nil
        if let data, let full = UIImage(data: data) {
            let longer = max(full.size.width, full.size.height)
            let scale = min(1, 1600 / max(1, longer))
            let small = scale < 1 ? full.preparingThumbnail(of: CGSize(width: full.size.width * scale, height: full.size.height * scale)) ?? full : full
            let name = UUID().uuidString + ".jpg"
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let jpeg = small.jpegData(compressionQuality: 0.85), (try? jpeg.write(to: dir.appendingPathComponent(name), options: .atomic)) != nil {
                pins[k].photo = name
            }
        }
        save()
    }
    private static var photos: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("pin-photos")
    }
    private static let shown = NSCache<NSString, UIImage>()
    /// a pin's photo, read once
    static func image(_ p: Pin) -> UIImage? {
        guard let name = p.photo, let dir = photos else { return nil }
        if let i = shown.object(forKey: name as NSString) { return i }
        guard let i = UIImage(contentsOfFile: dir.appendingPathComponent(name).path) else { return nil }
        shown.setObject(i, forKey: name as NSString)
        return i
    }

    /// Share (the hold menu's and the sheet's): Apple Maps' link to the spot, under its name
    static func share(_ p: Pin) {
        guard let u = URL(string: "https://maps.apple.com/?ll=\(p.lat),\(p.lon)&q=\(p.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Pin")")
        else { return }
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        while let next = top?.presentedViewController { top = next }
        top?.present(UIActivityViewController(activityItems: [u], applicationActivities: nil), animated: true)
    }
    /// Directions: Apple Maps to the pin
    static func directions(_ p: Pin) {
        let item = MKMapItem(location: CLLocation(latitude: p.lat, longitude: p.lon), address: nil)
        item.name = p.title
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }
    /// the page of the finest place a pin is in that has one (11.5): the town within 15 km of it, else its country;
    /// nil at sea
    static func page(_ p: Pin, world: World?) -> (() -> Void)? {
        guard let cc = p.cc else { return nil }
        let country = world?.placeIndex[cc].map { world!.places[$0].n } ?? ""
        if let t = TownIndex.shared.nearest(lat: p.lat, lon: p.lon), t.file.lowercased() == cc.lowercased() {
            let parents = [TownIndex.shared.regionName(t.region, cc: t.file), country].filter { !$0.isEmpty }.joined(separator: ", ")
            return { PlacePageState.shared.open(PlaceKey(.town, t.id), name: t.name, what: "Town in \(parents)", country: t.file, from: Self.from) }
        }
        return { PlacePageState.shared.open(.country(cc), name: country, country: cc, from: Self.from) }
    }
    /// where a page opened from a pin grows from (the pin's box on screen, set as its menu opens)
    static var from = CGRect(x: 0, y: 0, width: 44, height: 44)

    /// the finest place a pin is in, from Apple's reverse geocoding:; a town alone; a region and its country; the
    /// sea's name at sea
    private func name(_ id: UUID, country ours: String?, known: String? = nil) async {
        // (asked or not, answered or not: the pin has its name from here, "Pin" if nothing came)
        defer {
            Pin.naming.remove(id)
            if let k = pins.firstIndex(where: { $0.id == id }) { pins[k] = pins[k] }
        }
        guard let p = pin(id), let req = MKReverseGeocodingRequest(location: CLLocation(latitude: p.lat, longitude: p.lon)) else { return }
        let item = try? await req.mapItems.first
        let a = item?.addressRepresentations
        let region = a?.cityName ?? ""
        // (the country as our map names it, where our map has one there; Apple's own name only at sea or past our map)
        let country = ours ?? a?.regionName.flatMap { $0.isEmpty ? nil : $0 } ?? ""
        _ = known
        var parts: [String] = []
        for x in [region, country] where !x.isEmpty && !parts.contains(x) { parts.append(x) }
        // (at sea, no city and no country: the water it is on, as Apple's answer names it, the South Atlantic Ocean,
        // not its coordinates as its title; on land the answer's own name can be a street, never used there)
        if parts.isEmpty, let sea = item?.name, !sea.isEmpty, !sea.contains(where: \.isNumber) { parts.append(sea) }
        let place = parts.joined(separator: ", ")
        // the pin still where it was read (a move, or its undo, while Apple was answering, reads it again)
        guard let k = pins.firstIndex(where: { $0.id == id }), pins[k].lat == p.lat, pins[k].lon == p.lon else { return }
        pins[k].place = place
        save()
    }
}

/// A LINE ACROSS THE 180TH MERIDIAN, THE SHORT WAY: each point within half a world of the one before, so a line from
/// Fiji to Samoa crosses the date line instead of the whole map (critic 17 Dec)
enum DateLine {
    /// map points for a polyline: past the world's east edge where it crosses (Apple's map draws those wrapped)
    static func points(_ c: [CLLocationCoordinate2D]) -> [MKMapPoint] {
        let W = MKMapSize.world.width
        var out: [MKMapPoint] = []
        for q in c.map(MKMapPoint.init) {
            var p = q
            if let last = out.last {
                while p.x - last.x > W / 2 { p.x -= W }
                while last.x - p.x > W / 2 { p.x += W }
            }
            out.append(p)
        }
        // (never west of the world's west edge: the whole line one world east instead)
        if let lo = out.map(\.x).min(), lo < 0 { out = out.map { MKMapPoint(x: $0.x + W, y: $0.y) } }
        return out
    }
    /// a screen point kept within half a world (on screen, at this zoom) of the one before
    static func near(_ p: CGPoint, to q: CGPoint?, in v: MKMapView) -> CGPoint {
        let r = v.visibleMapRect
        guard let q, r.width > 0 else { return p }
        // ONE WORLD EAST ON SCREEN, as a step with a direction: a short step east from the middle, scaled up (critic 18 Dec:
        // it was the bounding box's width taken straight across, so on a turned map a London to Tokyo line drew to the
        // wrong place)
        let W = MKMapSize.world.width
        let mid = MKMapPoint(x: r.midX.truncatingRemainder(dividingBy: W), y: r.midY)
        let dx = min(r.width / 10, W / 8) * (mid.x + r.width / 10 < W ? 1 : -1)
        let a = v.convert(mid.coordinate, toPointTo: v)
        let b = v.convert(MKMapPoint(x: mid.x + dx, y: mid.y).coordinate, toPointTo: v)
        let step = CGPoint(x: (b.x - a.x) * W / dx, y: (b.y - a.y) * W / dx)
        let len2 = step.x * step.x + step.y * step.y
        guard len2 > 1 else { return p }
        let k = (((p.x - q.x) * step.x + (p.y - q.y) * step.y) / len2).rounded()
        return CGPoint(x: p.x - k * step.x, y: p.y - k * step.y)
    }
}

/// what the zoom column and the camera hand-over need from Apple's map
@MainActor
final class PinsMapState {
    static let shared = PinsMapState()
    weak var view: MKMapView?
    weak var water: Water?
    weak var map: MapController?
    /// the place last found in search and shown (its name and point): Add pin on it drops the pin at that point, named
    /// after it
    var found: (name: String, lat: Double, lon: Double)?
    /// a pin being moved (8.4): the pin's spot from the finger, and the pin's drawn middle from its spot, as it was
    /// picked up (so it is set down tip first where the finger lets go, and lands where it is drawn)
    /// (one per pin: two fingers can move two pins at once). `middle` is the view's own centre, without its transform,
    /// which is kept to land with (a chosen pin lands still chosen)
    var held: [UUID: (spot: CGPoint, middle: CGPoint, transform: CGAffineTransform)] = [:]
    /// where each pin being moved was set down (Apple's map points)
    var landing: [UUID: CGPoint] = [:]
    func zoom(by f: Double) {
        guard let v = view else { return }
        land()
        let cam = v.camera.copy() as! MKMapCamera
        let was = cam.centerCoordinateDistance
        cam.centerCoordinateDistance = max(Self.closest, min(Self.farthest, was / f))
        held(cam, v, cam.centerCoordinateDistance > 0 ? was / cam.centerCoordinateDistance : 1)
        v.setCamera(cam, animated: true)
    }
    /// the camera's middle moved so the middle of what you see (between the head and the water) stays where it is
    /// on the screen while the zoom changes by `f` (as our own map's + and −)
    private func held(_ cam: MKMapCamera, _ v: MKMapView, _ f: Double) {
        guard let m = map, f.isFinite, f > 0, abs(f - 1) > 1e-6 else { return }
        let y = m.roomMiddle
        guard y > 0, y < v.bounds.height else { return }
        let p = MKMapPoint(v.convert(CGPoint(x: v.bounds.midX, y: y), toCoordinateFrom: v))
        let c = MKMapPoint(cam.centerCoordinate)
        let n = MKMapPoint(x: p.x + (c.x - p.x) / f, y: p.y + (c.y - p.y) / f)
        let ll = n.coordinate
        guard CLLocationCoordinate2DIsValid(ll), abs(ll.latitude) < 85 else { return }
        cam.centerCoordinate = ll
    }
    /// one frame of a held + or − (no animation of its own: the hold moves it frame by frame); false once at a limit
    func zoomStep(_ f: Double) -> Bool {
        guard let v = view else { return false }
        land()
        let cam = v.camera.copy() as! MKMapCamera
        let was = cam.centerCoordinateDistance
        cam.centerCoordinateDistance = max(Self.closest, min(Self.farthest, was / f))
        held(cam, v, cam.centerCoordinateDistance > 0 ? was / cam.centerCoordinateDistance : 1)
        v.setCamera(cam, animated: false)
        limits()
        return abs(v.camera.centerCoordinateDistance - was) > 0.5
    }
    /// as close and as far as + and − take Apple's map
    static let closest = 150.0, farthest = 4.0e7
    /// the world's middle is in the middle of the room, and the map as far out as it goes or a little closer
    private(set) var nearHome = false
    /// the zoom column's dimmed + and − from Apple's camera: out as far as it goes (the whole world across), or in
    func limits() {
        // (not at the turn's size: Reset lit up in its place just before the column left)
        guard let v = view, let m = map, !Sideways.shared.square else { return }
        // (as far out as it goes is the same width of map everywhere, seen from less high up away from the equator: over
        // Europe minus stayed lit at the widest and did nothing, 24 Dec)
        // (in full screen, wider than tall, Apple stops sooner: 2.3 times the view's width to the whole world round)
        let round = v.bounds.width * MKMapSize.world.width / max(1, v.visibleMapRect.width), wide = v.bounds.width > v.bounds.height * 1.2
        let out = v.visibleMapRect.width >= MKMapSize.world.width * 0.98
            || (wide ? round <= v.bounds.width * 2.3 * 1.02
                     : v.camera.centerCoordinateDistance >= Self.farthest * cos(v.camera.centerCoordinate.latitude * .pi / 180) * 0.98)
        // (at home: as far out as it goes, with the world's middle in the middle of the room between the head and the
        // water; Reset is dimmed there as on ours)
        let home = AppleWorldView.world(m), e = v.layoutMargins
        let p = v.convert(MKMapPoint(x: home.midX, y: home.midY).coordinate, toPointTo: v)
        let mid = CGPoint(x: (e.left + v.bounds.width - e.right) / 2, y: (e.top + v.bounds.height - e.bottom) / 2)
        let there = abs(p.x - mid.x) < 6 && abs(p.y - mid.y) < 6, rest = out && there
        // (the turn's square is wider than the screen, and Apple goes a tenth closer to fill it: still home, for the way back)
        nearHome = there && round <= max(v.bounds.width, v.bounds.height) * 2.6
        #if DEBUG
        NSLog("wya applerest out %d dx %.1f dy %.1f across %.1f size %.0f %.0f dist %.0f lat %.1f", out ? 1 : 0, p.x - mid.x, p.y - mid.y,
              round, v.bounds.width, v.bounds.height,
              v.camera.centerCoordinateDistance, v.camera.centerCoordinate.latitude)
        #endif
        m.pinsLimits(out: out, close: v.camera.centerCoordinateDistance <= Self.closest * 1.05, rest: rest)
    }
    /// our map's view of the world, on Apple's map: the same middle, the same span of latitude HISTORY IN PINS (Part
    /// 13's table: your pins by their date): one line through them from the oldest to the newest, as the journey on
    /// our own map: straight legs (a leg over 180 degrees goes the short way, across the date line), 2.5 pt, round
    /// ends, no edge, one black. With fewer than two pins there is nothing to join and the tool refuses.
    private(set) var historyOn = false
    private var journey: MKPolyline?
    /// the pins' order and places the line was drawn for (a pin moved, re-dated, made or deleted redraws it)
    private var journeyKey = ""
    /// where the map was before history framed the journey
    private var beforeHistory: MKMapCamera?
    /// the pins a journey runs through: the shown map's, in its shown layers
    static var journeyPins: [Pin] { PinStore.shared.pins.filter { PinMaps.shared.draws(pin: $0.map, layer: $0.layer) } }
    @discardableResult func history(_ on: Bool) -> Bool {
        let was = historyOn
        land()
        historyOn = on && Self.journeyPins.count > 1
        if !historyOn { stopPlay() }
        // turned off: the line draws itself back to the first pin (0.35 s) as the map goes back, then goes (at once,
        // it vanished in one frame, 17:50)
        if was, !historyOn, let v = view, let j = journey, !UIAccessibility.isReduceMotionEnabled {
            journey = nil
            retract(j, on: v)
        } else {
            redrawHistory()
        }
        if was, !historyOn, let v = view, let back = beforeHistory { v.setCamera(back, animated: true) }
        if !historyOn { beforeHistory = nil }
        if !was, historyOn, let v = view { beforeHistory = v.camera.copy() as? MKMapCamera }
        // HISTORY ALONE: routes and drawings step off the map while it is on, and come back when it goes (turned off
        // with the journey drawing itself back: they come back once it has gone, never over it)
        if was != historyOn, retracting == nil { redrawRoutes(); PinDrawings.shared.changed?() }
        // turned on: the journey played, stop to stop, then framed whole; given again (on while on): framed at once
        if historyOn, !was, view != nil, journey != nil, !UIAccessibility.isReduceMotionEnabled { play() } else if historyOn { frameJourney() }
        updateCaps()
        return historyOn || !on
    }
    /// the whole journey framed between the head and the water at its stop (as on our own map, 13.4); the top clears
    /// a pin's own height under the head
    private func frameJourney() {
        guard let v = view, let j = journey else { return }
        // (the map's margins are the head and the water already: only the gaps are padding. Given again, the journey
        // was framed in a third of its room)
        // (Apple's flat map goes no further out than about 85 degrees across on this phone: a journey wider than
        // that is framed on its middle, as far out as the map goes)
        v.setVisibleMapRect(j.boundingMapRect, edgePadding: raised(Self.journeyPad), animated: true)
    }
    private static let journeyPad = UIEdgeInsets(top: 30 + 16, left: 32, bottom: 32, right: 60)
    /// the map's margins end at the water's 25% stop; with the water higher, what is framed needs that much more room
    /// at the bottom, so it stands above the water where it is going (the Regions list is at full as a country is picked in
    /// it: framed over the water still falling, France stood small, high up)
    func raised(_ pad: UIEdgeInsets) -> UIEdgeInsets {
        guard let w = water else { return pad }
        var p = pad
        p.bottom += max(0, w.layout.top(.quarter) - max(w.y(w.stop), w.y(.half)))
        return p
    }

    // THE JOURNEY PLAYED: the line draws itself from the oldest pin to the newest, the map following its end, easing
    // into each pin and out of it again (one equal step of time per leg, about 3 s in all), then the whole journey
    // framed. Any touch on the map ends it there: the line whole, the journey framed. Reduce Motion: framed at once.
    private var playLink: CADisplayLink?
    private var playFrom: CFTimeInterval = 0
    private var playLength: CFTimeInterval = 3
    private var playStops: [MKMapPoint] = []
    /// how far along the line each stop is (0 to 1)
    private var playAt: [Double] = []
    private var playCentre = MKMapPoint()
    private var playWidth = 0.0
    private var playSkip: UILongPressGestureRecognizer?
    private let playSkipDelegate = SimultaneousTouch()
    /// (this state is not an Objective-C object: the link and the touch watcher call it through these)
    private lazy var playTick = Fire { [weak self] in self?.playStep() }
    private lazy var playTouch = Fire { [weak self] in
        guard let self, self.playSkip?.state == .began, self.playLink != nil else { return }
        self.stopPlay()
        self.frameJourney()
    }

    private func play() {
        guard let v = view, let j = journey, j.pointCount > 1 else { frameJourney(); return }
        stopPlay()
        let pts = UnsafeBufferPointer(start: j.points(), count: j.pointCount).map { $0 }
        var at: [Double] = [0]
        var total = 0.0
        for k in 1 ..< pts.count { total += hypot(pts[k].x - pts[k - 1].x, pts[k].y - pts[k - 1].y); at.append(total) }
        playStops = pts
        playAt = total > 0 ? at.map { $0 / total } : at
        let legs = pts.count - 1
        playLength = min(3.6, max(2.4, 0.35 * Double(legs)))
        playCentre = MKMapPoint(x: v.visibleMapRect.midX, y: v.visibleMapRect.midY)
        playWidth = v.visibleMapRect.width
        (v.renderer(for: j) as? JourneyRenderer).map { $0.progress = 0; $0.setNeedsDisplay() }
        if playSkip == nil {
            let g = UILongPressGestureRecognizer(target: playTouch, action: #selector(Fire.fire))
            g.minimumPressDuration = 0
            g.cancelsTouchesInView = false
            g.delaysTouchesBegan = false
            g.delegate = playSkipDelegate
            v.addGestureRecognizer(g)
            playSkip = g
        }
        playSkip?.isEnabled = true
        playFrom = CACurrentMediaTime()
        let link = CADisplayLink(target: playTick, selector: #selector(Fire.fire))
        link.add(to: .main, forMode: .common)
        playLink = link
    }
    private func playStep() {
        guard let v = view, let j = journey, playStops.count > 1 else { stopPlay(); return }
        let legs = playStops.count - 1
        let t = min(1, (CACurrentMediaTime() - playFrom) / playLength)
        let k = min(legs - 1, Int(t * Double(legs)))
        let u = t * Double(legs) - Double(k)
        // eased into each pin and out of it (smoothstep), so it reads as going place to place
        let e = u * u * (3 - 2 * u)
        let a = playStops[k], b = playStops[k + 1]
        let tip = MKMapPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e)
        (v.renderer(for: j) as? JourneyRenderer).map { $0.progress = playAt[k] + (playAt[k + 1] - playAt[k]) * e; $0.setNeedsDisplay() }
        // the map follows the line's end, wide enough for the leg it is on (a little room round it), never closer
        // than about 60 km across
        let leg = max(abs(b.x - a.x), abs(b.y - a.y) * Double(v.bounds.width / max(1, v.bounds.height)))
        let want = max(leg * 1.8, MKMapPointsPerMeterAtLatitude(tip.coordinate.latitude) * 60_000)
        playCentre = MKMapPoint(x: playCentre.x + (tip.x - playCentre.x) * 0.12, y: playCentre.y + (tip.y - playCentre.y) * 0.12)
        playWidth += (want - playWidth) * 0.08
        let h = playWidth * Double(v.bounds.height / max(1, v.bounds.width))
        v.setVisibleMapRect(MKMapRect(x: playCentre.x - playWidth / 2, y: playCentre.y - h / 2, width: playWidth, height: h),
                            edgePadding: raised(Self.journeyPad), animated: false)
        if t >= 1 { stopPlay(); frameJourney() }
        updateCaps()
    }
    /// the play ended (or never ran): the line whole, the touch watcher off
    private var retractLink: CADisplayLink?
    private lazy var retractTick = Fire { [weak self] in self?.retractStep() }
    private var retracting: (line: MKPolyline, from: CFTimeInterval)?
    private func retract(_ j: MKPolyline, on v: MKMapView) {
        retractLink?.invalidate()
        if let old = retracting { v.removeOverlay(old.line) }
        retracting = (j, CACurrentMediaTime())
        let link = CADisplayLink(target: retractTick, selector: #selector(Fire.fire))
        link.add(to: .main, forMode: .common)
        retractLink = link
    }
    private func retractStep() {
        guard let v = view, let r = retracting else { retractLink?.invalidate(); retractLink = nil; return }
        let t = min(1, (CACurrentMediaTime() - r.from) / 0.35)
        // (ease in: it leaves slowly, then quickly)
        let e = t * t
        (v.renderer(for: r.line) as? JourneyRenderer).map { $0.progress = 1 - e; $0.setNeedsDisplay() }
        if t >= 1 {
            v.removeOverlay(r.line)
            retracting = nil
            retractLink?.invalidate()
            retractLink = nil
            // the routes and drawings back, now the journey has gone (History alone)
            if !historyOn { redrawRoutes(); PinDrawings.shared.changed?() }
        }
    }

    private func stopPlay() {
        playLink?.invalidate()
        playLink = nil
        playSkip?.isEnabled = false
        if let v = view, let j = journey { (v.renderer(for: j) as? JourneyRenderer).map { $0.progress = 1; $0.setNeedsDisplay() } }
        updateCaps()
    }
    /// the line as the pins now are (the new one is on the map before the old one goes, so it never blinks)
    func redrawHistory() {
        guard let v = view else { return }
        let old = journey
        journey = nil
        let pins = Self.journeyPins.sorted { $0.made < $1.made }
        journeyKey = historyOn ? pins.map { "\($0.id)\($0.lat),\($0.lon)" }.joined(separator: "|") : ""
        if historyOn, pins.count > 1 {
            let W = MKMapSize.world.width
            var pts: [MKMapPoint] = []
            for p in pins {
                var m = MKMapPoint(p.coordinate)
                if let last = pts.last {
                    while m.x - last.x > W / 2 { m.x -= W }
                    while last.x - m.x > W / 2 { m.x += W }
                }
                pts.append(m)
            }
            let j = MKPolyline(points: pts, count: pts.count)
            journey = j
            v.addOverlay(j, level: .aboveRoads)
        }
        if let old { v.removeOverlay(old) }
        MapLines.wake(v)
    }
    /// THE JOURNEY'S START AND END CAPSULES: the oldest pin's from the first moment, the newest's once the line has
    /// arrived
    private let caps = JourneyCaps()
    func updateCaps() {
        guard historyOn, let v = view, let j = journey, let w = water else { caps.hide(); return }
        // (the line's own pins: every pin's first and last put "Tokyo, Mar 2023" at the ends of an Italy line, critic 17 Dec)
        let pins = Self.journeyPins.sorted { $0.made < $1.made }
        guard let a = pins.first, let b = pins.last else { caps.hide(); return }
        let pts = UnsafeBufferPointer(start: j.points(), count: j.pointCount).map { $0 }
        let progress = (v.renderer(for: j) as? JourneyRenderer)?.progress ?? 1
        caps.update(v, line: pts, words: (Self.capWords(a), Self.capWords(b)), progress: progress, L: w.layout, sheetTop: w.form().top)
    }
    private static func capWords(_ p: Pin) -> String {
        let m = Dates.month(p.made, utc: false)
        return p.shownTitle.isEmpty ? m : "\(p.shownTitle) · \(m)"
    }
    /// the line again when the pins changed under it
    func historyNeedsRedraw(_ pins: [Pin]) -> Bool {
        historyOn && pins.sorted { $0.made < $1.made }.map { "\($0.id)\($0.lat),\($0.lon)" }.joined(separator: "|") != journeyKey
    }
    // ROUTES (8.3): the kept routes' lines and labels on Apple's map, and while the Route row is open Apple's other ways
    @ObservationIgnored private var routeOverlays: [MKOverlay] = []
    /// the routes already drawn once: one not among them is new, and draws itself in from its start to its end
    @ObservationIgnored private var routesSeen: Set<UUID>?
    /// the routes growing in, each by when it began (nil until the map is there). By the route, not its line (23 Dec): a
    /// route just made is drawn twice in a row, and the second line, whole, came out over the first growing
    @ObservationIgnored private(set) var growing: [UUID: CFTimeInterval?] = [:]
    /// A NEW ROUTE IS DRAWN IN along its way, start to end, in under a second (ease out), once the map stands where it
    /// goes, and its words come as the line reaches their place (24 Dec: made far from where the map was, its words flew in
    /// with no line, and the line then came whole in one frame, Apple's tiles late). Drawn by our own layer (MapLines);
    /// Apple's line takes over under it once it is whole
    static let growth = 0.9
    /// how much of a route is drawn, 0 to 1; nil: all of it, and Apple's own line
    func grown(_ id: UUID) -> Double? {
        guard let began = growing[id] else { return nil }
        guard let t0 = began else { return 0 }
        return 1 - pow(1 - min(1, (CACurrentMediaTime() - t0) / Self.growth), 3)
    }
    /// A ROUTE WHOSE WAY CHANGES (Drive or Walk, another of Apple's ways, an end moved, an undo) bends from the one into the
    /// other, its words riding on its middle (24 Dec: the words jumped to the new way while the old line still stood there,
    /// and the line changed some frames after). Drawn by our own layer, Apple's line under it once it is there
    private struct Turning { let from: [MKMapPoint], to: [MKMapPoint], began: CFTimeInterval }
    @ObservationIgnored private var turning: [UUID: Turning] = [:]
    /// (the wait: Apple's old line goes off the map's picture a few frames after it is taken away, under ours)
    static let turn = 0.45, turnWait = 0.18
    /// the route as it is between its two ways, and how far along; nil when it is not turning
    func turned(_ id: UUID) -> (line: [MKMapPoint], share: Double)? {
        guard let t = turning[id] else { return nil }
        let gone = CACurrentMediaTime() - t.began - Self.turnWait
        // (Reduce Motion: the one way, then the other, its words with it; nothing bends)
        if Motion.reduce { return gone < 0 ? (t.from, 0) : (t.to, 1) }
        let x = min(1, max(0, gone / Self.turn)), e = x * x * (3 - 2 * x)
        if e >= 1 { return (t.to, 1) }
        return (zip(t.from, t.to).map { MKMapPoint(x: $0.x + ($1.x - $0.x) * e, y: $0.y + ($1.y - $0.y) * e) }, e)
    }
    private func turn(_ id: UUID, from old: [MKMapPoint], to new: [MKMapPoint]) {
        var a = turned(id)?.line ?? old
        guard let a0 = a.first, let a1 = a.last, let b0 = new.first, let b1 = new.last else { return }
        let W = MKMapSize.world.width
        func far(_ p: MKMapPoint, _ q: MKMapPoint) -> Double { let d = abs(p.x - q.x).truncatingRemainder(dividingBy: W); return hypot(min(d, W - d), p.y - q.y) }
        // (turned round, it is the same line: its points are met from its other end)
        if far(a0, b1) + far(a1, b0) < far(a0, b0) + far(a1, b1) { a.reverse() }
        // (the same copy of the world)
        let shift = ((b0.x - a[0].x) / W).rounded() * W
        if shift != 0 { a = a.map { MKMapPoint(x: $0.x + shift, y: $0.y) } }
        // (by the points of the one that has more: a road made straight was straight in one frame, 24 Dec)
        turning[id] = a.count > new.count ? Turning(from: a, to: Self.along(new, as: a), began: CACurrentMediaTime())
            : Turning(from: Self.along(a, as: new), to: new, began: CACurrentMediaTime())
        growing[id] = .some(CACurrentMediaTime() - Self.growth)
        hand([id], after: Self.turnWait + Self.turn)
    }
    /// the points of `a` as far along it as each of `b`'s is along `b`
    private static func along(_ a: [MKMapPoint], as b: [MKMapPoint]) -> [MKMapPoint] {
        func lengths(_ l: [MKMapPoint]) -> [Double] {
            var t = 0.0, out = [0.0]
            for (p, q) in zip(l, l.dropFirst()) { t += hypot(q.x - p.x, q.y - p.y); out.append(t) }
            return out
        }
        let la = lengths(a), lb = lengths(b)
        guard a.count > 1, let ta = la.last, let tb = lb.last, tb > 0 else { return b.map { _ in a[0] } }
        var k = 1
        return lb.map { s in
            let want = s / tb * ta
            while k < a.count - 1, la[k] < want { k += 1 }
            let step = la[k] - la[k - 1], f = step > 0 ? min(1, max(0, (want - la[k - 1]) / step)) : 0
            return MKMapPoint(x: a[k - 1].x + (a[k].x - a[k - 1].x) * f, y: a[k - 1].y + (a[k].y - a[k - 1].y) * f)
        }
    }
    /// how often each route was handed over: only the last time counts
    @ObservationIgnored private var hands: [UUID: Int] = [:]
    /// a route drawn with the finger is on the map already: it stays, whole, and only its words come (pressing the tick, the
    /// line went back to its start and drew itself in again, 24 Dec)
    func stands(_ id: UUID) {
        routesSeen?.insert(id)
        turning[id] = nil
        growing[id] = .some(CACurrentMediaTime() - Self.growth)
        hand([id], after: 0.1)
    }
    private func growNow() {
        guard let v = pinsView else { growing = [:]; return }
        let new = growing.filter { $0.value == nil }.map(\.key)
        guard !new.isEmpty else { return }
        for id in new { growing[id] = .some(CACurrentMediaTime()) }
        MapLines.wake(v)
        // (half its length, where its words are, is reached at a fifth of the time)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.growth * 0.21) { [weak self] in self?.labelsDue() }
        hand(new, after: Self.growth)
    }
    /// whole, a route's line is Apple's own again, once Apple has drawn it under ours
    private func hand(_ ids: [UUID], after wait: Double) {
        for id in ids { hands[id, default: 0] += 1 }
        let mine = hands
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, let v = self.pinsView else { return }
            let new = ids.filter { self.hands[$0] == mine[$0] }
            for o in v.overlays {
                guard let l = o as? PinRouteLine, let id = l.routeID, new.contains(id), !AppleWorldView.isNight(v), let r = v.renderer(for: l) else { continue }
                r.alpha = 1; r.setNeedsDisplay()
            }
        }
        // (ours over Apple's the while, the same line: 0.6 s was too short on a busy machine, and the route was gone for a
        // frame, 24 Dec)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + 1.5) { [weak self] in
            guard let self else { return }
            for id in ids where self.hands[id] == mine[id] { self.growing[id] = nil; self.turning[id] = nil }
            self.labelsDue()
            MapLines.wake(self.view)
        }
    }
    /// the words of the routes whose line has reached them
    private func labelsDue() {
        guard let v = pinsView else { return }
        let there = v.annotations.compactMap { $0 as? RouteLabel }
        v.addAnnotations(routeLabels.filter { l in (grown(l.id) ?? 1) >= 0.5 && !there.contains { $0 === l } })
    }
    @ObservationIgnored private var routeLabels: [RouteLabel] = []
    /// THE CAMERA ON THE MAP PICKED: all its pins, routes and drawings in sight above the water (nothing in it: left
    /// where it is)
    func frameShownMap() {
        guard let v = view else { return }
        let maps = PinMaps.shared
        var c: [CLLocationCoordinate2D] = PinStore.shared.pins.filter { maps.draws(pin: $0.map, layer: $0.layer) }.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        for r in PinRoutes.shared.routes where maps.draws(extra: r.map, layer: r.layer) { c += r.points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) } }
        for d in PinDrawings.shared.all where maps.draws(extra: d.map, layer: d.layer) { c += d.points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) } }
        guard !c.isEmpty else { return }
        // THE SHORT WAY ROUND (critic 17 Dec: pins in Fiji and Samoa, either side of the 180th meridian, framed a box
        // around the whole world centred near Africa, none of them on screen): the widest empty stretch of longitude is
        // left out, so pins across the date line are framed across it (points past the world's east edge, which Apple's
        // map shows wrapped)
        let W = MKMapSize.world.width
        let pts = c.map { MKMapPoint($0) }
        let xs = pts.map(\.x).sorted()
        var cut = xs.last!   // the west end of the widest gap: the frame starts east of it
        var gap = xs.first! + W - xs.last!
        for (a, b) in zip(xs, xs.dropFirst()) where b - a > gap { gap = b - a; cut = a }
        let across = cut != xs.last!
        var r = MKMapRect.null
        for q in pts {
            let x = across && q.x <= cut ? q.x + W : q.x
            r = r.union(MKMapRect(x: x, y: q.y, width: 0, height: 0))
        }
        // a lone pin (or pins close together): never closer than a town's width
        let least = 20_000.0
        if r.width < least { r = r.insetBy(dx: -(least - r.width) / 2, dy: 0) }
        if r.height < least { r = r.insetBy(dx: 0, dy: -(least - r.height) / 2) }
        r = r.insetBy(dx: -r.width * 0.08, dy: -r.height * 0.08)
        let L = water?.layout
        // the map seen above the water where it is now (at full, as at half: framed for when it comes down)
        let bottom = water.map { w in w.layout.H - w.y(w.stop == .full ? .half : w.stop) + 16 } ?? 240
        let top = L.map { $0.headBottom + 16 } ?? 120
        let left = 24.0, right = 64.0
        // worked out here, not by Apple's edge padding (with the water at 50% it left half the pins out): the scale
        // that fits the pins in the seen part, and the whole view's rect around it, the pins in the seen part's middle
        let b = v.bounds
        guard b.width > left + right + 40, b.height > top + bottom + 40 else { return }
        let seenW = Double(b.width - left - right), seenH = Double(b.height - top - bottom)
        // Apple's flat map goes no further out than about 62 million map points across: pins from Brazil to Iran
        // asked for more, and Apple put the map on the open Atlantic. Pins that don't fit get that width, centred on
        // their middle
        let per = min(max(r.width / seenW, r.height / seenH), 6.2e7 / Double(b.width))
        let midX = Double(left) + seenW / 2, midY = Double(top) + seenH / 2
        let whole = MKMapRect(x: r.midX - midX * per, y: r.midY - midY * per,
                              width: Double(b.width) * per, height: Double(b.height) * per)
        let cur = v.visibleMapRect
        let curPer = cur.width / Double(b.width)
        let curSeen = MKMapRect(x: cur.minX + Double(left) * curPer, y: cur.minY + Double(top) * curPer, width: seenW * curPer, height: seenH * curPer)
        if curSeen.contains(r.insetBy(dx: r.width * 0.08 / 1.16, dy: r.height * 0.08 / 1.16)), curPer < per * 3 { return }
        UIView.animate(withDuration: Motion.reduce ? 0.25 : 0.7, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            v.setVisibleMapRect(whole, animated: false)
        }
    }

    /// Pins' own map, while it is the one up: `view` is the other sections' too, and a route's words come late, or drawn anew
    /// by an undo there, stood on Countries as Apple's own red pin (24 Dec). Pins draws them all as it opens
    private var pinsView: MKMapView? { view?.delegate is PinsMapView.Coordinator ? view : nil }
    /// the map the routes' lines are on
    @ObservationIgnored private weak var routesOn: MKMapView?
    func redrawRoutes() {
        guard let v = pinsView else { return }
        let first = routesOn !== v
        if first { routesOn = v; routeOverlays = []; routeLabels = []; routeEnds = [] }
        let r = PinRoutes.shared
        var lines: [MKOverlay] = [], labels: [RouteLabel] = []
        let standing = v.annotations.compactMap { $0 as? RouteLabel }
        // the other ways first, under the chosen one
        for (n, (pl, d, t)) in r.otherWays.enumerated() {
            var c = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pl.pointCount)
            pl.getCoordinates(&c, range: NSRange(location: 0, length: pl.pointCount))
            let l = PinRouteLine(coordinates: c, count: c.count)
            l.other = true; l.index = n; l.distance = d; l.time = t
            lines.append(l)
        }
        var whole: [UUID] = [], turns: Set<UUID> = []
        // (with Apple's other ways up, all are laid again: the others go under the chosen one)
        let kept = r.otherWays.isEmpty && !routeOverlays.contains { ($0 as? PinRouteLine)?.other == true }
        for route in r.routes where route.points.count > 1 && !historyOn && PinMaps.shared.draws(extra: route.map, layer: route.layer) {
            let c = route.points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
            // (across the 180th meridian the short way: Fiji to Samoa crossed the whole map, critic 17 Dec)
            let m = DateLine.points(c)
            // (a line that has not changed stays: every route's was taken off and put on again whenever one was added, and
            // Apple drew them anew, late, after a far flight; 24 Dec)
            let was = routeOverlays.lazy.compactMap({ $0 as? PinRouteLine }).first { $0.routeID == route.id }
            let same = was.map { w in w.pointCount == m.count && zip(UnsafeBufferPointer(start: w.points(), count: m.count), m).allSatisfy { $0.x == $1.x && $0.y == $1.y } } ?? false
            if kept, same, let was {
                if let r = v.renderer(for: was) as? MKPolylineRenderer {
                    let ink = PinsMapView.underInk(was, v)
                    if r.strokeColor != ink { r.strokeColor = ink; r.setNeedsDisplay() }
                }
                lines.append(was)
            } else {
                let l = PinRouteLine(points: m, count: m.count)
                l.routeID = route.id
                if let seen = routesSeen, !seen.contains(route.id) {
                    // (with Reduce Motion it is there whole, ours until Apple has drawn its own: its words stood there first, 24 Dec)
                    growing[route.id] = .some(Motion.reduce ? CACurrentMediaTime() - Self.growth : nil)
                    if Motion.reduce { whole.append(route.id) }
                } else if let was, !same, (grown(route.id) ?? 1) >= 1 {
                    turn(route.id, from: Array(UnsafeBufferPointer(start: was.points(), count: was.pointCount)), to: m)
                    turns.insert(route.id)
                } else if was == nil, !first {
                    // (one that comes back, by a redo: there whole at once with its words, ours until Apple has drawn its own)
                    growing[route.id] = .some(CACurrentMediaTime() - Self.growth)
                    whole.append(route.id)
                }
                lines.append(l)
            }
            // (one that says the same in the same place stays: taken off and put on again, every label blinked out for a
            // frame whenever a route was added, 23 Dec; one on this map, not on the last time Pins was open)
            let at = Self.halfway(c), side = Self.beside(c)
            if turns.contains(route.id), let l = standing.first(where: { $0.id == route.id }) {
                // (the same curve as the line's, so they stay on it all the way)
                l.words = route.words
                l.side = side
                labels.append(l)
                if Motion.reduce {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.turnWait) { [weak v] in
                        l.coordinate = at
                        (v?.view(for: l) as? RouteLabelView)?.show(l.words)
                    }
                    continue
                }
                let a = UIViewPropertyAnimator(duration: Self.turn, controlPoint1: CGPoint(x: 1 / 3.0, y: 0), controlPoint2: CGPoint(x: 2 / 3.0, y: 1)) {
                    l.coordinate = at
                    (v.view(for: l) as? RouteLabelView)?.show(route.words)
                }
                a.startAnimation(afterDelay: Self.turnWait)
                continue
            }
            labels.append(standing.first { $0.id == route.id && $0.words == route.words && $0.coordinate.latitude == at.latitude && $0.coordinate.longitude == at.longitude }
                          ?? RouteLabel(id: route.id, at: at, words: route.words, side: side))
        }
        routesSeen = (routesSeen ?? []).union(r.routes.map(\.id))
        // the new ones on before the old ones go (never a blink)
        v.addOverlays(lines.filter { l in !routeOverlays.contains { $0 === l } }, level: .aboveRoads)
        defer { MapLines.now(v) }
        v.addAnnotations(labels.filter { l in (grown(l.id) ?? 1) >= 0.5 && !standing.contains { $0 === l } })
        // (a line that goes for good is blanked first: taken off alone, Apple's map kept its last picture until the
        // camera moved, Morocco to Serbia still drawn on a new empty map with its label gone)
        let staying = Set(lines.compactMap { ($0 as? PinRouteLine)?.routeID })
        var leaving: [PinRouteLine] = []
        for o in routeOverlays {
            guard let l = o as? PinRouteLine, l.routeID.map({ !staying.contains($0) }) ?? true, let r = v.renderer(for: o) else { continue }
            r.alpha = 0; r.setNeedsDisplay()
            // A ROUTE AND ITS WORDS GO TOGETHER: ours holds the line till Apple's has gone from the picture, then both go in
            // one frame (24 Dec: the words went first and the line some frames after)
            if let id = l.routeID { leaving.append(l); hands[id, default: 0] += 1; turning[id] = nil; growing[id] = .some(CACurrentMediaTime() - Self.growth) }
        }
        v.removeOverlays(routeOverlays.filter { o in !lines.contains { $0 === o } && !leaving.contains { $0 === o } })
        let going = Set(leaving.compactMap(\.routeID))
        v.removeAnnotations(standing.filter { l in !labels.contains { $0 === l } && !going.contains(l.id) })
        if !leaving.isEmpty {
            let words = standing.filter { going.contains($0.id) }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.turnWait) { [weak self, weak v] in
                guard let self, let v else { return }
                v.removeOverlays(leaving)
                v.removeAnnotations(words)
                // (one brought back meanwhile keeps its hold)
                for id in going where !self.routeOverlays.contains(where: { ($0 as? PinRouteLine)?.routeID == id }) { self.growing[id] = nil }
                MapLines.now(v)
            }
        }
        routeOverlays = lines; routeLabels = labels
        if !whole.isEmpty { DispatchQueue.main.async { [weak self] in self?.onceLanded { self?.hand(whole, after: 0.3) } } }
        // (after this turn of the main thread: the map may be sent to the route right after)
        if growing.contains(where: { $0.value == nil }) { DispatchQueue.main.async { [weak self] in self?.onceLanded { self?.growNow() } } }
        // the ends tapped on land of the route being made (kept while they stay, so they grow in once)
        let ends = historyOn ? [] : r.spotEnds
        let gone = routeEnds.filter { e in !ends.contains { $0.id == e.id } }
        v.removeAnnotations(gone)
        routeEnds.removeAll { e in gone.contains { $0 === e } }
        for e in ends where !routeEnds.contains(where: { $0.id == e.id }) {
            let a = RouteEnd(id: e.id, at: CLLocationCoordinate2D(latitude: e.lat, longitude: e.lon))
            routeEnds.append(a)
            v.addAnnotation(a)
        }
    }
    @ObservationIgnored private var routeEnds: [RouteEnd] = []
    /// a route's line takes its colour at once (live while the picker moves; no redraw of the line)
    func recolour(_ id: UUID) {
        guard let v = view, let l = routeOverlays.first(where: { ($0 as? PinRouteLine)?.routeID == id }),
              let r = v.renderer(for: l) as? MKPolylineRenderer,
              let ink = PinRoutes.shared.routes.first(where: { $0.id == id })?.ink else { return }
        r.strokeColor = ink
        r.setNeedsDisplay()
        MapLines.wake(v)
    }
    /// the step square to a line at its middle, upward (to the right of an upright one), by the way it runs over the
    /// middle tenth of its length
    static func beside(_ c: [CLLocationCoordinate2D]) -> CGPoint {
        guard c.count > 1 else { return CGPoint(x: 0, y: -1) }
        let m = DateLine.points(c)
        var run = [0.0]
        for i in 1 ..< m.count { run.append(run[i - 1] + hypot(m[i].x - m[i - 1].x, m[i].y - m[i - 1].y)) }
        let total = run[run.count - 1]
        func at(_ share: Double) -> (x: Double, y: Double) {
            let want = total * share, i = max(1, run.firstIndex { $0 >= want } ?? run.count - 1)
            let d = run[i] - run[i - 1], t = d > 0 ? (want - run[i - 1]) / d : 0
            return (m[i - 1].x + (m[i].x - m[i - 1].x) * t, m[i - 1].y + (m[i].y - m[i - 1].y) * t)
        }
        let a = at(0.45), b = at(0.55), dx = b.x - a.x, dy = b.y - a.y, len = hypot(dx, dy)
        guard len > 0 else { return CGPoint(x: 0, y: -1) }
        var s = CGPoint(x: dy / len, y: -dx / len)
        if s.y > 0.001 || (abs(s.y) <= 0.001 && s.x < 0) { s = CGPoint(x: -s.x, y: -s.y) }
        return s
    }
    /// the point half the line's length along it (on Apple's flat map, as the line is drawn), where its words sit; the
    /// middle point in the list was the far end of a straight two-point route
    static func halfway(_ c: [CLLocationCoordinate2D]) -> CLLocationCoordinate2D {
        guard c.count > 1 else { return c.first ?? kCLLocationCoordinate2DInvalid }
        // (along the line as it is drawn, across the date line the short way: Fiji to Samoa's label sat in Africa)
        let m = DateLine.points(c)
        var steps: [Double] = [], total = 0.0
        for i in 1 ..< m.count { let d = hypot(m[i].x - m[i - 1].x, m[i].y - m[i - 1].y); steps.append(d); total += d }
        var left = total / 2
        for i in 1 ..< m.count {
            let d = steps[i - 1]
            if left <= d, d > 0 {
                let t = left / d
                return MKMapPoint(x: m[i - 1].x + (m[i].x - m[i - 1].x) * t, y: m[i - 1].y + (m[i].y - m[i - 1].y) * t).coordinate
            }
            left -= d
        }
        return c[c.count / 2]
    }
    /// a kept route's capsule on the map, if it is drawn
    func labelView(_ id: UUID) -> RouteLabelView? {
        guard let v = view, let l = routeLabels.first(where: { $0.id == id }) else { return nil }
        return v.view(for: l) as? RouteLabelView
    }
    /// a word in a route's capsule for 2 s, then its distance and time again
    func note(_ id: UUID, _ words: String) {
        guard let v = view, let l = routeLabels.first(where: { $0.id == id }), let lv = v.view(for: l) as? RouteLabelView else { return }
        lv.show(words)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak lv] in
            guard let lv, (lv.annotation as? RouteLabel) === l else { return }
            lv.show(l.words)
        }
    }
    /// a route just made: Apple's map frames it between the head and the water if it is not all in view
    func frame(route id: UUID?, always: Bool = false) {
        guard let v = view, let id, let l = routeOverlays.first(where: { ($0 as? PinRouteLine)?.routeID == id }) else { return }
        // (the line's box ends at the pins' tips: room above for their heads, and at the sides for their names; the
        // head and the water are the map's own margins already, and given again here they left a route a third of
        // its room)
        let pad = UIEdgeInsets(top: 56, left: 68, bottom: 40, right: 76)
        let seen = v.visibleMapRect
        if always || !seen.contains(l.boundingMapRect) {
            let box = l.boundingMapRect, room = raised(pad)
            // (a route straight north or straight east has a box with no width or no height: a point's is enough here)
            travel(v, to: box.insetBy(dx: -1, dy: -1)) { $0.setVisibleMapRect(box, edgePadding: room, animated: $1) }
        }
    }

    /// Reset on Apple's map: the world, the lands people live in between the head and the water
    func world() { land(); view?.setVisibleMapRect(AppleWorldView.world(map), animated: true) }
    /// full screen coming or going: the map's room with it, and from home the world's middle to the new room's middle
    /// during the turn (never a second move after it)
    func turnRoom() {
        guard let v = view, let w = water else { return }
        let home = nearHome
        AppleWorldView.setRoom(v, AppleWorldView.margins(w))
        guard home else { return }
        // (once it has the turn's square: asked before, Apple held the camera's height from the old size, and the world
        // came back twice as close)
        func centre(_ tries: Int) {
            DispatchQueue.main.async { [weak self, weak v] in
                guard let self, let v, v === self.view else { return }
                if abs(v.bounds.width - v.bounds.height) > 1, tries > 0 { centre(tries - 1); return }
                // (what lies over the map takes the new size first: caught in this move, the night's sheet slid over the map
                // with daylight beside it)
                UIView.performWithoutAnimation { v.setNeedsLayout(); v.layoutIfNeeded() }
                let r = AppleWorldView.world(self.map)
                v.setCenter(MKMapPoint(x: r.midX, y: r.midY).coordinate, animated: true)
            }
        }
        centre(6)
    }
    /// Reset's Around you on Apple's map: some 1,700 km across over the spot
    func around(_ c: CLLocationCoordinate2D) {
        guard let v = view else { return }
        let cam = MKMapCamera(lookingAtCenter: c, fromDistance: 3_000_000, pitch: 0, heading: 0)
        let to = MKCoordinateRegion(center: c, latitudinalMeters: 1_700_000, longitudinalMeters: 1_700_000)
        travel(v, to: AppleWorldView.rect(to)) { $0.setCamera(cam, animated: $1) }
    }
    /// Apple's map over a country picked in search: the country framed between the head and the water
    func show(place i: Int, world: World?) {
        guard let w = world, let f = w.frame(of: i) else { return }
        show(box: SIMD4(Double(f.x), Double(f.y), Double(f.z), Double(f.w)), land: (i, w))
    }
    /// a box of our map (x0 y0 x1 y1, map units: a country's frame, a continent's view) framed on Apple's map
    /// `land`: the place it is the frame of, so its own outline says how far it goes (the map's lines of longitude lean:
    /// a box's corners cut the far north off Norway's east); `middle`: the same room clear on both sides, as on ours
    func show(box f: SIMD4<Double>, land: (place: Int, world: World)? = nil, middle: Bool = false) {
        guard let v = view else { return }
        let a = EqualEarth.unproject(SIMD2(f.x, f.y)), b = EqualEarth.unproject(SIMD2(f.z, f.w))
        // (a box's corners can lie off the round edge of our map, past 180 degrees)
        let p1 = MKMapPoint(CLLocationCoordinate2D(latitude: max(-85, min(85, a.lat)), longitude: max(-180, min(180, a.lon))))
        let p2 = MKMapPoint(CLLocationCoordinate2D(latitude: max(-85, min(85, b.lat)), longitude: max(-180, min(180, b.lon))))
        let r = land.flatMap { Self.outline($0.place, in: f, $0.world) }
            ?? MKMapRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
        // (the map's own margins already are the head and the water where it stands, and a rect is fitted inside them:
        // the head and the water given again as padding left France a third of the room, up in its top half. The
        // padding is only the gap, and the zoom column's side)
        let side: CGFloat = 16 + 44 + 4, e = v.layoutMargins
        let pad = raised(middle ? UIEdgeInsets(top: 16, left: max(0, side - e.left), bottom: 16, right: max(0, side - e.right))
                                : UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 60))
        travel(v, to: r) { $0.setVisibleMapRect(r, edgePadding: pad, animated: $1) }
    }

    /// a place's outline inside a box of our map, on Apple's
    private static func outline(_ i: Int, in f: SIMD4<Double>, _ w: World) -> MKMapRect? {
        var r = MKMapRect.null
        // (a point on the date line is on its own side of it: Russia's far edge came out at the west end of the map, and
        // the frame's middle in the Atlantic)
        let W = MKMapSize.world.width, mid = AppleWorldView.Coordinator.apple(SIMD2(Float((f.x + f.z) / 2), Float((f.y + f.w) / 2))).x
        for u in w.unitOwner.indices where w.unitOwner[u] == i && u < w.unitRings.count {
            for ri in w.unitRings[u] {
                let ring = w.rings[ri], b = ring.box
                guard Double(b.x) >= f.x - 0.01, Double(b.y) >= f.y - 0.01, Double(b.z) <= f.z + 0.01, Double(b.w) <= f.w + 0.01 else { continue }
                for k in ring.start ..< ring.start + ring.count {
                    var p = AppleWorldView.Coordinator.apple(w.points[k])
                    if p.x - mid > W / 2 { p.x -= W } else if mid - p.x > W / 2 { p.x += W }
                    r = r.union(MKMapRect(origin: p, size: MKMapSize(width: 0, height: 0)))
                }
            }
        }
        return r.isNull || r.width <= 0 || r.height <= 0 ? nil : r
    }

    /// Apple's map over a place found in search (a town, a sight): the spot in the middle of the map's room, between
    /// the head and the 25% water (where Add pin drops its pin), the map `metres` across
    func show(lat: Double, lon: Double, metres: Double) {
        guard let v = view else { return }
        var centre = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        // (the map's own margins are the head and the water (its credit's place), and Apple's map calls the middle of
        // what is left its middle: a region about the spot stands in the map's room by itself. A padded rect on top of
        // that put the spot 49 pt above Add pin's point and the map twice as far out as asked.) The room is the one
        // above the 25% water, where the water is going; its middle is 4 pt right of the screen's (the credit's room on
        // the left), so the map's middle is set that much east of the spot.
        if let L = water?.layout {
            v.layoutMargins = UIEdgeInsets(top: L.headBottom, left: L.sheetInset + 8, bottom: L.H - L.top(.quarter), right: L.sheetInset)
            let room = Double(L.W - 2 * L.sheetInset - 8)
            centre.longitude += 4 * metres / max(1, room) / (111_320 * max(0.2, cos(lat * .pi / 180)))
        }
        let r = MKCoordinateRegion(center: centre, latitudinalMeters: metres, longitudinalMeters: metres)
        travel(v, to: AppleWorldView.rect(r)) { $0.setRegion(r, animated: $1) }
    }

    /// Apple's map over a pin picked from the list: the pin in the middle, no farther out than 400 km
    func go(to p: Pin) {
        guard let v = view else { return }
        let cam = MKMapCamera(lookingAtCenter: p.coordinate, fromDistance: min(v.camera.centerCoordinateDistance, 400_000), pitch: 0, heading: 0)
        // (where it lands, near enough: the view's size about the pin, no bigger than it is now)
        let here = v.visibleMapRect, pin = MKMapPoint(p.coordinate)
        let k = min(1, cam.centerCoordinateDistance / max(1, v.camera.centerCoordinateDistance))
        let dest = MKMapRect(x: pin.x - here.width * k / 2, y: pin.y - here.height * k / 2, width: here.width * k, height: here.height * k)
        travel(v, to: dest) { $0.setCamera(cam, animated: $1) }
    }

    /// A MOVE ON APPLE'S MAP, NEVER ITS EMPTY GRID: a move to somewhere out of sight is Apple's own animated one, and
    /// Apple's map makes it one of two ways. Not too far (Switzerland to India) it pans there, and the pan is seen as
    /// it always was. Far (Switzerland to Japan, Brazil, New Zealand) it cuts there in one frame and then showed its
    /// grey grid for most of a second while the new place's tiles came (critic 5 and 9 Dec: a far pin, a card's place;
    /// Apple Maps never shows it). So the map as it is stays over it as a still while the move begins: a pan takes it
    /// off at once (the same picture, gone in the first frame); a cut keeps it until the new place is drawn whole (or
    /// 1.5 s), then the new place is there whole. (Tried 9 Dec and dropped: out-and-in in three of Apple's moves, or as
    /// camera animations, was cut the same way; an unseen second map sent ahead to load the tiles did not share them.)
    /// While it travels a card waits (MapController.untilLanded): the map never moves under a rising card.
    /// 23 DEC: THE FAR MOVE IS FLOWN (`fly`), every frame of it ours as the history's flight is, so nothing cuts and no
    /// still is needed; the still and Apple's own move are left for Reduce Motion, whose far move is a cut.
    private(set) var travelling = false
    /// a far move being flown, frame by frame
    var flying: Bool { flown != nil }
    /// Apple's map is only being asked where a move would end: it is not moving
    private(set) var asking = false
    /// done once the map has landed (now, where nothing flies)
    func onceLanded(_ then: @escaping () -> Void) { if flying { after.append(then) } else { then() } }
    private var after: [() -> Void] = []
    /// Apple's map moving within sight, asked by us (no still): until it comes to rest
    private(set) var gliding = false
    private var glide = 0
    private var glideFrom: CFTimeInterval = 0
    private var trip = 0
    private weak var still: UIView?
    private enum Way { case asking, pan, cut, flight }
    private var way = Way.asking
    /// `move` asks it of Apple's map, animated or not
    func travel(_ v: MKMapView, to dest: MKMapRect, move: (MKMapView, Bool) -> Void) {
        land()
        let here = v.visibleMapRect
        // (a place in sight but many times closer is flown to as well: Apple's own zoom outran its tiles, Africa to Lagos a
        // coast of blocks and then the empty grid, 24 Dec; with Reduce Motion it is cut to, as a far one)
        let deep = dest.width > 0 && here.width / dest.width > 8 && still == nil
        guard dest.width > 0, here.width > 0, !here.intersects(dest) || deep else {
            // (a cut still under its still, its place now set more exactly: a country's frame, then its region map's. It is
            // set there too, not glided to in view)
            if travelling, still != nil { move(v, false); MapLines.over(v)?.cut(); return }
            // (a move within sight: no still, but the camera is moving all the same, and what waits for it to land, a
            // found region's card, waits for this too; 18 Dec critic: Bavaria's card rose while the map still zoomed)
            glide += 1
            let mine = glide
            glideFrom = CACurrentMediaTime()
            gliding = true
            move(v, true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.glide == mine else { return }
                self.gliding = false
            }
            return
        }
        if !Motion.reduce, fly(v, move) { return }
        trip += 1
        let mine = trip
        still?.removeFromSuperview()
        if let pic = v.snapshotView(afterScreenUpdates: false) {
            pic.frame = v.bounds
            pic.isUserInteractionEnabled = false
            pic.accessibilityElementsHidden = true
            v.addSubview(pic)
            still = pic
        }
        travelling = true
        way = .asking
        // (with Reduce Motion the new place is there where it will stay: asked as an animation, Apple's map cut to it from
        // further out and drifted in for most of a second, 24 Dec)
        move(v, !Motion.reduce)
        covered = false
        if Motion.reduce { MapLines.over(v)?.cut() }
        // (never held longer: a place whose tiles do not come shows our pictures of it till they do, or what it has; the
        // still taken off an empty map, Mexico was Apple's blank grey, 24 Dec)
        let ready = MapLines.over(v)?.cover.isUp == true
        DispatchQueue.main.asyncAfter(deadline: .now() + (Motion.reduce && !ready ? 3 : 1.5)) { [weak self, weak v] in
            guard let self, self.trip == mine, self.travelling else { return }
            self.landed()
            if ready, let v { self.uncover(v) }
        }
    }
    /// Apple's map begins a move: animated, a pan (the still off now); not, a cut (the still kept till it is drawn)
    func moveBegins(_ v: MKMapView, animated: Bool) {
        guard travelling, way == .asking, v === view else { return }
        way = animated ? .pan : .cut
        if animated { still?.removeFromSuperview(); still = nil }
    }
    /// Apple's map has come to rest: a pan has landed
    func moveEnds(_ v: MKMapView) {
        // (a move cut short by the next one ends at once: that is not the landing)
        if gliding, v === view, CACurrentMediaTime() - glideFrom > 0.15 { gliding = false }
        guard travelling, way == .pan, v === view else { return }
        landed()
    }
    /// Apple's map has drawn what it shows: after a cut, the new place is there whole
    func rendered(_ v: MKMapView, whole: Bool) {
        if covered, whole, !flying { covered = false; MapLines.over(v)?.cover.down(landed: true) }
        guard travelling, whole, way == .cut, v === view else { return }
        MapLines.over(v)?.cover.down()
        landed()
    }
    // A FAR MOVE FLOWN (23 Dec: France to Mexico was France for one frame and Mexico in the next, and Japan came as a
    // third of a map on Apple's grey grid): up and out, over, and down on the place, the way that looks the same speed all
    // along (van Wijk and Nuij's), eased at both ends, the short way over the date line. A touch on the map, or any other
    // move, ends it where it is.
    private struct Flight {
        let v: MKMapView
        let from: CFTimeInterval, length: CFTimeInterval
        let end: MKMapCamera
        /// Apple's map points: the middle's start and way, the width at both ends; the way's own length and its two bends
        let x0: Double, y0: Double, dx: Double, dy: Double, w0: Double, w1: Double, S: Double, r0: Double
        /// the camera's distance for a width of one map point at the equator's scale
        let perWidth: Double
        /// the night where it leaves (part of it, when it takes over another) and at its end
        let night: (CGFloat, CGFloat)
    }
    /// how far into the night a flight is, 0 to 1 (nil: nothing flies)
    private(set) var flightNight: CGFloat?
    /// the map is changing place under a still of the place left
    var cutting: Bool { still != nil }
    private static let rho = 1.1
    private var flown: Flight?
    private var flyLink: CADisplayLink?
    private var flyTouch: UILongPressGestureRecognizer?
    private lazy var flyTick = Fire { [weak self] in self?.flyStep() }
    private lazy var flyStop = Fire { [weak self] in if self?.flyTouch?.state == .began { self?.land() } }

    private func fly(_ v: MKMapView, _ move: (MKMapView, Bool) -> Void) -> Bool {
        // (taken while Apple's map is still zooming or gliding, it leaves from where the map is seen, not from where that
        // move would have ended: the place left stood beside itself, its lime out on the open sea, 24 Dec)
        if let l = MapLines.over(v), let seen = l.moving, let told = MapPlane.camera(v, to: l) {
            let k = Double(hypot(told.a, told.b) / hypot(seen.a, seen.b)), c = v.camera.centerCoordinate, m = MKMapPoint(c), W = MKMapSize.world.width
            let mid = CGPoint(x: m.x, y: m.y).applying(told).applying(seen.inverted())
            var x = Double(mid.x).truncatingRemainder(dividingBy: W)
            if x < 0 { x += W }
            let at = MKMapPoint(x: x, y: min(max(Double(mid.y), W * 0.01), W * 0.99)).coordinate
            let d = v.camera.centerCoordinateDistance * k * MKMapPointsPerMeterAtLatitude(c.latitude) / MKMapPointsPerMeterAtLatitude(at.latitude)
            if k.isFinite, abs(k - 1) > 0.001 || MKMapPoint(at).distance(to: m) > 1, CLLocationCoordinate2DIsValid(at), d.isFinite, d > 0 {
                v.setCamera(MKMapCamera(lookingAtCenter: at, fromDistance: min(Self.farthest, max(Self.closest, d)), pitch: 0, heading: 0), animated: false)
            }
        }
        guard let a = v.camera.copy() as? MKMapCamera else { return false }
        let w0 = v.visibleMapRect.width
        // (where Apple's map would come to rest, its margins and limits in it: asked and taken back in one instant, before
        // anything is drawn, and what is told of it is passed over. Its delegate taken away meanwhile, the pins it asked
        // for were Apple's own red ones, 24 Dec)
        asking = true
        move(v, false)
        let b = v.camera.copy() as? MKMapCamera
        v.setCamera(a, animated: false)
        asking = false
        guard let b, w0 > 0, a.centerCoordinateDistance > 0, b.centerCoordinateDistance > 0 else { return false }
        let p = MKMapPoint(a.centerCoordinate), q = MKMapPoint(b.centerCoordinate), W = MKMapSize.world.width
        let perWidth = a.centerCoordinateDistance * MKMapPointsPerMeterAtLatitude(a.centerCoordinate.latitude) / w0
        let w1 = b.centerCoordinateDistance * MKMapPointsPerMeterAtLatitude(b.centerCoordinate.latitude) / perWidth
        var dx = q.x - p.x
        if dx > W / 2 { dx -= W } else if dx < -W / 2 { dx += W }
        let dy = q.y - p.y, u = hypot(dx, dy), r2 = Self.rho * Self.rho
        guard u > 1, w1 > 0 else { return false }
        let b0 = (w1 * w1 - w0 * w0 + r2 * r2 * u * u) / (2 * w0 * r2 * u)
        let b1 = (w1 * w1 - w0 * w0 - r2 * r2 * u * u) / (2 * w1 * r2 * u)
        let r0 = -asinh(b0), r1 = -asinh(b1), S = (r1 - r0) / Self.rho
        guard S.isFinite, S > 0 else { return false }
        flown = Flight(v: v, from: CACurrentMediaTime(), length: min(1.8, max(1.0, 0.7 + 0.16 * S)), end: b,
                       x0: p.x, y0: p.y, dx: dx / u, dy: dy / u, w0: w0, w1: w1, S: S, r0: r0, perWidth: perWidth,
                       night: (AppleWorldView.nightNow(v), AppleWorldView.sunDown(b.centerCoordinate) ? 1 : 0))
        flightNight = flown?.night.0
        travelling = true
        covered = false
        way = .flight
        if let f = flown {
            // (its widest: where the way turns from out to in, no wider than Apple's map goes)
            let s = min(S, max(0, -r0 / Self.rho)), k = Self.rho * s + r0, tall = Double(v.bounds.height / max(1, v.bounds.width))
            let w = min(w0 * cosh(r0) / cosh(k), W / tall), u = w0 / r2 * (cosh(r0) * tanh(k) - sinh(r0))
            // (the whole screen's piece of the map about a middle: the map's own middle is the middle of what the words
            // and the water leave free)
            let lines = MapLines.over(v)
            if let lines, let t = MapPlane.camera(v, to: lines) {
                let all = v.bounds.applying(t.inverted())
                let ox = Double(all.minX) - p.x - ((Double(all.midX) - p.x) / W).rounded() * W, oy = Double(all.minY) - p.y
                func whole(_ x: Double, _ y: Double, _ w: Double) -> MKMapRect {
                    let m = w / w0, h = min(W, Double(all.height) * m)
                    return MKMapRect(x: x + ox * m, y: min(max(0, y + oy * m), W - h), width: Double(all.width) * m, height: h)
                }
                lines.fly(widest: whole(f.x0 + f.dx * u, f.y0 + f.dy * u, w), end: whole(q.x, q.y, w1))
            }
        }
        if flyTouch?.view !== v {
            if let g = flyTouch { g.view?.removeGestureRecognizer(g) }
            let g = UILongPressGestureRecognizer(target: flyStop, action: #selector(Fire.fire))
            g.minimumPressDuration = 0
            g.cancelsTouchesInView = false
            g.delaysTouchesBegan = false
            g.delegate = playSkipDelegate
            v.addGestureRecognizer(g)
            flyTouch = g
        }
        flyTouch?.isEnabled = true
        let link = CADisplayLink(target: flyTick, selector: #selector(Fire.fire))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        flyLink = link
        return true
    }
    private func flyStep() {
        guard let f = flown, f.v === view else { land(); return }
        let t = (CACurrentMediaTime() - f.from) / f.length
        if t >= 1 {
            // (the last step is told as a landing: what waits for the map at rest hears it once, there)
            endFlight()
            f.v.setCamera(f.end, animated: false)
            landed()
            atRest(f.v)
            uncover(f.v)
            return
        }
        let e = max(0, t * t * t * (t * (6 * t - 15) + 10))
        flightNight = f.night.0 + (f.night.1 - f.night.0) * e
        let s = f.S * e, k = Self.rho * s + f.r0
        let w = f.w0 * cosh(f.r0) / cosh(k)
        let u = f.w0 / (Self.rho * Self.rho) * (cosh(f.r0) * tanh(k) - sinh(f.r0))
        let W = MKMapSize.world.width
        var x = (f.x0 + f.dx * u).truncatingRemainder(dividingBy: W)
        if x < 0 { x += W }
        let c = MKMapPoint(x: x, y: f.y0 + f.dy * u).coordinate
        guard CLLocationCoordinate2DIsValid(c), w.isFinite else { return }
        let d = w * f.perWidth / MKMapPointsPerMeterAtLatitude(c.latitude)
        f.v.setCamera(MKMapCamera(lookingAtCenter: c, fromDistance: min(Self.farthest, max(Self.closest, d)), pitch: 0, heading: 0), animated: false)
    }
    private func endFlight() {
        flyLink?.invalidate()
        flyLink = nil
        flown = nil
        flightNight = nil
        flyTouch?.isEnabled = false
        travelling = false
        let then = after
        after = []
        then.forEach { $0() }
    }
    /// a flight ends where it is (a touch, another move)
    private func land() {
        guard let f = flown else { return }
        endFlight()
        landed()
        if f.v === view { atRest(f.v) }
        MapLines.over(f.v)?.cover.down()
    }
    /// the flight's pictures go as soon as Apple's map is whole under them (`rendered`), and are never held for long
    private func uncover(_ v: MKMapView) {
        trip += 1
        let mine = trip
        covered = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak v] in
            guard let self, self.trip == mine, self.covered, let v else { return }
            self.covered = false
            MapLines.over(v)?.cover.down(landed: true)
        }
    }
    private var covered = false
    /// (told by us: a last step too small to move the camera tells nobody, and the map would count as moving still)
    private func atRest(_ v: MKMapView) { v.delegate?.mapView?(v, regionDidChangeAnimated: false) }
    private func landed() {
        // (the place left gives way to the new one in place)
        if let s = still, Motion.reduce { UIView.animate(withDuration: 0.2, animations: { s.alpha = 0 }) { _ in s.removeFromSuperview() } }
        else { still?.removeFromSuperview() }
        still = nil
        travelling = false
        way = .asking
    }

    /// a move asked of our map while Apple's is up (a search pick, the Stamped list, a card's place): our camera's
    /// middle and zoom, `size` the screen, framed on Apple's map instead
    func fly(centre: SIMD2<Double>, k: Double, size: CGSize) {
        guard let v = view, k.isFinite, k > 0 else { return }
        // (the part of the screen inside the map's margins: a whole screen given was fitted into them once more, and the
        // place came half as small again, 24 Dec)
        let r = AppleWorldView.rect(centre: centre, k: k, size: size, margins: v.layoutMargins)
        travel(v, to: r) { $0.setVisibleMapRect(r, animated: $1) }
    }
    static func region(from m: MapController) -> MKCoordinateRegion {
        let W = m.view.width, H = m.view.height
        let mid = EqualEarth.unproject(m.c)
        let top = EqualEarth.unproject(m.mapPoint(CGPoint(x: W / 2, y: 0)))
        let bottom = EqualEarth.unproject(m.mapPoint(CGPoint(x: W / 2, y: H)))
        let left = EqualEarth.unproject(m.mapPoint(CGPoint(x: 0, y: H / 2)))
        let right = EqualEarth.unproject(m.mapPoint(CGPoint(x: W, y: H / 2)))
        let lat = max(-80, min(80, mid.lat))
        let dLat = max(0.01, min(150, abs(top.lat - bottom.lat)))
        let dLon = max(0.01, min(359, abs(right.lon - left.lon)))
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: lat, longitude: mid.lon),
                                  span: MKCoordinateSpan(latitudeDelta: dLat, longitudeDelta: dLon))
    }
}

/// a pin on Apple's map
final class PinAnnotation: NSObject, MKAnnotation {
    let id: UUID
    @objc dynamic var coordinate: CLLocationCoordinate2D
    init(_ p: Pin) { id = p.id; coordinate = p.coordinate }
}

/// APPLE'S MAP IN PINS
struct PinsMapView: UIViewRepresentable {
    /// A LINE WITH NO COLOUR OF ITS OWN takes the map's ink: black by day, white on Apple's night map, where black lines
    /// and dashes all but vanished on the dark land and sea (11 Dec critic); a colour you picked stays as picked
    static func plainInk(_ v: MKMapView) -> UIColor {
        darkGround(v) ? UIColor(Palette.white) : UIColor(Palette.ink)
    }
    /// the ground is dark: a photo of the earth, or its own look taken into the night. (23 Dec: since the night became its
    /// light look darkened, the dark style alone was asked for and never there at night, so all of it went black again)
    static func darkGround(_ v: MKMapView) -> Bool {
        v.overrideUserInterfaceStyle == .dark || AppleWorldView.isNight(v)
    }
    static func routeInk(_ l: PinRouteLine, _ v: MKMapView) -> UIColor {
        if let id = l.routeID, let r = PinRoutes.shared.routes.first(where: { $0.id == id }), r.pick != nil { return r.ink }
        return plainInk(v)
    }
    /// a route's ink in Apple's own line by day: under the sheet that takes its map a step deeper, so given that much
    /// lighter, and it comes out the colour picked (24 Dec)
    static func underInk(_ l: PinRouteLine, _ v: MKMapView) -> UIColor {
        let c = routeInk(l, v)
        guard v.preferredConfiguration is MKStandardMapConfiguration else { return c }
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return c }
        return UIColor(red: min(1, r / PinsDeepen.white), green: min(1, g / PinsDeepen.white), blue: min(1, b / PinsDeepen.white), alpha: a)
    }
    /// day turned to night or back: the plain lines and pins drawn already take the new ink
    static func recolourPlain(_ v: MKMapView) {
        defer { MapLines.wake(v) }
        for a in v.annotations {
            if a is RouteLabel { (v.view(for: a) as? RouteLabelView)?.ink(on: v) }
            if let a = a as? PinAnnotation, let pv = v.view(for: a) as? PinAnnotationView {
                // (a fade, as Apple's map turns, not a pop a few frames after it; the old ink inside the pin, so it moves with
                // the map: a picture of the old pin stood where it had been on the screen, two pins for a moment as a flight
                // came down into the night, 24 Dec)
                pv.fadeInk()
                pv.show(PinStore.shared.pin(a.id))
            }
        }
        for o in v.overlays {
            if let l = o as? PinDrawingLine, let r = v.renderer(for: l) as? MKPolylineRenderer {
                let d = l.drawingID.flatMap { PinDrawings.shared.drawing($0) }
                if d?.pick == nil { r.strokeColor = plainInk(v); r.setNeedsDisplay() }
            } else if let s = o as? PinDrawingShape, let r = v.renderer(for: s) as? MKPolygonRenderer {
                let d = s.drawingID.flatMap { PinDrawings.shared.drawing($0) }
                if d?.pick == nil { let ink = plainInk(v); r.strokeColor = ink; r.fillColor = ink.withAlphaComponent(0.25); r.setNeedsDisplay() }
            } else if let l = o as? PinRouteLine, let r = v.renderer(for: l) as? MKPolylineRenderer {
                r.strokeColor = l.other ? plainInk(v).withAlphaComponent(0.5) : underInk(l, v); r.setNeedsDisplay()
            } else if let l = o as? MKPolyline, let r = v.renderer(for: l) as? JourneyRenderer { r.recolour() }
        }
    }

    /// every tap recognizer on Apple's map and the views inside it
    static func taps(in v: UIView) -> [UITapGestureRecognizer] {
        (v.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer } + v.subviews.flatMap { taps(in: $0) }
    }
    let map: MapController
    let water: Water
    var store = PinStore.shared

    func makeCoordinator() -> Coordinator { Coordinator(water: water, map: map) }

    func makeUIView(context: Context) -> MKMapView {
        let v = MKMapView()
        v.delegate = context.coordinator
        // Apple's map as Apple draws it (8.2), flat; the head and the zoom column are ours, so none of Apple's own
        v.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
        v.showsCompass = false
        v.showsScale = false
        v.showsUserLocation = false
        v.isPitchEnabled = false
        v.insetsLayoutMarginsFromSafeArea = false
        v.register(PinAnnotationView.self, forAnnotationViewWithReuseIdentifier: PinAnnotationView.id)
        let from = AppleHandover.take()
        if let from {
            AppleHandover.place(v, from)
            DispatchQueue.main.async { [weak v] in if let v, v.bounds.width > 0 { AppleHandover.place(v, from) } }
        } else if map.atRest { v.setVisibleMapRect(AppleWorldView.world(map), animated: false)
        } else { v.setRegion(PinsMapState.region(from: map), animated: false) }
        // (night as on the countries' map, set before the first picture: Pins came up in daylight over a map at night,
        // filmed 11 Dec)
        AppleWorldView.night(v)
        if let w = map.world {
            Pin.countryNames = Dictionary(w.places.map { ($0.id, $0.n) }, uniquingKeysWith: { a, _ in a })
            Pin.appleNames = Dictionary(w.places.map { p in
                (p.id, Set([Locale(identifier: "en_GB"), Locale(identifier: "en_US"), Locale.current].compactMap { $0.localizedString(forRegionCode: p.id.uppercased()) }))
            }, uniquingKeysWith: { a, _ in a })
        }
        PinStore.shared.nameCountries { [map] c in Coordinator.country(map, c) }
        // HOLD THE MAP ANYWHERE (8.4), the system's half second, and let go: a pin drops there. A finger that moves
        // (before the half second or after it) is a pan, not a drop: a hold that turned into a drag of the map left
        // a pin behind at every start, pins nobody meant
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.5
        hold.allowableMovement = 8
        hold.delegate = context.coordinator
        v.addGestureRecognizer(hold)
        // the finger's first contact: the app's map touch (search, settings, the book put away)
        let down = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.down(_:)))
        down.minimumPressDuration = 0
        down.cancelsTouchesInView = false
        down.delaysTouchesBegan = false
        down.delaysTouchesEnded = false
        down.delegate = context.coordinator
        v.addGestureRecognizer(down)
        // any tap on Apple's map takes What's here? away (the tap goes on)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        v.addGestureRecognizer(tap)
        // a double tap is Apple's zoom, never two single taps (its first tap must not fill a chip or pick a way)
        DispatchQueue.main.async {
            let doubles = Self.taps(in: v).filter { $0 !== tap && $0.numberOfTapsRequired == 2 }
            for d in doubles { tap.require(toFail: d) }
        }
        // DRAWING (Map/DrawTool.swift): while the tool is on, one finger draws (a drag a stroke, a tap a corner) and
        // Apple's own one-finger scroll is off; two fingers still zoom
        let drawPan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.drawPanned(_:)))
        drawPan.maximumNumberOfTouches = 1
        drawPan.delegate = context.coordinator
        v.addGestureRecognizer(drawPan)
        let drawTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.drawTapped(_:)))
        drawTap.delegate = context.coordinator
        v.addGestureRecognizer(drawTap)
        context.coordinator.drawGestures = [drawPan, drawTap]
        PinDrawings.shared.changed = { [weak v, weak c = context.coordinator] in
            guard let v, let c else { return }
            c.syncDrawings(v, PinDrawings.shared.all.filter { PinMaps.shared.draws(extra: $0.map, layer: $0.layer) })
        }
        // a pin moved by a drag is set down on the map (8.4)
        v.addInteraction(UIDropInteraction(delegate: context.coordinator))
        // a hold on a route's line or its capsule: the route's own menu (11.5)
        v.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        PinsMapState.shared.view = v
        PinsMapState.shared.water = water
        PinsMapState.shared.map = map
        // OUR MAP STAYS UNTIL APPLE'S FIRST VIEW IS DRAWN (12.5): Apple's map is there but unseen until its first
        // picture is whole, then it is there at once; never empty squares while its tiles come in. Three seconds at
        // most (offline, or very slow), then it shows as it is.
        v.alpha = 0
        // (the words over it turn white for a photo once it shows, never over ours meanwhile)
        if from == nil { map.appleSeen = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak v] in v?.alpha = 1; PinsMapState.shared.map?.appleSeen = true }
        // its town found for (the index is read once, in the background)
        TownIndex.shared.load()
        context.coordinator.sync(v, store.pins.filter { PinMaps.shared.draws(pin: $0.map, layer: $0.layer) })
        // the journey asked for before this map was made (history turned on as Pins opened), and the kept routes
        PinsMapState.shared.redrawHistory()
        PinsMapState.shared.redrawRoutes()
        DispatchQueue.main.async { PinsMapState.shared.limits() }
        return v
    }

    func updateUIView(_ v: MKMapView, context: Context) {
        if AppleWorldView.night(v) { Self.recolourPlain(v) }
        // Apple's look from Settings in Pins
        let look = MapSettingsStore.shared.value.pinsMap
        if context.coordinator.look != look {
            AppleHandover.look(v)
            context.coordinator.look = look
            switch look {
            case "apple-satellite": v.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
            case "apple-hybrid": v.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .flat)
            default: v.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
            }
            // (the deepening is for Apple's drawn map only, a photo of the earth keeps its own colours, and it is dark: its
            // words white, as the look changes)
            if AppleWorldView.night(v) { Self.recolourPlain(v) }
        }
        // (the map you picked: only what it holds; All pins: every pin)
        let maps = PinMaps.shared
        context.coordinator.sync(v, store.pins.filter { maps.draws(pin: $0.map, layer: $0.layer) })
        context.coordinator.select(v, store.selected)
        context.coordinator.syncDrawings(v, PinDrawings.shared.all.filter { maps.draws(extra: $0.map, layer: $0.layer) })
        if context.coordinator.mapShown != maps.shown || !context.coordinator.mapSeen {
            let first = !context.coordinator.mapSeen
            context.coordinator.mapShown = maps.shown; context.coordinator.mapSeen = true
            // (another map picked: its routes, and the camera on what it holds)
            if !first { DispatchQueue.main.async { PinsMapState.shared.redrawRoutes(); PinsMapState.shared.frameShownMap() } }
        }
        // (while drawing, a finger draws: Apple's one-finger scroll waits)
        let drawing = DrawTool.shared.on
        if !v.isScrollEnabled { v.isScrollEnabled = true }
        context.coordinator.panWithTwo(v, drawing)
        let L = water.layout
        // Apple's credit (Legal) on the map just above the water, at the sheet's inner left; at full nothing of the
        // map is seen
        let top = water.y(water.stop == .full ? .half : water.stop)
        // (its place, and full screen's: AppleWorldView.margins)
        AppleWorldView.setRoom(v, AppleWorldView.margins(water))
        context.coordinator.reveal(v, store.selected, top: top, L: L, stop: water.stop)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate, UIDropInteractionDelegate, UIContextMenuInteractionDelegate {
        /// Apple's look shown now (Settings in Pins)
        var look = ""
        /// the map of yours shown when last drawn (a change redraws its routes and frames it)
        var mapShown: UUID? = nil
        var mapSeen = false
        let water: Water
        let map: MapController
        init(water: Water, map: MapController) { self.water = water; self.map = map }

        func sync(_ v: MKMapView, _ pins: [Pin]) {
            let have = v.annotations.compactMap { $0 as? PinAnnotation }
            let ids = Set(pins.map(\.id))
            let gone = have.filter { !ids.contains($0.id) }
            if !gone.isEmpty { v.removeAnnotations(gone) }
            let shown = Set(have.map(\.id))
            let new = pins.filter { !shown.contains($0.id) }.map(PinAnnotation.init)
            if !new.isEmpty { v.addAnnotations(new) }
            // a pin made, moved, re-dated or gone while the journey is up: its line as the pins now are
            if PinsMapState.shared.historyNeedsRedraw(pins) { PinsMapState.shared.redrawHistory() }
            for a in have where ids.contains(a.id) {
                let p = PinStore.shared.pin(a.id)
                // a move undone: the pin back on its old spot
                if let p, a.coordinate.latitude != p.lat || a.coordinate.longitude != p.lon { a.coordinate = p.coordinate }
                (v.view(for: a) as? PinAnnotationView)?.show(p)
            }
        }

        /// THE CHOSEN PIN KEPT IN SIGHT: when the water rises over it (its sheet, the picker), Apple's map moves it to the
        /// middle of what is left between the head and the water (as Apple Maps does over its own card); once per stop
        private var revealed: (UUID?, Water.Stop)?
        func reveal(_ v: MKMapView, _ id: UUID?, top: CGFloat, L: Layout, stop: Water.Stop) {
            guard revealed?.0 != id || revealed?.1 != stop else { return }
            revealed = (id, stop)
            // (on its way to a place already: it ends in the middle of the room)
            guard let id, stop != .full, v.bounds.height > 0, !PinsMapState.shared.travelling, let p = PinStore.shared.pin(id) else { return }
            let at = v.convert(p.coordinate, toPointTo: v)
            guard at.y > top - 60 || at.y < L.headBottom + 30 || at.x < 0 || at.x > L.W else { return }
            // the new middle worked out from the pin itself (in Apple's map points, the scale kept), not from where the
            // pin is on screen, which is still moving while an earlier move plays
            let perPoint = v.visibleMapRect.size.height / Double(v.bounds.height)
            let pin = MKMapPoint(p.coordinate)
            let mid = MKMapPoint(x: pin.x, y: pin.y + (Double(v.bounds.midY) - Double((L.headBottom + top) / 2)) * perPoint)
            // (one panned far from is flown back to, as any far place: it slid there over Apple's empty grid, 24 Dec)
            let r = v.visibleMapRect
            PinsMapState.shared.travel(v, to: MKMapRect(x: mid.x - r.width / 2, y: mid.y - r.height / 2, width: r.width, height: r.height)) {
                $0.setCenter(mid.coordinate, animated: $1)
            }
        }

        func select(_ v: MKMapView, _ id: UUID?) {
            for a in v.selectedAnnotations where (a as? PinAnnotation)?.id != id { v.deselectAnnotation(a, animated: false) }
            for a in v.annotations.compactMap({ $0 as? PinAnnotation }) {
                (v.view(for: a) as? PinAnnotationView)?.setChosen(a.id == id)
            }
            arrange(v)
        }

        /// the camera is moving (a fling still gliding, a flight): a tap then only stops it
        private var moving = false
        /// THE MAP TOUCHED: the app's map.onTouch runs at the finger's first contact; if it closed something, this
        /// touch does nothing else
        private(set) var closedThisTouch = false
        @objc func down(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began else { return }
            let before = map.touchClosedAt
            map.onTouch?()
            closedThisTouch = map.touchClosedAt != before
        }
        @objc func tapped(_ g: UITapGestureRecognizer) {
            // A TAP OFF A NAME BEING TYPED puts the keys away and keeps the name, as Files and Notes do; nothing else
            // (a map or layer named in the list stayed in its field until Return, 18 Dec)
            // (only while a field is being typed in: endEditing says true with nothing typed, so every tap on the map
            // ended here, the Pin tool placed nothing, critic 19 Dec, seen on the sim)
            if Typing.now { g.view?.window?.endEditing(true); return }
            // a tap that takes What's here? away, or stops the map, does only that
            if WhatsHere.shared.isOpen { WhatsHere.shared.close(); return }
            if closedThisTouch { return }
            if moving { return }
            // the Pin tool waiting: the pin falls where the map was tapped (a tap on a pin or a route's label is that
            // pin's or label's own, never a new pin on top of it)
            if PinsDockState.shared.chosen == 0, let v = g.view as? MKMapView {
                var hit = v.hitTest(g.location(in: v), with: nil)
                while let h = hit, !(h is MKMapView) { if h is PinAnnotationView || h is RouteLabelView { return }; hit = h.superview }
                PinsDockState.shared.place(at: g.location(in: v), in: v)
                return
            }
            // a tap on the map off every pin lets the chosen pin go, however it was chosen
            if !PinRoutes.shared.open, PinStore.shared.selected != nil, let v = g.view as? MKMapView {
                var hit = v.hitTest(g.location(in: v), with: nil)
                var onPin = false
                while let h = hit, !(h is MKMapView) { if h is PinAnnotationView || h is RouteLabelView { onPin = true; break }; hit = h.superview }
                if !onPin { PinStore.shared.selected = nil; return }
            }
            // a tap on one of Apple's other ways makes it the route (8.6): only off the pins, and only when that way is
            // nearer the finger (within 12 pt) than the route itself, so a tap on a shared road or an end changes nothing
            guard PinRoutes.shared.open, let v = g.view as? MKMapView else { return }
            let p = g.location(in: v)
            var hit = v.hitTest(p, with: nil)
            while let h = hit, !(h is MKMapView) { if h is PinAnnotationView || h is RouteLabelView { return }; hit = h.superview }
            var best: (PinRouteLine, CGFloat)?
            var chosen = CGFloat.infinity
            for case let l as PinRouteLine in v.overlays where l.other || l.routeID == PinRoutes.shared.currentID {
                let d = Self.near(p, l, in: v)
                if l.other { if d < 12, best == nil || d < best!.1 { best = (l, d) } } else { chosen = min(chosen, d) }
            }
            if let (l, d) = best, d < chosen { PinRoutes.shared.choose(other: l); return }
            // a chip waiting: a tap on land fills it with that spot (8.6); at sea there is nothing to route to
            if PinRoutes.shared.waiting != nil {
                let c = v.convert(p, toCoordinateFrom: v)
                // (said, not a buzz alone: a route's end tapped on the sea read as a dead map, 19 Dec)
                if let land = Self.country(map, c) { _ = PinRoutes.shared.landTapped(c, country: land.name) } else { Water.refuse("Pick a spot on land") }
            }
        }
        /// a point's distance to a line on the map, in points (worked in Apple's map points, a line whose box is farther
        /// than `within` skipped at once, so a hold or a tap never converts every point of every route)
        static func near(_ p: CGPoint, _ l: MKPolyline, in v: MKMapView, within: CGFloat = 40) -> CGFloat {
            guard v.bounds.width > 0 else { return .infinity }
            let per = v.visibleMapRect.size.width / Double(v.bounds.width)
            let m0 = MKMapPoint(v.convert(p, toCoordinateFrom: v))
            let reach = Double(within) * per
            // (a line across the date line runs on past the world's east edge: the tap is tried there too)
            let box = l.boundingMapRect.insetBy(dx: -reach, dy: -reach)
            let ms = [m0, MKMapPoint(x: m0.x + MKMapSize.world.width, y: m0.y)].filter { box.contains($0) }
            guard !ms.isEmpty else { return .infinity }
            let pts = l.points()
            var d = Double.infinity
            for m in ms {
                let q = CGPoint(x: m.x, y: m.y)
                for i in 0 ..< max(0, l.pointCount - 1) {
                    let a = CGPoint(x: pts[i].x, y: pts[i].y), b = CGPoint(x: pts[i + 1].x, y: pts[i + 1].y)
                    d = min(d, Double(distance(q, a, b)))
                }
            }
            return CGFloat(d / per)
        }
        /// the kept route under a point: its capsule, else its line within 12 pt (the nearest); never under a pin
        func route(at p: CGPoint, in v: MKMapView) -> PinRouteLine? {
            var hit = v.hitTest(p, with: nil)
            while let h = hit, !(h is MKMapView) {
                if h is PinAnnotationView { return nil }
                if let lv = h as? RouteLabelView, let id = lv.routeID {
                    return v.overlays.lazy.compactMap { $0 as? PinRouteLine }.first { $0.routeID == id }
                }
                hit = h.superview
            }
            var best: (PinRouteLine, CGFloat)?
            for case let l as PinRouteLine in v.overlays where !l.other && l.routeID != nil {
                let d = Self.near(p, l, in: v)
                if d < 12, best == nil || d < best!.1 { best = (l, d) }
            }
            return best?.0
        }
        // THE ROUTE'S HOLD MENU (11.5): what lifts is its distance and time capsule, where the finger is
        private var routeHeld: (id: UUID, at: CGPoint)?
        /// the capsule stepped out while its lifted copy is up (put back exactly, even if MapKit has moved it on)
        private weak var routeHeldView: RouteLabelView?
        /// the drawing under a point: within 12 pt of its line (the nearest), or inside a shape; never under a pin or a route
        func drawing(at p: CGPoint, in v: MKMapView) -> PinDrawing? {
            var hit = v.hitTest(p, with: nil)
            while let h = hit, !(h is MKMapView) { if h is PinAnnotationView || h is RouteLabelView { return nil }; hit = h.superview }
            var best: (PinDrawing, CGFloat)?
            // (only the drawings drawn: one in another map or a hidden layer took the hold, its Delete removing what
            // could not be seen, critic 17 Dec)
            for d in PinDrawings.shared.all.reversed() where PinMaps.shared.draws(extra: d.map, layer: d.layer) {
                // (as it is drawn: across the date line the short way)
                var s: [CGPoint] = []
                for c in d.points { s.append(DateLine.near(v.convert(CLLocationCoordinate2D(latitude: c[0], longitude: c[1]), toPointTo: v), to: s.last, in: v)) }
                guard s.count > 1 else { continue }
                var e = CGFloat.infinity
                for k in 1 ..< s.count { e = min(e, Self.distance(p, s[k - 1], s[k])) }
                if d.isShape {
                    e = min(e, Self.distance(p, s[s.count - 1], s[0]))
                    let path = CGMutablePath(); path.addLines(between: s); path.closeSubpath()
                    if path.contains(p) { e = 0 }
                }
                if e < 12, best == nil || e < best!.1 { best = (d, e) }
            }
            return best?.0
        }
        /// a drawing held: what lifts is a capsule with its name and length (or area), where the finger is
        private var drawingHeld: (id: UUID, at: CGPoint)?
        func contextMenuInteraction(_ i: UIContextMenuInteraction, configurationForMenuAtLocation l: CGPoint) -> UIContextMenuConfiguration? {
            guard !DrawTool.shared.on, let v = i.view as? MKMapView else { return nil }
            drawingHeld = nil
            if route(at: l, in: v) == nil, let d = drawing(at: l, in: v) {
                routeHeld = nil
                drawingHeld = (d.id, l)
                guard let water = PinsMapState.shared.water else { return nil }
                return UIContextMenuConfiguration(identifier: d.id.uuidString as NSString, previewProvider: nil) { _ in
                    MainActor.assumeIsolated { PinDrawings.shared.menu(d.id, on: v, water: water) }
                }
            }
            guard let line = route(at: l, in: v), let id = line.routeID else { return nil }
            // on the capsule: it lifts from its own place
            // (a capsule not seen: at the finger)
            let label = PinsMapState.shared.labelView(id).flatMap { $0.isHidden ? nil : $0 }
            routeHeld = (id, label.map { v.convert($0.center, from: $0.superview) } ?? l)
            return UIContextMenuConfiguration(identifier: id.uuidString as NSString, previewProvider: nil) { _ in
                MainActor.assumeIsolated { PinRoutes.shared.menu(id) }
            }
        }
        func contextMenuInteraction(_ i: UIContextMenuInteraction, configuration c: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier _: any NSCopying) -> UITargetedPreview? {
            preview(i)
        }
        func contextMenuInteraction(_ i: UIContextMenuInteraction, configuration c: UIContextMenuConfiguration,
                                    dismissalPreviewForItemWithIdentifier _: any NSCopying) -> UITargetedPreview? {
            preview(i)
        }
        private func preview(_ i: UIContextMenuInteraction) -> UITargetedPreview? {
            if let v = i.view, let h = drawingHeld, let d = PinDrawings.shared.drawing(h.id) {
                let lv = RouteLabelView(annotation: nil, reuseIdentifier: nil)
                lv.show(d.name.isEmpty ? d.measure : "\(d.name) · \(d.measure)")
                let p = UIPreviewParameters()
                p.backgroundColor = .clear
                p.visiblePath = UIBezierPath(roundedRect: lv.bounds, cornerRadius: 14)
                return UITargetedPreview(view: lv, parameters: p, target: UIPreviewTarget(container: v, center: h.at))
            }
            guard let v = i.view, let h = routeHeld, let r = PinRoutes.shared.routes.first(where: { $0.id == h.id }) else { return nil }
            let lv = RouteLabelView(annotation: nil, reuseIdentifier: nil)
            lv.show(r.words)
            let p = UIPreviewParameters()
            p.backgroundColor = .clear
            p.visiblePath = UIBezierPath(roundedRect: lv.bounds, cornerRadius: 14)
            return UITargetedPreview(view: lv, parameters: p, target: UIPreviewTarget(container: v, center: h.at))
        }
        // the capsule on the map steps out while its lifted copy is up (never two of it)
        func contextMenuInteraction(_ i: UIContextMenuInteraction, willDisplayMenuFor c: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
            if let id = routeHeld?.id, let lv = PinsMapState.shared.labelView(id), !lv.isHidden { lv.alpha = 0; routeHeldView = lv }
        }
        func contextMenuInteraction(_ i: UIContextMenuInteraction, willEndFor c: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
            let lv = routeHeldView
            routeHeldView = nil
            let back: () -> Void = { if let lv { lv.alpha = 1 } }
            if let animator { animator.addCompletion(back) } else { back() }
        }

        /// a point's distance to a segment
        static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy
            let t = l2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2)) : 0
            return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
        }
        func mapView(_ v: MKMapView, regionWillChangeAnimated animated: Bool) { if PinsMapState.shared.asking { return }; WhatsHere.shared.close(); moving = true; AppleHandover.moved(v); MapLines.wake(v); PinsMapState.shared.moveBegins(v, animated: animated) }
        func mapView(_ v: MKMapView, regionDidChangeAnimated animated: Bool) {
            if PinsMapState.shared.asking { return }
            // (a frame of a flight is not a rest)
            if !PinsMapState.shared.flying { moving = false; MapCover.rests(v) }
            PinsMapState.shared.limits(); PinsMapState.shared.moveEnds(v)
            if AppleWorldView.night(v) { PinsMapView.recolourPlain(v) }
        }
        /// the stacks and names follow the camera as it moves (a pinch in spreads a stack, 8.3)
        func mapViewDidChangeVisibleRegion(_ v: MKMapView) {
            if PinsMapState.shared.asking { return }
            arrange(v); PinsMapState.shared.updateCaps(); MapLines.wake(v)
        }

        /// which pins step back behind another and which have room for their name: the chosen pin first, then the
        /// newest; a pin within 18 by 24 pt of one already placed is behind it, and neither shows a name
        func arrange(_ v: MKMapView) {
            let sel = PinStore.shared.selected
            var items: [(Pin, PinAnnotationView, CGPoint)] = []
            for a in v.annotations.compactMap({ $0 as? PinAnnotation }) {
                guard let p = PinStore.shared.pin(a.id), let pv = v.view(for: a) as? PinAnnotationView else { continue }
                items.append((p, pv, v.convert(a.coordinate, toPointTo: v)))
            }
            items.sort { x, y in x.0.id == sel ? true : y.0.id == sel ? false : x.0.made > y.0.made }
            // ONE SIZE AT EVERY ZOOM, as Apple Maps' markers: a smaller marker that never changes; pins that meet
            // stack, the newest in front, the rest behind it, so a zoomed-out world is a few markers, not a field
            let scale: CGFloat = 0.75
            for (_, pv, _) in items { pv.setZoom(dot: false, scale: scale) }
            var fronts: [(CGPoint, Int)] = []
            var behindOf: [Int?] = []
            // (the pins in front kept in a grid of cells their own size, so each pin looks only at its neighbours: every
            // pin against every other on each camera frame would slow panning as tracked pins pile up; the earliest
            // front in reach wins, as before)
            let cw = 18 * scale, ch = 24 * scale
            var grid: [SIMD2<Int>: [Int]] = [:]
            for (_, _, pt) in items {
                let cx = Int((pt.x / cw).rounded(.down)), cy = Int((pt.y / ch).rounded(.down))
                var best: Int?
                for dx in -1 ... 1 {
                    for dy in -1 ... 1 {
                        for f in grid[SIMD2(cx + dx, cy + dy)] ?? []
                            where abs(fronts[f].0.x - pt.x) < cw && abs(fronts[f].0.y - pt.y) < ch && (best == nil || f < best!) { best = f }
                    }
                }
                if let f = best { behindOf.append(f); fronts[f].1 += 1 } else {
                    behindOf.append(nil)
                    grid[SIMD2(cx, cy), default: []].append(fronts.count)
                    fronts.append((pt, 0))
                }
            }
            var taken: [CGRect] = items.map { CGRect(x: $0.2.x - 12, y: $0.2.y - 30, width: 24, height: 30) }
            var frontIndex = 0
            for (k, (p, pv, pt)) in items.enumerated() {
                let back = behindOf[k] != nil
                var name: String?
                if !back {
                    let stacked = fronts[frontIndex].1 > 0
                    frontIndex += 1
                    if !stacked {
                        let t = p.name
                        let s = PinAnnotationView.nameSize(t)
                        let r = CGRect(x: pt.x - s.width / 2, y: pt.y + 2, width: s.width, height: s.height)
                        if !t.isEmpty, !taken.contains(where: { $0.intersects(r.insetBy(dx: -4, dy: -2)) }) { name = t; taken.append(r) }
                    }
                }
                pv.arrange(behind: back && p.id != sel, name: name)
            }
            // THE ROUTES' CAPSULES (8.3) stay where they were put, at their line's halfway point: re-seating them
            // along the part of the line in sight on every zoom made them hop. One that would cover a pin is hidden
            // by MapKit itself (its priority is under the pins'), never moved.
        }

        /// where a hold began, until the finger moves away or lifts
        private var heldAt: CGPoint?
        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard let v = g.view as? MKMapView else { return }
            let p = g.location(in: v)
            switch g.state {
            case .began:
                heldAt = nil
                WhatsHere.shared.close()
                if closedThisTouch { return }
                // on a pin: its own menu, not a new pin; on a route: the route's menu (the lock keeps menus: it only
                // refuses a new pin)
                if v.hitTest(p, with: nil) is PinAnnotationView || route(at: p, in: v) != nil { return }
                // the lock stops dropping, never looking (as on every map)
                // (why in words: a hold on the locked map was a buzz alone, restudy 17 Dec item 9)
                if map.locked { water.refuse("Map locked"); return }
                // (the tick says the hold has taken; the pin falls when the finger lifts)
                Feel.tick()
                heldAt = p
            case .changed:
                if let a = heldAt, hypot(p.x - a.x, p.y - a.y) > 10 { heldAt = nil }
            case .ended:
                if let a = heldAt { heldAt = nil; drop(at: a, in: v) }
            default:
                heldAt = nil
            }
        }
        private func drop(at p: CGPoint, in v: MKMapView) {
            let c = v.convert(p, toCoordinateFrom: v)
            // (a new pin is chosen: the Route row goes first, its sheet hidden behind it otherwise)
            if PinRoutes.shared.open { PinRoutes.shared.close() }
            PinStore.shared.drop(at: c, country: Self.country(map, c))
            if water.stop != .quarter { water.go(.quarter) }
        }
        /// the country our own map has under a spot
        static func country(_ map: MapController, _ c: CLLocationCoordinate2D) -> (id: String, name: String)? {
            guard let w = map.world, let i = w.place(at: EqualEarth.project(lon: c.longitude, lat: c.latitude)) else { return nil }
            return (w.places[i].id, w.places[i].n)
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
        /// the draw tool's own pan and tap only while it is on; the pin's hold never while it is
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            if drawGestures.contains(where: { $0 === g }) { return DrawTool.shared.on }
            if g is UILongPressGestureRecognizer, (g as? UILongPressGestureRecognizer)?.minimumPressDuration ?? 0 > 0 { return !DrawTool.shared.on }
            return true
        }
        var drawGestures: [UIGestureRecognizer] = []
        /// where the finger that draws came down
        private var drawDown: CGPoint?
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if g is UIPanGestureRecognizer, drawGestures.contains(where: { $0 === g }) { drawDown = touch.location(in: g.view) }
            return true
        }
        private var twoFingerPan: Bool?
        /// Apple's own map pans with one finger, or (while drawing) only with two
        func panWithTwo(_ v: MKMapView, _ on: Bool) {
            guard twoFingerPan != on else { return }
            twoFingerPan = on
            func walk(_ u: UIView) {
                for g in u.gestureRecognizers ?? [] where !drawGestures.contains(where: { $0 === g }) {
                    if let p = g as? UIPanGestureRecognizer, !(p is UIScreenEdgePanGestureRecognizer) { p.minimumNumberOfTouches = on ? 2 : 1 }
                }
                for s in u.subviews { walk(s) }
            }
            walk(v)
        }
        @objc func drawPanned(_ g: UIPanGestureRecognizer) {
            let p = g.location(in: g.view)
            switch g.state {
            // (the pan is recognised some points after the finger came down: the stroke starts where it came down,
            // never where the pan was recognised, or every line lost its first few points)
            case .began:
                // (from the touch itself: what the pan says it has moved leaves out the way it had not begun yet, 24 Dec)
                DrawTool.shared.touchBegan(drawDown ?? p); DrawTool.shared.touchMoved(p)
            case .changed: DrawTool.shared.touchMoved(p)
            case .ended: DrawTool.shared.touchEnded(p)
            default: DrawTool.shared.touchCancelled()
            }
        }
        @objc func drawTapped(_ g: UITapGestureRecognizer) {
            let p = g.location(in: g.view)
            DrawTool.shared.touchBegan(p); DrawTool.shared.touchEnded(p)
        }
        /// the drawings shown on Apple's map: drawn by our own layer over it (MapLines), never by Apple's map, whose
        /// overlays are pictures that stretch while a pinch goes on and are drawn again after (a dashed line swelled and
        /// shrank at every zoom); ours are worked out from latitude and longitude at every frame, one size
        func syncDrawings(_ v: MKMapView, _ every: [PinDrawing]) {
            // (none while history is on: the journey alone)
            let all = PinsMapState.shared.historyOn ? [] : every
            // (drawings put on Apple's map by an older build: taken off)
            let old = v.overlays.filter { $0 is PinDrawingLine || $0 is PinDrawingShape }
            if !old.isEmpty { v.removeOverlays(old) }
            DrawingsShown.shared.view = v
            if DrawingsShown.shared.list != all { DrawingsShown.shared.list = all }
        }

        // A PIN SET DOWN (8.4, A8.5): only our own pins are taken; its tip lands where the finger lets go, the
        // drag's own picture settling onto the pin in its new place, a notch as it lands
        func dropInteraction(_ i: UIDropInteraction, canHandle s: UIDropSession) -> Bool {
            s.localDragSession?.items.first?.localObject is UUID
        }
        func dropInteraction(_ i: UIDropInteraction, sessionDidUpdate s: UIDropSession) -> UIDropProposal {
            UIDropProposal(operation: s.localDragSession == nil ? .cancel : .move)
        }
        func dropInteraction(_ i: UIDropInteraction, performDrop s: UIDropSession) {
            guard let v = i.view as? MKMapView, let id = s.localDragSession?.items.first?.localObject as? UUID,
                  let held = PinsMapState.shared.held[id] else { return }
            let f = s.location(in: v)
            let spot = CGPoint(x: f.x + held.spot.x, y: f.y + held.spot.y)
            PinsMapState.shared.landing[id] = spot
            let c = v.convert(spot, toCoordinateFrom: v)
            // the pin on the map moves at once, under the picture that lands on it
            if let a = v.annotations.lazy.compactMap({ $0 as? PinAnnotation }).first(where: { $0.id == id }) { a.coordinate = c }
            PinStore.shared.move(id, to: c, country: Self.country(map, c))
        }
        func dropInteraction(_ i: UIDropInteraction, previewForDropping item: UIDragItem, withDefault d: UITargetedDragPreview) -> UITargetedDragPreview? {
            guard let v = i.view, let id = item.localObject as? UUID, let spot = PinsMapState.shared.landing[id],
                  let held = PinsMapState.shared.held[id] else { return nil }
            return d.retargetedPreview(with: UIDragPreviewTarget(container: v, center: CGPoint(x: spot.x + held.middle.x, y: spot.y + held.middle.y),
                                                                 transform: held.transform))
        }
        func dropInteraction(_ i: UIDropInteraction, item: UIDragItem, willAnimateDropWith a: UIDragAnimating) {
            a.addCompletion { _ in Feel.notch() }
        }
        func dropInteraction(_ i: UIDropInteraction, concludeDrop s: UIDropSession) {
            if let id = s.localDragSession?.items.first?.localObject as? UUID { PinsMapState.shared.landing[id] = nil }
        }

        func mapViewDidFinishRenderingMap(_ v: MKMapView, fullyRendered: Bool) {
            if fullyRendered { MapCover.ready(v); AppleHandover.drawn(v) }
            if fullyRendered, v.alpha < 1 { v.alpha = 1; PinsMapState.shared.map?.appleSeen = true; AppleHandover.done() }
            PinsMapState.shared.rendered(v, whole: fullyRendered)
            if fullyRendered { MapLines.ask(v) }
        }

        /// the journey's line (history on): black at its start to blue at its end
        func mapView(_ v: MKMapView, rendererFor o: MKOverlay) -> MKOverlayRenderer {
            if o === PinsDeepen.night {
                let r = MKPolygonRenderer(polygon: PinsDeepen.night)
                r.fillColor = UIColor(white: 0.5, alpha: 0.45)
                r.blendMode = .saturation
                return r
            }
            if o === PinsDeepen.nightDim {
                let r = MKPolygonRenderer(polygon: PinsDeepen.nightDim)
                r.fillColor = UIColor(white: AppleWorldView.nightLight(photo: v.overrideUserInterfaceStyle == .dark), alpha: 1)
                r.blendMode = .multiply
                return r
            }
            if o === PinsDeepen.world {
                let r = MKPolygonRenderer(polygon: PinsDeepen.world)
                r.fillColor = UIColor(white: PinsDeepen.white, alpha: 1)
                r.blendMode = .multiply
                return r
            }
            // A DRAWING: its colour (black unless given one), 2 pt as a route; a shape filled with it at 25%
            if let l = o as? PinDrawingLine {
                let r = MKPolylineRenderer(polyline: l)
                let d = l.drawingID.flatMap { PinDrawings.shared.drawing($0) }
                r.strokeColor = d?.pick != nil ? d!.ink : PinsMapView.plainInk(v)
                r.lineWidth = d?.width ?? 2; r.lineCap = .round; r.lineJoin = .round
                if d?.dash == true { r.lineDashPattern = [NSNumber(value: (d?.width ?? 2) * 2.5), NSNumber(value: (d?.width ?? 2) * 2)] }
                return r
            }
            if let s = o as? PinDrawingShape {
                let r = MKPolygonRenderer(polygon: s)
                let d = s.drawingID.flatMap { PinDrawings.shared.drawing($0) }
                let ink = d?.pick != nil ? d!.ink : PinsMapView.plainInk(v)
                r.strokeColor = ink; r.fillColor = ink.withAlphaComponent(0.25)
                r.lineWidth = d?.width ?? 2; r.lineJoin = .round
                if d?.dash == true { r.lineDashPattern = [NSNumber(value: (d?.width ?? 2) * 2.5), NSNumber(value: (d?.width ?? 2) * 2)] }
                return r
            }
            // a route: 2 pt black, round ends and joins, no casing; another way 1.5 pt black 50% (8.3; no thick lines)
            if let l = o as? PinRouteLine {
                let r = MKPolylineRenderer(polyline: l)
                // a kept route in its own colour (black unless you gave it one); another way always black 50%
                let ink = PinsMapView.underInk(l, v)
                r.strokeColor = l.other ? PinsMapView.plainInk(v).withAlphaComponent(0.5) : ink
                r.lineWidth = l.other ? 1.5 : 2
                r.lineCap = .round
                r.lineJoin = .round
                // A ROUTE JUST MADE travels from its start to its end, once: in our own layer (`grown`)
                if let id = l.routeID, let g = PinsMapState.shared.grown(id), g < 1 || PinsMapState.shared.turned(id) != nil { r.alpha = 0 }
                return r
            }
            guard let p = o as? MKPolyline else { return MKOverlayRenderer(overlay: o) }
            let r = JourneyRenderer(p)
            r.map = v
            return r
        }

        func mapView(_ v: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? {
            if let a = a as? MapAnchor { return MapAnchorView(a, v) }
            if let e = a as? RouteEnd {
                let view = RouteEndView(annotation: e, reuseIdentifier: nil)
                view.appear()
                return view
            }
            if let l = a as? RouteLabel {
                let view = (v.dequeueReusableAnnotationView(withIdentifier: RouteLabelView.id) as? RouteLabelView)
                    ?? RouteLabelView(annotation: l, reuseIdentifier: RouteLabelView.id)
                view.annotation = l
                view.routeID = l.id
                view.show(l.words)
                view.ink(on: v)
                // each its own priority, the newest route's highest (MapKit left two of the same priority both showing,
                // one over the other): of two that meet, the older one steps out
                let order = PinRoutes.shared.routes.firstIndex { $0.id == l.id } ?? 0
                view.displayPriority = MKFeatureDisplayPriority(rawValue: 700 + Float(min(order, 49)))
                return view
            }
            guard let a = a as? PinAnnotation else { return nil }
            let view = v.dequeueReusableAnnotationView(withIdentifier: PinAnnotationView.id, for: a) as! PinAnnotationView
            view.show(PinStore.shared.pin(a.id))
            view.setChosen(PinStore.shared.selected == a.id, animated: false)
            return view
        }
        /// A8.2: a pin just dropped falls onto its spot from 57 pt above, at its own size, on the settle, no
        /// overshoot; a notch as it lands
        func mapView(_ v: MKMapView, didAdd views: [MKAnnotationView]) {
            arrange(v)
            for view in views {
                guard let a = view.annotation as? PinAnnotation, a.id == PinStore.shared.dropping, let pv = view as? PinAnnotationView else { continue }
                PinStore.shared.dropping = nil
                pv.fall()
            }
        }
        func mapView(_ v: MKMapView, didSelect a: MKAnnotation) {
            if a is RouteLabel { v.deselectAnnotation(a, animated: false); return }
            guard let a = a as? PinAnnotation else { return }
            // the touch that closed search, settings or the book does only that (one press, one job)
            if closedThisTouch { v.deselectAnnotation(a, animated: false); return }
            // the Route row waiting for an end: the pin fills it, nothing else happens
            if PinRoutes.shared.pinTapped(a.id) { v.deselectAnnotation(a, animated: false); return }
            // no end waiting: the row goes and the pin is chosen (its sheet had stood hidden behind the row)
            if PinRoutes.shared.open { PinRoutes.shared.close() }
            Feel.tap()
            PinStore.shared.selected = a.id
            if water.stop != .quarter { water.go(.quarter) }
        }
        func mapView(_ v: MKMapView, didDeselect a: MKAnnotation) {
            guard let a = a as? PinAnnotation, PinStore.shared.selected == a.id else { return }
            PinStore.shared.selected = nil
        }
    }
}

/// a pin's view on Apple's map: our pin (PinLook), its tip on the spot; chosen, 1.2x about its tip and 4 pt up (A8.4)
final class PinAnnotationView: MKAnnotationView, UIContextMenuInteractionDelegate, UIDragInteractionDelegate {
    static let id = "pin"
    private static var images: [String: UIImage] = [:]
    private static var dots: [String: UIImage] = [:]
    private var chosen = false
    /// zoomed far out: a small dot on the spot in the pin's colour, not the marker
    private var dot = false
    /// the marker's size for the zoom (1 close in, smaller far out)
    private var zoomScale: CGFloat = 1
    private var marker: UIImage?
    private var dotImage: UIImage?

    /// touched over 44 pt round the pin's head
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let head = CGPoint(x: bounds.midX, y: bounds.minY + min(bounds.height, 30) * 0.4)
        // (44 pt on the screen whatever the marker's drawn size: the view's own points are scaled with it)
        let r = 22 / max(0.3, zoomScale)
        return abs(point.x - head.x) <= r && abs(point.y - head.y) <= r
    }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        // Apple's own selection would grow it again: ours is the one change (setChosen)
        collisionMode = .rectangle
        addInteraction(UIContextMenuInteraction(delegate: self))
        // MOVE A PIN (8.4): held, its menu opens with it lifted; moving the finger before letting go closes the menu
        // and the pin follows the finger (iOS's context menu with a drag, as Home Screen icons do)
        drag = UIDragInteraction(delegate: self)
        drag.isEnabled = true
        addInteraction(drag)
    }
    private var drag: UIDragInteraction!

    func dragInteraction(_ i: UIDragInteraction, itemsForBeginning s: UIDragSession) -> [UIDragItem] {
        // (the lock turns the drag off as the press starts: contextMenuInteraction)
        guard let a = annotation as? PinAnnotation, let v = PinsMapState.shared.view, let sv = superview else { return [] }
        let spot = v.convert(a.coordinate, toPointTo: v)
        let f = s.location(in: v)
        let mid = sv.convert(center, to: v)
        PinsMapState.shared.held[a.id] = (CGPoint(x: spot.x - f.x, y: spot.y - f.y), CGPoint(x: mid.x - spot.x, y: mid.y - spot.y), transform)
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = a.id
        return [item]
    }
    /// the pin alone, no plate and no shadow under it (8.3: no outline, no shadow)
    func dragInteraction(_ i: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        let p = UIDragPreviewParameters()
        p.backgroundColor = .clear
        p.shadowPath = UIBezierPath()
        return UITargetedDragPreview(view: self, parameters: p)
    }
    /// let go anywhere but the map: the picture goes back onto the pin where it was (nil, the system's own, when the
    /// pin has left the screen's views)
    func dragInteraction(_ i: UIDragInteraction, previewForCancelling item: UIDragItem, withDefault d: UITargetedDragPreview) -> UITargetedDragPreview? {
        guard window != nil, let sv = superview, (annotation as? PinAnnotation)?.id == item.localObject as? UUID else { return nil }
        return d.retargetedPreview(with: UIDragPreviewTarget(container: sv, center: center, transform: transform))
    }
    func dragInteraction(_ i: UIDragInteraction, item: UIDragItem, willAnimateCancelWith a: UIDragAnimating) {
        a.addCompletion { [weak self] _ in self?.alpha = 1 }
    }
    // the one under the finger is the pin: its place on the map stays empty until it lands
    func dragInteraction(_ i: UIDragInteraction, sessionWillBegin s: UIDragSession) {
        Feel.tick()
        alpha = 0
    }
    func dragInteraction(_ i: UIDragInteraction, session s: UIDragSession, didEndWith o: UIDropOperation) {
        alpha = 1
        if let id = s.items.first?.localObject as? UUID { PinsMapState.shared.held[id] = nil }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func prepareForReuse() {
        super.prepareForReuse()
        alpha = 1
        arrange(behind: false, name: nil)
    }

    @MainActor func show(_ p: Pin?) {
        // (a pin with no colour of its own in the map's ink: white on Apple's night map, as the plain lines)
        let night = PinsMapState.shared.view.map(PinsMapView.darkGround) ?? false
        let c = p?.colour.map { SIMD3($0[0], $0[1], $0[2]) } ?? (night ? PinLight.v3(Palette.whiteV) : PinColours.standard)
        let key = "\(c.x),\(c.y),\(c.z)"
        if Self.images[key] == nil {
            let r = ImageRenderer(content: PinMarker(colour: c, p3: p?.colour != nil))
            r.scale = 3
            Self.images[key] = r.uiImage
        }
        if Self.dots[key] == nil {
            let p3 = p?.colour != nil
            let r = ImageRenderer(content: Circle()
                .fill(LinearGradient(colors: [PinLight.top(c, p3: p3), PinLight.bottom(c, p3: p3)], startPoint: .top, endPoint: .bottom))
                .frame(width: 10, height: 10))
            r.scale = 3
            Self.dots[key] = r.uiImage
        }
        marker = Self.images[key]
        dotImage = Self.dots[key]
        placeImage()
        accessibilityLabel = p.map { "\($0.title), pin" }
        // (it opens on a tap: VoiceOver says so)
        accessibilityTraits = p == nil ? .none : .button
    }

    /// the marker as it is laid over itself, going in a fifth of a second: what it is drawn as next comes out under it
    func fadeInk() {
        guard !Motion.reduce, let was = image else { return }
        let old = UIImageView(image: was)
        old.frame = CGRect(origin: .zero, size: was.size)
        insertSubview(old, at: 0)
        UIView.animate(withDuration: 0.2, animations: { old.alpha = 0 }) { _ in old.removeFromSuperview() }
    }

    /// the marker with its bottom middle on the spot, or the dot with its middle on it
    private func placeImage() {
        image = dot ? dotImage : marker
        centerOffset = dot ? .zero : CGPoint(x: 0, y: -(image?.size.height ?? 30) / 2)
    }

    func setZoom(dot d: Bool, scale: CGFloat) {
        guard d != dot || abs(scale - zoomScale) > 0.01 else { return }
        let swap = d != dot
        dot = d
        zoomScale = scale
        if swap { placeImage() }
        look(animated: false)
    }

    func setChosen(_ on: Bool, animated: Bool = true) {
        guard on != chosen else { return }
        chosen = on
        look(animated: animated)
    }
    /// chosen: 1.2x about its tip and 4 pt up (A8.4); behind a stack: 0.8x and 4 pt down (8.3); else as drawn
    private func look(animated: Bool) {
        let h = bounds.height
        if dot { transform = .identity; return }
        // (a pin behind another keeps its size and place: stepping back 0.8x and 4 pt down jumped every time two pins
        // met or parted while zooming; the newest simply draws on top)
        let s: CGFloat = (chosen ? 1.2 : 1) * zoomScale
        let lift: CGFloat = chosen ? 4 : 0
        let t = CGAffineTransform(translationX: 0, y: h / 2 * (1 - s) - lift).scaledBy(x: s, y: s)
        if animated {
            UIView.animate(withDuration: Motion.reduce ? 0.2 : 0.26, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0) { self.transform = t }
        } else { transform = t }
    }

    // MANY PINS CLOSE TOGETHER (8.3): the ones behind step back; NAMES under the point (8.3), only where they don't
    // collide and never on a stack. No number bubbles.
    private var behind = false
    private lazy var nameLabel: UILabel = {
        let l = UILabel()
        // (the map's own names' type: 12 pt medium, as a thing's name on our map)
        l.font = .systemFont(ofSize: 12, weight: .medium)
        l.textColor = TownNamesView.ink
        l.isHidden = true
        TownNamesView.glow(l)
        addSubview(l)
        return l
    }()
    /// the name's size at 12 pt (to test for room before it shows)
    static func nameSize(_ s: String) -> CGSize {
        (s as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 12, weight: .medium)])
    }
    func arrange(behind b: Bool, name: String?) {
        if b != behind {
            behind = b
            zPriority = b ? .min : .defaultUnselected
            look(animated: false)
        }
        if let name {
            if nameLabel.text != name { nameLabel.text = name; nameLabel.sizeToFit() }
            // centred under the tip (the view's bottom middle), 2 pt below it on the screen, its words at their own
            // size however small the marker is drawn (the label rides in the marker's scaled view)
            let k = 1 / max(0.3, zoomScale)
            nameLabel.transform = CGAffineTransform(scaleX: k, y: k)
            nameLabel.center = CGPoint(x: bounds.midX, y: bounds.maxY + (2 + nameLabel.bounds.height / 2) * k)
            nameLabel.isHidden = false
        } else if nameLabel.superview != nil {
            nameLabel.isHidden = true
        }
    }

    /// a pin dropped is simply there, with the notch of setting it down
    func fall() {
        transform = .identity
        Feel.notch()
    }

    // THE PIN'S HOLD MENU (11.5), its name over the rows built so far, in the book's groups:
    // Edit | Colour | Directions | What's here? · Open its place's page · Copy coordinates | Share | Delete
    // (Icon, routes, Measure, lists and plans come with their parts)
    func contextMenuInteraction(_ i: UIContextMenuInteraction, configurationForMenuAtLocation l: CGPoint) -> UIContextMenuConfiguration? {
        guard let a = annotation as? PinAnnotation else { return nil }
        let id = a.id
        // the lock: the menu, but no moving (8.4)
        drag.isEnabled = PinsMapState.shared.map?.locked != true
        PinStore.from = convert(bounds, to: nil)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            MainActor.assumeIsolated { Self.menu(id) }
        }
    }

    @MainActor static func menu(_ id: UUID) -> UIMenu? {
        guard let p = PinStore.shared.pin(id) else { return nil }
        // each runs once the menu has gone (as every hold menu's rows)
        let after = { (f: @escaping @MainActor () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f) }
        let state = PinsMapState.shared
        let edit = UIAction(title: "Edit") { _ in
            after { PinRoutes.shared.close(); PinStore.shared.selected = id; state.water?.go(.half) }
        }
        let colour = UIAction(title: "Colour") { _ in
            after { PinRoutes.shared.close(); PinStore.shared.selected = id; PinStore.shared.colourAsked = true; state.water?.go(.full) }
        }
        let directions = UIAction(title: "Directions") { _ in PinStore.directions(p) }
        // Route from here / Route to here (11.5): the Route row opens with that end set (8.6)
        // (not on a locked map, as the Route tool: it opened a row whose tool stood dimmed, 24 Dec)
        let still: UIMenuElement.Attributes = state.map?.locked == true ? .disabled : []
        let routeFrom = UIAction(title: "Route from here", attributes: still) { _ in after { PinStore.shared.selected = nil; PinRoutes.shared.start(.from, at: id) } }
        let routeTo = UIAction(title: "Route to here", attributes: still) { _ in after { PinStore.shared.selected = nil; PinRoutes.shared.start(.to, at: id) } }
        let open = PinStore.page(p, world: state.map?.world)
        let page = UIAction(title: "Open place page", attributes: open == nil ? .disabled : []) { _ in
            after { open?() }
        }
        let copy = UIAction(title: "Copy coordinates") { _ in
            UIPasteboard.general.string = String(format: "%.5f, %.5f", p.lat, p.lon)
        }
        // What's here? (A11.4): the nearest three names from our data, over Apple's map at the pin's tip
        let here = UIAction(title: "What’s here?") { _ in
            after {
                guard let v = state.view, let m = state.map, let now = PinStore.shared.pin(id) else { return }
                let at = v.convert(now.coordinate, toPointTo: nil)
                let land = PinsMapView.Coordinator.country(m, now.coordinate).flatMap { m.world?.placeIndex[$0.id] }
                // (a finger's reach on Apple's map: 44 pt of its height in degrees)
                let reach = v.region.span.latitudeDelta * 44 / max(1, Double(v.bounds.height))
                WhatsHere.shared.show(at: at, lat: now.lat, lon: now.lon, land: land, reach: reach, map: m)
            }
        }
        let share = UIAction(title: "Share") { _ in after { PinStore.share(p) } }
        let delete = UIAction(title: "Delete", attributes: .destructive) { _ in after { Feel.lift(); PinStore.shared.remove(id) } }
        // MOVE TO LAYER: the pin's map's other layers, once it has two or more (P04 layers)
        var layered: [UIMenuElement] = []
        if let m = p.map, let ls = PinMaps.shared.map(m)?.layers, ls.count > 1 {
            let at = PinMaps.shared.layerOf(m, p.layer)?.id
            layered = [UIMenu(title: "Move to layer", children: ls.filter { $0.id != at }.map { l in
                UIAction(title: l.name) { _ in after { PinMaps.shared.move(pins: [id], to: l.id, in: m) } }
            })]
        }
        return UIMenu(title: p.title, children: [
            UIMenu(options: .displayInline, children: [edit]),
            UIMenu(options: .displayInline, children: [colour]),
            UIMenu(options: .displayInline, children: [routeFrom, routeTo, directions]),
            UIMenu(options: .displayInline, children: [here, page, copy]),
            UIMenu(options: .displayInline, children: [share] + layered),
            UIMenu(options: .displayInline, children: [delete]),
        ])
    }
}

/// PINS' WATER'S CAPTION (8.5, 8.8's first line; the dock's tools come with their icons): your pins' count, or the
/// chosen pin's name over its place and day; with no pins yet, how to drop one
struct PinsWater: View {
    let water: Water
    let form: Water.Form
    let captionY: CGFloat
    var store = PinStore.shared

    /// the name's width: the sheet's, less its margins (the Share circle that once stood beside it is a word in the
    /// sheet's row now, so the name has the whole line)
    static func nameWidth(_ L: Layout) -> CGFloat { L.W - 2 * L.sheetInset - 32 }
    /// the name as it stands on its line: the one given, or what stands in for it while there is none
    static func nameShown(_ p: Pin, editable: Bool) -> String {
        guard editable else { return p.shownTitle }
        return !p.name.isEmpty ? p.name : (p.region.isEmpty ? p.shownTitle : p.region)
    }
    /// the name's font: title2, semibold (capped at the caption's largest size)
    static var nameFont: UIFont {
        let now = UIApplication.shared.preferredContentSizeCategory
        let cat: UIContentSizeCategory = now > .extraExtraExtraLarge ? .extraExtraExtraLarge : now
        let size = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: UITraitCollection(preferredContentSizeCategory: cat)).pointSize
        return UIFont.systemFont(ofSize: size, weight: .semibold)
    }
    /// how much lower everything under the name sits when it takes a second row (a long name is never cut with
    /// "...", 24 Sep and 2 Dec: it breaks between words onto a second row)
    static func nameExtra(_ s: String, width: CGFloat) -> CGFloat {
        guard !s.isEmpty else { return 0 }
        let f = nameFont
        let r = (s as NSString).boundingRect(with: CGSize(width: width - 2, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin], attributes: [.font: f], context: nil)
        return r.height > f.lineHeight * 1.5 ? ceil(f.lineHeight) : 0
    }
    /// the same for the grey line under it (a named pin's place and day: the day was cut at the largest type, 25 Dec)
    static func lineExtra(_ s: String, width: CGFloat) -> CGFloat {
        let now = UIApplication.shared.preferredContentSizeCategory
        let f = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: UITraitCollection(
            preferredContentSizeCategory: min(now, .extraExtraExtraLarge)))
        let r = (s as NSString).boundingRect(with: CGSize(width: width - 2, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin], attributes: [.font: f], context: nil)
        return r.height > f.lineHeight * 1.5 ? ceil(f.lineHeight) : 0
    }
    /// it sits in two rows at this width
    static func nameFits(_ s: String, width: CGFloat) -> Bool {
        let f = nameFont
        let r = (s as NSString).boundingRect(with: CGSize(width: width - 2, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin], attributes: [.font: f], context: nil)
        return r.height <= f.lineHeight * 2 + 1
    }
    @FocusState private var naming: Bool
    /// the name as typed and whose it is, past its 60 while typing; what fits is kept
    @State private var draft: (id: UUID, text: String)?

    var body: some View {
        let L = water.layout
        VStack(spacing: 4) {
            // (the words change at once: only a count rolls, never a name being typed)
            if let p = store.sheetPin {
                // its name on the caption's own name line (a caption laid out unseen under it gives the place), so the
                // title sits where every map's name sits at each stop
                ZStack(alignment: .top) {
                    Caption(name: " ", count: 0, tail: " ", night: false).hidden()
                    VStack(spacing: 4) {
                        // while the phone names a new pin, the nearest town we know at once (never an empty line,
                        // 19:18), the real name rolling in over it when it comes, letter by letter as every caption's name (never
                        // blurred in, 26 Nov)
                        // (a space while its place is asked for: the line keeps its height, the date never rising
                        // into the old name)
                        let name = p.shownTitle.isEmpty ? " " : p.shownTitle
                        let width = Self.nameWidth(L)
                        ZStack {
                            if editable {
                                // (a long name breaks onto a second row as it is typed; the return key is done, never a
                                // new line; a letter that would start a third row is refused)
                                // (the place's words behind the empty field, not its prompt: a prompt has one row, and
                                // a long district and country were cut at the largest type, 25 Dec)
                                if (draft?.id == p.id ? draft!.text : p.name).isEmpty {
                                    Text(p.region.isEmpty ? name : p.region)
                                        .font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                                        .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                        .contentShape(Rectangle()).onTapGesture { naming = true }
                                        .accessibilityHidden(true)
                                }
                                TextField("", text: Binding(get: { draft?.id == p.id ? draft!.text : p.name }, set: { v0 in
                                    if v0.contains("\n") { naming = false }
                                    let v = v0.replacingOccurrences(of: "\n", with: "")
                                    let was = draft?.id == p.id ? draft!.text : p.name
                                    if v.count > was.count, !Self.nameFits(v, width: width) { Feel.refuse(); return }
                                    draft = (p.id, v)
                                    if v.count <= 60 { store.rename(p.id, v) }
                                }), axis: .vertical)
                                    .accessibilityLabel(p.region.isEmpty ? name : p.region)
                                .font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                                .multilineTextAlignment(.center).lineLimit(1...2)
                                .focused($naming).submitLabel(.done)
                            } else {
                                // (one name to the next: the old fades where it stood as the new one fades in, each at
                                // its own width; rolled as one text, the old slid off to the right into the blank)
                                Text(name).font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                                    .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                    .id(name)
                                    .transition(.opacity)
                            }
                        }
                        .animation(Motion.quick, value: name)
                        if let d = draft, d.id == p.id, d.text.count > 60 {
                            Text("\(d.text.count)/60").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.red)
                        } else {
                            // (on two rows it breaks where the dot stood: the place, then the day)
                            Text(Self.lineExtra(p.line, width: width) > 0 ? p.line.replacingOccurrences(of: " · ", with: "\n") : p.line)
                                .font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                                .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                // (capped where the caption is, so the name stays on its line at the largest sizes)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            } else {
                // none chosen: the caption every map has (Places'), how to drop one under a 0
                Text(PinMaps.shared.map(PinMaps.shared.shown)?.name ?? "All pins")
                    .font(.title2.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
            }
        }
        .frame(width: Self.nameWidth(L))
        .position(x: L.W / 2, y: captionY)
        .allowsHitTesting(editable)
        // typing its name: the water to full for the keyboard, back to its own height after
        // (another pin chosen, or none, while typing: what was typed stays the first pin's, cut to what fits)
        .onChange(of: store.selected) { _, id in
            if id == nil { naming = false }
            if let d = draft { if d.text.count > 60 { store.rename(d.id, d.text) }; draft = nil }
        }
        .onChange(of: naming) { _, t in
            // done typing: what fits of a name typed too long is kept
            if !t, let d = draft { if d.text.count > 60 { store.rename(d.id, d.text) }; draft = nil }
            store.typing = t
            if t { water.fitHalf = nil; water.go(.full) } else if water.stop == .full { water.go(.half) }
        }
    }

    /// the pin's sheet is up: its title is typed in place
    private var editable: Bool { store.sheetPin != nil && water.stop != .quarter && water.stop != .closed }
}


/// YOUR PINS (8.8's list) at 50% when none is chosen: newest first, the same rows as your maps in Places
/// (the pin in its colour, its name in body, its place and day in a grey line, 56 pt a row). A tap chooses the pin:
/// Apple's map goes to it and the water to 25%, under its name. The list is there once the water rests at 50% (no
/// row comes up alone on the way), holds whole rows, and scrolls there row by row: the list never takes the screen.
struct PinsList: View {
    let water: Water
    /// the caption's centre
    let captionY: CGFloat
    /// where the rows start (under the dock), else under the caption's foot
    var top: CGFloat? = nil
    /// the water is standing at 50%
    var rest = true
    var store = PinStore.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    /// (the test driver's: the drawings brought up to the top of the list)
    @State private var pos = ScrollPosition(idType: UUID.self)
    /// the map whose name is being typed, and the words so far
    @State private var naming: UUID?
    @State private var name = ""
    /// the name as it was when naming began: a name emptied goes back to it once the field is left (critic 18 Dec: kept
    /// as typed, an emptied "Map 3" stayed "M", its last letter, since an empty name is never kept)
    @State private var nameWas = ""
    /// the layer whose name is being typed, and its map
    @State private var namingLayer: UUID?
    @State private var namingLayerIn: UUID?
    /// (one name typed at a time: the map's and a layer's share the words, so a rename begun while the other's field
    /// is open leaves that one first, its name back as it was if it was emptied, critic 19 Dec)
    private func leaveNaming() {
        if let id = naming, name.isBlank { PinMaps.shared.rename(id, to: nameWas) }
        if let l = namingLayer, let m = namingLayerIn, name.isBlank { PinMaps.shared.renameLayer(l, in: m, to: nameWas) }
        naming = nil; namingLayer = nil
    }
    @FocusState private var typing: Bool

    static let rowH: CGFloat = 72
    /// a pin's row at this type size: its name and its line, 6 pt above and below, never under 56
    static func pinStride(_ t: DynamicTypeSize) -> CGFloat {
        let tc = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(t))
        let a = UIFont.preferredFont(forTextStyle: .body, compatibleWith: tc).lineHeight
        let b = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: tc).lineHeight
        return max(56, ceil(a + b + 1 + 12))
    }

    var body: some View {
        let L = water.layout
        // (under the dock, or under the caption's foot as Places' rows)
        let foot = self.top.map { $0 - 8 } ?? captionY + 65
        let rowsTop = foot + 8
        // (as many whole rows as stand clear of the tabs with the water at 50%; the soft edge sits right under the last
        // of them, so at rest no row is cut and a row scrolled past it goes out softly)
        let restTop = self.top == nil ? rowsTop : PinsDock.bottom(max(L.top(.half), L.headBottom + 8))
        let n = max(0, Int(floor((L.capsule.minY - 16 - restTop) / Self.rowH)))
        let fade0 = restTop + CGFloat(n) * Self.rowH + 12
        // (pins straight from the top, with no maps of your own: the soft edge on whole pin rows, which are 56 at the
        // default type but taller at big type, where a fifth stood half through the edge at rest, 12 Dec)
        let pinRows = PinMaps.shared.all.isEmpty && !store.pins.isEmpty
        let s = Self.pinStride(typeSize)
        let fade = pinRows ? restTop + 8 + floor((fade0 - 12 - restTop - 8) / s) * s + 12 : fade0
        // THE WATER MOVING: the rows are always there and ride with the water's top, shown only in the band between
        // the tools and the soft edge above the tabs, so they rise out of it with the water and sink back into it (as
        // Places' maps do), never popping in at the end
        if n > 0 {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let maps = PinMaps.shared
                    // (with no map of your own made, the list is what you have, straight away: a list of maps holding
                    // only "All pins" said nothing; New map is its last row)
                    if !maps.inside, !maps.all.isEmpty {
                        // YOUR MAPS (Google Earth's projects): All pins, then each map you made, then a new one. A tap
                        // shows that map (the water down to 25%); the one shown, tapped again, opens what it holds
                        mapRow(nil)
                        ForEach(maps.all.reversed()) { m in mapRow(m) }
                        newMapRow
                    } else {
                    // the way back to your maps: the list's first row (it sat on a title line over the tools, gone 9 Dec)
                    if !maps.all.isEmpty {
                    Button { Feel.tap(); maps.inside = false } label: {
                        HStack(spacing: 8) {
                            Icon5(key: "back", ink: Palette.ink, size: 17)
                            Text("Your maps").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        }
                        .frame(height: 44).padding(.horizontal, 16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    }
                    let shownMap = maps.shown.flatMap { maps.map($0) }
                    let layers = shownMap?.layers ?? []
                    let routes = PinRoutes.shared.routes.filter { maps.shows(extra: $0.map) }
                    let drawings = PinDrawings.shared.all.filter { maps.shows(extra: $0.map) }
                    let pins = store.pins.filter { maps.shows(pin: $0.map) }
                    if let m = shownMap, layers.count > 1 {
                        // LAYERS (Google Earth's folders, P04): with two or more, the map's list is in its layers, each
                        // its name and under it what it holds; the layer new things go into is the black band
                        ForEach(layers) { l in
                            layerRow(l, in: m, first: l.id == layers.first?.id, last: l.id == layers.last?.id)
                            let inIt = { (x: UUID?) in maps.layerOf(m.id, x)?.id == l.id }
                            // (a hidden layer's things at 50%, as its name: in the list, not on the map)
                            ForEach(pins.filter { inIt($0.layer) }.reversed()) { p in row(p).opacity(l.hidden ? 0.5 : 1) }
                            ForEach(routes.filter { inIt($0.layer) }.reversed()) { r in routeRow(r).opacity(l.hidden ? 0.5 : 1) }
                            ForEach(drawings.filter { inIt($0.layer) }.reversed()) { d in drawingRow(d).opacity(l.hidden ? 0.5 : 1) }
                        }
                    } else {
                    // with routes kept, a Routes section under the pins (8.6's Saved), its name 15 pt semibold black 50%
                    ForEach(pins.reversed()) { p in row(p) }
                    if !routes.isEmpty {
                        // (a section's gap only under something: at the list's top it stood 20 pt lower than its rows' start)
                        header("Routes").padding(.top, pins.isEmpty ? 0 : 12)
                        ForEach(routes.reversed()) { r in routeRow(r) }
                    }
                    // the lines and shapes drawn (Map/PinDrawings.swift)
                    if !drawings.isEmpty {
                        header("Drawings").padding(.top, pins.isEmpty && routes.isEmpty ? 0 : 12)
                        ForEach(drawings.reversed()) { d in drawingRow(d) }
                    }
                    }
                    // a map you made can have layers; All pins is every map at once and has none
                    if let m = shownMap { newLayerRow(m) }
                    if maps.all.isEmpty { newMapRow.padding(.top, 12) }
                    }
                    Color.clear.frame(height: max(0, L.H - fade))
                }
                .scrollTargetLayout()
            }
            .scrollBlur()
            // (row by row, so whole rows are what it comes to rest on)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition($pos)
            .onChange(of: store.endAsked) { _, _ in
                if let d = PinDrawings.shared.all.last { pos.scrollTo(id: d.id, anchor: .top) }
            }
            // ANOTHER LIST IN THE SAME PLACE STARTS AT ITS TOP (a map made from New map, at the foot of a long list, kept
            // the long list's place: three rows above it, empty water shown, and the new map's name never got the keys)
            // (a new list, a new scroll: moved to its top it stayed where it was, its place bound to a row now gone)
            // (not the maps' count: a map deleted at the foot of the list threw the whole list back to its top, a cut,
            // critic 18 Dec; a new map is shown at once, which is a new list already)
            .id("\(PinMaps.shared.inside)|\(PinMaps.shared.shown?.uuidString ?? "")")
            .onChange(of: "\(PinMaps.shared.inside)|\(PinMaps.shared.shown?.uuidString ?? "")") { _, _ in
                pos = ScrollPosition(idType: UUID.self)
            }
            // 16 pt inside the water, as the Stamped list's rows (the box already starts at the water's edge)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            // (the first row clear of the soft top edge: the shown map's black band was faded at its top)
            .contentMargins(.top, 8, for: .scrollContent)
            .scrollIndicators(.hidden)
            .frame(width: L.W - 2 * L.sheetInset, height: max(0, L.H - rowsTop))
            .padding(.top, rowsTop)
            .frame(width: L.W, height: L.H, alignment: .top)
            // (the soft top edge inside the list's own frame: the list cuts its rows at its top, so a fade above it never
            // showed and a row scrolled up was cut by a hard line under the count; 8 pt, so a row at rest, its words
            // 10 pt in, stays whole)
            .mask {
                if fade > rowsTop + 32, L.H > 0 {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0), location: rowsTop / L.H),
                        .init(color: .black, location: (rowsTop + 8) / L.H),
                        .init(color: .black, location: (fade - 24) / L.H),
                        .init(color: .black.opacity(0), location: min(1, fade / L.H)),
                    ], startPoint: .top, endPoint: .bottom)
                } else { Color.clear }
            }
            .scrollDisabled(!rest)
            .allowsHitTesting(rest)
            .transaction { $0.animation = nil }
        }
    }

    /// A MAP OF YOURS AS A ROW: a small picture of where its pins are (each a dot, placed as on the map), its name,
    /// and the countries it is in; the one shown is a black band edge to edge with white words, as a chosen row in
    /// Map settings. A hold: Rename, Delete map
    private func mapRow(_ m: PinMap?) -> some View {
        let maps = PinMaps.shared
        let on = maps.shown == m?.id
        let pins = store.pins.filter { m == nil || $0.map == m?.id }
        // its countries, the one with most pins first; past three, how many more
        let counts = Dictionary(pins.compactMap(\.countryName).map { ($0, 1) }, uniquingKeysWith: +)
        let names = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        let places = names.isEmpty ? ""
            // (four named whole, never a count of one)
            : names.prefix(names.count == 4 ? 4 : 3).joined(separator: ", ") + (names.count > 4 ? " and \(names.count - 3) more" : "")
        // YOUR MAPS as Google Earth's projects and Apple Maps' guides: the map itself small (where its pins are, on
        // Apple's map), its name, its countries; the one shown has a tick, nothing else changes
        let ink = on ? Palette.white : Palette.ink
        return HStack(spacing: 14) {
            PinMapThumb(pins: pins.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                if naming == m?.id, let m {
                    TextField("", text: $name)
                        .accessibilityLabel("Name")
                        .font(.body.weight(.semibold)).foregroundStyle(ink).focused($typing)
                        .submitLabel(.done)
                        .onAppear { nameWas = name }
                        .onSubmit { maps.rename(m.id, to: name.isBlank ? nameWas : name); naming = nil }
                        // (kept as it is typed, as Notes and Files keep a name, whatever the field is left by: only
                        // Return kept it, and a tap on the map left "Japan 2025" as "Map 3", critic 17 Dec; empty, the
                        // name it had stays)
                        .onChange(of: name) { _, n in if naming == m.id { maps.rename(m.id, to: n) } }
                        .onChange(of: typing) { _, on in
                            if !on, naming == m.id { if name.isBlank { maps.rename(m.id, to: nameWas) }; naming = nil }
                        }
                } else {
                    Text(m?.name ?? "All pins").font(.body.weight(.semibold)).foregroundStyle(ink).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !places.isEmpty {
                    Text(places).font(.subheadline).foregroundStyle(ink.opacity(0.5)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Self.rowH)
        // THE SHOWN MAP'S BAND, SIDE TO SIDE (26 Nov): black from one edge of the sheet to the other, square ends, as
        // every chosen row (Settings' band); the words and the picture stay where they were
        .padding(.horizontal, 16)
        .background { Rectangle().fill(on ? Palette.ink : .clear) }
        .padding(.horizontal, -16)
        .contentShape(Rectangle())
        .onTapGesture {
            Feel.tap()
            store.selected = nil
            if on { maps.inside = true; return }
            maps.shown = m?.id
        }
        .contextMenu {
            if let m {
                Button("Rename") { leaveNaming(); name = m.name; naming = m.id; typing = true }
                Button("Delete map", role: .destructive) { Feel.lift(); maps.remove(m.id) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(m?.name ?? "All pins")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
    /// NEW MAP: made at once and shown, its name typed in place on its own row
    private var newMapRow: some View {
        HStack(spacing: 14) {
            Icon5(key: "plus", ink: Palette.ink, size: 20)
                .frame(width: 56, height: 56)
                .glassEffect(PageGlass.head, in: .rect(cornerRadius: 12, style: .continuous))
            Text("New map").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
        }
        .frame(minHeight: Self.rowH)
        .contentShape(Rectangle())
        .onTapGesture {
            Feel.tap()
            let n = PinMaps.shared.all.count + 1
            let m = PinMaps.shared.make("Map \(n)", rises: false)
            leaveNaming(); name = m.name; naming = m.id
            // (the keys once its row is there: the list is a new one with the map, and a field asked before it stood
            // took nothing, "Map 1" shown as a name with no keys)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { typing = true }
        }
        .accessibilityAddTraits(.isButton)
    }

    /// A LAYER'S NAME in the map's list: a tap makes it the layer new pins, routes and drawings go into (the black
    /// band, as the map shown); a hidden one says so at the right, its name at 50%. A hold: Rename, Hide or Show,
    /// Move up, Move down, Delete layer (what is in it goes to the layer next to it)
    private func layerRow(_ l: PinLayer, in m: PinMap, first: Bool, last: Bool) -> some View {
        let maps = PinMaps.shared
        let on = maps.layerForNew == l.id
        let ink = on ? Palette.white : Palette.ink
        return HStack(spacing: 12) {
            if namingLayer == l.id {
                TextField("", text: $name)
                    .accessibilityLabel("Name")
                    .font(.body.weight(.semibold)).foregroundStyle(ink).focused($typing)
                    .submitLabel(.done)
                    .onAppear { nameWas = name }
                    .onSubmit { maps.renameLayer(l.id, in: m.id, to: name.isBlank ? nameWas : name); namingLayer = nil }
                    .onChange(of: name) { _, n in if namingLayer == l.id { maps.renameLayer(l.id, in: m.id, to: n) } }
                    .onChange(of: typing) { _, on in
                        if !on, namingLayer == l.id { if name.isBlank { maps.renameLayer(l.id, in: m.id, to: nameWas) }; namingLayer = nil }
                    }
            } else {
                Text(l.name).font(.body.weight(.semibold)).foregroundStyle(ink.opacity(l.hidden ? 0.5 : 1)).lineLimit(2)
            }
            Spacer(minLength: 8)
            if l.hidden { Text("Hidden").font(.body).foregroundStyle(ink.opacity(0.5)).lineLimit(1) }
        }
        .frame(minHeight: 52)
        // (the chosen layer's band as the shown map's: side to side, square ends)
        .padding(.horizontal, 16)
        .background { Rectangle().fill(on ? Palette.ink : .clear) }
        .padding(.horizontal, -16)
        .padding(.top, first ? 0 : 8)
        .contentShape(Rectangle())
        .onTapGesture { Feel.tap(); maps.pick(l.id, in: m.id) }
        .contextMenu {
            Button("Rename") { leaveNaming(); name = l.name; namingLayer = l.id; namingLayerIn = m.id; typing = true }
            Button(l.hidden ? "Show" : "Hide") { Feel.tap(); maps.setHidden(l.id, in: m.id, !l.hidden) }
            if !first || !last {
                Section {
                    if !first { Button("Move up") { moveLayer(l, in: m, by: -1) } }
                    if !last { Button("Move down") { moveLayer(l, in: m, by: 1) } }
                }
            }
            Button("Delete layer", role: .destructive) { Feel.lift(); maps.removeLayer(l.id, in: m.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(l.name + (l.hidden ? ", hidden" : ""))
        .accessibilityAddTraits(on ? [.isButton, .isSelected, .isHeader] : [.isButton, .isHeader])
    }
    private func moveLayer(_ l: PinLayer, in m: PinMap, by d: Int) {
        guard let ls = PinMaps.shared.map(m.id)?.layers, let i = ls.firstIndex(where: { $0.id == l.id }) else { return }
        Feel.tap()
        PinMaps.shared.moveLayer(l.id, in: m.id, to: i + d)
    }
    /// NEW LAYER: made at once and picked, its name typed in place on its own row (a map's first new layer also names
    /// what it already held)
    private func newLayerRow(_ m: PinMap) -> some View {
        HStack(spacing: 14) {
            Icon5(key: "plus", ink: Palette.ink, size: 17)
                .frame(width: 28, height: 28)
            Text("New layer").font(.body).foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 56)
        .padding(.top, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            Feel.tap()
            if let l = PinMaps.shared.addLayer(to: m.id, named: PinMaps.shared.freshName(in: m.id)) {
                name = l.name; namingLayer = l.id; typing = true
            }
        }
        .accessibilityAddTraits(.isButton)
    }
    /// an item's hold menu row: Move to layer, with the map's other layers (only once it has two or more)
    @ViewBuilder private func moveMenu(map: UUID?, layer: UUID?, pins: Set<UUID> = [], routes: Set<UUID> = [], drawings: Set<UUID> = []) -> some View {
        let maps = PinMaps.shared
        if let map, let ls = maps.map(map)?.layers, ls.count > 1 {
            let at = maps.layerOf(map, layer)?.id
            Menu("Move to layer") {
                ForEach(ls.filter { $0.id != at }) { l in
                    Button(l.name) { maps.move(pins: pins, routes: routes, drawings: drawings, to: l.id, in: map) }
                }
            }
        }
    }

    private func header(_ t: String) -> some View {
        Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink.opacity(0.5))
            .frame(minHeight: 32, alignment: .bottom)
            .accessibilityAddTraits(.isHeader)
    }
    /// a kept route: its own line drawn small (the route icon is still to draw),, its distance and time; a tap shows
    /// it on the map with the water at 25%; a hold, the route's menu (11.5)
    private func routeRow(_ r: PinRoute) -> some View {
        let ends = PinRoutes.shared
        let name = "\(ends.end(r.from, r)?.title ?? "Pin") to \(ends.end(r.to, r)?.title ?? "Pin")"
        return HStack(spacing: 12) {
            RouteShape(points: r.points)
                .stroke(r.pick?.color ?? Palette.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .frame(width: 24, height: 24)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body).foregroundStyle(Palette.ink).lineLimit(2)
                Text(PinRoutes.shared.notes[r.id] ?? r.words).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        // (room above and below its lines at big type, as a pin's row, 12 Dec)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture {
            Feel.tap()
            PinMaps.shared.reveal(map: r.map, layer: r.layer)
            store.selected = nil
            water.go(.quarter)
            PinsMapState.shared.frame(route: r.id, always: true)
        }
        .contextMenu {
            Section {
                Button("Reverse") { PinRoutes.shared.reask(r.id, reverse: true) }
                Button("Walk") { PinRoutes.shared.reask(r.id, walk: true) }.disabled(r.walk == true)
                Button("Drive") { PinRoutes.shared.reask(r.id, walk: false) }.disabled(r.walk != true)
                Button("Colour") {
                    store.selected = nil; PinRoutes.shared.colouring = r.id
                    if water.stop == .quarter || water.stop == .closed { water.go(.half) }
                }
            }
            Section {
                Button("Directions in Apple Maps") { PinRoutes.shared.directions(r.id) }
                Button("Share") { PinRoutes.shared.share(r.id) }
            }
            moveMenu(map: r.map, layer: r.layer, routes: [r.id])
            Button("Delete", role: .destructive) { Feel.lift(); PinRoutes.shared.remove(r.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(r.words)")
        .accessibilityAddTraits(.isButton)
    }

    /// a drawing: its own outline small, its name ("Line" or "Shape" until it has one), its length or area; a tap
    /// frames it with the water at 25%; a hold, its menu
    private func drawingRow(_ d: PinDrawing) -> some View {
        let name = d.name.isEmpty ? (d.isShape ? "Shape" : "Line") : d.name
        // Apple's own plane (as the map above draws it), so the small one matches the big one
        let pts = d.points.map { c -> SIMD2<Float> in
            let m = MKMapPoint(CLLocationCoordinate2D(latitude: c[0], longitude: c[1])); return SIMD2(Float(m.x), Float(m.y))
        }
        return HStack(spacing: 12) {
            DrawingShape(points: pts, closed: d.isShape)
                .stroke(d.pick?.color ?? Palette.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .frame(width: 24, height: 24)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(d.measure).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        // (room above and below its lines at big type, as a pin's row, 12 Dec)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture {
            Feel.tap()
            PinMaps.shared.reveal(map: d.map, layer: d.layer)
            store.selected = nil
            water.go(.quarter)
            PinDrawings.shared.frame(d.id)
        }
        .contextMenu {
            Button("Rename") { PinDrawings.shared.rename(d.id) }
            Button("Redraw") { if let v = PinsMapState.shared.view { PinDrawings.shared.redraw(d.id, on: v, water: water) } }
            Button("Colour") {
                store.selected = nil; PinRoutes.shared.close(); PinDrawings.shared.colouring = d.id
                if water.stop == .quarter || water.stop == .closed { water.go(.half) }
            }
            moveMenu(map: d.map, layer: d.layer, drawings: [d.id])
            Button("Delete", role: .destructive) { Feel.lift(); PinDrawings.shared.remove(d.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(d.measure)")
        .accessibilityAddTraits(.isButton)
    }

    private func row(_ p: Pin) -> some View {
        HStack(spacing: 12) {
            PinMarker(colour: p.colour.map { SIMD3($0[0], $0[1], $0[2]) } ?? PinColours.standard, p3: p.colour != nil)
                .scaleEffect(0.8)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                // (two lines, as a route's and a drawing's name: on one, at the largest type, every ocean pin read
                // "South Atlanti...", AX5 19 Dec)
                Text(p.shownTitle.isEmpty ? " " : p.shownTitle).font(.body).foregroundStyle(Palette.ink).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(p.line).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        // (room above and below its two lines: at the largest type they filled the 56 and one row's last line stood
        // on the next one's name, 12 Dec; at the default the 56 still holds, the lines being 42)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture {
            Feel.tap()
            PinMaps.shared.reveal(map: p.map, layer: p.layer)
            store.selected = p.id
            water.go(.quarter)
            PinsMapState.shared.go(to: p)
        }
        // (the pin's own menu is on the map; here its row holds only what the list can do: Move to layer)
        .contextMenu((p.map.flatMap { PinMaps.shared.map($0)?.layers?.count } ?? 0) > 1
                     ? ContextMenu { moveMenu(map: p.map, layer: p.layer, pins: [p.id]) } : nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(p.title), \(p.line)")
        .accessibilityAddTraits(.isButton)
    }
}

/// SHARE, a clear circle at the right of the chosen pin's name while its sheet is up (as Apple's own marked place)
struct PinShare: View {
    let water: Water
    let captionY: CGFloat
    var store = PinStore.shared
    var body: some View {
        let L = water.layout
        if let p = store.pin(store.selected) {
            Button { Feel.tap(); PinStore.share(p) } label: {
                Icon5(key: "share", ink: Palette.ink, size: 20).frame(width: 44, height: 44)
                    // the whole circle touches (only the glyph's strokes did)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(PageGlass.control, in: .circle)
            .accessibilityLabel("Share")
            .position(x: L.W - L.sheetInset - 16 - 22, y: captionY)
        }
    }
}

/// THE PIN'S SHEET (8.8) at 50% and full, under its name and place: the same sections and rows as Details (Part 4.4),
/// on the water: Name, Colour (the circle opens the colour picker under it, the pin following live), Note, Coordinates
/// (a tap copies them); then Delete pin in red words. Share is the clear circle by its name (PinShare). Every change is
/// kept as it happens (no Save). Scrolls at full.
struct PinSheet: View {
    let water: Water
    let top: CGFloat
    /// how much of the rows is there, from their top (0 at 25%, all of them a third of the way to 50%)
    let up: CGFloat
    var store = PinStore.shared
    /// (asked for its colour as it comes, it comes as the wheel: its rows came first and were rolled away at once, 24 Dec)
    @State private var picking = PinStore.shared.colourAsked
    @State private var pick = PinSheet.nearBlack
    /// where the picker opens for a black pin or line: the wheel's middle at its deepest, nothing picked until the
    /// finger moves. (At a red's 80% for the old field, where no strength greyed the whole field: on the wheel, which
    /// draws every strength at once, "Black" stood over a pink-to-black bar with its marker lost in the dark wheel, 18 Dec)
    static let nearBlack = ColourPick(hue: 0, light: ColourPick.lightBottom, strength: 0)
    @FocusState private var typing: Bool
    @State private var choosingPhoto = false
    @State private var chosenPhoto: PhotosPickerItem?
    @State private var rows = ScrollPosition()
    /// the pin's rows' height, for the sheet's own height
    @State private var contentH: CGFloat = 0

    /// the sheet's 50% at the pin's rows' height (not while its colour is picked or a word typed: those need room)
    private func fit() {
        let L = water.layout
        guard !picking, !typing, !store.typing, contentH > 0 else { water.fitHalf = nil; return }
        let off = top - water.form().top
        let need = L.capsule.minY - 24 - contentH - off
        water.fitHalf = need > L.top(.half) + 8 ? min(need, L.top(.quarter) - 60) : nil
    }

    var body: some View {
        let L = water.layout
        let fade = L.capsule.minY - 24
        let whole = water.stop == .full
        if let p = store.sheetPin {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                  // (one gives way to the other rolling up under the pin's name, as the water's own contents do: the rows
                  // were the wheel from one frame to the next, 24 Dec)
                  // (by the taller one's height, so the last row is never seen through the first of the other; each in one
                  // piece, or the wheel stood in its place from the first frame)
                  let way = max(60, fade - top, contentH)
                  let swap: AnyTransition = Motion.reduce ? .opacity : .asymmetric(insertion: .offset(y: way), removal: .offset(y: -way))
                  ZStack(alignment: .topLeading) {
                  if picking {
                   VStack(alignment: .leading, spacing: 16) {
                    // CHOOSING ITS COLOUR: the sheet is the picker alone, at the height it is at (50% holds it): the
                    // colour's name, Reset to black and Done on one line, the picker under it; nothing else is up
                    // meanwhile
                    HStack(spacing: 16) {
                        Circle().fill(p.pick?.color ?? Palette.ink).frame(width: 28, height: 28)
                        Text(p.pick.map { ColourNames.name($0).capitalizedFirst } ?? "Black").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        if p.pick != nil {
                            Button { Feel.tap(); store.colour(p.id, nil); pick = Self.nearBlack } label: {
                                Text("Reset").font(.body).foregroundStyle(Palette.ink).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        Button { Feel.tap(); picking = false } label: {
                            Text("Done").font(.body.weight(.semibold)).foregroundStyle(Palette.ink).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    ColourPicker(colour: Binding(get: { pick }, set: { c in pick = c; store.colour(p.id, c) }),
                                 suggested: nil, width: L.W - 2 * L.sheetInset - 32) { c in ColourStore.shared.add(c) }
                   }
                   .geometryGroup()
                   .transition(swap)
                  } else {
                   VStack(alignment: .leading, spacing: 16) {
                    // THE PIN'S SHEET: what it does in one row of words; under it its kind, its photo and its note,
                    // each only the thing itself, no labels and no explaining
                    actions(p, width: L.W - 2 * L.sheetInset - 32)
                    // (clear of the row above, so the kinds never read as its captions)
                    kinds(p).padding(.top, 12)
                    if let img = PinStore.image(p) {
                        Menu {
                            Button("Choose another") { Feel.tap(); choosingPhoto = true }
                            Button("Remove", role: .destructive) { Feel.lift(); store.photo(p.id, nil) }
                        } label: {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 200)
                                .overlay { Image(uiImage: img).resizable().scaledToFill() }
                                .clipped()   // (square: a photo is never curved)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Photo")
                    }
                    LimitedField(text: p.note ?? "", max: 600, set: { store.note(p.id, $0) }) { words in
                    TextField("", text: words, prompt: Text("Note").foregroundStyle(Palette.ink.opacity(0.5)), axis: .vertical)
                        .accessibilityLabel("Note")
                    .font(.body).foregroundStyle(Palette.ink)
                    // (all of it, at 50% too, where the rows scroll: cut at three lines there, nothing said there was more, 24 Dec)
                    .lineLimit(1...)
                    .focused($typing)
                    .frame(minHeight: 44)
                    }
                    // (another pin chosen while typing: its own words)
                    .id(p.id)
                    fullRows(p, cut: whole ? nil : fade - 8)
                   }
                   .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _, h in
                       contentH = h + 16
                       fit()
                   }
                   .geometryGroup()
                   .transition(swap)
                  }
                  }
                  .animation(Motion.quick, value: picking)
                    Color.clear.frame(height: L.H - fade + 24)
                }
                .padding(.horizontal, 16)
            }
            .scrollBlur()
            .scrollIndicators(.hidden)
            .scrollPosition($rows)
            // (at full, where typing takes the water, the rows' top is as far under the head as the name leaves it)
            .keysClear(kept: L.H - fade + 24, top: top - max(L.headBottom + 64, water.form().top + 72) + L.headBottom + 64)
            .onChange(of: store.endAsked) { _, _ in rows.scrollTo(edge: .bottom) }
            // (at 50% as at full: every row of the pin is reached where the sheet stands, never by a full screen)
            .scrollDisabled(water.stop == .quarter || water.stop == .closed)
            .scrollDismissesKeyboard(.immediately)
            .frame(width: L.W - 2 * L.sheetInset, height: max(0, L.H - top))
            // the rows go out through a soft edge above the tabs, never cut by a hard line (P3)
            .mask(alignment: .top) {
                // (while the colour is picked, lower down: nothing runs on under it, and its last circles were half gone. And
                // softly at the top, in the room over the first row, where the rows and the wheel give way to each other)
                // (near 25% the soft edge comes up over them, or goes down: the first row was there or gone in one frame)
                let room = max(0, ((picking ? fade + 22 : fade) - top) * up), soft = min(10, room), edge = min(24, room - soft)
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: soft)
                    Rectangle().frame(height: max(0, room - soft - edge))
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: edge)
                    Spacer(minLength: 0)
                }
                .frame(height: max(0, L.H - top))
                .animation(Motion.quick, value: picking)
            }
            .position(x: L.W / 2, y: top + max(0, L.H - top) / 2)
            // typing: the water goes to full (Part 4.4's rule), the keyboard under it
            // (and back to 50% when the keyboard goes)
            .onChange(of: picking) { _, _ in fit() }
            .onChange(of: store.typing) { _, _ in fit() }
            .onChange(of: typing) { _, t in
                fit()
                store.typing = t
                if t { water.fitHalf = nil; water.go(.full) } else if water.stop == .full { water.go(.half) }
            }
            // (put away, it leaves as it stands)
            .onChange(of: store.selected) { _, id in if id == nil { typing = false } else { picking = false; colourIfAsked() } }
            .onChange(of: store.colourAsked) { _, _ in colourIfAsked() }
            // pulled down below full, the picker goes back into its row
            .onChange(of: water.stop) { _, s in if s == .quarter || s == .closed { picking = false } }
            .onAppear { colourIfAsked() }
            // its photo: Apple's picker (no permission asked), one picture
            .photosPicker(isPresented: $choosingPhoto, selection: $chosenPhoto, matching: .images)
            .onChange(of: chosenPhoto) { _, item in
                guard let item, let id = store.selected else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self) { store.photo(id, d) }
                    chosenPhoto = nil
                }
            }
            // the picker going away (closed, Reset, another pin, the water down): its moves are one undo
            .onChange(of: picking) { _, on in if on, let id = store.selected { store.colourStart(id) } else if !on { store.colourEnd() } }
            .onDisappear { store.colourEnd(); store.typing = false; water.fitHalf = nil }
        }
    }

    /// the rows seen at full: Coordinates (Apple's marked place has them; a tap copies them), then Delete pin, the last
    /// row, in red words (as Apple's own Remove; at once, the undo drop brings it back)
    /// (`cut`: below full, a row is there once it is whole above the soft edge over the tabs, never cut by it)
    @ViewBuilder private func fullRows(_ p: Pin, cut: CGFloat?) -> some View {
        // where it is, copied with a tap
        Button {
            Feel.tap()
            UIPasteboard.general.string = String(format: "%.5f, %.5f", p.lat, p.lon)
        } label: {
            Text(Self.coordinates(p)).font(.subheadline.monospacedDigit()).foregroundStyle(Palette.ink.opacity(0.5))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Copies the coordinates")
        .whole(cut)
    }

    /// the pin's four circles, sharing the row evenly: its colour (the circle is the colour), a photo, share, delete
    /// what the pin does, in words as the tools above are: its colour, a photo, share, and Delete in red
    private func actions(_ p: Pin, width: CGFloat) -> some View {
        ChipRow(width: width, items: [
            .init(on: false, label: "Colour", act: {
                pick = p.pick ?? Self.nearBlack
                picking = true
                if water.stop == .quarter || water.stop == .closed { water.go(.half) }
            }) { _ in Text("Colour") },
            .init(on: false, label: "Photo", act: { choosingPhoto = true }) { _ in Text("Photo") },
            .init(on: false, label: "Share", act: { PinStore.share(p) }) { _ in Text("Share") },
            .init(on: false, label: "Delete", act: { store.remove(p.id); water.go(.quarter) }) { _ in
                Text("Delete").foregroundStyle(Palette.red)
            },
        ])
        .font(.body.weight(.semibold))
        .frame(width: width)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// its kind, one of the twelve (7.3), the one chosen filled black, chosen again it goes back to none
    /// (2 Dec: all twelve in sight, three a line, each word over a tab's icon, as Places lays out a set's kinds: in a row
    /// to slide through, the sixth was cut by the water's edge and the last six were never seen)
    private func kinds(_ p: Pin) -> some View {
        let L = water.layout
        let kinds = OwnPlaces.kinds
        // (over the tabs when every word fits a tab's part; else three a line across the water, as Places does)
        let cat = UIApplication.shared.preferredContentSizeCategory
        let f = UIFont.preferredFont(forTextStyle: .subheadline,
                                     compatibleWith: UITraitCollection(preferredContentSizeCategory: cat > .extraExtraExtraLarge ? .extraExtraExtraLarge : cat))
        let bold = UIFont.systemFont(ofSize: f.pointSize, weight: .semibold)
        let widest = kinds.map { ($0.capitalizedFirst as NSString).size(withAttributes: [.font: bold]).width + 24 }.max() ?? 0
        let onTabs = widest <= (L.capsule.width - 8) / 3
        let tab = onTabs ? (L.capsule.width - 8) / 3 : (L.W - 2 * L.sheetInset - 32) / 3
        let lines = stride(from: 0, to: kinds.count, by: 3).map { Array(kinds[$0 ..< min($0 + 3, kinds.count)]) }
        return VStack(spacing: 0) {
            ForEach(lines.indices, id: \.self) { n in
                HStack(spacing: 0) {
                    ForEach(lines[n], id: \.self) { k in
                        let on = p.kind == k
                        Button { Feel.tap(); store.kind(p.id, on ? nil : k) } label: {
                            Text(k.capitalizedFirst).font(.subheadline.weight(.semibold))
                                .foregroundStyle(on ? Palette.white : Palette.ink)
                                .lineLimit(1).fixedSize()
                                .padding(.horizontal, 12).frame(height: 34)
                                .background { if on { Capsule().fill(Palette.ink) } }
                                // (the chosen one's black and its white ink at once, never faded through grey, 21 Nov)
                                .transaction { $0.animation = nil }
                                .frame(width: tab, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        // (no glass round the others: plain words, the chosen one a black chip, as Pins' tools, 14 Nov)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
        }
        .frame(width: 3 * tab)
        // (the grid's middle on the screen's middle, so its columns stand over the tabs)
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func section<C: View>(_ name: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            c()
        }
    }

    static func coordinates(_ p: Pin) -> String {
        String(format: "%.5f° %@, %.5f° %@", abs(p.lat), p.lat >= 0 ? "N" : "S", abs(p.lon), p.lon >= 0 ? "E" : "W")
    }

    /// the hold menu's Colour: the picker out under the Colour row
    private func colourIfAsked() {
        guard store.colourAsked, let p = store.pin(store.selected) else { return }
        store.colourAsked = false
        pick = p.pick ?? Self.nearBlack
        picking = true
        // (said here too: another pin's Colour while the picker is out changes no `picking`)
        store.colourStart(p.id)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// a route's own line, fitted into its frame (north up, its longer side filling it)
struct RouteShape: Shape {
    let points: [[Double]]
    func path(in rect: CGRect) -> Path {
        let pts = points.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1])) }
        guard pts.count > 1, let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(),
              let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max() else { return Path() }
        let k = min(rect.width, rect.height) / max(x1 - x0, y1 - y0, 1)
        let ox = rect.midX - (x0 + x1) / 2 * k, oy = rect.midY - (y0 + y1) / 2 * k
        let step = max(1, pts.count / 120)
        var p = Path()
        p.move(to: CGPoint(x: pts[0].x * k + ox, y: pts[0].y * k + oy))
        for i in stride(from: step, to: pts.count, by: step) { p.addLine(to: CGPoint(x: pts[i].x * k + ox, y: pts[i].y * k + oy)) }
        p.addLine(to: CGPoint(x: pts[pts.count - 1].x * k + ox, y: pts[pts.count - 1].y * k + oy))
        return p
    }
}

/// THE JOURNEY'S LINE on Apple's map: one black line, 2.5 pt at every zoom, round ends and joins; `progress` (0 to 1,
/// of its length) is how much of it is drawn, for the play
final class JourneyRenderer: MKOverlayRenderer {
    let line: MKPolyline
    /// the map it is on: its ink there (white over a photo of the earth), and at night its line drawn over the shade
    @MainActor weak var map: MKMapView? { didSet { ink = map.map { PinsMapView.plainInk($0) } ?? ink } }
    private(set) var ink = UIColor(Palette.ink)
    @MainActor var progress = 1.0 { didSet { shown = progress; if progress != oldValue { MapLines.wake(map) } } }
    private var shown = 1.0
    /// day turned to night or the map to a photo
    @MainActor func recolour() { map.map { ink = PinsMapView.plainInk($0) }; setNeedsDisplay() }
    init(_ l: MKPolyline) { line = l; super.init(overlay: l) }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in ctx: CGContext) {
        let n = line.pointCount
        guard n > 1 else { return }
        let pts = line.points()
        var total = 0.0
        for k in 1 ..< n { total += hypot(pts[k].x - pts[k - 1].x, pts[k].y - pts[k - 1].y) }
        var left = total * min(1, max(0, shown))
        guard left > 0 else { return }
        let path = CGMutablePath()
        path.move(to: point(for: pts[0]))
        for k in 1 ..< n where left > 0 {
            let a = pts[k - 1], b = pts[k]
            let d = hypot(b.x - a.x, b.y - a.y)
            let f = min(1, left / max(d, 1e-9))
            path.addLine(to: point(for: MKMapPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)))
            left -= d
        }
        // (screen points: a map point is zoomScale points on screen)
        ctx.setLineWidth(CGFloat(2.5 / Double(zoomScale)))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(ink.cgColor)
        ctx.addPath(path)
        ctx.strokePath()
        // A DOT AT EVERY STOP the line has reached: 7 pt across at every zoom
        let r = CGFloat(3.5 / Double(zoomScale))
        var run = 0.0
        let drawn = total * min(1, max(0, shown))
        ctx.setFillColor(ink.cgColor)
        for k in 0 ..< n {
            if k > 0 { run += hypot(pts[k].x - pts[k - 1].x, pts[k].y - pts[k - 1].y) }
            guard run <= drawn + total * 0.0005 else { break }
            let c = point(for: pts[k])
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
    }
}

/// a closure for an Objective-C target (a display link, a gesture)
final class Fire: NSObject {
    let f: @MainActor () -> Void
    init(_ f: @escaping @MainActor () -> Void) { self.f = f }
    @MainActor @objc func fire() { f() }
}

/// a touch watcher that lets every other gesture on the map go on as it would (the journey's play ends on any touch)
final class SimultaneousTouch: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
}

/// A MAP'S SMALL PICTURE: its pins as dots where they are, fitted to the square (one pin: one dot in the middle; none:
/// an empty square's room)
struct PinMapPicture: View {
    let points: [SIMD2<Double>]
    let ink: Color
    var body: some View {
        Canvas { ctx, size in
            guard !points.isEmpty else { return }
            let xs = points.map(\.x), ys = points.map(\.y)
            let w = max(xs.max()! - xs.min()!, 1e-6), h = max(ys.max()! - ys.min()!, 1e-6)
            let side = max(w, h), r: CGFloat = 2.5, room = size.width - 2 * r - 2
            for p in points.prefix(200) {
                let x = points.count == 1 ? size.width / 2 : r + 1 + CGFloat((p.x - xs.min()! + (side - w) / 2) / side) * room
                let y = points.count == 1 ? size.height / 2 : r + 1 + CGFloat((ys.max()! - p.y + (side - h) / 2) / side) * room
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(ink))
            }
        }
        .accessibilityHidden(true)
    }
}

/// APPLE'S MAP, DEEPER: the whole earth under the roads' labels multiplied by a light grey, so land and sea come out
/// a step deeper and the labels, pins and routes stay as they are
enum PinsDeepen {
    /// how much of each colour is kept (1 is Apple's own)
    static let white: CGFloat = 0.84
    /// the night's: the same square, drawn to take most of Apple's dark colour out (AppleWorldView.night)
    static let night: MKPolygon = {
        let r = MKMapRect.world
        var pts = [MKMapPoint(x: r.minX, y: r.minY), MKMapPoint(x: r.maxX, y: r.minY),
                   MKMapPoint(x: r.maxX, y: r.maxY), MKMapPoint(x: r.minX, y: r.maxY)]
        return MKPolygon(points: &pts, count: pts.count)
    }()
    /// the night's darkening, as ours (MapShaders nightSide: 58% of the light)
    static let nightDim: MKPolygon = {
        let r = MKMapRect.world
        var pts = [MKMapPoint(x: r.minX, y: r.minY), MKMapPoint(x: r.maxX, y: r.minY),
                   MKMapPoint(x: r.maxX, y: r.maxY), MKMapPoint(x: r.minX, y: r.maxY)]
        return MKPolygon(points: &pts, count: pts.count)
    }()
    static let world: MKPolygon = {
        let r = MKMapRect.world
        var pts = [MKMapPoint(x: r.minX, y: r.minY), MKMapPoint(x: r.maxX, y: r.minY),
                   MKMapPoint(x: r.maxX, y: r.maxY), MKMapPoint(x: r.minX, y: r.maxY)]
        return MKPolygon(points: &pts, count: pts.count)
    }()
}


/// A MAP OF YOURS DRAWN SMALL: the app's own map round where its pins are (Apple's with the Map set to Apple), each
/// pin a small black dot; no pins, the whole world. Made once per set of pins and kept.
struct PinMapThumb: View {
    let pins: [CLLocationCoordinate2D]
    @State private var image: UIImage?
    private static let kept = NSCache<NSString, UIImage>()

    private var key: String {
        pins.map { String(format: "%.3f,%.3f", $0.latitude, $0.longitude) }.joined(separator: ";")
    }

    var body: some View {
        ZStack {
            if let i = image ?? Self.kept.object(forKey: key as NSString) {
                Image(uiImage: i).resizable().scaledToFill()
            } else {
                // (its own sea until it is drawn: a cream square stood for four frames where a map was coming)
                Palette.sea
            }
        }
        .task(id: key) { await make() }
    }

    private func region() -> MKCoordinateRegion {
        guard !pins.isEmpty else { return MKCoordinateRegion(center: .init(latitude: 20, longitude: 10), span: .init(latitudeDelta: 140, longitudeDelta: 300)) }
        let la = pins.map(\.latitude), lo = pins.map(\.longitude)
        let c = CLLocationCoordinate2D(latitude: (la.min()! + la.max()!) / 2, longitude: (lo.min()! + lo.max()!) / 2)
        let s = MKCoordinateSpan(latitudeDelta: min(150, max(0.05, (la.max()! - la.min()!) * 1.6)),
                                 longitudeDelta: min(340, max(0.05, (lo.max()! - lo.min()!) * 1.6)))
        return MKCoordinateRegion(center: c, span: s)
    }

    private func make() async {
        let k = key as NSString
        if Self.kept.object(forKey: k) != nil { return }
        // THE APP'S OWN MAP, AS THE LISTS' COVERS (3 Dec): Apple's map at this size wrote city names across it and
        // its own name in the corner, beside the lists' covers with no words at all; Apple's map can't leave
        // its city names or its name out. Drawn from the Map tab's own relief instead, with each country's finer relief
        // close up; with the Map set to Apple, Apple's map as before
        if MapSettingsStore.shared.value.map != "apple", let own = await ownMap() {
            Self.kept.setObject(own, forKey: k)
            image = own
            return
        }
        let o = MKMapSnapshotter.Options()
        o.region = region()
        o.size = CGSize(width: 112, height: 112)
        o.scale = 3
        o.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
        o.pointOfInterestFilter = .excludingAll
        guard let shot = try? await MKMapSnapshotter(options: o).start() else { return }
        let r = UIGraphicsImageRenderer(size: o.size)
        let out = r.image { _ in
            shot.image.draw(at: .zero)
            UIColor(Palette.ink).setFill()
            for p in pins {
                let q = shot.point(for: p)
                UIBezierPath(ovalIn: CGRect(x: q.x - 3, y: q.y - 3, width: 6, height: 6)).fill()
            }
        }
        Self.kept.setObject(out, forKey: k)
        image = out
    }

    /// the same frame as Apple's (the pins' box, half as wide again, at least about 5 km: a city's pins stand apart; the whole world with
    /// none), square, in Apple's map points as the lists' covers draw
    private func ownMap() async -> UIImage? {
        let size = CGSize(width: 112, height: 112), scale: CGFloat = 3
        let world = MKMapSize.world
        let pts = pins.map { MKMapPoint($0) }
        var frame: SIMD4<Double>
        if pts.isEmpty {
            frame = SIMD4(0, (world.height - world.width) / 2, world.width, world.width)
            frame.y = max(0, frame.y); frame.w = min(world.height, frame.w); frame.z = frame.w
            frame.x = (world.width - frame.z) / 2
        } else {
            let x0 = pts.map(\.x).min()!, x1 = pts.map(\.x).max()!, y0 = pts.map(\.y).min()!, y1 = pts.map(\.y).max()!
            var side = max(x1 - x0, y1 - y0) * 1.6
            side = min(world.width, max(side, world.width / 8000))
            frame = SIMD4(min(max(0, (x0 + x1) / 2 - side / 2), world.width - side),
                          min(max(0, (y0 + y1) / 2 - side / 2), world.height - side), side, side)
        }
        // close up, the finer relief of the (at most four) countries filling most of the frame, as the Map tab draws
        var details: [ReliefDetail] = []
        if frame.z < world.width / 9, let w = BadgeArt.shared.world {
            let cover = MKMapRect(x: frame.x, y: frame.y, width: frame.z, height: frame.w)
            var near: [(cc: String, area: Double)] = []
            for (i, pl) in w.places.enumerated() {
                guard let f = w.frame(of: i) else { continue }
                let a = EqualEarth.unproject(SIMD2(Double(f.x), Double(f.y))), b = EqualEarth.unproject(SIMD2(Double(f.z), Double(f.w)))
                let pa = MKMapPoint(CLLocationCoordinate2D(latitude: max(-80, min(80, a.lat)), longitude: a.lon))
                let pb = MKMapPoint(CLLocationCoordinate2D(latitude: max(-80, min(80, b.lat)), longitude: b.lon))
                let o = MKMapRect(x: min(pa.x, pb.x), y: min(pa.y, pb.y), width: abs(pb.x - pa.x), height: abs(pb.y - pa.y)).intersection(cover)
                if !o.isNull, o.size.width > 0, o.size.height > 0 { near.append((pl.id.lowercased(), o.size.width * o.size.height)) }
            }
            for c in near.sorted(by: { $0.area > $1.area }).prefix(4) {
                if let d = await ReliefDetail.fetch(c.cc).detail { details.append(d) }
            }
        }
        let dots = pts.map { SIMD2($0.x, $0.y) }, fine = details, fr = frame
        return await Task.detached(priority: .userInitiated) {
            ListOwnMap.draw(fr, dots: dots, size: size, scale: scale, details: fine)
        }.value
    }
}


fileprivate extension String {
    /// nothing but spaces
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
