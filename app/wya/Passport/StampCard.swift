import SwiftUI

/// THE STAMPING CARD'S STATE (Part 4.2): which place, where the finger was, how far it is open, and what this card did
@MainActor
@Observable
final class CardState {
    static let shared = CardState()
    private(set) var place: Int?
    private(set) var at: CGPoint = .zero
    /// 0 closed (a point under the finger) to 1 open
    var p: CGFloat = 0
    /// the passport's order when the card opened (the stamped countries, oldest first)
    var order: [String] = []
    /// the place was stamped on this card (a tap on Stamped then lifts it again); stamped before it refuses
    var stampedHere = false
    /// THE STAMP IN FLIGHT (A4.4): `travel` 0 at the button to 1 above its slot, then `press` 1.25 to 1
    var flying = false
    var travel: CGFloat = 1
    var press: CGFloat = 1.25
    var landing = false

    /// the test driver's slow motion for frame checks (1 = real speed; simulator only)
    static var slow: Double = 1
    /// stamp it: the stamp travels from the button and presses onto the page; the stamp haptic on the real contact.
    /// The flying stamp is put in place at the button first and moves from the next frame: started in the same update
    /// it was inserted in, SwiftUI drew it already landed and there was no flight at all
    func land() {
        flying = true
        travel = 0
        press = 1.25
        let k = Self.slow
        DispatchQueue.main.async { [weak self] in
            guard let self, self.flying else { return }
            withAnimation(.spring(response: 0.30 * k, dampingFraction: 1)) { self.travel = 1 } completion: { [weak self] in
                guard let self, self.flying else { return }
                withAnimation(.spring(response: 0.12 * k, dampingFraction: 1)) { self.press = 1 } completion: { [weak self] in
                    guard let self, self.flying else { return }
                    // (felt and heard, a real stamp's sound, on the same contact: Feel.stamp)
                    Feel.stamp()
                    self.flying = false
                }
            }
        }
    }
    /// lift it back (Stamped tapped on the card that made it): up to 1.25, then back along the arc into the button
    /// (put in place on the page first, moving from the next frame, as land)
    func lift(then done: @escaping () -> Void) {
        flying = true
        travel = 1
        press = 1
        Feel.lift()
        let k = Self.slow
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: 0.12 * k, dampingFraction: 1)) { self.press = 1.25 } completion: { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.26 * k, dampingFraction: 1)) { self.travel = 0 } completion: {
                    // (still flying until `done` has taken the stamp off and the page's order is the new one: it said
                    // false first, and the stamp stood in its slot again for the write's few frames)
                    done()
                }
            }
        }
    }
    /// A4.7: the outline of where this place's stamp would sit, drawn along its own length (0 to 1)
    var ghost: CGFloat = 0
    @ObservationIgnored private var ghostHide: DispatchWorkItem?
    /// draw it (0.35 s), hold it 1.2 s after the tap, undraw it (0.3 s); a tap while it shows holds it again
    func showGhost() {
        ghostHide?.cancel()
        withAnimation(.smooth(duration: 0.35)) { ghost = 1 }
        let w = DispatchWorkItem { [weak self] in withAnimation(.smooth(duration: 0.3)) { self?.ghost = 0 } }
        ghostHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 + 1.2, execute: w)
    }
    @ObservationIgnored var closedAt: CFTimeInterval = 0
    /// A4.8: while Details (or Verify) is up the card keeps the size and place it had (nothing gets smaller): the
    /// water's top when it rose, which the geometry keeps using
    var heldTop: CGFloat?
    /// the water's top the card was laid out for when it sent the water down to make room (until it is there)
    var goingTop: CGFloat?

    var isOpen: Bool { place != nil }
    /// the card is on the screen: from the frame it starts to grow (after the water has made room) until it has
    /// folded away
    private(set) var shown = false
    @ObservationIgnored private var closing = false
    /// open and still (not growing, folding or playing its hint): where its controls stand is where they are, so the
    /// map's grey under them goes off the moment it starts to fold, where they were (GreyUnder)
    var settled: Bool { p > 0.999 && !closing }

    func open(_ i: Int, at point: CGPoint, map: MapController, water: Water? = nil) {
        // one press, one job: the touch that closed a card never opens another (Appendix A.4)
        guard place == nil, CACurrentMediaTime() - closedAt > 0.4 else { return }
        Sound.prepare()
        // (its Details' Provinces read now, so they are there when Details opens, D14)
        if let w = map.world, i < w.places.count { DetailsRegions.prefetch(w.places[i].id.lowercased()) }
        // WHEN IT DOES NOT FIT (4.2.2): the book would be under 300 pt (at 50% it never fits on any phone): the water
        // goes to the highest stop that leaves it 300 or more, and the card starts 0.1 s after the water starts. The
        // card never shrinks to fit a high sheet
        if let water {
            let L = water.layout
            let fits: (Water.Stop) -> Bool = { StampCard.Geometry(L: L, sheetTop: water.y($0)).bookH >= 300 }
            if !fits(water.stop) || water.stop == .full {
                let to: Water.Stop = fits(.quarter) ? .quarter : .closed
                water.go(to)
                // laid out for where the water is going, so it never grows as the water goes down
                goingTop = water.y(to)
            }
        }
        place = i
        // THE PASSPORT COMES FROM WHERE IT IS KEPT: it grows out of the plus, the passport tool's home, on the same
        // arc, and goes back into it; the place keeps its darkening
        if let L = water?.layout { at = CGPoint(x: L.rightX, y: L.headY) } else { at = point }
        stampedHere = false
        landing = false
        map.kept = i
        // (the map never moves as the card rises: no movement of the map over a card; the lean toward the place,
        // 25 Nov, taken out)
        p = 0
        Task {
            order = await MarkStore.shared.passportOrder()
            // NOTHING CLASHES: when the water has to go down first, the card only starts growing once the water's
            // edge is below where the card will end, so the growing card and the falling water never cross (the
            // book's 0.1 s overlap did exactly that) (the same when the water is still on its way to its stop for any
            // other reason, e.g. the Stamped list closing into 25%: the card waits for it)
            if let water {
                let to = goingTop ?? water.y(water.stop)
                let start = CACurrentMediaTime()
                while abs(water.form().top - to) > 1, CACurrentMediaTime() - start < 1.0 {
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
            guard place == i else { return }
            Feel.tap()
            shown = true
            withAnimation(.spring(response: 0.42 * Self.slow, dampingFraction: 1)) { p = 1 }
            // THE FIRST-TIME HINT (P01 §22): left open and untouched, the card starts back toward where it goes when
            // a tap outside closes it, and comes back, once; never words
            try? await Task.sleep(for: .milliseconds(2500))
            guard place == i, !closing, p > 0.99, Hints.shared.cardDue else { return }
            Hints.shared.playedCard()
            withAnimation(.smooth(duration: 0.35)) { p = 0.9 } completion: { [self] in
                guard place == i, !closing else { return }
                withAnimation(.smooth(duration: 0.35)) { p = 1 }
            }
        }
    }

    /// back into the point it came from, every change kept (no Save: closing keeps, the undo drop takes it back)
    /// `instant`: gone in this frame, no fold
    func close(map: MapController, instant: Bool = false) {
        guard place != nil else { return }
        map.unlean()
        // (closed once by you: its hint has nothing to show)
        if !instant { Hints.shared.usedCardClose() }
        if instant {
            closing = false
            closedAt = CACurrentMediaTime()
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { p = 0 }
            place = nil; heldTop = nil; goingTop = nil; ghost = 0; map.kept = nil; shown = false
            return
        }
        guard !closing else { return }
        // a card still waiting for the water to make room was never seen: it goes at once, and the touch that sent it
        // away may open the next one (a second tap on a place had been eaten by the 0.4 s rule)
        if p == 0 {
            place = nil; heldTop = nil; goingTop = nil; ghost = 0; map.kept = nil; shown = false
            return
        }
        // one close per card: a second touch while it folds no longer starts the 0.4 s over (that ate the tap after it)
        closing = true
        closedAt = CACurrentMediaTime()
        withAnimation(.spring(response: 0.30, dampingFraction: 1)) { p = 0 } completion: { [weak self] in
            guard let self else { return }
            self.closing = false
            guard self.closedAt > 0, self.p < 0.01 else { return }
            self.shown = false
            self.place = nil
            self.heldTop = nil
            self.goingTop = nil
            self.ghost = 0
            map.kept = nil
        }
    }
}

/// THE STAMPING CARD (Part 4.2): the place's name, Stamp | Wishlist, your passport open on the page where its stamp
/// is (or would go), Details | Verify?, one straight mirror-symmetrical column in the open map; the map never moves.
/// As built by rules: the glass tints change in one frame (no fronts); haptics only (no sounds).
struct StampCard: View {
    let map: MapController
    let water: Water
    @State private var card = CardState.shared
    @State private var marks = MarkStore.shared
    @State private var details = DetailsState.shared
    @State private var verify = VerifyState.shared
    /// the narrowest a button pair's capsule goes: and whole at any book size; the pair stands wider than the book
    /// then
    @ScaledMetric(relativeTo: .body) private var pillMin: CGFloat = 104
    @State private var wishTapAt: CFTimeInterval = 0
    @State private var stampTapAt: CFTimeInterval = 0
    /// the name's frame on screen: its page grows from it
    @State private var nameFrame: CGRect = .zero
    /// what the Verify? button reads for this card's place (Verify? / In process / Verified)
    @State private var proofWord = "Verify?"
    /// the card's centre on the screen less its centre in its own space (ArcPlace's grey)
    @State private var greyShift: CGSize = .zero

    var body: some View {
        if let i = card.place, let w = map.world {
            let L = water.layout
            let waterTop = water.form().top
            // (over Apple's map the card stands clear of its credit, as a region's card: RegionCard.lift)
            let g = Geometry(L: L, sheetTop: (card.heldTop ?? card.goingTop ?? waterTop) - RegionCard.lift(map))
            // A4.8: the water rising from where it was to the book's bottom edge takes Details | Verify? into their
            // edge points on that edge (r 0 to 1): centre up 34 pt, scale 1 - r; their bottom never under the water
            let bookBottom = g.mid.y + g.bookH / 2 + 28
            let r: CGFloat = card.heldTop.map { h in max(0, min(1, (h - waterTop) / max(1, h - bookBottom))) } ?? 0
            let detailsUp = details.isOpen || verify.isOpen
            // THE CARD GOES BACK: once the bottom pair has gone, the name, Stamp | Wishlist and the book stay at
            // their own size and the water rises over them; at full they have gone under it
            let id = w.places[i].id
            let key = PlaceKey.country(id)
            let state = marks.state(key)
            let p = card.p
            // the column grows out of the finger on one arc (A4.1): position and scale from one progress, animated
            // along the arc itself (ArcPlace), not on a straight line between the two ends
            let c = CGPoint(x: g.mid.x, y: g.mid.y)
            // from the plus the way is straight down and in: an arc bowed upward ran the growing card across the
            // head's dot, and nothing may cross anything
            let ctrl = CGPoint(x: (card.at.x + c.x) / 2, y: (card.at.y + c.y) / 2)
            let half = max((g.bookW - 12) / 2, pillMin)
            // THE PASSPORT GETS SMALLER: nothing is cut in half by a straight edge; while Details or Verify holds the card,
            // the book shrinks from its top edge so its foot stays 12 pt above the rising water, never sliced by it
            let bookTop = c.y - (168 + g.bookH) / 2 + 112
            let fit: CGFloat = card.heldTop == nil ? 1 : max(0.3, min(1, (waterTop - 12 - bookTop) / g.bookH))
            VStack(spacing: 12) {
                nameCapsule(w.places[i].n, width: g.nameW)
                    // THE NAME OPENS ITS PAGE (16): as the hold menu's Open its page, grown from the name
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { nameFrame = $0 }
                    .onTapGesture {
                        PlacePageState.shared.open(key, name: w.places[i].n, country: w.places[i].id, from: nameFrame)
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens its page")
                HStack(spacing: 12) {
                    stampButton(state, key: key, name: w.places[i].n, w: half)
                    wishButton(state, key: key, name: w.places[i].n, w: half)
                }
                .fixedSize()
                PassportPage(id: id, order: card.order, hidden: card.flying ? id : nil,
                             size: CGSize(width: g.bookW, height: g.bookH))
                    // (the map grey under the page, and no diamond on its stamps: on France's card Spain's lime and
                    // Algeria's ran through the lower half of the page and under the stamps, 11 Dec; the passport's
                    // own page has had this since the morning, the card's page was missed)
                    .greysMap("card.page", radius: g.bookW * 0.036 * fit, left: 0, hidesMarks: true, now: true, on: card.settled)
                    .scaleEffect(fit, anchor: .top)
                HStack(spacing: 12) {
                    detailsButton(state, key: key, name: w.places[i].n, w: half, words: r < 0.4)
                    verifyButton(state, key: key, name: w.places[i].n, place: i, w: half, words: r < 0.4)
                }
                .fixedSize()
                .scaleEffect(max(0.001, 1 - r))
                .offset(y: -34 * r - g.bookH * (1 - fit))
                .allowsHitTesting(r < 0.01 && !detailsUp)
            }
            .frame(width: g.bookW)
            // the page as the passport is now: a stamp taken back by the undo drop (or put back) while the card is
            // open leaves or comes back on the page too, never a stamp drawn for a place no longer stamped
            // (keyed on this place's stamp as well: `changes` counts writes, not undos and redos)
            .task(id: "\(marks.version)|\(state.stamped)") {
                let now = await MarkStore.shared.passportOrder()
                if !card.flying, now != card.order { card.order = now }
            }
            // Details closed and the water back where it was: the card follows the water again
            .onChange(of: !water.details && abs(waterTop - (card.heldTop ?? waterTop)) < 0.5) { _, back in
                if back { card.heldTop = nil }
            }
            .onChange(of: abs(waterTop - (card.goingTop ?? waterTop)) < 0.5) { _, there in
                if there { card.goingTop = nil }
            }
            // with Details up, a tap on the card closes Details only, back to the card (4.4.1)
            .overlay {
                if detailsUp {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { details.close(water: water); verify.close(water: water) }
                }
            }
            // A4.4: the stamp comes out of the Stamp button's centre, travels on one arc to above its slot growing to
            // 1.25, then presses down to 1 (no dip below 1); drawn in front of the button and the page
            .overlay(alignment: .topLeading) {
                if card.flying, let ui = StampArt.image(id),
                   let at = PassportPage.placement(of: id, order: card.order, size: CGSize(width: g.bookW, height: g.bookH)) {
                    let top: CGFloat = 44 + 12 + 44 + 12
                    let from = CGPoint(x: half / 2, y: 44 + 12 + 22)
                    let to = CGPoint(x: at.center.x, y: top + at.center.y)
                    Image(uiImage: ui)
                        .resizable()
                        .frame(width: at.size.width, height: at.size.height)
                        .rotationEffect(.degrees(at.turn))
                        .scaleEffect(card.press / 1.25)
                        .modifier(ArcPlace(t: card.travel, from: from, ctrl: Self.control(from, to), to: to, scaleTo: 1.25))
                        .allowsHitTesting(false)
                }
                // A4.7: where the stamp would go, a solid 1.5 pt black 50% line round the stamp's own box at its slot
                // and turn, drawn from its top clockwise; never saved, never shown in the book otherwise
                if card.ghost > 0, !state.stamped,
                   let at = PassportPage.placement(of: id, order: card.order + [id], size: CGSize(width: g.bookW, height: g.bookH)) {
                    let top: CGFloat = 44 + 12 + 44 + 12
                    TopFirstRect()
                        .trim(from: 0, to: card.ghost)
                        .stroke(Palette.ink.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                        .frame(width: at.size.width, height: at.size.height)
                        .rotationEffect(.degrees(at.turn))
                        .position(x: at.center.x, y: top + at.center.y)
                        .allowsHitTesting(false)
                }
            }
            // (the card stays where it is at its own size, never shrinking: the rising water goes over it, its top,
            // the name and Stamped | Wishlist, still showing above the water at 50%; F50, F60)
            // (where its centre stands on the screen: the arc's points are in the card's own space, the map's grey in
            // the screen's; the difference carries the grey with the card exactly)
            .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: {
                greyShift = CGSize(width: $0.x - c.x, height: $0.y - c.y)
            }
            .modifier(ArcPlace(t: p, from: card.at, ctrl: ctrl, to: c, grey: "card", greyShift: greyShift))
            .animation(Motion.quick, value: map.onApple)
            // (in the screen's own space, after the card is placed: its wide button pairs never cut, and its fold away
            // under a rising water cut too)
            .mask(alignment: .top) { Rectangle().frame(height: max(0, waterTop)) }
            // (touchable while any of it shows above the water)
            .allowsHitTesting(p > 0.98 && waterTop - 12 > g.mid.y - (168 + g.bookH) / 2)
        }
    }

    // MARK: the controls

    private func nameCapsule(_ name: String, width: CGFloat) -> some View {
        // (set as type: Côte d’Ivoire, the stored name unchanged)
        Text(PlacePageState.curled(name))
            .font(.title2.weight(.semibold))
            .foregroundStyle(map.wordsInk(at: CGPoint(x: map.view.width / 2, y: map.view.height / 2)))
            .multilineTextAlignment(.center)
            // one line: the card's rows are laid out for a 44 pt name, and a second line put the stamp's slot and its
            // landing 12 pt off
            .lineLimit(1)
            // just the name: no glass box round it
            .frame(minHeight: 44)
            // (its tap is the name's own box, 44 pt tall, never the card's whole width: the map beside a short name
            // opened the page when the tap should close the card, 2 Dec)
            .contentShape(Rectangle())
            // (the screen's width, wider than the book it stands over: in the book's width a long name was cut,
            // 'Saint Vincent and the Grena...', 3 Dec)
            .frame(width: width)
    }

    // (the card's buttons are clear Liquid Glass, as the region card's: the map behind a country's card is out of focus,
    // so their words read without frost; 25 Nov, frost only where it is needed)
    private func stampButton(_ s: MarkState, key: PlaceKey, name: String, w: CGFloat) -> some View {
        Button {
            stampTap(s, key: key, name: name)
        } label: {
            Text(s.stamped ? "Stamped" : "Stamp")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(s.stamped ? Palette.white : map.wordsInk(at: CGPoint(x: map.view.width / 2, y: map.view.height / 2)))
                .contentTransition(.identity)
                .frame(width: w, height: 44)
                // (STAMPED IS THE APP'S BLACK, white words, in one frame: lime was the fill here, against the rule that what fills
                // in is black, never green, 26 Nov; and no black words on a lime button, 14 Sep)
                .animation(nil) { $0.background { Capsule().fill(s.stamped ? Palette.ink : .clear) } }
                .glassEffect(Glass.see.interactive(), in: .capsule)
                // (off, the map's lime under it never makes it look stamped)
                .greysMap("card.stamp", now: true, on: !s.stamped && card.settled)
        }
        .buttonStyle(.plain)
        #if DEBUG
        // the test driver's `cardtap stamp|wish`: the card's own buttons, through the same code as a tap
        .onAppear { CardTest.stamp = { stampTap(MarkStore.shared.state(key), key: key, name: name) } }
        #endif
    }

    private func stampTap(_ s: MarkState, key: PlaceKey, name: String) {
        // a double tap is one tap (the second came during the write and stamped and lifted in one go)
        let now = CACurrentMediaTime()
        guard now - stampTapAt > 0.35 else { return }
        stampTapAt = now
        if !s.stamped {
            Feel.tap()
            // flying from the tap (the write first, then the landing): a tap meanwhile is refused, never a lift
            card.flying = true
            Task {
                await MarkStore.shared.stamp(key, name: name)
                card.stampedHere = true
                card.order = await MarkStore.shared.passportOrder()
                card.land()
            }
        } else {
            // ONE MEANING EVERYWHERE: a tap on Stamped always takes the stamp off, its visits with it, and the undo
            // drop puts all of it back the stamp still on its way down: felt as refused, not silently ignored
            guard !card.flying else { Feel.refuse(); return }
            card.lift {
                Task {
                    await MarkStore.shared.unstamp(key, name: name)
                    card.stampedHere = false
                    card.order = await MarkStore.shared.passportOrder()
                    card.flying = false
                }
            }
        }
    }

    private func wishButton(_ s: MarkState, key: PlaceKey, name: String, w: CGFloat) -> some View {
        // a place you have been is never on your wishlist (Q4.4:), the same on every card
        let blocked = s.stamped
        return Button {
            if blocked { Feel.refuse(); return }
            // a quick second tap is the same press (it used to wish and unwish again)
            guard CACurrentMediaTime() - wishTapAt > 0.35 else { return }
            wishTapAt = CACurrentMediaTime()
            Task {
                if s.wished {
                    card.showGhost()
                    await MarkStore.shared.unwish(key, name: name); Feel.lift()
                } else {
                    card.showGhost()
                    await MarkStore.shared.wish(key, name: name); Feel.tap()
                }
            }
        } label: {
            Text("Wishlist")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(s.wished ? Color.white : blocked ? map.wordsInk(at: CGPoint(x: map.view.width / 2, y: map.view.height / 2)).opacity(0.5) : map.wordsInk(at: CGPoint(x: map.view.width / 2, y: map.view.height / 2)))
                .frame(width: w, height: 44)
                .glassEffect((s.wished ? Glass.see.tint(Palette.blue) : Glass.see).interactive(), in: .capsule)
                // (France's Wishlist bent Spain's lime into itself, 11 Dec)
                .greysMap("card.wish", now: true, on: !s.wished && card.settled)
        }
        .buttonStyle(.plain)
        // (on the wishlist it says so, as its blue does)
        .accessibilityAddTraits(s.wished ? .isSelected : [])
    }

    /// VERIFY? (4.5): live once the place is stamped; reads Verify? / In process / Verified from the stamp's proof
    private func verifyButton(_ s: MarkState, key: PlaceKey, name: String, place: Int, w: CGFloat, words: Bool) -> some View {
        Button {
            guard s.stamped, !card.flying else { Feel.refuse(); return }
            card.heldTop = water.form().top
            verify.open(key, name: name, place: place, water: water)
        } label: {
            Text(words ? proofWord : " ")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(map.wordsInk(at: CGPoint(x: map.view.width / 2, y: map.view.height / 2)).opacity(s.stamped ? 1 : 0.5))
                .contentTransition(.identity)
                .animation(Motion.quick, value: words)
                .animation(Motion.quick, value: proofWord)
                .frame(width: w, height: 44)
                .glassEffect(Glass.see.interactive(), in: .capsule)
                .greysMap("card.verify", now: true, on: card.settled)
        }
        .buttonStyle(.plain)
        .task(id: "\(key)-\(marks.version)-\(s.stamped)") {
            proofWord = s.stamped ? (await MarkStore.shared.verification(key))?.word ?? "Verify?" : "Verify?"
        }
    }

    /// DETAILS (4.4): live once the place is stamped (a wished place's details come with 4.4.5); the card stays as it
    /// is and the water rises over the book's lower part (A4.8)
    private func detailsButton(_ s: MarkState, key: PlaceKey, name: String, w: CGFloat, words: Bool) -> some View {
        Button {
            // live once the place is stamped or wished (a wished place's Details are 4.4.5's)
            guard s.stamped || s.wished, !card.flying else { Feel.refuse(); return }
            card.heldTop = water.form().top
            details.open(key, name: name, water: water)
        } label: {
            Text(words ? "Details" : " ")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(map.wordsInk(at: CGPoint(x: map.view.width / 2, y: map.view.height / 2)).opacity(s.stamped || s.wished ? 1 : 0.5))
                .contentTransition(.identity)
                .animation(Motion.quick, value: words)
                .frame(width: w, height: 44)
                .glassEffect(Glass.see.interactive(), in: .capsule)
                // (Details stood half lime over Spain on France's card, 11 Dec)
                .greysMap("card.details", now: true, on: card.settled)
        }
        .buttonStyle(.plain)
    }

    // MARK: the geometry (Part 4.2.2)

    struct Geometry {
        let bookW: CGFloat, bookH: CGFloat, mid: CGPoint
        /// the name's line: the screen less 16 pt each side (it stands above the book, clear of the head's circles and
        /// the zoom column), so a long name keeps one line whole at its one size
        let nameW: CGFloat
        init(L: Layout, sheetTop: CGFloat) {
            nameW = L.W - 32
            let room = L.room(sheetTop: sheetTop)
            let fixed: CGFloat = 44 + 12 + 44 + 12 + 12 + 44
            var h = min(420, room.upperBound - room.lowerBound - fixed)
            // never wider than the screen less 64, nor reaching the zoom column (12 pt clear of it)
            let maxW = min(L.W - 64, 2 * (L.W - 16 - 44 - 12 - L.W / 2))
            if h * 0.704 > maxW { h = maxW / 0.704 }
            bookH = max(200, h); bookW = bookH * 0.704
            let above: CGFloat = 44 + 12 + 44 + 12, below: CGFloat = 12 + 44
            let lo = room.lowerBound + above + bookH / 2, hi = room.upperBound - below - bookH / 2
            let bookMid = min(max(L.H / 2, lo), max(lo, hi))
            // the column's centre: the book's centre moved by the difference between what is above and below it
            mid = CGPoint(x: L.W / 2, y: bookMid + (below - above) / 2)
        }
    }

    /// the arc's control point: the middle of the way moved 30% of its length to the upper side (A4.1)
    static func control(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let dx = b.x - a.x, dy = b.y - a.y, len = max(1, hypot(dx, dy))
        var n = CGPoint(x: -dy / len, y: dx / len)
        if n.y > 0 { n = CGPoint(x: -n.x, y: -n.y) }
        return CGPoint(x: m.x + n.x * 0.3 * len, y: m.y + n.y * 0.3 * len)
    }
    static func quad(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
    }
}

/// a stamp's tap, only where it has one (the book)
struct StampTap: ViewModifier {
    let act: (() -> Void)?
    func body(content: Content) -> some View {
        if let act {
            // (VoiceOver's double tap is its own action: through the tap alone it was refused, activate gave false)
            content.contentShape(Rectangle()).onTapGesture(perform: act).accessibilityAddTraits(.isButton)
                .accessibilityAction { act() }
        } else {
            content
        }
    }
}

/// one row of a stamp's hold menu
struct StampMenuItem: Identifiable {
    let title: String
    var destructive = false
    let act: () -> Void
    var id: String { title }
}

/// Apple's menu on a stamp, only where it has one (the book; never the card's page)
struct StampHold: ViewModifier {
    let items: [StampMenuItem]?
    /// the menu's title, the place's name (11.2)
    var title = ""
    func body(content: Content) -> some View {
        if let items {
            content.contextMenu {
                Section(title) {
                    ForEach(items) { m in Button(m.title, role: m.destructive ? .destructive : nil, action: m.act) }
                }
            }
        } else {
            content
        }
    }
}

/// a rectangle drawn from the middle of its top edge clockwise, so a trim draws it from the top (A4.7)
struct TopFirstRect: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// ONE OBJECT ON ONE ARC: its centre on the quadratic curve from `from` through `ctrl` to `to`, and its scale from
/// `scaleFrom` to `scaleTo`, both from one progress t that SwiftUI animates (so the path is the arc itself, never the
/// straight line between its ends)
struct ArcPlace: ViewModifier, Animatable {
    var t: CGFloat
    let from: CGPoint
    let ctrl: CGPoint
    let to: CGPoint
    var scaleFrom: CGFloat = 0
    var scaleTo: CGFloat = 1
    /// the map's grey under the controls it carries goes with it (GreyUnder's groups): all there only in the last
    /// quarter of the way, so it is never left standing where the card was
    var grey: String? = nil
    var greyShift: CGSize = .zero
    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }
    func body(content: Content) -> some View {
        let k = max(0, min(1, t))
        if let grey {
            // (the grey goes with the card, moved and scaled as it is, and only in the last tenth of the way, where it
            // hardly moves: the map is drawn a frame or two before the card's frame lands, and on the fold, 50 pt a
            // frame, grey left any longer stood as pills a step behind the buttons)
            let e = max(0, min(1, (k - 0.9) / 0.1))
            let q = StampCard.quad(from, ctrl, to, k), d = greyShift
            GreyUnder.shared.setGroup(grey, .init(k: Float(e * e * (3 - 2 * e)), from: CGPoint(x: to.x + d.width, y: to.y + d.height),
                                                  at: CGPoint(x: q.x + d.width, y: q.y + d.height),
                                                  scale: max(0.001, scaleFrom + (scaleTo - scaleFrom) * t)))
        }
        return content
            .scaleEffect(max(0.001, scaleFrom + (scaleTo - scaleFrom) * t))
            .position(StampCard.quad(from, ctrl, to, k))
    }
}

/// ONE PAGE OF YOUR PASSPORT (4.2.2): clear glass, the spine side square, 2 x 3 slots filled top left, middle right,
/// bottom left, top right, middle left, bottom right; each stamp 80% of its slot, thrown off its centre and turned up to
/// 9 degrees by a hash of the place, never touching an edge; the page number at the bottom centre. A place with no art
/// yet shows nothing in its slot (no ghost) until the generator draws it (Step 6).
struct PassportPage: View {
    let id: String
    let order: [String]
    /// a stamp not drawn on the page (the one in flight, drawn by the card above the page)
    let hidden: String?
    let size: CGSize
    /// a page given by number (the passport book's pages, 4.3); nil: the page of `id`
    var pageIndex: Int? = nil
    /// its number at the bottom (not on the shelf's cover, 25 Nov: a "1" stood under the stamps of a book's picture)
    var number: Bool = true
    /// the book's stamps answer a hold with Apple's menu (4.3.3); the card's page does not
    var menu: ((String) -> [StampMenuItem])? = nil
    /// a place's name as the map spells it (the hold menu's title)
    var name: ((String) -> String)? = nil
    /// the book's stamps answer a tap too: the place on the map
    var tap: ((String) -> Void)? = nil

    static let fill: [(col: Int, row: Int)] = [(0, 0), (1, 1), (0, 2), (1, 0), (0, 1), (1, 2)]
    /// each of the book's stamps on the screen, by place (kept without redrawing anything)
    @MainActor static var frames: [String: CGRect] = [:]

    /// the page this place's stamp is on (or would go on)
    static func page(of id: String, order: [String]) -> Int { (order.firstIndex(of: id) ?? order.count) / 6 }

    /// WHERE A STAMP SITS on its page (page-local): its centre, its size and its turn; nil when it has no art
    @MainActor
    static func placement(of pid: String, order: [String], size: CGSize, numbered: Bool = true) -> (center: CGPoint, size: CGSize, turn: Double)? {
        guard let ui = StampArt.image(pid), let index = order.firstIndex(of: pid) else { return nil }
        let n = index % 6
        // (the foot keeps 32 pt for the page's number; with no number, as on the shelf's cover, 16 as at the top, so
        // the stamps sit in the middle of the page and not high on it)
        let slot = CGSize(width: (size.width - 32) / 2, height: (size.height - (numbered ? 48 : 32)) / 3)
        let f = fill[n]
        let h = hash(pid)
        let fit = min(slot.width * 0.8 / ui.size.width, slot.height * 0.8 / ui.size.height)
        let sw = ui.size.width * fit, sh = ui.size.height * fit
        let room = CGSize(width: (slot.width - sw) / 2 - 2, height: (slot.height - sh) / 2 - 2)
        let dx = (CGFloat(h & 0xff) / 255 - 0.5) * 2 * max(0, room.width) * 0.6
        let dy = (CGFloat((h >> 8) & 0xff) / 255 - 0.5) * 2 * max(0, room.height) * 0.6
        let turn = (Double((h >> 16) & 0xff) / 255 - 0.5) * 18
        return (CGPoint(x: 16 + slot.width * (CGFloat(f.col) + 0.5) + dx, y: 16 + slot.height * (CGFloat(f.row) + 0.5) + dy),
                CGSize(width: sw, height: sh), turn)
    }

    var body: some View {
        // this place's page: where its stamp is, or the first free slot's
        let page = pageIndex ?? Self.page(of: id, order: order)
        let onPage = Array(order.dropFirst(max(0, page) * 6).prefix(6))
        let corner = size.width * 0.036
        ZStack(alignment: .topLeading) {
            ForEach(onPage, id: \.self) { pid in
                if pid != hidden, let ui = StampArt.image(pid), let at = Self.placement(of: pid, order: order, size: size, numbered: number) {
                    Image(uiImage: ui)
                        .resizable()
                        .frame(width: at.size.width, height: at.size.height)
                        .rotationEffect(.degrees(at.turn))
                        // (named for VoiceOver: unnamed, a stamp was read only as an image)
                        .accessibilityLabel(Self.stampName(pid, name))
                        .modifier(StampHold(items: menu?(pid), title: name?(pid) ?? pid.uppercased()))
                        // (the book's stamps keep where they are on the screen: a page opened from one grows out of it)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if menu != nil { Self.frames[pid] = $0 } }
                        .modifier(StampTap(act: tap.map { t in { t(pid) } }))
                        .position(at.center)
                }
            }
            if number {
                Text("\(page + 1)")
                    .accessibilityLabel("Page \(page + 1)")
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink.opacity(0.5))
                    .position(x: size.width / 2, y: size.height - 16)
            }
        }
        .frame(width: size.width, height: size.height)
        .glassEffect(Glass.see, in: UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                                         bottomTrailingRadius: corner, topTrailingRadius: corner,
                                                         style: .continuous))
    }

    /// a stamp as VoiceOver reads it: its place's name, as the map spells it
    @MainActor static func stampName(_ pid: String, _ name: ((String) -> String)?) -> String {
        let n = name?(pid) ?? PlacePageState.countryName(pid)
        return (n.isEmpty ? pid.uppercased() : n) + " stamp"
    }

    /// a stable hash of the place (the scatter never changes between openings; FNV-1a)
    static func hash(_ s: String) -> Int {
        var h: UInt32 = 2166136261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Int(h)
    }
}

#if DEBUG
@MainActor enum CardTest { static var stamp: (() -> Void)? }
#endif
