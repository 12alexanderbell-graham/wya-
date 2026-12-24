import SwiftUI

/// THE UNDO DROP (Part 3.10, A3.16): after an undoable change, a small drop of the water's own glass rises out of its
/// top edge at the middle (out of the capsule when the water is closed) carrying the undo icon and the change's words;
/// a tap undoes it; it sinks back into the edge after 4 s. At full there is no edge, so no drop (the gestures still
/// undo). Drawn inside the water's GlassEffectContainer, so it is the water's glass, never glass on glass.
/// Haptics only (pour as it rises, tap on an undo); no sound.
struct UndoDrop: View {
    let water: Water
    let form: Water.Form
    /// the water's own glass is frosted now (the drop is the water's glass rising out of its edge: one glass, never a
    /// clear bump on a frosted sheet, 11 Dec)
    var frosted = false
    /// its words white, as the sheet's own: clear glass over Apple's photo of the earth (black on it at night, they were
    /// barely there, 24 Dec)
    var white = false
    @State private var marks = MarkStore.shared
    @State private var up = false
    /// wholly sunk, its sink finished: it has no glass (a sunk drop was hidden only by melting into the water's glass,
    /// and the water falling from full to a quarter left it behind as a pill dropping through the map, 19 Dec film)
    @State private var away = true
    @State private var words = ""
    @State private var hide: DispatchWorkItem?
    /// the drop carrying Not kept (a write the store refused): no undo in it; a tap tries the write again
    @State private var notice = false
    /// the drop carrying the water's own words (a refusal where the caption isn't drawn): a tap does its act or sinks it
    @State private var plain = false
    @State private var act: (() -> Void)?
    /// the drop carrying the Lists' undo (ListsStore.undo): its words and the undo mark, a tap undoes there
    @State private var owned = false
    /// which history the drop's undo takes from: Pins' things or the marks (the change it rose for, or the shake's
    /// screen). A pin dropped from a town's menu on Countries rose as "Pin dropped" and its tap took back a stamp
    @State private var kind = false
    /// a shake waiting for a card: it offers the screen's kind (nil: a change's drop, the newest step's)
    @State private var pendingKind: Bool?
    @State private var lists = ListsStore.shared

    var body: some View {
        let L = water.layout
        let atFull = form.page > 0.5
        let edge = water.stop == .closed && !water.held ? L.capsule.minY : form.top
        // the water shut to its capsule: while in, the pill is no wider than the capsule that holds it (at the screen's
        // width less 48 it stuck out of both ends of the ~275 pt capsule as a lump of glass after it sank, 10 Dec film 117)
        let shut = water.stop == .closed && !water.held
        let text = min(Self.width(words), Self.most(L) - 28 - 23)
        let content = (notice ? 0 : 15 + 8) + text
        let inner = up || !shut ? content : min(content, L.capsule.width - 28)
        Button {
            // Not kept: a tap tries the write again (when there is one to try; else it only sinks)
            // (it stays up while the write is tried: kept, its words become the change's with the undo; refused again,
            // Not kept again. Sinking first left an empty pill for two frames before the answer, 10 Dec film 65)
            // (the Lists' undo: its own, never the stamps')
            if owned { Feel.tap(); sink(); lists.undoLast(); return }
            if plain {
                sink()
                // (its way out once it is back in the water: opened at the tap, the system's turn to Settings drew a
                // frame of the drop still up after it had begun to sink, 18 Dec film)
                if let act { Feel.tap(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { act() } }
                return
            }
            if notice {
                if marks.canTryAgain { Feel.tap(); Task { await MarkStore.shared.tryAgain() } } else { sink() }
                return
            }
            Feel.tap()
            let k = kind
            Task { await MarkStore.shared.undo(pins: k) }
            sink()
        } label: {
            // ONE LAYOUT WIDTH, THE GLASS DRAWN ROUND THE WORDS: the label is always laid out at the widest pill's
            // width and only the capsule drawn on it changes, from its middle. Laid out at each words' own width, every
            // word kept its distance from the pill's left edge while the width moved (the text's place slides, its size
            // jumps), so new words were cut on the right and the old ones rode the narrowing edge, filmed 19 Dec
            ZStack {
                // the undo mark (never an SF Symbol): the set's share arrow turned to point back, on the 8 by 8 grid
                // (IconsDrawn "undo"; the hand-drawn bow before it had a bent head), 8 pt before the words
                Icon5Still(key: "undo", progress: 0, ink: white ? Palette.white : Palette.ink, size: 15)
                    .opacity(notice ? 0 : 1)
                    // (a notice has no undo: its words stand centred, 10 Dec)
                    .offset(x: -text / 2 - 4)
                    // (it moves with the drop: with its animation taken away it jumped to the drop's end place while
                    // the rest moved, onto the I of the words on the rise and into the water first on the sink, 121)
                // new words in a drop that is up roll in: the old ones go up out of the pill's top, the new come up
                // from its foot, both cut by the capsule (they faded out and in, restudy 18 Dec; then .numericText()
                // blurred them letter by letter and mixed the two, "Can't find you are", filmed 19 Dec)
                ZStack {
                    Text(words)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(white ? Palette.white : Palette.ink)
                        .lineLimit(1)
                        // (8 Nov: nothing held it to the capsule, so a long town's words ran off both edges) cut in the
                        // middle, the place's start and "stamped" kept (never smaller type, 15 Nov)
                        .truncationMode(.middle)
                        .frame(width: text)
                        .id(words)
                        .transition(.asymmetric(insertion: .offset(y: 30), removal: .offset(y: -30)))
                }
                .frame(width: Self.most(L) - 28 - 23)
                .offset(x: notice ? 0 : 11.5)
            }
            // the words and the icon are cut at the water's edge: they come up out of the water with the drop and go
            // back down into it as it sinks (they switched on whole at the first frame of the rise, so for 4 frames
            // they were written over the tab icons inside the capsule, 10 Dec film 118; and they went blank on the
            // first frame of the sink). The mask's foot is the edge, in the label's own space: 30 pt under its middle
            // while up, 22 pt above it while in, moved with the same animation as the drop
            // (and with the drop sunk for a page or the water at full: its words stood over the tab capsule on France's
            // page, filmed 19 Dec, for the drop's glass is the water's and its own opacity is not what hides it)
            // (as wide as the widest pill: at the words' own width a long name lost its undo mark and its last letter)
            .mask { Rectangle().frame(width: Self.most(L), height: 400).offset(y: (up && !(atFull || water.pageUp) ? 30 : -22) - 200) }
            .frame(width: Self.most(L), height: 36)
            // the words keep their width; only the glass narrows round them as the drop goes into a shut capsule, and
            // cuts their ends (laid out at the narrow width they read "Isle of Man an…gdom" for the sink's frames, 119)
            // as wide as its words + 28 pt (the icon's 23 pt too), up to the screen less 24 pt a side
            .clipShape(CentredCapsule(width: inner + 28))
            // its words at the standard sizes only: the pill is 36 pt high
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            // the water's own kind of glass (clear, as the water is since 25 Nov), so inside the water it merges
            // away (a different glass stood in the water as a second shape, 12 Nov, 14 Nov and 25 Nov)
            // (the water's own glass, whichever it is: clear drop in the page sheet's frost showed as a pale capsule)
            // (wholly sunk, no glass at all: inside the water's container an opacity does not hide glass)
            .glassEffect(away ? .identity : water.pageSheet || WaterView.frostTrial(water) || frosted ? PageGlass.surface : Glass.see,
                         in: CentredCapsule(width: inner + 28))
            // touched over 44 pt (the pill is drawn 36 pt high), on the drawn pill only
            .frame(minHeight: 44)
            .contentShape(CentredCapsule(width: inner + 28))
        }
        .buttonStyle(.plain)
        // rises out of the edge: from wholly inside it (its 36 pt merged into the water's glass, so nothing shows; at
        // edge + 4 its top stuck 14 pt out as a bump on every sheet, 30 Oct) to 30 pt above it
        // (a page up or the water at full: it sinks into the edge as at its 4 s and rises out again after; it faded
        // there, critic 19 Dec)
        .position(x: L.W / 2, y: up && !(atFull || water.pageUp) ? edge - 30 : edge + 22)
        // (a change of section goes at once, the drop with it: it glided from the old water's edge to the new one's, its
        // words up through Regions' rows, 24 Dec film)
        .animation(water.modeSwitching ? nil : Motion.quick, value: atFull || water.pageUp)
        // (not over a place's page: the page is the screen, 8 Nov: "Canada stamped" sat on France's page)
        // (taken from sight in one step once it is inside the glass, never a fade; back at once as it rises again. A
        // timer and a flag left its words over the tab capsule on France's page, filmed 19 Dec)
        .opacity(atFull || water.pageUp ? 0 : 1)
        .animation((atFull || water.pageUp) && !water.modeSwitching ? .linear(duration: 0.01).delay(0.3) : nil, value: atFull || water.pageUp)
        .allowsHitTesting(up && !atFull && !water.pageUp)
        .accessibilityLabel(notice ? words : "Undo \(words)")
        .accessibilityHint(plain && act != nil ? (words == water.standingWords ? "Tries again" : "Opens Settings") : "")
        .accessibilityHidden(!up)
        // with a stamping card up the drop waits and rises as the card closes (4.2.3), so it never sits on the card's Details | Verify?
        // (a region's, town's or thing's card the same: its Details | Verify? row is where the drop rises)
        .onChange(of: marks.changes) { _, _ in if card.isOpen || regionCard.isOpen || passport.shown { pendingKind = nil; pending = true } else { rise() } }
        // Not kept waits for the card the same way (10 Dec film: it rose over the book's Details | Verify? row, glass on
        // glass, the row's words through it); what was not kept stays in memory meanwhile
        .onChange(of: marks.notKept) { _, _ in if card.isOpen || regionCard.isOpen || passport.shown { pendingNotice = true } else { riseNotKept() } }
        .onChange(of: card.isOpen || regionCard.isOpen || passport.shown) { _, open in
            guard !open else { return }
            if pendingNotice { pendingNotice = false; pending = false; riseNotKept() }
            else if pending { pending = false; rise(kind: pendingKind) }
        }
        // (14 Nov: a Pins map's drop stayed up over Countries after a switch, a tap there undoing a Pins step
        // from another map) a change of map or tab sinks it; the step stays, for a shake
        .onChange(of: water.dropAsks) { _, _ in
            let w = water.dropWords
            if w.words.isEmpty { if plain && up { sink() }; return }
            rise(notice: w.words, plain: true, act: w.act, stays: w.stays)
        }
        // A SHAKE ASKS FIRST (17 Dec critic): the drop rises with the last step's words and its tap undoes; with a card
        // up it waits for the card as a change's drop does. At full there is no edge to rise from, and the shake is not
        // taken there
        .onReceive(NotificationCenter.default.publisher(for: .wyaShake)) { _ in
            // (the tab you are on: a shake on Lists offers the Lists' last change, never a map stamp from another tab;
            // the Profile has nothing to undo, restudy 18 Dec)
            // (nothing to undo: nothing happens, as iOS's own shake; it buzzed, critic 18 Dec)
            if water.lists {
                guard let u = lists.undo, lists.book == u.after else { return }
                UIAccessibility.post(notification: .announcement, argument: "Undo \(u.words)?")
                rise(undo: u.words)
                return
            }
            guard !water.profile else { return }
            guard marks.canUndo else { return }
            guard form.page <= 0.5 else { return }
            if card.isOpen || regionCard.isOpen || passport.shown { Feel.tap(); pendingKind = UndoTab.pins; pending = true; return }
            UIAccessibility.post(notification: .announcement, argument: "Undo \(marks.lastWords ?? "the last change")?")
            rise(kind: UndoTab.pins)
        }
        // a swipe's undo or redo, said (no undo in it: a tap only sinks it)
        .onReceive(NotificationCenter.default.publisher(for: .wyaUndone)) { n in
            guard let w = n.object as? String, form.page <= 0.5, !(card.isOpen || regionCard.isOpen || passport.shown) else { return }
            rise(notice: w, plain: true)
        }
        // THE LISTS' UNDO (a thing taken out, a bulk add, a shorter plan): the same drop, out of the tab capsule
        .onChange(of: lists.undo?.id) { _, id in
            // (and on the map, where a place's hold menu has "Remove from <list>": its undo was offered and never
            // shown, VoiceOver alone said it, critic 19 Dec)
            let onMap = !water.profile && form.page <= 0.5 && !(card.isOpen || regionCard.isOpen || passport.shown)
            if id != nil, let u = lists.undo, water.lists || onMap { rise(undo: u.words) }
            else if id == nil, owned, up { sink() }
        }
        // (the Lists' write refused: said in the drop, a tap writes again; refused while another tab is in front, it
        // waits for Lists, as the map's waits for a card: a quick switch of tab hid it for good, critic 18 Dec)
        .onChange(of: water.lists) { _, on in
            if owned, up { sink() }
            if on, listsNotKept { listsNotKept = false; riseListsNotKept() }
        }
        .onChange(of: lists.notKept) { _, _ in
            if water.lists { riseListsNotKept() } else { listsNotKept = true }
        }
        .onChange(of: water.head?.mode) { _, _ in pending = false; pendingNotice = false; if up { sink(atOnce: true) } }
        .onChange(of: water.profile) { _, _ in pending = false; if up { sink() } }
    }
    @State private var card = CardState.shared
    @State private var regionCard = RegionCardState.shared
    @State private var passport = Passport.shared
    private static let icon = "undo-stroke"
    private static let hasIcon = IC5.all[icon] != nil || IC5.drawn[icon] != nil
    @State private var pending = false
    @State private var pendingNotice = false
    @State private var listsNotKept = false
    private func riseListsNotKept() { rise(notice: "Not kept, try again", plain: true, act: { ListsStore.shared.tryAgain() }) }
    private func riseNotKept() { rise(notice: marks.canTryAgain ? "Not kept, try again" : "Not kept") }
    /// the widest the pill may be: the screen less 24 pt a side (it was the tab capsule's ~275 pt, and a territory's
    /// words, two names and the verb, were cut in the middle)
    private static func most(_ L: Layout) -> CGFloat { L.W - 48 }
    /// the words' own width at the drop's text style (the pill is as wide as its words, up to the capsule)
    private static func width(_ s: String) -> CGFloat {
        let base = UIFont.preferredFont(forTextStyle: .subheadline)
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        return ceil((s as NSString).size(withAttributes: [.font: font]).width) + 2
    }

    private func rise(notice say: String? = nil, plain isPlain: Bool = false, act a: (() -> Void)? = nil, stays: Bool = false,
                      undo own: String? = nil, kind k: Bool? = nil) {
        plain = isPlain
        act = a
        owned = own != nil
        notice = say != nil
        // (a change's drop offers that change, whichever kind it was; a shake, the screen's)
        kind = k ?? marks.newestPins ?? UndoTab.pins
        let said = own ?? say ?? marks.words(pins: kind) ?? ""
        // (a drop that is up given new words, "Finding you" to "Can't find you", "Louvre removed" to "Uffizi removed":
        // the pill grows to them with the drop's own motion and the words roll over, never a cut)
        // (10 Dec-style middle frames, 18 Dec: the new words drawn at once were cut by the still-narrow pill for ten
        // frames; then they faded out and in, which the design rules forbid outside lists, 18 Dec)
        if up && said != words { withAnimation(Motion.chrome) { words = said } } else { words = said }
        // (the water takes touches only inside its outline, and the drop stands 30 pt above it: every tap on it went
        // nowhere, filmed 10 Dec 02:31; the water's touch shape now holds the pill too, while it is up)
        UndoDropSpot.shared.width = (notice ? 0 : 15 + 8) + min(Self.width(words), Self.most(water.layout) - 28 - 23) + 28
        UndoDropSpot.shared.up = true
        if !up {
            // (a refusal has buzzed already and a wait is no event: the pour after it made two haptics for one thing,
            // critic 18 Dec; the pour is a change's, the step you can undo)
            if !plain { Feel.pour() }
            away = false
            withAnimation(Motion.chrome) { up = true }
        }
        hide?.cancel()
        // (a wait's words stay till its answer: "Finding you" sank at 8 s while the fix went on to 15 s, 18 Dec film)
        if stays { hide = nil; return }
        let w = DispatchWorkItem { sink() }
        hide = w
        // (Not kept is read and decided on: 8 s; an undo, 4 s. 10 Dec: a tap at 4.5 s found it gone)
        DispatchQueue.main.asyncAfter(deadline: .now() + (notice ? 8 : 4), execute: w)
    }

    private func sink(atOnce: Bool = false) {
        hide?.cancel()
        UndoDropSpot.shared.up = false
        if atOnce {
            var t = Transaction(animation: nil)
            t.disablesAnimations = true
            withTransaction(t) { up = false; away = true }
        } else {
        withAnimation(Motion.chrome) { up = false } completion: { if !up { away = true } }
        }
        // (words that stand till the trouble is over rise again once this has gone down)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if !up { water.standAgain() } }
    }
}

/// a capsule of a given width round the middle of its frame, its width moving smoothly (the drop's glass)
struct CentredCapsule: Shape {
    var width: CGFloat
    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }
    func path(in r: CGRect) -> Path {
        let w = min(width, r.width)
        return Capsule().path(in: CGRect(x: r.midX - w / 2, y: r.minY, width: w, height: r.height))
    }
}

/// WHERE THE DROP IS, for the water's touch shape: up, and how wide its pill is
@Observable final class UndoDropSpot {
    static let shared = UndoDropSpot()
    var up = false
    var width: CGFloat = 0
    /// the pill's touch area (44 high, as wide as it is drawn) over the water's edge, or nothing while it is in
    @MainActor func rect(_ water: Water, _ f: Water.Form) -> CGRect? {
        guard up, f.page <= 0.5, !water.pageUp else { return nil }
        let L = water.layout
        let edge = water.stop == .closed && !water.held ? L.capsule.minY : f.top
        return CGRect(x: L.W / 2 - width / 2, y: edge - 30 - 22, width: width, height: 44)
    }
}

/// the water's outline and, while the undo drop is up, its pill: the one shape the water takes touches in
nonisolated struct WaterTouchShape: Shape {
    var form: Water.Form
    var drop: CGRect?
    func path(in rect: CGRect) -> Path {
        var p = WaterShape(form: form).path(in: rect)
        if let d = drop { p.addRoundedRect(in: d, cornerSize: CGSize(width: 22, height: 22)) }
        return p
    }
}
