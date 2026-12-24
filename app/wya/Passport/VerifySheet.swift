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
    /// what the Location row says now (nil: its own name)
    var hereWord: String?
    var finding = false
    /// the consent line is up for this way (4.5.2)
    var consent: String?
    /// a photo's place handed over by Details' Use to verify: tested as Verify opens
    var pendingPoint: (lat: Double, lon: Double)?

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
/// name is above). Laid out as Details and Map settings are: black and white, words on the water.
/// As built (30 Oct): there is no server yet, so nothing can be checked by a person or by the server. Location
/// works on the phone (asked at this press only; the inside test on the stamp's real place) and a proof is kept as
/// Waiting to send (the card reads In process); Photo and History (26 Nov) work the same way from a photo's own
/// place and from your location history file; the other three ways are in the "not yet" look and refuse.
/// Remove the stamp works. Not here yet: the logo sphere while it waits (plain words for now), icons.
struct VerifySheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let water: Water
    let map: MapController
    let form: Water.Form
    @State private var s = VerifyState.shared
    @State private var locator = Locator()
    /// PHOTO (26 Nov, a way that was only a word): a photo of yours, picked in Apple's picker (no Photos access needed),
    /// whose own place is inside the stamp's place
    @State private var photoPicking = false
    /// a tile's width, to choose a country's whole or short name
    @State private var tileW: CGFloat = 0
    @State private var photoItem: PhotosPickerItem?
    @State private var photoWord: String?
    /// HISTORY (26 Nov): your location history file, read as Upload reads it, with a point inside the stamp's place
    @State private var historyPicking = false
    /// THE PROOF ON THE CONSENT LINE (spec A4.16, 10 Dec): the photo itself (Photo, Camera) as the row picture, and
    /// History's day after the place's name
    /// the ways still reading: their waiting words come only after 0.3 s, so a quick answer never flashes them (film 70)
    @State private var busy: Set<String> = []
    @State private var proofImage: UIImage?
    @State private var proofDay: String?
    @State private var historyWord: String?
    /// CAMERA (10 Dec, the 2-3 Oct photo now; every way works): a photo taken now in Apple's camera, proved by where
    /// you are as you take it
    @State private var cameraOpen = false
    @State private var cameraWord: String?
    /// TICKET (travel document): a boarding pass, ticket or booking, a photo or a PDF, whose words name the place
    /// or one of its towns (read on the phone)
    @State private var ticketPicking = false
    @State private var ticketWord: String?
    /// REVIEW (a report to us, 29 Oct): your own words on how you were there, sent for a person to
    /// read
    @State private var reviewText = ""
    @FocusState private var reviewTyping: Bool
    @State private var scrolled = false

    static let allWays: [(id: String, name: String)] = [
        ("here", "Location"), ("history", "History"), ("library", "Photo"),
        ("camera", "Camera"), ("documents", "Ticket"), ("other", "In words")]
    // ("In words", the app's name for writing it yourself, as a visit's rough time: "Review" read as something done to
    // you, critic 17 Dec)
    /// the rows shown: all six work (10 Dec; Camera, Ticket and Review were greyed before)
    static var ways: [(id: String, name: String)] { allWays }

    /// THE WORDS ROLLING OUT AS THE WATER LANDS, BEFORE IT IS GIVEN BACK, and in as it rises from the caption, as
    /// Details' and Map settings' (the same flag: one sheet in the water at a time). World 9 was the six capsules in one
    /// frame and back, film 210
    private var out: Bool { DetailsState.shared.rollingOut }
    private func said(_ w: String) -> String { out ? Caption.blank(w, "\u{2002}") : w }

    var body: some View {
        let L = water.layout
        let top = max(form.top + 20, L.headBottom + 8)
        let bottom = L.capsule.minY - 24
        let h = max(60, bottom - top)
        // below full only whole rows show (the last one was cut in half at 50%, 8 Nov)
        // (8 pt of give: the last row's bottom is within a point of the cut at rest, so it waited for the water's spring
        // to settle its last points and came two frames after the others; its words sit in its middle, never cut)
        // (10 Dec: no longer. Whole rows hid Remove the stamp below full; the rows now run to the tabs under a soft
        // edge, as Details' do, and a drag up takes them to full)
        let cut: CGFloat? = nil
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                // (no name while the passport's name capsule stands over it, as under the old card; nor while a town's
                // or region's card stands over it, its name 12 pt above: Lyon twice, 10 Dec)
                // (11 Dec: Details' head row, what the sheet is and Done, so the two sheets out of the passport are one
                // kind; Verify had no title under the passport and no way to finish but moving the water)
                HStack(alignment: .center, spacing: 12) {
                    DetailsTitle(water: water, name: s.name, wish: false, blank: out, out: out, what: "Verify")
                    Spacer(minLength: 0)
                    Button { Feel.tap(); s.close(water: water) } label: {
                        Text(said("Done"))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .contentTransition(.numericText(value: out ? 0 : 1))
                            .padding(.horizontal, 22)
                            .frame(height: 44)
                            .glassEffect(out ? .identity : Glass.see.interactive(), in: .capsule)
                            .greysMap(on: !out)
                    }
                    .buttonStyle(.plain)
                }
                // (a bar's words, as Details' head row, 23 Dec)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.bottom, 12)
                if let p = s.proof, p.state != "notAccepted" {
                    // the stamp's state as the sheet's top line (4.5.4)
                    Text(said(p.state == "verified" ? "Verified · \(Self.wayName(p.how))" : "Waiting to send · \(Self.wayName(p.how))"))
                        .font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        .contentTransition(.numericText(value: out ? 0 : 1))
                        .frame(minHeight: 52, alignment: .leading)
                        .whole(cut)
                    // TAKE IT BACK (10 Dec: once sent, the ways were gone for good, a wrong proof could never be undone
                    // or another way tried): the proof taken back, the six ways again
                    if p.state != "verified" {
                        Text(said("Take it back"))
                            .font(.body).foregroundStyle(Palette.ink)
                            .contentTransition(.numericText(value: out ? 0 : 1))
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { takeBack() }
                            .accessibilityAddTraits(.isButton)
                    }
                } else {
                    // (10 Dec: six bare words read as a label list, not six things to press; now clear glass capsules,
                    // two by two, as Details' choices: the chosen one black. Its consent line over them, whole width)
                    // (10 Dec 09:38, filmed: the line was drawn over Location for a frame, then the lazy grid jumped
                    // 20 pt in one; now its room opens from the top as a drawer and a plain grid slides with it)
                    VStack(alignment: .leading, spacing: 0) {
                        if let c = s.consent, let w = Self.ways.first(where: { $0.id == c }) {
                            wayRow(w.id, w.name).padding(.bottom, 4)
                                .transition(.asymmetric(insertion: .identity,
                                                        removal: .modifier(active: DrawerSlide(y: -16), identity: DrawerSlide(y: 0))))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .clipShape(SideOpenRect())
                    // (one to a row at the accessibility sizes: two by two their words broke, "Loca-tion", "Cam-era",
                    // AX5 19 Dec)
                    let across = typeSize.isAccessibilitySize ? 1 : 2
                    Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(0 ..< (Self.ways.count + across - 1) / across, id: \.self) { r in
                            GridRow {
                                ForEach(Self.ways[(r * across) ..< min(r * across + across, Self.ways.count)], id: \.id) { w in
                                    wayRow(w.id, w.name, tile: true)
                                }
                            }
                        }
                    }
                    // (each row as tall as its taller tile, no taller: the tiles fill their row's height)
                    .fixedSize(horizontal: false, vertical: true)
                    // (a row grows and shrinks with its word's roll, never a jump with the old word cut, 11 Dec film 340)
                    .animation(Motion.reduce ? nil : Motion.quick, value: [s.hereWord, photoWord, historyWord, cameraWord, ticketWord])
                    .padding(.vertical, 4)
                }
                // (its own group, a gap above it, as Apple's destructive rows stand apart, 14 Nov)
                removeRow.padding(.top, 16).whole(cut)
            }
            // (sent, taken back, a consent line in or out: the rows move there, never jump in one frame)
            .animation(Motion.reduce ? nil : Motion.quick, value: s.consent)
            .animation(Motion.reduce ? nil : Motion.quick, value: s.proof == nil)
            // (a pull down from the list's top at full brings the water down, Water/WaterHandoff)
            .background(WaterHandoff())
            // A SHEET AS HIGH AS WHAT IT HOLDS, as a chosen pin's (critic 11 Dec: at full some 470 pt of empty glass stood
            // under Remove the stamp, everything already shown at 50%): its 50% is its rows' height and it goes no
            // higher; only rows taller than 50% (the largest text) leave it free to go to full
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _, ch in
                let need = bottom - 24 - ch - (top - form.top)
                let f: CGFloat? = need >= L.top(.half) ? min(need, L.top(.quarter) - 60) : nil
                if water.fitHalf != f { water.fitHalf = f }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .keysClear(kept: L.H - bottom + 24)
        .scrollBlur()
        .scrollIndicators(.hidden)
        // (each row's grey on the map stays inside the list, as Details')
        .greyClipped()
        // below full a drag on the rows is the water's (it rises to full, or comes down), as in Apple's sheets and the Places shelf; at full they scroll (8 Nov: the rows took every drag, so the sheet could not be pulled)
        // (but not while In words is typed in: a drag there puts the keys away, as the report's note; nor while the rows are
        // taller than the sheet at 50%, long words in In words: its head was out of reach, 24 Dec)
        .scrollDisabled(water.stop != .full && water.fitHalf != nil && !reviewTyping)
        .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > 1 }) { _, v in scrolled = v }
        .mask(alignment: .top) {
            VStack(spacing: 0) {
                // (soft at the top once its rows go under it, as Details')
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: scrolled ? 20 : 0)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: water.stop == .full ? 16 : 44)
            }
        }
        .frame(width: L.W - 2 * L.sheetInset, height: h)
        .position(x: L.W / 2, y: top + h / 2)
        .onDisappear { water.fitHalf = nil }
        .photosPicker(isPresented: $photoPicking, selection: $photoItem, matching: .images, photoLibrary: .shared())
        .onChange(of: photoItem) { _, it in if let it { photo(it) } }
        .background {
            // (two importers on one view: SwiftUI keeps only the last, so each on its own empty view)
            Color.clear.fileImporter(isPresented: $historyPicking, allowedContentTypes: [.json], allowsMultipleSelection: true) { r in
                if case .success(let urls) = r { history(urls) }
            }
            Color.clear.fileImporter(isPresented: $ticketPicking, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: false) { r in
                if case .success(let urls) = r, let u = urls.first { ticket(u) }
            }
        }
        .fullScreenCover(isPresented: $cameraOpen) {
            CameraPicker { d in cameraOpen = false; if let d { cameraTaken(d) } }.ignoresSafeArea()
        }
        .onAppear {
            // A TOWN'S OR A SIGHT'S OWN POINT asked for as Verify opens (after a relaunch they were not read yet, and
            // the test fell back to the whole country: the Eiffel Tower verified from Lyon, critic 17 Dec)
            if s.key?.kind == .town { TownIndex.shared.load() }
            if s.key?.kind == .thing, let w = map.world, let i = s.place, i < w.places.count {
                ThingStore.shared.load(w.places[i].id.lowercased())
            }
            // Use to verify, from a photo in Details: its place tested as a picked photo's is (once its point is read,
            // up to 3 s)
            if let pt = s.pendingPoint {
                s.pendingPoint = nil
                Task {
                    for _ in 0 ..< 30 where !pointKnown { try? await Task.sleep(for: .milliseconds(100)) }
                    switch inside(EqualEarth.project(lon: pt.lon, lat: pt.lat)) {
                    case .yes: s.consent = "library"; Feel.land(speed: 0)
                    case .no(let w): Feel.refuse(); await say("Taken in \(w)")
                    case .unknown: Feel.refuse(); await say(notYetWords)
                    }
                }
            }
        }
    }

    /// the words a way shows while it works
    static let waiting: Set<String> = ["Finding you", "Reading the photo", "Reading your history", "Reading the ticket"]

    static let tileShape = RoundedRectangle(cornerRadius: 26, style: .circular)
    static func wayName(_ id: String) -> String { allWays.first { $0.id == id }?.name ?? "Another way" }

    /// a tile's words, whole first, then with a country's short name (USA, UK) when it has one
    private func fitted(_ word: String, room: CGFloat) -> String {
        let all = fits(word)
        guard all.count > 1, room > 0 else { return word }
        let f = UIFont.preferredFont(forTextStyle: .body)
        return all.first { ($0 as NSString).size(withAttributes: [.font: f]).width <= room } ?? all.last!
    }
    private func fits(_ word: String) -> [String] {
        guard let w = map.world else { return [word] }
        for (id, short) in SearchResults.shortCountry {
            guard let i = w.placeIndex[id] ?? w.placeIndex[id.uppercased()] else { continue }
            let whole = w.places[i].n
            if whole != short, word.hasSuffix(" " + whole) { return [word, String(word.dropLast(whole.count)) + short] }
        }
        return [word]
    }
    @ViewBuilder
    private func wayRow(_ id: String, _ name: String, tile: Bool = false) -> some View {
        if tile {
            let on = s.consent == id
            let word = id == "here" ? (s.hereWord ?? name) : id == "library" ? (photoWord ?? name) : id == "history" ? (historyWord ?? name)
                : id == "camera" ? (cameraWord ?? name) : id == "documents" ? (ticketWord ?? name) : name
            // while it waits (finding you, reading a photo, a history or a ticket) the logo turns to the words' left,
            // 6 pt gap, the pair centred (4.5's table: Part 12's small size, 20 pt); it comes and goes with the words
            HStack(spacing: 6) {
                if Self.waiting.contains(word) { WorkingMark(size: 20) }
                Text(said(fitted(word, room: tileW - 24 - (Self.waiting.contains(word) ? 26 : 0))))
                .font(.body)
                .multilineTextAlignment(.center)
                // (never shrunk: a long place name with no short form takes more lines, and its row's other tile
                // grows with it, so the two stay one height)
                .lineLimit(3)
                .foregroundStyle(on ? Palette.white : Palette.ink)
                .contentTransition(.numericText(value: out ? 0 : 1))
            }
                // A NEW WORD ROLLS IN PLACE, as every word in Details (film 234: Camera stood as No camera in one
                // frame). It swapped with no animation on 10 Dec, when the word changed as the consent line moved and
                // the line's animation slid it 8 pt to centre; a line open now shuts before another way answers
                .transaction(value: word) { $0.animation = Motion.reduce ? nil : Motion.quick }
                // (white or ink with the black, in its frame: the sheet's line animation faded the words' colour over
                // it, so the chosen one stood black with no word for 2-4 frames, film 233)
                .transaction(value: on) { $0.animation = nil }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 52, maxHeight: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tileW = $0 }
                // (a capsule at one line, 52 tall; a taller tile keeps the same 26 pt ends rather than a round one
                // crowding its words)
                .animation(nil) { $0.background { Self.tileShape.fill(Palette.ink).opacity(on ? 1 : 0) } }
                .glassEffect(on || out ? .identity : Glass.see, in: Self.tileShape)
                .greysMap(radius: 26, on: !(on || out))
                .contentShape(Self.tileShape)
                .onTapGesture { tapWay(id) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAddTraits(on ? .isSelected : [])
        } else if s.consent == id, id == "other" {
            // REVIEW: your words, then the send glyph at their last line (nothing to send until there are some)
            HStack(alignment: .bottom, spacing: 12) {
                LimitedField(text: reviewText, max: 400, set: { reviewText = $0 }) { words in
                TextField("Describe", text: words, axis: .vertical)
                    .font(.body).foregroundStyle(Palette.ink)
                    // (whole, as a pin's note: past four lines it scrolled in itself and a drag on it reached nothing)
                    .lineLimit(1...)
                    .focused($reviewTyping)
                    .padding(.vertical, 11)
                }
                Button { send(id) } label: {
                    Icon5Still(key: "send", progress: 0, ink: Palette.ink, size: 22)
                        // (the app's one dim, 50%, as the zoom column's: it was 30%, 18 Dec)
                        .opacity(reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send")
            }
            .frame(minHeight: 52)
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { reviewTyping = true } }
        } else if s.consent == id {
            // THE CONSENT LINE (4.5.2): before anything leaves the phone; the send glyph sends (bare, no coloured
            // circle behind it), anything else rolls it back
            HStack(spacing: 12) {
                // the proof itself at the line's start, as the app's row picture (44 pt, corner 10)
                if let img = proofImage {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityLabel(id == "camera" ? "Your photo now" : "Your photo")
                }
                Text("Send to verify \(s.name)" + (proofDay.map { ", \($0)" } ?? "")).font(.body).foregroundStyle(Palette.ink)
                    .lineLimit(2)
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
            Text(id == "here" ? (s.hereWord ?? name) : id == "library" ? (photoWord ?? name) : id == "history" ? (historyWord ?? name)
                 : id == "camera" ? (cameraWord ?? name) : id == "documents" ? (ticketWord ?? name) : name)
                .font(.body)
                .foregroundStyle(Palette.ink)
                .contentTransition(.identity)
                .animation(Motion.quick, value: s.hereWord)
                .animation(Motion.quick, value: photoWord)
                .animation(Motion.quick, value: historyWord)
                .animation(Motion.quick, value: cameraWord)
                .animation(Motion.quick, value: ticketWord)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { tapWay(id) }
                .accessibilityAddTraits(.isButton)
        }
    }

    /// Remove the stamp (red d94f3d, last): the water goes back first, then the stamp lifts (A4.18 as far as built:
    /// the card's own lift when this card made it, else the stamp just goes); the undo drop brings it back
    private var removeRow: some View {
        Text(said("Remove the stamp"))
            .font(.body)
            .foregroundStyle(Palette.red)
            .contentTransition(.numericText(value: out ? 0 : 1))
            // touched on its words (52 pt high, 12 pt past their end), not across the sheet: a tap in the empty space
            // right of them, 32 pt under Review, took the stamp away (10 Dec 10:04)
            .padding(.trailing, 12)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
            .frame(maxWidth: .infinity, alignment: .leading)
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
                    // the same unstamp as the card's Stamped: a region takes back the parents stamped only through it,
                    // a town or thing its country stamped only through it (8 Nov answer 13)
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
    /// rolls to You're in X for 2.5 s and back; location off: Allow in Settings, a tap opens Settings
    private func here() {
        if s.hereWord == "Allow in Settings" {
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            return
        }
        guard !s.finding else { return }
        Feel.tap()
        s.finding = true
        // (the waiting words only when the answer is slow: a fix the phone already holds came back in one frame and
        // the waiting words flashed for 25 ms, film 70)
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if s.finding { s.hereWord = "Finding you" }
        }
        Task {
            let r = await locator.once()
            s.finding = false
            switch r {
            case .denied:
                s.hereWord = "Allow in Settings"
            case .none:
                s.hereWord = "Can’t find you"
            case .some(let c):
                // (one test for every way: Location used its own copy of it, so a town was tested as its country)
                switch inside(EqualEarth.project(lon: c.longitude, lat: c.latitude)) {
                case .yes:
                    s.hereWord = nil
                    s.consent = "here"
                    Feel.land(speed: 0)
                case .no(let w):
                    Feel.refuse()
                    s.hereWord = "You’re in \(w)"
                    try? await Task.sleep(for: .seconds(2.5))
                    if s.hereWord?.hasPrefix("You’re in") == true { s.hereWord = nil }
                case .unknown:
                    Feel.refuse()
                    let w = notYetWords
                    s.hereWord = w
                    try? await Task.sleep(for: .seconds(2.5))
                    if s.hereWord == w { s.hereWord = nil }
                }
            }
        }
    }

    /// A PHOTO'S PLACE: read from the photo's own file (its GPS), tested as Location's is; inside, the consent line; a
    /// photo with no place, or one taken elsewhere, says so in the row for 2.5 s
    private func photo(_ it: PhotosPickerItem) {
        photoWord = nil
        busy.insert("photo")
        Task { try? await Task.sleep(for: .milliseconds(300)); if busy.contains("photo"), photoWord == nil { photoWord = "Reading the photo" } }
        Task {
            defer { busy.remove("photo") }
            let d = try? await it.loadTransferable(type: Data.self)
            let sample = d.flatMap { PhotosReader.sample(imageData: $0) }
            guard let sample else { await say("No place in photo"); return }
            switch inside(EqualEarth.project(lon: sample.lon, lat: sample.lat)) {
            case .yes:
                photoWord = nil
                proofImage = d.flatMap { UIImage(data: $0)?.preparingThumbnail(of: CGSize(width: 132, height: 132)) }
                // the day on the camera's own clock, as Upload reads a photo's day
                proofDay = Self.dayWords(LocalDay(sample.at, in: TimeZone(secondsFromGMT: sample.offset ?? 0) ?? .gmt))
                s.consent = "library"
                Feel.land(speed: 0)
            case .no(let elsewhere):
                Feel.refuse()
                await say("Taken in \(elsewhere)")
            case .unknown:
                Feel.refuse(); await say(notYetWords)
            }
        }
    }
    /// YOUR HISTORY: the files read off the main thread (the four shapes Upload reads); their points, a tenth of a
    /// degree apart at most, tested inside the stamp's place; one inside is enough for the consent line
    private func history(_ urls: [URL]) {
        historyWord = nil
        busy.insert("history")
        Task { try? await Task.sleep(for: .milliseconds(300)); if busy.contains("history"), historyWord == nil { historyWord = "Reading your history" } }
        Task {
            defer { busy.remove("history") }
            let points: [(Double, Double, Date)]? = await Task.detached(priority: .userInitiated) {
                var any = false
                var seen = Set<Int64>(), out: [(Double, Double, Date)] = []
                for u in urls {
                    let ok = u.startAccessingSecurityScopedResource()
                    defer { if ok { u.stopAccessingSecurityScopedResource() } }
                    guard let d = try? Data(contentsOf: u, options: .alwaysMapped), let r = HistoryReader.read(d) else { continue }
                    any = true
                    for p in r.samples where out.count < 20_000 {
                        let c = Int64((p.lat * 10).rounded()) * 10_000 + Int64((p.lon * 10).rounded())
                        if seen.insert(c).inserted { out.append((p.lat, p.lon, p.at)) }
                    }
                }
                return any ? out : nil
            }.value
            guard let points else { await sayHistory("Not a history file"); return }
            for (la, lo, at) in points {
                if case .yes = inside(EqualEarth.project(lon: lo, lat: la)) {
                    historyWord = nil
                    proofDay = Self.dayWords(LocalDay(at, in: .current))
                    s.consent = "history"
                    Feel.land(speed: 0)
                    return
                }
            }
            Feel.refuse()
            await sayHistory("Not in your history")
        }
    }
    /// this place among the visits your uploaded history made (kept ones and finds still waiting for their review)
    private func uploadedHistory() -> LocalDay? {
        guard let key = s.key else { return nil }
        return MarkStore.shared.calendar.spans.filter { $0.key == key && $0.source == MarkSource.history.rawValue }
            .map(\.from).min()
    }
    /// a day as the line says it: 1 Apr 2024
    static func dayWords(_ d: LocalDay) -> String {
        var c = DateComponents(); c.year = d.y; c.month = d.m; c.day = d.d
        guard let date = Calendar(identifier: .gregorian).date(from: c) else { return "" }
        return date.formatted(.dateTime.day().month(.abbreviated).year().locale(Dates.locale))
    }
    private func tapWay(_ id: String) {
        // ONE AFTER THE OTHER (film 233): with a line open, another way swapped it in place in one frame (Send to
        // verify France for Review's field, and back); now the open line shuts up under the sheet's top first, then
        // the next way opens its own
        guard s.consent != nil, !Motion.reduce else { runWay(id); return }
        s.consent = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { runWay(id) }
    }
    private func runWay(_ id: String) {
                    s.consent = nil
                    proofImage = nil; proofDay = nil
                    if id == "here" { here() } else if id == "library" { Feel.tap(); photoItem = nil; photoPicking = true }
                    else if id == "history" {
                        // (10 Dec, the spec: a history already uploaded is searched at once: a place your Upload
                        // already found in your history is in it; the file is asked for only when it is not)
                        if let day = uploadedHistory() {
                            proofDay = Self.dayWords(day)
                            s.consent = "history"
                            Feel.land(speed: 0)
                            Task { await sayHistory("In your history") }
                        } else { Feel.tap(); historyPicking = true }
                    }
                    else if id == "camera" {
                        if CameraPicker.available { Feel.tap(); cameraOpen = true }
                        else { Feel.refuse(); Task { await sayCamera("No camera") } }
                    }
                    else if id == "documents" { Feel.tap(); ticketPicking = true }
                    else { Feel.tap(); reviewText = ""; s.consent = "other" }
                    }
    /// the proof taken back (one undo step, as sending was)
    private func takeBack() {
        guard let key = s.key else { return }
        Feel.lift()
        withAnimation(Motion.quick) { s.proof = nil }
        let n = s.name
        Task { await MarkStore.shared.setVerification(key, name: n, nil) }
    }
    /// CAMERA: the photo is taken; where you are now is what proves it (the photo itself carries no place from
    /// Apple's camera here), tested as Location's is
    private func cameraTaken(_ d: Data) {
        cameraWord = nil
        busy.insert("camera")
        Task { try? await Task.sleep(for: .milliseconds(300)); if busy.contains("camera"), cameraWord == nil { cameraWord = "Finding you" } }
        Task {
            defer { busy.remove("camera") }
            switch await locator.once() {
            case .denied: await sayCamera("Allow in Settings")
            case .none: await sayCamera("Can’t find you")
            case .some(let c):
                switch inside(EqualEarth.project(lon: c.longitude, lat: c.latitude)) {
                case .yes:
                    cameraWord = nil
                    proofImage = UIImage(data: d)?.preparingThumbnail(of: CGSize(width: 132, height: 132))
                    s.consent = "camera"; Feel.land(speed: 0)
                case .no(let w): Feel.refuse(); await sayCamera("You’re in \(w)")
                case .unknown: Feel.refuse(); await sayCamera(notYetWords)
                }
            }
        }
    }
    /// TICKET: its words read on the phone; the place's own name or one of its towns in them
    private func ticket(_ u: URL) {
        ticketWord = nil
        busy.insert("ticket")
        Task { try? await Task.sleep(for: .milliseconds(300)); if busy.contains("ticket"), ticketWord == nil { ticketWord = "Reading the ticket" } }
        let name = s.name
        let cc = s.key?.kind == .country ? s.key?.id.lowercased() : nil
        Task {
            defer { busy.remove("ticket") }
            let text = await Task.detached(priority: .userInitiated) { TicketReader.text(u) }.value
            guard let text, !text.isEmpty else { Feel.refuse(); await sayTicket("Can’t read this ticket"); return }
            var names = [name]
            if let cc, let towns = await TownStore.shared.towns(cc) {
                names += towns.filter { $0.people >= 20_000 }.map(\.name)
            }
            let found = await Task.detached { TicketReader.names(text, any: names) }.value
            if found != nil {
                ticketWord = nil; s.consent = "documents"; Feel.land(speed: 0)
            } else {
                Feel.refuse(); await sayTicket("Not on this ticket")
            }
        }
    }
    private func sayCamera(_ w: String) async {
        cameraWord = w
        try? await Task.sleep(for: .seconds(2.5))
        if cameraWord == w { cameraWord = nil }
    }
    private func sayTicket(_ w: String) async {
        ticketWord = w
        try? await Task.sleep(for: .seconds(2.5))
        if ticketWord == w { ticketWord = nil }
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
    /// a town's or a sight's own point not read yet (its file still coming, or no network): no test, never its country's
    static let notYet = "Try again in a moment"
    /// THE WORDS FOR A POINT NOT READ: a moment while its list comes; its list not reached, said so (every check said
    /// "Try again in a moment" for ever once the town list failed, as it was asked for once only, critic 19 Dec; each
    /// check now asks again, so a later one can pass)
    private var notYetWords: String {
        // (one line in its tile: "Can’t reach the town list" took two and the sheet grew under it, filmed 19 Dec)
        if s.key?.kind == .town, TownIndex.shared.failed { return "No connection" }
        if s.key?.kind == .thing, ThingIndex.shared.failed { return "No connection" }
        return Self.notYet
    }
    /// the stamp's own point is read (a country or a region is its shape, always there)
    private var pointKnown: Bool {
        guard let key = s.key else { return true }
        if key.kind == .town { return TownIndex.shared.hit(key.id) != nil || TownIndex.shared.ready }
        // (a sight is known by its file, or by the search index, which holds every sight: one filed under another
        // country than its record's never came, and Verify said "Try again in a moment" for ever, critic 18 Dec)
        if key.kind == .thing, key.id.hasPrefix("wd:") {
            ThingIndex.shared.load()
            return ThingStore.shared.thing(key.id) != nil || ThingIndex.shared.ready
        }
        return true
    }
    /// a point inside the stamp's place: a region by its own shape on its region map (4.5), else the country
    private func inside(_ p: SIMD2<Float>) -> Inside {
        guard let w = map.world, let i = s.place else { return .unknown }
        if let key = s.key, key.kind == .region, let sc = map.regionScene {
            let u = sc.unit(at: p)
            if let u, sc.unitIDs[u] == key.id { return .yes }
            return .no(u.map { sc.unitNames[$0] } ?? land(w, p).map { w.places[$0].n } ?? "the sea")
        }
        // A TOWN within 30 km of its point, A THING within 20 km (12 for a small one: a building, a stay, a station, a
        // spot) (4.5's rule; 10 Dec: both were tested as their whole country, so Lyon passed from Lille). Missed, the
        // words name the town nearest where you are. Towns not read yet: the country's test, as before.
        if let key = s.key, key.kind == .town || key.kind == .thing {
            let here = EqualEarth.unproject(SIMD2(Double(p.x), Double(p.y)))
            var centre: (lat: Double, lon: Double, km: Double)?
            if key.kind == .town, let h = TownIndex.shared.hit(key.id) { centre = (h.lat, h.lon, 30) }
            if key.kind == .thing, let t = ThingStore.shared.thing(key.id)?.thing {
                let q = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
                let small = ["landmark", "stay", "station", "spot"].contains(t.kindName)
                centre = (q.lat, q.lon, small ? 12 : 20)
            } else if key.kind == .thing, let h = ThingIndex.shared.hit(key.id) {
                centre = (h.lat, h.lon, 20)
            }
            if let c = centre {
                if Self.km(here.lat, here.lon, c.lat, c.lon) <= c.km { return .yes }
                let near = TownIndex.shared.nearest(lat: here.lat, lon: here.lon, km: 30)?.name
                return .no(near ?? land(w, p).map { w.places[$0].n } ?? "the sea")
            }
            // (its point not read yet: never the country's test. A town the read index does not hold, and a sight of
            // the old app's own sources, which no file here holds, keep their country's)
            if (key.kind == .town && !TownIndex.shared.ready) || (key.id.hasPrefix("wd:") && !ThingIndex.shared.ready) {
                if key.kind == .town { TownIndex.shared.load() } else { ThingIndex.shared.load() }
                return .unknown
            }
        }
        let at = land(w, p)
        return at == i ? .yes : .no(at.map { w.places[$0].n } ?? "the sea")
    }
    /// THE PLACE YOU STAND IN, with the coast's slack (film 235: the phone in New York was told it was in the sea;
    /// the world's shapes are drawn for the whole map, and their coasts run a few km off the real ones, so a city on
    /// the water fell outside its country). Off every shape, the land within 10 km counts, the nearest ring first.
    private func land(_ w: World, _ p: SIMD2<Float>) -> Int? {
        if let i = w.place(at: p) { return i }
        let here = EqualEarth.unproject(SIMD2(Double(p.x), Double(p.y)))
        for km in [2.5, 5, 10] {
            for a in stride(from: 0.0, to: 360, by: 30) {
                let r = a * .pi / 180
                let la = here.lat + km / 111 * cos(r)
                let lo = here.lon + km / (111 * max(cos(here.lat * .pi / 180), 0.05)) * sin(r)
                if let i = w.place(at: EqualEarth.project(lon: lo, lat: la)) { return i }
            }
        }
        return nil
    }
    /// the great-circle distance in km
    static func km(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let r = Double.pi / 180
        let a = sin((la2 - la1) * r / 2), b = sin((lo2 - lo1) * r / 2)
        let h = a * a + cos(la1 * r) * cos(la2 * r) * b * b
        return 2 * 6371 * asin(min(1, sqrt(h)))
    }

    /// sent: kept as Waiting to send until there is a server to send it to (one undo step)
    private func send(_ how: String) {
        guard let key = s.key else { return }
        Feel.tap()
        // (a kept key, never the phone's calendar: a Thai phone saved "2569-12-19", critic 19 Dec)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        var v = Verification(how: how, state: "waiting", when: f.string(from: Date()))
        if how == "other" {
            let t = reviewText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { Feel.refuse(); return }
            v.note = t
            reviewTyping = false
        }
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
            if m.authorizationStatus == .notDetermined { m.requestWhenInUseAuthorization() } else { look() }
        }
    }
    /// (10 Dec: the 12 s timeout ran from the tap, so it fired while Apple's prompt was still being read and
    /// a refusal then read as Can't find you; now the 12 s start when the phone starts looking)
    private var lookJob = 0
    private func look() {
        lookJob += 1
        let me = lookJob
        m.requestLocation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.lookJob == me else { return }
            self.finish(.none)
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
            else if st == .authorizedWhenInUse || st == .authorizedAlways { self.look() }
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
