import SwiftUI

/// THE REGION CARD'S STATE (6.7): which region, its name and its parents' line, how far it is out of the water
@MainActor
@Observable
final class RegionCardState {
    static let shared = RegionCardState()
    private(set) var key: PlaceKey?
    private(set) var name = ""
    private(set) var parents = ""
    /// the country it lies in (the map's place: Verify's shape test and the flag)
    private(set) var place: Int?
    /// an event stop's day, when the card is a collection's stop (D7)
    private(set) var day: String?
    /// 0 in the water to 1 out
    var p: CGFloat = 0
    /// stamped on this card (a tap on Stamped lifts it again); stamped before, Stamped refuses (Part 4.2.3)
    var stampedHere = false
    @ObservationIgnored var closedAt: CFTimeInterval = 0
    @ObservationIgnored private var closing = false
    /// open and still: the map grey under its glass (GreyUnder) goes off the moment it starts to fold
    /// (once it has landed, never by a time guessed for it: `p` says 1 from the first frame of its rise)
    var settled: Bool { landed && !closing }
    private var landed = false
    /// the water the card stands on (set once by the screen)
    @ObservationIgnored weak var water: Water?
    var isOpen: Bool { key != nil }
    /// the card is on the screen: from the frame it starts to come out of the water until it has gone back
    private(set) var shown = false

    /// out of the water (A6.11): the map never moves; the region stays darkened while the card is up
    func open(_ key: PlaceKey, name: String, parents: String, place: Int?, map: MapController, day: String? = nil) {
        guard self.key == nil, CACurrentMediaTime() - closedAt > 0.4 else { return }
        self.key = key; self.name = name; self.parents = parents; self.place = place; self.day = day
        stampedHere = false
        landed = false
        map.kept = place
        // (the map never moves as the card rises, A6.11; the lean, 25 Nov, taken out)
        p = 0
        Feel.tap()
        // THE WATER HIGHER THAN 25%: the card stands on the 25% water, so the water goes down first and the card
        // comes out of it once it is there (0.3 s later; coming at once, its buttons showed through the glass on the
        // way down)
        var wait = 0.0
        if map.placesMode, let w = water, w.stop == .half || w.stop == .full { w.go(.quarter); wait = 0.3 }
        // (never sooner than two frames: the card's view must be drawn once in the water before it rises; started on the
        // next turn of the loop, the view came in already risen, whole in one frame, 11 Dec film)
        wait = max(wait, 0.034)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.key == key else { return }
            self.shown = true
            withAnimation(Motion.reduce ? Motion.tight : .spring(response: 0.42 * Motion.slow, dampingFraction: 1)) { self.p = 1 } completion: { [weak self] in
                if let self, self.key == key, self.p > 0.99 { self.landed = true }
            }
        }
    }
    /// back into the water, every change kept
    /// `instant`: gone in this frame, no fold (a mode change moves nothing)
    func close(map: MapController, instant: Bool = false) {
        guard key != nil else { return }
        map.unlean()
        // (a set's place stays darkened while its card is up, as a region does; it is let go as the card goes)
        // (and a thing found by search on the towns' map)
        if map.markCollection != nil || key?.kind == .thing, map.thingPressed != nil { map.thingPressed = nil; map.needsFrame = true }
        if instant {
            closing = false
            closedAt = CACurrentMediaTime()
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { p = 0 }
            key = nil; map.kept = nil; shown = false
            return
        }
        // one close per card: a second touch while it folds no longer starts the 0.4 s over (that ate the next tap)
        guard !closing else { return }
        closing = true
        closedAt = CACurrentMediaTime()
        withAnimation(Motion.reduce ? Motion.tight : .spring(response: 0.30 * Motion.slow, dampingFraction: 1)) { p = 0 } completion: { [weak self] in
            guard let self else { return }
            self.closing = false
            guard self.closedAt > 0, self.p < 0.01 else { return }
            self.shown = false
            self.key = nil
            map.kept = nil
        }
    }
}

/// THE REGION CARD (6.7): Part 4.2's card without the book, standing on the 25% water: from the water's top up 12 pt,
/// Details | Verify?, 12 pt, Stamp | Wishlist, 12 pt, the name with its parents' line under it. It comes up out of the
/// water whole, at its own size with its words on it, from behind the water's top edge, and goes back down behind it
/// (23 Dec; it grew out of a dot and shrank into one, its words beside their middles all the way: nothing here grows
/// from a point); the column is Part 4.2's book width.
struct RegionCard: View {
    let map: MapController
    let water: Water
    @State private var card = RegionCardState.shared
    @State private var marks = MarkStore.shared
    @State private var details = DetailsState.shared
    @State private var tapAt: CFTimeInterval = 0
    /// the name's frame on screen: its page grows from it
    @State private var nameFrame: CGRect = .zero

    var body: some View {
        if let key = card.key {
            let L = water.layout
            let w = StampCard.Geometry(L: L, sheetTop: L.top(.quarter)).bookW
            let half = (w - 12) / 2
            let s = marks.state(key)
            // (over the water at history height when the journey is up, never on it)
            let base = (water.historyUp ? water.restTop(.quarter) : L.top(.quarter)) - 12 - Self.lift(map)
            let p = card.p
            // UNDER DETAILS OR VERIFY (the country card's A4.8): the water rising past its 25% top rises over Details |
            // Verify? in its first 56 pt; past that the name and Stamp | Wishlist ride up on it, 12 pt
            // over it, until the name is 12 pt under the head, and then the water rises over them. The card stood
            // still and the sheet covered it, the town's name and its lime Stamped showing through the glass (10 Dec)
            // (the water itself, never whether a sheet is open: closing Verify dropped the card back under the still
            // high glass for 0.3 s; 2 pt of give for the water's spring at rest)
            let waterTop = water.form().top
            let rise = max(0, base + 12 - waterTop - 2)
            let nameTop = base - 2 * (44 + 12) - 8 - nameFrame.height
            let up = min(max(0, rise - 56), max(0, nameTop - L.headBottom - 12))
            // how far down it all stands under the water's edge (Reduce Motion: in its place, fading)
            let sunk = Motion.reduce ? 0 : (1 - p) * (L.top(.quarter) - nameTop + 16)
            // (on its glass buttons each by its own spot, over Apple's photo)
            let lowerY = base - 22, upperY = base - 44 - 12 - 22 - up
            let at = { (right: Bool, y: CGFloat) -> CGPoint in CGPoint(x: L.W / 2 + (right ? 1 : -1) * (half + 12) / 2, y: y) }
            let four = [at(false, upperY), at(true, upperY), at(false, lowerY), at(true, lowerY)]
            let spot = { (right: Bool, y: CGFloat) -> Color in map.wordsInk(at: at(right, y), with: four) }
            // (its words straight on the map: white where the map under them is in night. Over the photo judged with the card's
            // buttons: "Algiers" was black for the pale road behind it, over four white ones, 25 Dec)
            let nameInk = map.plainInk(at: CGPoint(x: L.W / 2, y: base - 2 * (44 + 12) - 8 - 24 - up), with: four)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 12) {
                    button("Details", ink: spot(false, lowerY), grey: "region.details", w: half, live: s.stamped || s.wished) {
                        guard s.stamped || s.wished else { Feel.refuse(); return }
                        Feel.tap()
                        details.open(key, name: card.name, water: water)
                    }
                    // VERIFY (4.5): a region by its shape; live once it is stamped
                    button("Verify?", ink: spot(true, lowerY), grey: "region.verify", w: half, live: s.stamped) {
                        guard s.stamped, let place = card.place else { Feel.refuse(); return }
                        Feel.tap()
                        VerifyState.shared.open(key, name: card.name, place: place, water: water)
                    }
                }
                .position(x: L.W / 2, y: base - 22)
                // (their grey goes as the water takes them: it stayed on the map and showed through behind Details' rows
                // as two pink bands, 23 Dec)
                .environment(\.greyAway, rise > 1)
                HStack(spacing: 12) {
                    stampButton(s, ink: spot(false, upperY), key: key, w: half)
                    wishButton(s, ink: spot(true, upperY), key: key, w: half)
                }
                .position(x: L.W / 2, y: base - 44 - 12 - 22 - up)
                // (two lines each at most, held by their bottom over Stamp | Wishlist: a big type size grows them up,
                // never down over the buttons)
                VStack(spacing: 2) {
                    // (at the country card's name size: Tirol's card named it at body size under Austria's title-size
                    // card, two cards of one app in two hands, 2 Dec walk)
                    // (never cut with dots: a long heritage name lost its town; never smaller either, a long name
                    // takes more lines at the one size, and a name past a hundred letters its short form, its page
                    // saying it whole)
                    Text(PlacePageState.curled(card.name.count > 100 ? CollectionStore.Item.short(card.name) : card.name))
                        .font(.title2.weight(.semibold)).foregroundStyle(nameInk)
                        .lineLimit(5)
                    if !card.parents.isEmpty {
                        // (black or white as the name is, a size smaller: a grey line stood lost on the map at night,
                        // grey on grey, 11 Dec; words are black or white)
                        Text(PlacePageState.curled(card.parents)).font(.subheadline)
                            .foregroundStyle(nameInk).lineLimit(2)
                    }
                }
                .multilineTextAlignment(.center)
                // (its tap is the words' own box, never the card's whole width: the map beside a short name opened the
                // page when the tap should close the card, 2 Dec)
                .contentShape(Rectangle())
                .frame(width: w + 32)
                .fixedSize(horizontal: false, vertical: true)
                // THE NAME OPENS ITS PAGE (16): as the hold menu's Open its page, grown from the name (your own places
                // have no page)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { nameFrame = $0 }
                .onTapGesture { openPage(key) }
                .frame(width: w + 32, height: 160, alignment: .bottom)
                .position(x: L.W / 2, y: base - 2 * (44 + 12) - 8 - 80 - up)
            }
            .frame(width: L.W, height: L.H, alignment: .topLeading)
            .offset(y: sunk)
            .opacity(Motion.reduce ? Double(p) : 1)
            // (nothing of it shows under the water: drawn only above the water's edge, as the passport)
            .mask(alignment: .top) { Rectangle().frame(height: max(0, waterTop)).ignoresSafeArea() }
            // (up and down with Apple's map as the camera flies, never a jump)
            .animation(Motion.quick, value: map.onApple)
            // the card's words up to the size its 44 pt buttons still hold on one line
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .allowsHitTesting(p > 0.98)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(card.name), \(card.parents)")
        }
    }

    /// APPLE'S CREDIT CLEAR (3 Dec): over Apple's map its Maps mark and Legal stand just above the water, and the card's
    /// Details | Verify? stood on them, Legal half hidden; the card stands that much higher there, nothing over the credit
    static func lift(_ map: MapController) -> CGFloat { map.onApple ? 22 : 0 }

    private func button(_ word: String, ink: Color, grey: String, w: CGFloat, live: Bool, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(word)
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(ink.opacity(live ? 1 : 0.5))
                .contentTransition(.identity)
                .frame(width: w, height: 44)
                .glassEffect(Glass.see.interactive(), in: .capsule)
                // (Details and Verify? bent a stamped neighbour's lime into themselves, as on the country card, 11 Dec)
                .greysMap(grey, now: true, on: card.settled, quick: true)
        }
        .buttonStyle(.plain)
    }

    private func openPage(_ key: PlaceKey) {
        guard key.kind != .yours, let place = card.place, let w = map.world, w.places.indices.contains(place) else { return }
        let cc = w.places[place].id, country = w.places[place].n
        let what: String
        switch key.kind {
        case .town: what = card.parents.isEmpty ? "Town in \(country)" : "Town in \(card.parents)"
        case .region: what = "Region of \(country)"
        default: what = card.parents
        }
        // (a region on its country's region map: its level's own word and its code, as the hold menu gives them, 25 Nov:
        // Lisboa's page said "Region of Portugal" and had no words, where its hold menu's page says "District of Portugal")
        if key.kind == .region, let sc = map.regionScene, sc.place == place {
            let word = RegionCatalog.shared.used(sc.id).first { $0.row == sc.row }.map { RegionsMenuModel.word($0.level.one) } ?? "region"
            let code = RegionCatalog.shared.file(sc.id, row: sc.row)?.units.first { $0.id == key.id }?.code
            PlacePageState.shared.open(key, name: card.name, what: "\(word.prefix(1).uppercased() + word.dropFirst()) of \(country)",
                                       country: sc.id, code: code, from: nameFrame)
            return
        }
        PlacePageState.shared.open(key, name: card.name, what: what, country: cc, from: nameFrame)
    }

    private func stampButton(_ s: MarkState, ink: Color, key: PlaceKey, w: CGFloat) -> some View {
        Button {
            // a quick second tap is the same press (it used to stamp and take the stamp off again)
            guard CACurrentMediaTime() - tapAt > 0.35 else { return }
            tapAt = CACurrentMediaTime()
            if !s.stamped {
                Feel.stamp()
                Task {
                    // with every parent above it (A6.12)
                    if key.kind == .town {
                        let cc = String(key.id.prefix { $0 != "/" })
                        let at = map.townScenes[cc].flatMap { s in s.index[key.id].map { s.at[$0] } }
                        await TownStamps.stamp(key, name: card.name, cc: cc, source: .hand, place: card.place, at: at)
                    } else if let sc = map.regionScene, let u = sc.unitIDs.firstIndex(of: key.id) {
                        await RegionStamps.stamp(u, in: sc, source: .hand)
                    } else if key.kind == .thing, let place = card.place, let w = map.world {
                        // a thing stamps its country too; a collection's stop that has been gets its day as a visit (D7)
                        let cc = w.places[place].id.lowercased()
                        let at = ThingStore.shared.thing(key.id)?.1.at
                        await TownStamps.stamp(key, name: card.name, cc: cc, source: .hand, place: place, at: at,
                                               day: CollectionStore.pastDay(card.day))
                    } else if let o = OwnPlaces.shared.place(key.id), o.key == key {
                        // (your own place stamps its country with it, as Quick add's tap does: from its card it went
                        // alone, the country left empty and World not moving, 18 Dec critic)
                        await MarkStore.shared.stamp(key, name: card.name, cc: o.cc)
                    } else {
                        await MarkStore.shared.stamp(key, name: card.name)
                    }
                    card.stampedHere = true
                }
            } else {
                // one meaning everywhere, as the country card's: a tap on Stamped always takes the stamp off, the
                // undo drop puts it back
                Feel.lift()
                Task {
                    if key.kind == .town { await TownStamps.unstamp(key, name: card.name, cc: String(key.id.prefix { $0 != "/" })) }
                    else if let sc = map.regionScene, let u = sc.unitIDs.firstIndex(of: key.id) { await RegionStamps.unstamp(u, in: sc) }
                    else { await MarkStore.shared.unstamp(key, name: card.name) }
                    card.stampedHere = false
                }
            }
        } label: {
            Text(s.stamped ? "Stamped" : "Stamp")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(s.stamped ? Palette.white : ink)
                .contentTransition(.identity)
                .frame(width: w, height: 44)
                // (STAMPED IS THE APP'S BLACK, white words, in one frame: lime was the fill here, against the rule that what fills
                // in is black, never green, 26 Nov; and no black words on a lime button, 14 Sep)
                .animation(nil) { $0.background { Capsule().fill(s.stamped ? Palette.ink : .clear) } }
                .glassEffect(Glass.see.interactive(), in: .capsule)
                .greysMap("region.stamp", now: true, on: !s.stamped && card.settled, quick: true)
        }
        .buttonStyle(.plain)
    }

    private func wishButton(_ s: MarkState, ink: Color, key: PlaceKey, w: CGFloat) -> some View {
        // a place you have been is never on your wishlist (Q4.4), the same on every card
        let blocked = s.stamped
        return Button {
            if blocked { Feel.refuse(); return }
            guard CACurrentMediaTime() - tapAt > 0.35 else { return }
            tapAt = CACurrentMediaTime()
            Task {
                if s.wished {
                    await MarkStore.shared.unwish(key, name: card.name); Feel.lift()
                } else {
                    // a stop still to come is wished with its day (D7)
                    let when = CollectionStore.upcoming(card.day) ? card.day : nil
                    await MarkStore.shared.wish(key, name: card.name, when: when); Feel.tap()
                }
            }
        } label: {
            Text("Wishlist")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(s.wished ? Color.white : blocked ? ink.opacity(0.5) : ink)
                .contentTransition(.identity)
                .frame(width: w, height: 44)
                .glassEffect((s.wished ? Glass.see.tint(Palette.blue) : Glass.see).interactive(), in: .capsule)
                .greysMap("region.wish", now: true, on: !s.wished && card.settled, quick: true)
        }
        .buttonStyle(.plain)
    }
}
