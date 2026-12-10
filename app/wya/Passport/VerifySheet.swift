import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreLocation

/// WHICH STAMP'S VERIFY IS OPEN in the water (Part 4.5), and where it stands
@MainActor
@Observable
final class VerifyState {
    static let shared = VerifyState()
    private(set) var key: PlaceKey?
    private(set) var name = ""
    private(set) var place: Int?
    /// the stamp's proof as stored (nil: none yet)
    var proof: Verification?
    /// what the row says now (nil: its own name)
    var hereWord: String?
    var finding = false
    /// the consent line is up for this way (4.5.2)
    var consent: String?

    var isOpen: Bool { key != nil }
    /// VERIFY IS WHAT THE WATER HOLDS: kept through a close, so its own rows go down with the water; the water stays in
    /// its Details place until it lands, and with only `isOpen` to go by, that place drew Details' rows (Times, When,
    /// How long) for those frames (filmed 10 Dec 05:33). Details opening takes it back.
    private(set) var inWater = false
    func leaveWater() { inWater = false }
    /// reading the place's proof (Details is refused meanwhile, as Verify is while Details reads)
    @ObservationIgnored private(set) var opening = false

    func open(_ key: PlaceKey, name: String, place: Int, water: Water) {
        // one thing in the water at a time: not over Details, nor while Details is still reading its place
        guard self.key == nil, !opening, !DetailsState.shared.isOpen, !DetailsState.shared.opening else { return }
        opening = true
        Task {
            defer { opening = false }
            proof = await MarkStore.shared.verification(key)
            hereWord = nil; consent = nil; finding = false
            self.name = name
            self.place = place
            self.key = key
            inWater = true
            Feel.tap()
            water.openDetails()
        }
    }
    func close(water: Water) {
        guard key != nil else { return }
        key = nil
        consent = nil
        water.closeDetails()
    }
}

/// VERIFY IN THE WATER (Part 4.5): the ways to prove a stamp, chosen by you, rows of 52 pt with no title (the card's
/// name is above). Laid out as Details and Map settings are: black and white, words on the water. As built: there is
/// no server yet, so nothing can be checked by a person or by the server. works on the phone (asked at this press
/// only; the inside test on the stamp's real place) and a proof is kept as (the card reads); Photo and History work the same
/// way from a photo's own place and from your location history file; the other three ways are in the look and
/// refuse. Remove the stamp works. Not here yet: the logo sphere while it waits (a plain for now),
/// icons.
struct VerifySheet: View {
    let water: Water
    let map: MapController
    let form: Water.Form
    @State private var s = VerifyState.shared
    @State private var locator = Locator()
    /// PHOTO (26 Nov, a way that was only a word): a photo of yours, picked in Apple's picker (no Photos access needed),
    /// whose own place is inside the stamp's place
    @State private var photoPicking = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoWord: String?
    /// HISTORY (26 Nov): your location history file, read as Upload reads it, with a point inside the stamp's place
    @State private var historyPicking = false
    @State private var historyWord: String?
    /// a way not built yet, just tapped: its row says coming soon for a moment
    @State private var soonWay: String?

    static let allWays: [(id: String, name: String)] = [
        ("here", "Location"), ("history", "History"), ("library", "Photo"),
        ("camera", "Camera"), ("documents", "Ticket"), ("other", "Review")]
    /// the rows shown: all six, or only the three that work when the first release hides the rest (FirstRelease)
    static var ways: [(id: String, name: String)] {
        FirstRelease.soonWays ? allWays : allWays.filter { ["here", "history", "library"].contains($0.id) }
    }

    var body: some View {
        let L = water.layout
        let top = max(form.top + 20, L.headBottom + 8)
        let bottom = L.capsule.minY - 24
        let h = max(60, bottom - top)
        // below full only whole rows show (8 pt of give: the last row's bottom is within a point of the cut at rest,
        // so it waited for the water's spring to settle its last points and came two frames after the others; its
        // words sit in its middle, never cut)
        let cut: CGFloat? = water.stop == .full ? nil : top + h + 9
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                // (no name while the passport's name capsule stands over it, as under the old card)
                if form.page > 0.5 || !(CardState.shared.isOpen || Passport.shared.isOpen) {
                    Text(PlacePageState.curled(s.name)).font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                        .padding(.bottom, 12)
                        .accessibilityAddTraits(.isHeader)
                }
                if let p = s.proof, p.state != "notAccepted" {
                    // the stamp's state as the sheet's top line (4.5.4)
                    Text(p.state == "verified" ? "Verified · \(Self.wayName(p.how))" : "Waiting to send · \(Self.wayName(p.how))")
                        .font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        .frame(minHeight: 52, alignment: .leading)
                        .whole(cut)
                } else {
                    ForEach(Self.ways, id: \.id) { w in wayRow(w.id, w.name).whole(cut) }
                }
                removeRow.padding(.top, 16).whole(cut)
            }
            // (a pull down from the list's top at full brings the water down, Water/WaterHandoff)
            .background(WaterHandoff())
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollBlur()
        .scrollIndicators(.hidden)
        // below full a drag on the rows is the water's (it rises to full, or comes down), as in Apple's sheets and
        // the Places shelf; at full they scroll
        .scrollDisabled(water.stop != .full)
        .frame(width: L.W - 2 * L.sheetInset, height: h)
        .position(x: L.W / 2, y: top + h / 2)
        .photosPicker(isPresented: $photoPicking, selection: $photoItem, matching: .images, photoLibrary: .shared())
        .onChange(of: photoItem) { _, it in if let it { photo(it) } }
        .fileImporter(isPresented: $historyPicking, allowedContentTypes: [.json], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { history(urls) }
        }
    }

    static func wayName(_ id: String) -> String { allWays.first { $0.id == id }?.name ?? "Another way" }

    @ViewBuilder
    private func wayRow(_ id: String, _ name: String) -> some View {
        if s.consent == id {
            // THE CONSENT LINE (4.5.2): before anything leaves the phone; the send glyph sends (bare, no coloured
            // circle behind it), anything else rolls it back
            HStack(spacing: 12) {
                Text("Send to verify \(s.name)").font(.body).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Button { send(id) } label: {
                    Icon5Still(key: "send", progress: 0, ink: Palette.ink, size: 22)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
            }
            .frame(minHeight: 52)
        } else {
            let live = id == "here" || id == "library" || id == "history"
            Text(id == "here" ? (s.hereWord ?? name) : id == "library" ? (photoWord ?? name) : id == "history" ? (historyWord ?? name)
                 : soonWay == id ? name + ", coming soon" : name)
                .font(.body)
                .foregroundStyle(Palette.ink.opacity(live ? 1 : 0.5))
                .contentTransition(.identity)
                .animation(Motion.quick, value: s.hereWord)
                .animation(Motion.quick, value: photoWord)
                .animation(Motion.quick, value: historyWord)
                .animation(Motion.quick, value: soonWay)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    s.consent = nil
                    if id == "here" { here() } else if id == "library" { Feel.tap(); photoItem = nil; photoPicking = true }
                    else if id == "history" { Feel.tap(); historyPicking = true } else {
                        Feel.refuse()
                        soonWay = id
                        Task {
                            try? await Task.sleep(for: .seconds(1.6))
                            if soonWay == id { soonWay = nil }
                        }
                    }
                }
                .accessibilityAddTraits(.isButton)
        }
    }

    /// Remove the stamp (red d94f3d, last): the water goes back first, then the stamp lifts (A4.18 as far as built:
    /// the card's own lift when this card made it, else the stamp just goes); the undo drop brings it back
    private var removeRow: some View {
        Text("Remove the stamp")
            .font(.body)
            .foregroundStyle(Palette.red)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                guard let key = s.key else { return }
                Feel.tap()
                let n = s.name, pl = s.place
                // UNDER THE PASSPORT OPEN ON THIS COUNTRY: the same act as its Stamped pill, once the water is back
                // down: the stamp lifts off its page into the button, the map emptying on that frame (it vanished from
                // the page and the stamps after it slid over its slot, filmed 10 Dec 05:33)
                let pp = Passport.shared
                if key.kind == .country, pp.isOpen, pp.id == key.id {
                    s.close(water: water)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        if pp.isOpen, pp.id == key.id { pp.lift() }
                        else { Task { await MarkStore.shared.unstamp(key, name: n); Feel.lift() } }
                    }
                    return
                }
                s.close(water: water)
                Task {
                    // after the water is back down (nothing moves into the card while it changes)
                    try? await Task.sleep(for: .milliseconds(450))
                    // the same unstamp as the card's Stamped: a region takes back the parents stamped only through
                    // it, a town or thing its country stamped only through it
                    if key.kind == .region, let sc = map.regionScene, let u = sc.unitIDs.firstIndex(of: key.id) {
                        await RegionStamps.unstamp(u, in: sc)
                    } else if key.kind == .town || key.kind == .thing, let i = pl, let w = map.world, i < w.places.count {
                        await TownStamps.unstamp(key, name: n, cc: w.places[i].id.lowercased())
                    } else {
                        await MarkStore.shared.unstamp(key, name: n)
                    }
                    Feel.lift()
                    CardState.shared.order = await MarkStore.shared.passportOrder()
                }
            }
            .accessibilityAddTraits(.isButton)
    }

    /// WHERE YOU ARE: location asked at this press only; inside the stamp's place: the consent line; outside: the row
    /// rolls to for 2.5 s and back; location off:, a tap opens Settings
    private func here() {
        if s.hereWord == "Allow Location in Settings" {
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            return
        }
        guard !s.finding else { return }
        Feel.tap()
        s.finding = true
        s.hereWord = "Finding you"
        Task {
            let r = await locator.once()
            s.finding = false
            switch r {
            case .denied:
                s.hereWord = "Allow Location in Settings"
            case .none:
                s.hereWord = "Can’t find you"
            case .some(let c):
                guard let w = map.world, let i = s.place else { return }
                let p = EqualEarth.project(lon: c.longitude, lat: c.latitude)
                // a region is verified by its own shape (4.5:), on the region map it is from
                if let key = s.key, key.kind == .region, let sc = map.regionScene {
                    let u = sc.unit(at: p)
                    if let u, sc.unitIDs[u] == key.id {
                        s.hereWord = nil
                        s.consent = "here"
                        Feel.land(speed: 0)
                    } else {
                        Feel.refuse()
                        s.hereWord = "You’re in \(u.map { sc.unitNames[$0] } ?? w.place(at: p).map { w.places[$0].n } ?? "the sea")"
                        try? await Task.sleep(for: .seconds(2.5))
                        if s.hereWord?.hasPrefix("You’re in") == true { s.hereWord = nil }
                    }
                    return
                }
                let at = w.place(at: p)
                if at == i {
                    s.hereWord = nil
                    s.consent = "here"
                    Feel.land(speed: 0)
                } else {
                    Feel.refuse()
                    s.hereWord = "You’re in \(at.map { w.places[$0].n } ?? "the sea")"
                    try? await Task.sleep(for: .seconds(2.5))
                    if s.hereWord?.hasPrefix("You’re in") == true { s.hereWord = nil }
                }
            }
        }
    }

    /// A PHOTO'S PLACE: read from the photo's own file (its GPS), tested as Location's is; inside, the consent line; a
    /// photo with no place, or one taken elsewhere, says so in the row for 2.5 s
    private func photo(_ it: PhotosPickerItem) {
        photoWord = "Reading the photo"
        Task {
            let d = try? await it.loadTransferable(type: Data.self)
            let sample = d.flatMap { PhotosReader.sample(imageData: $0) }
            guard let sample else { await say("No place in this photo"); return }
            switch inside(EqualEarth.project(lon: sample.lon, lat: sample.lat)) {
            case .yes:
                photoWord = nil
                s.consent = "library"
                Feel.land(speed: 0)
            case .no(let elsewhere):
                Feel.refuse()
                await say("Taken in \(elsewhere)")
            case .unknown:
                photoWord = nil
            }
        }
    }
    /// YOUR HISTORY: the files read off the main thread (the four shapes Upload reads); their points, a tenth of a
    /// degree apart at most, tested inside the stamp's place; one inside is enough for the consent line
    private func history(_ urls: [URL]) {
        historyWord = "Reading your history"
        Task {
            let points: [(Double, Double)]? = await Task.detached(priority: .userInitiated) {
                var any = false
                var seen = Set<Int64>(), out: [(Double, Double)] = []
                for u in urls {
                    let ok = u.startAccessingSecurityScopedResource()
                    defer { if ok { u.stopAccessingSecurityScopedResource() } }
                    guard let d = try? Data(contentsOf: u, options: .alwaysMapped), let r = HistoryReader.read(d) else { continue }
                    any = true
                    for p in r.samples where out.count < 20_000 {
                        let c = Int64((p.lat * 10).rounded()) * 10_000 + Int64((p.lon * 10).rounded())
                        if seen.insert(c).inserted { out.append((p.lat, p.lon)) }
                    }
                }
                return any ? out : nil
            }.value
            guard let points else { await sayHistory("That file is not a location history"); return }
            for (la, lo) in points {
                if case .yes = inside(EqualEarth.project(lon: lo, lat: la)) {
                    historyWord = nil
                    s.consent = "history"
                    Feel.land(speed: 0)
                    return
                }
            }
            Feel.refuse()
            await sayHistory("Not in your history")
        }
    }
    private func sayHistory(_ w: String) async {
        historyWord = w
        try? await Task.sleep(for: .seconds(2.5))
        if historyWord == w { historyWord = nil }
    }
    private func say(_ w: String) async {
        photoWord = w
        try? await Task.sleep(for: .seconds(2.5))
        if photoWord == w { photoWord = nil }
    }
    private enum Inside { case yes, no(String), unknown }
    /// a point inside the stamp's place: a region by its own shape on its region map (4.5), else the country
    private func inside(_ p: SIMD2<Float>) -> Inside {
        guard let w = map.world, let i = s.place else { return .unknown }
        if let key = s.key, key.kind == .region, let sc = map.regionScene {
            let u = sc.unit(at: p)
            if let u, sc.unitIDs[u] == key.id { return .yes }
            return .no(u.map { sc.unitNames[$0] } ?? w.place(at: p).map { w.places[$0].n } ?? "the sea")
        }
        let at = w.place(at: p)
        return at == i ? .yes : .no(at.map { w.places[$0].n } ?? "the sea")
    }

    /// sent: kept as Waiting to send until there is a server to send it to (one undo step)
    private func send(_ how: String) {
        guard let key = s.key else { return }
        Feel.tap()
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let v = Verification(how: how, state: "waiting", when: f.string(from: Date()))
        s.proof = v
        s.consent = nil
        let n = s.name
        Task { await MarkStore.shared.setVerification(key, name: n, v) }
    }
}

/// one location, asked for at the press only; nil when it can't be found in 12 s
@MainActor
final class Locator: NSObject, CLLocationManagerDelegate {
    enum Result { case denied, none, some(CLLocationCoordinate2D) }
    private let m = CLLocationManager()
    private var wait: CheckedContinuation<Result, Never>?

    override init() {
        super.init()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func once() async -> Result {
        if m.authorizationStatus == .denied || m.authorizationStatus == .restricted { return .denied }
        return await withCheckedContinuation { c in
            wait = c
            if m.authorizationStatus == .notDetermined { m.requestWhenInUseAuthorization() } else { m.requestLocation() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.finish(.none) }
        }
    }
    private func finish(_ r: Result) {
        guard let w = wait else { return }
        wait = nil
        w.resume(returning: r)
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let st = manager.authorizationStatus
        Task { @MainActor in
            guard self.wait != nil else { return }
            if st == .denied || st == .restricted { self.finish(.denied) }
            else if st == .authorizedWhenInUse || st == .authorizedAlways { self.m.requestLocation() }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let c = locations.last?.coordinate
        Task { @MainActor in self.finish(c.map { .some($0) } ?? .none) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(.none) }
    }
}
