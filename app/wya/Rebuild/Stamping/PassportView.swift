import SwiftUI

/// WHERE EVERYTHING SITS (04-STAMPING-DESIGN §2). Every number from a reason:
/// - the book is a real passport, ISO 7810 ID-3, 88 x 125 mm (w / h = 0.704)
/// - no wider than the screen less 144: the zoom column (44 at 16 from the right) keeps 12 clear, the left mirrors it
/// - its centre the screen's centre (26 Sep, 2 Oct), as tall as that leaves between the head and the water
/// - above it: the name (44) and Stamp | Wishlist (44), 12 apart; below it: Details | Verify? (44), 12 apart
struct PassportGeometry {
    let bookW: CGFloat
    let bookH: CGFloat
    /// the book's centre on the screen
    let mid: CGPoint
    static let aspect: CGFloat = 88.0 / 125.0
    static let above: CGFloat = 44 + 12 + 44 + 12
    static let below: CGFloat = 12 + 44
    /// how much taller than one line the name is (a long name on two lines, never shrunk): the column counts it, so
    /// where room is short the book gives way for it and the name never goes up into the head (on a 6.3 inch phone a
    /// two-line name grew to 2 pt under the head's circles, and at the largest text into them, 10 Dec 15:00)
    let nameExtra: CGFloat

    init(L: Layout, sheetTop: CGFloat, nameHeight: CGFloat = 44) {
        nameExtra = max(0, nameHeight - 44)
        let above = Self.above + nameExtra
        let top = L.headBottom + 12, bottom = sheetTop - 12
        let wide = (L.W - 144) / Self.aspect
        let cy = L.H / 2
        var h = min(wide, 2 * (cy - above - top), 2 * (bottom - Self.below - cy))
        var y = cy
        // (on a short screen the centre gives way before the book gets small: it sits in the middle of the room)
        if h < 300 {
            h = min(wide, bottom - top - above - Self.below)
            y = top + above + h / 2 + max(0, (bottom - top - above - Self.below - h) / 2)
        }
        bookH = max(200, h.rounded(.down))
        bookW = (bookH * Self.aspect).rounded(.down)
        mid = CGPoint(x: L.W / 2, y: y)
    }
    var bookRect: CGRect { CGRect(x: mid.x - bookW / 2, y: mid.y - bookH / 2, width: bookW, height: bookH) }
    /// the button pairs: each half the book less the gap, never under 104 (Stamped / Wishlist whole at 17 pt)
    var half: CGFloat { max((bookW - 12) / 2, 104) }
    /// ISO 7810's corner, 3.18 of 88 mm
    var corner: CGFloat { bookW * 0.036 }
    var nameY: CGFloat { bookRect.minY - 12 - 44 - 12 - 22 }
    var pairY: CGFloat { bookRect.minY - 12 - 22 }
    var lowerY: CGFloat { bookRect.maxY + 12 + 22 }
    var stampButton: CGPoint { CGPoint(x: mid.x - (half + 12) / 2, y: pairY) }
}

/// YOUR PASSPORT OVER THE MAP: drawn from Passport's state, over the map, under the water and the head
struct PassportOverMap: View {
    let map: MapController
    let water: Water
    @State private var pp = Passport.shared
    @State private var marks = MarkStore.shared
    @State private var details = DetailsState.shared
    @State private var verify = VerifyState.shared
    /// the controls out of the page's glass (0 in it, 1 in their places)
    @State private var controls: CGFloat = 0
    /// Details | Verify? out from under the book (0 in it, 1 out)
    @State private var lower: CGFloat = 0
    /// Stamp | Wishlist out (1) or back in the page while Details or Verify is up (0)
    @State private var upper: CGFloat = 1
    /// and taken away once in (glass in a group takes no fade: left in the page, Stamped stood as a lime blur in the
    /// page's glass over its stamps all the while Details was up)
    @State private var upperIn = false
    @State private var proofWord = "Verify?"
    /// what Details | Verify? shows, held while it goes back into the page: read from the country shown now, the pair
    /// became Details alone, in the middle, on the frame its way in began, and Verify? was gone in that frame (the next
    /// country touched with a stamped one open, filmed 10 Dec 08:28)
    @State private var lowerBoth = false
    @State private var lowerWord = "Verify?"
    /// a wish stamped with the pair out: Verify? parting from Details' glass (0 one glass in the middle, 1 apart)
    @State private var split: CGFloat = 1
    /// a new pair each time it comes out of the page (see lowerPair)
    @State private var drop = 0
    @State private var nameFrame: CGRect = .zero
    /// the name's glass as laid out (44 on one line, taller on two), unscaled
    @State private var nameHeight: CGFloat = 44
    @State private var shake: CGFloat = 0
    /// a country's controls out (1), or none (0: looked through from the tools, the book alone)
    @State private var country: CGFloat = 1

    var body: some View {
        if pp.shown, pp.browsing || (pp.place.map { i in map.world.map { i < $0.places.count } ?? false } ?? false) {
            let L = water.layout
            let waterTop = water.form().top
            let g = PassportGeometry(L: L, sheetTop: water.y(.quarter), nameHeight: nameHeight)
            let id = pp.id
            let key = PlaceKey.country(id)
            let state = marks.state(key)
            let stamped = pp.shownStamped(id)
            let wished = state.wished && !stamped
            let up = details.isOpen || verify.isOpen
            // THE PASSPORT STEPS BACK FOR DETAILS (smaller, the way Apple does it): the column shrinks
            // toward its top so its foot stays 12 over the risen water, never cut by it
            let columnTop = g.nameY - 22 - g.nameExtra
            let foot = g.bookRect.maxY
            // (read from where the water's edge is in this frame, whatever raised it: keyed to Details being open it began
            // a few frames after the water, which sliced the passport's foot and its Details | Verify? for 0.1 s, 10 Dec 01:53)
            let fit: CGFloat = max(0.3, min(1, (waterTop - 12 - columnTop) / (foot - columnTop)))
            // what it covers on the screen, its column scaled as it is drawn (for the map's VoiceOver)
            let colW = max(g.bookW, g.half * 2 + 12)
            let colFoot = (stamped || wished) && !up ? g.lowerY + 22 : foot
            let covers = CGRect(x: L.W / 2 - colW * fit / 2, y: columnTop, width: colW * fit, height: (colFoot - columnTop) * fit)
            ZStack(alignment: .topLeading) {
                Color.clear
                ZStack(alignment: .topLeading) {
                GlassEffectContainer(spacing: 18) {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        if !pp.browsing || country > 0 {
                            catcher(g)
                            // (their greys go as the book starts back: they stayed on the map as pale capsules and one
                            // was carried across DR Congo behind the flying book, 23 Dec)
                            nameCapsule(g, key: key, id: id)
                                .environment(\.greyAway, pp.closing)
                            Group {
                                // (Reduce Motion: made and taken away as the lower pair is; its glass stood empty while
                                // its words faded, 23 Dec)
                                if Motion.reduce ? min(out, upper) > 0.01 : !upperIn { pair(g, stamped: stamped, wished: wished) }
                                lowerPair(g, key: key, stamped: stamped, wished: wished)
                            }
                            // (and the pairs' as they go back into the page for Details or Verify)
                            .environment(\.greyAway, pp.closing || up)
                        }
                        book(g)
                        flightGlass(g)
                    }
                }
                cover(g)
                }
                // VoiceOver reads the passport as one thing, name to Details | Verify?: its parts were sorted in among the
                // zoom column's buttons by where they stood (Zoom in, France stamp, Zoom out, Libya stamp, ...)
                .accessibilityElement(children: .contain)
                .scaleEffect(fit, anchor: UnitPoint(x: 0.5, y: columnTop / L.H))
                // (Reduce Motion: no flight from the circle; it fades in and out where it stands)
                .modifier(OutOfTheCircle(t: Motion.reduce ? 1 : pp.out, from: pp.home, to: g.mid, start: 44 / g.bookH))
                .opacity(Motion.reduce ? Double(pp.out) : 1)
                // with Details up, a touch on the passport puts Details away (and does nothing else)
                .overlay {
                    if up {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { details.close(water: water); verify.close(water: water) }
                    }
                }
                flyingStamp(g)
            }
            .frame(width: L.W, height: L.H)
            .ignoresSafeArea()
            // drawn in the circle: now it flies (Passport.appeared)
            .onAppear { pp.appeared() }
            .onChange(of: covers, initial: true) { _, r in pp.covers = r }
            .onDisappear { pp.covers = .null }
            // (nothing of it shows under the water: drawn only above the water's edge, as every map card)
            .mask(alignment: .top) { Rectangle().frame(height: max(0, waterTop)).ignoresSafeArea() }
            // (initial: with Reduce Motion the cover is open on the frame the passport appears, and the change was never
            // seen: no name, no buttons, filmed 10 Dec 00:27)
            .onChange(of: pp.opened, initial: true) { _, open in
                withAnimation(Motion.reduce ? Motion.tight : .smooth(duration: 0.36 * Passport.slow)) { controls = open ? 1 : 0 }
            }
            .onChange(of: pp.closing) { _, c in
                if c { withAnimation(.smooth(duration: 0.18)) { controls = 0; lower = 0 } }
            }
            .onAppear {
                controls = pp.opened ? 1 : 0; lower = (stamped || wished) && !up ? 1 : 0; upper = up ? 0 : 1; upperIn = up; country = pp.browsing ? 0 : 1
                lowerBoth = stamped; lowerWord = proofWord
            }
            // (looking through it, a country touched: its name and buttons come out of the page, as when it opened)
            .onChange(of: pp.browsing) { _, b in
                withAnimation(Motion.reduce ? Motion.tight : .smooth(duration: 0.36)) { country = b ? 0 : 1 }
            }
            .onChange(of: [stamped, wished]) { was, now in
                let wasOut = was[0] || was[1], isOut = now[0] || now[1]
                // (coming out it shows this country's; going in it keeps what it showed)
                if isOut, !wasOut { lowerBoth = stamped; lowerWord = proofWord; drop &+= 1 }
                if isOut != wasOut {
                    withAnimation(Motion.reduce ? Motion.tight : .smooth(duration: 0.36)) { lower = isOut && !pp.closing ? 1 : 0 }
                }
                // (out, it follows the country: a wish stamped turns Details into Details | Verify?, Details moving over
                // and Verify? coming out of its glass; at once, Details leapt from the middle to the left on the contact
                // frame and Verify? was simply there, filmed 10 Dec 08:33. Only when the pair was already out: coming
                // out of the page after a stamp, Verify? was put in beside a Details still sliding from the middle, the
                // two words over each other on the page's edge before any glass, film 247)
                // (Verify? is made inside Details' glass, the two one glass in the middle, and they part: put in on its own
                // it stood there whole in one frame and only then slid, film 248; the glass's own appearing effect, which
                // grew it out of Details, is off for the pair since 851b2ed)
                else if isOut, lowerBoth != now[0] {
                    if now[0], !Motion.reduce {
                        withTransaction(Transaction(animation: nil)) { split = 0; lowerBoth = true }
                        withAnimation(.smooth(duration: 0.36)) { split = 1 }
                    } else if Motion.reduce {
                        // (Reduce Motion: the one goes and the two come, each fading with its glass; laid out again,
                        // Details slid from the middle to the left, film 263)
                        withAnimation(Motion.tight) { lowerBoth = now[0]; drop &+= 1 }
                    } else {
                        withAnimation(.smooth(duration: 0.36)) { lowerBoth = now[0] }
                    }
                }
            }
            .onChange(of: proofWord) { _, w in if stamped { lowerWord = w } }
            .onChange(of: up) { _, v in
                if !v { upperIn = false }
                withAnimation(Motion.chrome) { lower = v ? 0 : (stamped || wished ? 1 : 0); upper = v ? 0 : 1 }
                if v { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if details.isOpen || verify.isOpen { upperIn = true } } }
            }
            .task(id: "\(id)|\(marks.version)|\(state.stamped)") {
                let proof = state.stamped ? await MarkStore.shared.verification(key) : nil
                proofWord = proof?.word ?? "Verify?"
            }
        }
    }

    /// how far the controls are out of the page: their own animation, and never further than the cover is open (a
    /// cover pulled shut by the finger takes them back into the page with it, filmed 10 Dec 00:38)
    private var out: CGFloat { min(controls, country, CGFloat(max(0, min(1, pp.cover / 90)))) }

    /// THE PASSPORT IS ONE THING UNDER THE FINGER: a tap anywhere on its column (the page, the gaps, where the controls
    /// are coming out) is its own, never the map's under it. (A tap on Stamp while it was still coming out of the page
    /// went through to the map and opened Morocco instead, filmed 10 Dec 00:16.)
    private func catcher(_ g: PassportGeometry) -> some View {
        let w = max(g.bookW, 2 * g.half + 12)
        // (from the Stamp | Wishlist row down: beside the name the map is the map's, and a tap on Spain there went
        // nowhere, filmed 10 Dec 00:50)
        let top = g.pairY - 22
        let bottom = lower > 0 ? g.lowerY + 22 : g.bookRect.maxY
        return Color.clear
            .contentShape(Rectangle())
            .frame(width: w, height: bottom - top)
            .position(x: g.mid.x, y: (top + bottom) / 2)
            // a tap where Stamp or Wishlist is coming out is that button's, done the moment it is out (never lost)
            .onTapGesture(coordinateSpace: .global) { p in
                guard !pp.opened, abs(p.y - g.pairY) <= 28 else { return }
                pp.early = p.x < g.mid.x ? .stamp : .wish
            }
            // (from the first frame of the flight: a tap made as it left the circle went nowhere, 10 Dec 00:32)
            .allowsHitTesting(pp.shown && !pp.closing)
    }

    /// where its controls stand: the name, Stamp | Wishlist, Details | Verify? (their words are one colour where they can be)
    private static func spots(_ g: PassportGeometry) -> [CGPoint] {
        let side = (g.half + 12) / 2
        return [CGPoint(x: g.mid.x, y: g.nameY)] + [g.pairY, g.lowerY].flatMap { y in
            [CGPoint(x: g.mid.x - side, y: y), CGPoint(x: g.mid.x + side, y: y)]
        }
    }

    // MARK: the controls (each 44 high, clear glass; they come out of the page's glass and go back into it)

    private func nameCapsule(_ g: PassportGeometry, key: PlaceKey, id: String) -> some View {
        let k = out
        return Text(pp.name)
            .font(Typeface.nature(22, relativeTo: .title2))
            // (white over Apple's photo of the earth, as every other word on the glass there: the name, the pills and the
            // page's number stayed black on the dark glass, 24 Dec)
            .foregroundStyle(map.wordsInk(at: CGPoint(x: g.mid.x, y: g.nameY), with: Self.spots(g)))
            // ANOTHER COUNTRY TOUCHED WITH THE BOOK OPEN: its name rolls in as the old one rolls out, in the page turn's
            // time, and the capsule eases to its width with it (France was Spain, and Algeria Ukraine, in one frame, the
            // capsule jumping to the new width, films 203-204)
            .contentTransition(.numericText())
            .animation(Motion.reduce ? nil : .smooth(duration: 0.34 * Passport.slow), value: pp.name)
            .modifier(LateWords(k: k))
            // NEVER SHRUNK (text keeps one size everywhere, for consistency): a name too long for one
            // line at the larger text sizes goes onto a second, the same size as every other name (South Georgia & South
            // Sandwich Islands at the largest; it was once shrunk to fit, which broke that rule)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            // one line: the 44 capsule (radius 22, round ends as Capsule draws them); two: the same ends on a taller pill
            .modifier(SizedInGlass(k: k))
            .glassEffect(Glass.see.interactive(), in: .rect(cornerRadius: 22, style: .circular))
            .greysMap(radius: 22)
            // (its laid-out height, which the scale while it comes out does not change: the column makes room for it)
            // (open, a name of another height moves the pair and the book in the page turn's time: in one frame they
            // stepped 13 pt as France turned to South Georgia on a 6.3 inch phone, 10 Dec film 148)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                if pp.opened && !Motion.reduce {
                    withAnimation(.smooth(duration: 0.34 * Passport.slow)) { nameHeight = h }
                } else { nameHeight = h }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { nameFrame = $0 }
            .onTapGesture {
                Feel.tap()
                PlacePageState.shared.open(key, name: pp.name, country: id, from: nameFrame)
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens its page")
            // the name's width is the screen's less 16 a side; its foot stays where a one-line name's is, 12 over Stamp |
            // Wishlist, so a second line grows up into the map and never onto the pair
            // (frame by frame, as the pairs)
            .modifier(DropOut(k: k, x: g.mid.x, y: g.nameY, from: g.bookRect.minY + 22, reduce: Motion.reduce,
                              room: CGSize(width: water.layout.W - 32, height: 200)))
            .allowsHitTesting(k > 0.99)
    }

    private func pair(_ g: PassportGeometry, stamped: Bool, wished: Bool) -> some View {
        // (back into the page while Details or Verify is up, as Details | Verify? go under it: shrunk with the column
        // they stood there as two toy pills of 20 pt that a touch could not use, critic 11 Dec)
        let k = min(out, upper)
        let side = (g.half + 12) / 2
        return HStack(spacing: 12) {
            // STAMPED TAKES THE STAMP OFF AT ONCE, with its undo (a menu asking first, made 18 Dec for stamps holding
            // Details, was taken back the same day). Nothing is lost: such a stamp stamped again comes back whole
            // (MarkStore, recently unstamped)
            // (STAMPED IS THE APP'S BLACK, white words, in one frame: lime was the fill here, against the rule that what fills
            // in is black, never green, 26 Nov; and no black words on a lime button, 14 Sep)
            capsule(stamped ? "Stamped" : "Stamp", w: g.half, tint: nil, ink: stamped ? .white : map.wordsInk(at: CGPoint(x: g.mid.x - side, y: g.pairY), with: Self.spots(g)), out: k, filled: stamped,
                    clear: ClearOfBook(book: g.bookRect, from: g.bookRect.minY + 22, to: g.pairY, left: (g.half + 12) / 2, above: true)) {
                if stamped { pp.lift() } else { pp.stamp() }
            }
            .accessibilityAddTraits(stamped ? .isSelected : [])
            capsule("Wishlist", w: g.half, tint: wished ? Palette.blue : nil, ink: wished ? .white : map.wordsInk(at: CGPoint(x: g.mid.x + side, y: g.pairY), with: Self.spots(g)), out: k) {
                pp.wish()
            }
            .modifier(Shake(amount: shake))
            .onChange(of: pp.refused) { _, _ in
                shake = 0
                withAnimation(.linear(duration: 0.3)) { shake = 1 }
            }
            .accessibilityAddTraits(wished ? .isSelected : [])
        }
        .fixedSize()
        // (frame by frame, as the lower pair)
        .modifier(DropOut(k: k, x: g.mid.x, y: g.pairY, from: g.bookRect.minY + 22, reduce: Motion.reduce))
        .allowsHitTesting(k > 0.99)
    }

    /// Details | Verify? once stamped; Details alone, in the middle, while wished (its wish details); out from under
    /// the book's bottom edge, back under it when neither
    @ViewBuilder
    private func lowerPair(_ g: PassportGeometry, key: PlaceKey, stamped: Bool, wished: Bool) -> some View {
        let k = min(out, lower)
        let both = lowerBoth
        let apart = (1 - split) * (g.half + 12) / 2
        let side = (g.half + 12) / 2
        // (REDUCE MOTION: made and taken away, its glass materialising as the system's own; faded in place, the glass
        // stood there whole in one frame and its words faded in after it, glass in a group taking no fade, film 262)
        if !Motion.reduce || k > 0.01 {
        HStack(spacing: 12) {
            let saved = pp.savedKey == key
            capsule(saved ? "Saved" : "Details", w: g.half, tint: nil, ink: saved ? .white : map.wordsInk(at: CGPoint(x: g.mid.x - (both ? side : 0), y: g.lowerY), with: Self.spots(g)), out: k, filled: saved,
                    clear: ClearOfBook(book: g.bookRect, from: g.bookRect.maxY - 22, to: g.lowerY, left: both ? (g.half + 12) / 2 : 0, above: false)) {
                guard !pp.closing else { return }
                details.open(key, name: pp.name, water: water)
            }
            .offset(x: both ? apart : 0)
            if both {
                capsule(lowerWord, w: g.half, tint: nil, ink: map.wordsInk(at: CGPoint(x: g.mid.x + side, y: g.lowerY), with: Self.spots(g)), out: min(k, split)) {
                    guard let i = pp.place else { return }
                    verify.open(key, name: pp.name, place: i, water: water)
                }
                .offset(x: -apart)
            }
        }
        .fixedSize()
        // (made new each time it comes out: kept from the last country, tucked at nothing in the glass, it came out
        // stuck at the page's edge, its two words unscaled over each other, until the stamp met the paper, film 259)
        .id(drop)
        // (the drop read frame by frame: worked out in this body from the end value, the pair was made at its place in
        // one frame and never travelled, the glass's own blur covering it, film 184-185)
        .modifier(DropOut(k: k, x: g.mid.x, y: g.lowerY, from: g.bookRect.maxY - 22, reduce: Motion.reduce))
        .allowsHitTesting(k > 0.99)
        // (VoiceOver: tucked into the book while Details or Verify is up, the pair stood at no size and was still read)
        .accessibilityHidden(k < 0.99)
        }
    }

    private func capsule(_ word: String, w: CGFloat, tint: Color?, ink: Color, out: CGFloat = 1, filled: Bool = false, clear: ClearOfBook? = nil, act: @escaping () -> Void) -> some View {
        Button(action: act) { capsuleFace(word, w: w, tint: tint, ink: ink, out: out, filled: filled, clear: clear) }
        .buttonStyle(.plain)
        // (its words stop growing at xLarge: at the accessibility sizes a hold shows them in Apple's Large Content
        // Viewer, as a tab bar's, critic 18 Dec)
        .largeWords("passport.\(word)", word, on: out > 0.99, act: act)
    }
    private func capsuleFace(_ word: String, w: CGFloat, tint: Color?, ink: Color, out: CGFloat = 1, filled: Bool = false, clear: ClearOfBook? = nil) -> some View {
        Group {
            // (In process stays words alone: the spec's turning mark to its left needs about 132 pt and the capsule is
            // half the book, 118 on a 6.9 inch phone; the words ran into its end, 10 Dec. An open choice: an uneven pair)
            Text(word)
                .font(.body.weight(.semibold))
                .lineLimit(1)
                // (never shrunk, never cut: the words stop growing at the size the 104 pt pill holds whole, as the
                // first open's pills; at the accessibility sizes they read "Wis..." and "Stam...", critic 17 Dec)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundStyle(ink)
                // (the word comes with the drop once it is clear of the page, not through the page's glass)
                .modifier(LateWords(k: out))
                // (words change at once, the app's rule: no roll, no fade)
                .contentTransition(.identity)
                .frame(width: w, height: 44)
                // (filled: the app's black for what is done, in one frame and out in one, never a fade)
                .modifier(LateTint(k: out, tint: tint, filled: filled, clear: clear, cover: pp.cover))
                .greysMap(on: !filled)
                // (no glass appearing effect of its own: Details | Verify? are made as they drop out of the book, and
                // the glass's own materialising blurred their words for five frames, film 184; the drop is the motion)
                .glassEffectTransition(Motion.reduce ? .materialize : .identity)
        }
    }

    // MARK: the book

    private func book(_ g: PassportGeometry) -> some View {
        let r = g.bookRect
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                           bottomTrailingRadius: g.corner, topTrailingRadius: g.corner, style: .continuous)
        let white = map.wordsInk(at: CGPoint(x: r.midX, y: r.midY)) == Palette.white
        return ZStack(alignment: .topLeading) {
            PassportLeaves(size: r.size, corner: g.corner, photo: white, dark: white && map.appleNight)
            // the leaves turned so far, a line along the spine that thickens page by page (never gone into nothing)
            if pp.cover > 1 {
                // (the app's one grey, 50%: at 25% it was a second grey, critic 19 Dec)
                Rectangle().fill(Palette.ink.opacity(0.5))
                    .frame(width: min(3, 0.5 * CGFloat((pp.turnTo ?? pp.page) + 1)), height: r.height)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: r.width, height: r.height)
        .glassEffect(Glass.see, in: shape)
        // (the map grey under the page once the cover is open, and no diamond on its stamps: stamps stood on lime
        // Algeria and a diamond on the oval's date, critic 11 Dec; while it flies and opens, the map as it is)
        .greysMap("passport.page", radius: g.corner, left: 0, hidesMarks: true, now: true, on: pp.out > 0.999 && pp.cover > 1)
        // BROWSING: the page under the finger (sideways turns leaves; up or down is nobody's)
        .contentShape(shape)
        // VoiceOver's two-finger scrub puts it away
        .accessibilityAction(.escape) { pp.close() }
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { v in pp.browse(v.translation, width: r.width) }
                .onEnded { v in pp.browseEnd(v.translation, predicted: v.predictedEndTranslation, velocity: v.velocity, width: r.width) }
        )
        .scaleEffect(1 - 0.008 * pp.give)
        .position(x: r.midX, y: r.midY)
    }

    /// THE COVER, shut over the page until it swings about the spine. A layer over all the controls' glass, never in it
    /// (23 Dec): in the page's glass it was cut to the page's shape while another glass ran into it (the stamp's in
    /// flight, Details | Verify? dropping out), so the open cover, all of it left of the page, was gone from the tap until
    /// the stamp had landed; in the glass's group but over the page, the glass was drawn over it, the page's number on
    /// the shut cover and its gold smeared. Touches go to the page under it, as ever
    private func cover(_ g: PassportGeometry) -> some View {
        let r = g.bookRect
        return OwnCover(size: r.size, corner: g.corner)
            .modifier(CoverSwing2(angle: pp.cover))
            .frame(width: r.width, height: r.height)
            .scaleEffect(1 - 0.008 * pp.give)
            .position(x: r.midX, y: r.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: the stamp in flight

    @ViewBuilder
    private func flyingStamp(_ g: PassportGeometry) -> some View {
        if let f = pp.flying, let ui = StampArt.image(f) {
            let n = pp.book.firstIndex(of: f) ?? pp.book.count
            let at = PassportLeaves.placement(f, slot: n % 6, size: g.bookRect.size, image: ui.size)
            let to = CGPoint(x: g.bookRect.minX + at.center.x, y: g.bookRect.minY + at.center.y)
            let from = Self.foot(g)
            // (every frame on its arc: worked out from the animated travel and height inside the flight, never in
            // body, where SwiftUI gave the end values at once and the stamp slid straight, already turned, 10 Dec 01:12)
            // OUT FROM UNDER THE BUTTON: seen only below the Stamp capsule's foot, so it slides out from under it and
            // never lies over its word (it did for half its way, 10 Dec 09:00)
            Image(uiImage: ui)
                .resizable()
                .modifier(PhotoInk(on: map.appleNight && map.wordsInk(at: CGPoint(x: g.bookRect.midX, y: g.bookRect.midY)) == Palette.white))
                .frame(width: at.size.width, height: at.size.height)
                .modifier(StampFlight(travel: pp.travel, height: pp.height, from: from, to: to, turn: at.turn,
                                      small: Self.inButton(g, at.size)))
                // (a soft edge, 10 pt: cut on the foot's line, its top edge stood under the button as a thin line for
                // three frames and then came out past a hard cut, filmed 10 Dec 12:05)
                .mask(alignment: .top) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: g.stampButton.y + 22)
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
                        Color.black
                    }
                }
                .allowsHitTesting(false)
        }
    }

    /// the stamp's size as it leaves the button (as tall as the capsule's inside, 28 pt)
    static func inButton(_ g: PassportGeometry, _ size: CGSize) -> CGFloat {
        min(1, (44 - 16) / max(1, size.height), (g.half - 24) / max(1, size.width))
    }
    /// where the stamp sets off: under the Stamp capsule, its middle 14 pt above the capsule's foot (so at the start it
    /// is all under the capsule)
    static func foot(_ g: PassportGeometry) -> CGPoint { CGPoint(x: g.stampButton.x, y: g.stampButton.y + 22 - 14) }

    /// THE GLASS THE STAMP LEAVES IN (the stamp coming out of Stamp, made properly: it was a
    /// speck of ink growing over the button's word, nothing of the button in it). In the controls' glass, so it buds
    /// off the Stamp capsule as it goes and runs into the page's glass: the stamp is carried out of the button and into
    /// the page, on the same arc as its ink; taking it back runs the glass back into the button
    @ViewBuilder
    private func flightGlass(_ g: PassportGeometry) -> some View {
        if let f = pp.flying, let ui = StampArt.image(f) {
            let n = pp.book.firstIndex(of: f) ?? pp.book.count
            let at = PassportLeaves.placement(f, slot: n % 6, size: g.bookRect.size, image: ui.size)
            let to = CGPoint(x: g.bookRect.minX + at.center.x, y: g.bookRect.minY + at.center.y)
            // (a drop from the capsule's foot, 56 wide: the whole capsule's size joined Wishlist and the page's top into
            // one blob, 10 Dec 09:00; at 56 it is 46 pt from Wishlist, past the glass's 18 pt joining distance)
            FlightGlass(travel: pp.travel, height: pp.height, from: Self.foot(g), to: to,
                        start: CGSize(width: 56, height: 28), end: CGSize(width: at.size.width, height: at.size.height))
                .allowsHitTesting(false)
        } else if let f = pp.liftingOff, let ui = StampArt.image(f), let n = pp.book.firstIndex(of: f) {
            // pressed: the glass goes off the ink the way it came, its lower edge running up to its upper one, the ink
            // bare behind it (it rose 8% and thinned to nothing, a fade after every stamp, critic 17 Dec; then it was
            // drawn in to a point in its middle, 23 Dec; glass takes no opacity well either)
            let at = PassportLeaves.placement(f, slot: n % 6, size: g.bookRect.size, image: ui.size)
            let to = CGPoint(x: g.bookRect.minX + at.center.x, y: g.bookRect.minY + at.center.y)
            let k = pp.liftOff
            ZStack(alignment: .topLeading) {
                Color.clear
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.clear)
                    .frame(width: at.size.width, height: at.size.height * (1 - k))
                    .glassEffect(Glass.see, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(width: at.size.width, height: at.size.height, alignment: .top)
                    .rotationEffect(.degrees(at.turn))
                    .position(to)
            }
            .allowsHitTesting(false)
        }
    }
}

/// OUT OF THE TOOLS CIRCLE: the whole passport on one arc from the circle's centre to its place, from the circle's
/// height to its own. The arc bows outward to the right, away from the head's dot (it never crosses it).
struct OutOfTheCircle: GeometryEffect {
    var t: CGFloat
    let from: CGPoint
    let to: CGPoint
    let start: CGFloat
    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let k = max(0, min(1, t))
        let c = CGPoint(x: from.x, y: (from.y + to.y) / 2)
        let u = 1 - k
        let p = CGPoint(x: u * u * from.x + 2 * u * k * c.x + k * k * to.x, y: u * u * from.y + 2 * u * k * c.y + k * k * to.y)
        let s = max(0.001, start + (1 - start) * k)
        let a = CGAffineTransform(translationX: p.x, y: p.y).scaledBy(x: s, y: s).translatedBy(x: -to.x, y: -to.y)
        return ProjectionTransform(a)
    }
}

/// the cover turning about the spine, solid all the way; at 90 degrees a 1.5 pt band of it stays at the spine
struct CoverSwing2: ViewModifier, Animatable {
    var angle: Double
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }
    func body(content: Content) -> some View {
        // THE COVER TURNS AS A LEAF DOES, seen from over the page's middle (PassportLeaves.eye): standing open at the
        // spine it is a thin wedge leaning out to the left, its inside face (no red line, 10 Dec 16:40)
        GeometryReader { g in
            let front = angle < PassportLeaves.backFrom(g.size.width)
            ZStack {
                content.opacity(front ? 1 : 0)
                LeafBack().opacity(front ? 0 : 1)
            }
            .modifier(LeafTurn(angle: angle, d: PassportLeaves.eye(g.size.width)))
        }
    }
}

/// a refused press: two small shakes (6 pt) in 0.3 s
struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = amount > 0 && amount < 1 ? 6 * sin(amount * .pi * 4) * (1 - amount) : 0
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// YOUR PASSPORT'S OWN COVER (never a blank one where the real cover was found): the real cover of the passport you
/// hold, your first nationality, else the phone's region; each one 1:1 as Wikimedia Commons has it drawn (77 of them,
/// Resources/Covers, credits beside them; covers rebuilt by hand were refused, only the real drawings are used)
@MainActor enum CoverArt {
    struct Art { let image: UIImage; let edge: Color }
    /// the passport you hold: your first nationality, else where the phone is set
    static var code: String? {
        (UserDefaults.standard.stringArray(forKey: MapController.nationalitiesKey) ?? []).first?.lowercased()
            ?? Locale.current.region?.identifier.lowercased()
    }
    static var current: Art? { code.flatMap(art) }
    private static var cache: [String: Art?] = [:]
    static func art(_ cc: String) -> Art? {
        if let a = cache[cc] { return a }
        var made: Art?
        if let path = Bundle.main.path(forResource: "cover-" + cc, ofType: "jpg"), let ui = UIImage(contentsOfFile: path) {
            made = Art(image: ui.preparingForDisplay() ?? ui, edge: spine(ui))
        }
        cache[cc] = made
        return made
    }
    /// the cover's colour at its spine (the band left at the spine as it stands open)
    private static func spine(_ ui: UIImage) -> Color {
        guard let cg = ui.cgImage?.cropping(to: CGRect(x: 2, y: cg0(ui) / 4, width: 6, height: cg0(ui) / 2)) else { return OwnCover.colour }
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.interpolationQuality = .medium
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Color(red: Double(px[0]) / 255, green: Double(px[1]) / 255, blue: Double(px[2]) / 255)
    }
    private static func cg0(_ ui: UIImage) -> Int { ui.cgImage?.height ?? 0 }
}

/// THE COVER: your passport's own (CoverArt); a passport with no real drawing found is a dark blue one (dark blue: our
/// blue, half and half with black), its words and chip in gold (the one gold everywhere), the spine side square
struct OwnCover: View {
    let size: CGSize
    let corner: CGFloat
    static let colour = Color(hex: 0x3c577c)
    static let gold = Color(hex: 0xd4ac4c)
    var body: some View {
        if let art = CoverArt.current {
            Image(uiImage: art.image)
                .resizable()
                .interpolation(.high)
                .frame(width: size.width, height: size.height)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                                  bottomTrailingRadius: corner, topTrailingRadius: corner, style: .continuous))
        } else {
            blank
        }
    }
    private var blank: some View {
        ZStack {
            Self.colour
            VStack(spacing: 0) {
                Spacer()
                Text("Passport")
                    .font(.subheadline.weight(.semibold))
                    .tracking(15 * 0.14)
                    .textCase(.uppercase)
                PassportChipShape().stroke(Self.gold, lineWidth: 1.3)
                    .frame(width: size.width * 0.2, height: size.width * 0.13)
                    .padding(.top, 16)
            }
            .foregroundStyle(Self.gold)
            .padding(.bottom, size.height * 0.1)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                          bottomTrailingRadius: corner, topTrailingRadius: corner, style: .continuous))
    }
}

/// THE STAMP IN FLIGHT, frame by frame: from the Stamp button's centre (8% of its size) up over a bow and down onto its
/// slot, turning to its slot's angle as it goes; held up (18% larger, its shadow wide and soft) until it is pressed
struct StampFlight: ViewModifier, Animatable {
    var travel: CGFloat
    var height: CGFloat
    let from: CGPoint
    let to: CGPoint
    let turn: Double
    /// its size in the button (of its own)
    var small: CGFloat = 0.08
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(travel, height) }
        set { travel = newValue.first; height = newValue.second }
    }
    func body(content: Content) -> some View {
        let t = travel
        let p = Self.arc(t, from, to)
        let s = (small + (1 - small) * t) * (1 + 0.18 * height)
        content
            .rotationEffect(.degrees(turn * Double(t)))
            .shadow(color: .black.opacity(0.22 * height), radius: 10 * height, y: 8 * height)
            .scaleEffect(s)
            .position(p)
    }
    /// the arc: up off the button a little, over, and down onto the slot
    static func arc(_ t: CGFloat, _ from: CGPoint, _ to: CGPoint) -> CGPoint {
        // (down out of the button, then over to the slot: never up over the button's word or the name)
        let c = CGPoint(x: from.x, y: from.y + (to.y - from.y) * 0.55)
        let u = 1 - t
        return CGPoint(x: u * u * from.x + 2 * u * t * c.x + t * t * to.x, y: u * u * from.y + 2 * u * t * c.y + t * t * to.y)
    }
}

/// the glass round the flying stamp: the Stamp capsule's own shape and size at the button, the stamp's at its slot,
/// as large as the ink it carries (held up, 18% larger). CARRIED OVER THE PAGE, NOT SLID ON IT: clear glass on the
/// white page shows nothing, and the ink's own shadow is only its thin lines, so the stamp read as a sticker sliding
/// over the stamps it crossed (filmed 10 Dec 12:00, Greece over Istanbul). The glass casts one soft shadow on the page,
/// wide and low while it is held up, drawn in to nothing as it presses
struct FlightGlass: View, Animatable {
    var travel: CGFloat
    var height: CGFloat
    let from: CGPoint
    let to: CGPoint
    let start: CGSize
    let end: CGSize
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(travel, height) }
        set { travel = newValue.first; height = newValue.second }
    }
    var body: some View {
        let t = max(0, min(1, travel))
        let up = 1 + 0.18 * height * t
        let w = (start.width + (end.width - start.width) * t) * up, h = (start.height + (end.height - start.height) * t) * up
        let r = 14 + (8 - 14) * t
        let p = StampFlight.arc(t, from, to)
        // the shadow only once the glass is out over the page (none on the button's own glass)
        let lift = height * max(0, min(1, (t - 0.25) / 0.35))
        ZStack(alignment: .topLeading) {
            Color.clear
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(.black.opacity(0.13 * lift))
                .frame(width: w * 0.94, height: h * 0.94)
                .blur(radius: 3 + 7 * lift)
                .position(x: p.x, y: p.y + 11 * lift)
            Color.clear
                .frame(width: w, height: h)
                .glassEffect(Glass.see, in: RoundedRectangle(cornerRadius: r, style: .continuous))
                .position(p)
        }
    }
}

/// A CONTROL'S WORDS come once it is past 55% of its way out of the page, read every frame. Worked out in the body from
/// the controls' animated state they took the end's value, faded in from the first frame, and "France" and "Stamped
/// Wishlist" stood inside the page's top before their glass had left it (critic, 10 Dec 01:23; filmed 01:47)
/// out from under the book's edge as k goes 0 to 1, read on every frame: half size at the edge, whole at its place;
/// tucked in (k at 0) drawn at no size: glass takes no opacity, and an empty capsule stood under the book with Reduce
/// Motion, where nothing tucks it into the page (10 Dec 00:29). Never taken out and put back: made again partway, its
/// words started at their end and stood bare before the glass, films 186-189
struct DropOut: ViewModifier, Animatable {
    var k: CGFloat
    let x: CGFloat
    let y: CGFloat
    let from: CGFloat
    let reduce: Bool
    /// what it may fill, standing on its foot (a name of one line or two): `y` is the middle of one 44 pt line
    var room: CGSize? = nil
    var animatableData: CGFloat { get { k } set { k = newValue } }
    func body(content: Content) -> some View {
        content
            .scaleEffect(k <= 0.01 ? 0.001 : (reduce ? 1 : 0.5 + 0.5 * k))
            .opacity(reduce ? Double(k) : 1)
            .frame(width: room?.width, height: room?.height, alignment: room == nil ? .center : .bottom)
            .position(x: x, y: (reduce ? y : from + (y - from) * k) + (room.map { 22 - $0.height / 2 } ?? 0))
    }
}

/// A TINTED CAPSULE'S COLOUR GOES WITH IT INTO THE PAGE (11 Dec): a tint sinking back into the book as Verify opened
/// melted into the page's glass with it (one glass group) and stood on the page as a blob for 0.4 s. Its colour leaves
/// as it sinks, gone by the time it meets the page, and comes back as it drops out of it. At rest (k 1) the glass is
/// exactly as it was. A black fill is paint, not glass: see ClearOfBook
struct LateTint: ViewModifier, Animatable {
    var k: CGFloat
    let tint: Color?
    let filled: Bool
    var clear: ClearOfBook? = nil
    /// the cover's angle (0 shut, 90 open)
    var cover: Double = 90
    var animatableData: CGFloat { get { k } set { k = newValue } }
    func body(content: Content) -> some View {
        let a = Double(max(0, min(1, (k - 0.5) / 0.5)))
        let glass = tint.map { a > 0.999 ? Glass.see.tint($0) : Glass.see.tint($0.opacity(a)) } ?? Glass.see
        content
            .background {
                if filled {
                    Capsule().fill(Palette.ink)
                        .mask { ClearCut(clear: clear, k: k, cover: cover) }
                        // (Reduce Motion: it fades with its word, in its place)
                        .opacity(Motion.reduce ? Double(k) : 1)
                        .transition(.identity)
                }
            }
            .modifier(SizedInGlass(k: k))
            .glassEffect(filled ? .identity : glass.interactive(), in: .capsule)
    }
}

/// THE BLACK SHOWS ONLY CLEAR OF THE BOOK (23 Dec): paint lies over the page and the cover where glass melts into them (a
/// black pill over "REPUBLIC OF" all the way out and back). It slides out from under the book's edge and back under it:
/// the page's edge, and while the cover swings, the cover's own, which stands past the page's in perspective
struct ClearOfBook {
    let book: CGRect
    /// the capsule's middle, tucked in and in its place, and how far left of the book's middle it is at full size
    let from: CGFloat, to: CGFloat, left: CGFloat
    /// out past the book's top edge, or its foot
    let above: Bool
}
/// (the cover's swing on its own clock: animated as a pair with `k`, the cover's animation took `k` with it, and the
/// black was sized and cut ahead of where it stood, 5 pt inside the page on its way out, 23 Dec)
private struct ClearCut: View, Animatable {
    let clear: ClearOfBook?
    let k: CGFloat
    var cover: Double
    var animatableData: Double { get { cover } set { cover = newValue } }
    var body: some View { ClearShape(clear: clear, k: k, cover: cover) }
}
private struct ClearShape: Shape {
    let clear: ClearOfBook?
    let k: CGFloat, cover: Double
    func path(in r: CGRect) -> Path {
        guard let c = clear, !Motion.reduce else { return Path(r) }
        let size = 0.5 + 0.5 * k
        let mid = CGPoint(x: c.book.midX - c.left * size, y: c.from + (c.to - c.from) * k)
        let edge = c.above ? c.book.minY : c.book.maxY, out: CGFloat = c.above ? -1 : 1
        // the cover's free edge on the screen: where it is, and how far past the page's edge
        let d = PassportLeaves.eye(c.book.width)
        let x = PassportLeaves.edgeX(width: c.book.width, angle: cover, d: d)
        let near = 1 / max(0.2, 1 - c.book.width * CGFloat(sin(cover * .pi / 180)) / d)
        let past = x > 0 ? c.book.height / 2 * (near - 1) : 0
        func at(_ px: CGFloat, _ py: CGFloat) -> CGPoint {
            CGPoint(x: r.midX + (px - mid.x) / size, y: r.midY + (py - mid.y) / size)
        }
        let spine = c.book.minX, far = edge + out * 400
        var p = Path()
        p.move(to: at(spine - 200, far))
        p.addLine(to: at(spine - 200, edge))
        p.addLine(to: at(spine, edge))
        p.addLine(to: at(spine + x, edge + out * past))
        p.addLine(to: at(spine + x, edge))
        p.addLine(to: at(c.book.maxX + 200, edge))
        p.addLine(to: at(c.book.maxX + 200, far))
        p.closeSubpath()
        return p
    }
}

/// WHAT A GLASS HOLDS, AT ITS GLASS'S SIZE (23 Dec, filmed at a fifth of the speed): in a GlassEffectContainer SwiftUI scales
/// a view's glass and moves what is in it, but draws that at full size from the glass's top left corner: "Spain" hung out
/// of the right of its capsule on its way up, and Stamped's black stood taller than Wishlist's glass. So the content
/// takes DropOut's scale itself, inside the glass, from that corner
struct SizedInGlass: ViewModifier, Animatable {
    var k: CGFloat
    var animatableData: CGFloat { get { k } set { k = newValue } }
    func body(content: Content) -> some View {
        // (tucked in, nothing, as DropOut: at full size the black hung on the right of the page for two frames)
        content.scaleEffect(k <= 0.01 ? 0.001 : (Motion.reduce ? 1 : 0.5 + 0.5 * k), anchor: .topLeading)
    }
}

struct LateWords: ViewModifier, Animatable {
    var k: CGFloat
    var animatableData: CGFloat { get { k } set { k = newValue } }
    func body(content: Content) -> some View {
        content.opacity(Motion.reduce ? Double(k) : Double(max(0, min(1, (k - 0.55) / 0.45))))
    }
}
