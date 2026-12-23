import PhotosUI
import SwiftUI

/// WHICH PLACE'S DETAILS ARE OPEN in the water (Part 4.4), and what is being edited; written once when they close
@MainActor
@Observable
final class DetailsState {
    static let shared = DetailsState()
    /// each text field's limit, as its row was drawn: typing past it is never cut off (24 Sep: the count turns red
    /// instead), and what is kept is what fits, when Details closes
    @ObservationIgnored var limits: [WritableKeyPath<StampDetails, String?>: Int] = [:]
    private(set) var key: PlaceKey?
    private(set) var name = ""
    var d = StampDetails() { didSet { if Self.picked(d) != Self.picked(oldValue) { showDay() } } }
    var times = 1
    var lived = false
    /// THE DAY ON THIS PLACE'S STAMP (), shown as the first visit's When until days are picked (10 Dec
    /// 15:51, : the visit already has a day, the one inked on its stamp)
    private(set) var stampDay: String?
    /// Lived here's Exact | Rough as tapped this time (nil: as the record has it); read when Details closes
    var livedRoughPick: Bool?
    /// a wished place's Details (4.4.5) instead of a stamped one's
    private(set) var wish = false
    var wd = WishDetails()
    var want = 1
    @ObservationIgnored private var start: (StampDetails, Int, Bool)?
    @ObservationIgnored private var wishStart: (WishDetails, Int)?
    @ObservationIgnored private(set) var opening = false

    var isOpen: Bool { key != nil }

    /// A DAY PICKED IS SEEN ON ITS STAMP (10 Dec 06:16: 3 Dec picked for Turkey, the water back at half, and the stamp
    /// above still said 10.12.26 until Details closed): each change to the days picked asks the store which day the
    /// stamp would take with them (the same rule as the written one), and the open passport inks it now; nothing is
    /// written until Details closes, as ever
    private static func picked(_ d: StampDetails) -> [String?] { [d.visitFrom] + (d.trips ?? []).map(\.from) }
    @ObservationIgnored private var dayAsk = 0
    private func showDay() {
        guard let key, !wish, key.kind == .country else { return }
        let dd = d
        dayAsk &+= 1
        let ask = dayAsk
        Task {
            let day = await MarkStore.shared.passportDay(key, details: dd)
            guard ask == dayAsk, self.key == key, let day else { return }
            Passport.shared.showDay(key.id, day)
        }
    }
    /// closing back to the Stamped list (A4.21 reversed): the sheet's words roll out for 0.26 s before it closes
    private(set) var rollingOut = false
    /// the words rolling out as the water lands, before it is given back (as Map settings'), and back in if Details
    /// are opened again meanwhile
    func rollWords(out: Bool, still: Bool = false) {
        if still { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { rollingOut = out }; return }
        withAnimation(out ? .smooth(duration: 0.15) : Motion.quick) { rollingOut = out }
    }

    /// `lived`: opened with Lived here on (a hold menu's Lived here, 11.5)
    func open(_ key: PlaceKey, name: String, water: Water, lived livedOn: Bool = false) {
        // one thing in the water at a time: not over Verify
        guard self.key == nil, !opening, !VerifyState.shared.isOpen, !VerifyState.shared.opening else { return }
        opening = true
        #if DEBUG
        let t0 = CACurrentMediaTime()
        #endif
        Task {
            defer { opening = false }
            #if DEBUG
            defer { NSLog("wya details open %.0f ms", (CACurrentMediaTime() - t0) * 1000) }
            #endif
            if let x = await MarkStore.shared.details(key) {
                d = x.details; times = max(1, x.times); lived = x.lived; livedRoughPick = nil
                // NOTES ARE ONE FIELD (10 Dec): what was written in the three old fields is joined into one, a blank
                // line between, nothing lost; kept that way only once Details is written
                let parts = [d.did, d.note, d.links].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !(d.did ?? "").isEmpty || !(d.links ?? "").isEmpty {
                    d.note = parts.isEmpty ? nil : parts.joined(separator: "\n\n"); d.did = nil; d.links = nil
                }
                stampDay = key.kind == .country ? await MarkStore.shared.passportDay(key, details: d) : nil
                start = (d, times, lived)
                if livedOn { lived = true }
                wish = false
            } else if let x = await MarkStore.shared.wishDetails(key) {
                wd = x.details; want = x.want
                // ONE NOTES FIELD, as a stamped place's (10 Dec: three note fields for one kind of thing were one too many):
                // what you'd do there is joined into the note, a blank line between, nothing lost; kept once written
                if let why = wd.why?.trimmingCharacters(in: .whitespacesAndNewlines), !why.isEmpty {
                    let note = wd.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    wd.note = note.isEmpty ? why : why + "\n\n" + note
                }
                wd.why = nil
                wishStart = (wd, want)
                wish = true
            } else { Water.refuse("Can’t open its details"); return }
            self.name = name
            self.key = key
            VerifyState.shared.leaveWater()
            Feel.tap()
            water.openDetails()
        }
    }

    /// the record as it would be written now (fields cut to their limits, one lived time settled), and whether it
    /// differs from what was there when Details opened
    private func settled() -> (StampDetails, Bool) {
        var dd = d
        for (k, m0) in limits {
            // (never shorter than it opened: a wish's notes joined into a stamp's can pass 2000 letters, and were cut
            // in silence by the next change of anything else, critic 18 Dec)
            let m = max(m0, (start?.0[keyPath: k] ?? "").count)
            guard let v = dd[keyPath: k], v.count > m else { continue }
            var cut = String(v.prefix(m))
            // links keep their whole lines: an address cut in half is no link
            if k == \StampDetails.links, let nl = cut.lastIndex(of: "\n") { cut = String(cut[..<nl]) }
            dd[keyPath: k] = cut
        }
        dd.lived = lived ? true : nil
        // ONE LIVED TIME, the one the pair shows (as a visit's): Rough with words keeps only the words; Exact with a
        // month keeps only the months. Settled here, not as you type: one letter of Rough would have taken every
        // Moved in / Moved out row away while you were still trying the pair
        let words = !(dd.livedRough ?? "").isEmpty
        let months = !(dd.from ?? "").isEmpty || (dd.stays ?? []).contains { !$0.from.isEmpty || !$0.to.isEmpty }
        if livedRoughPick == true, words { dd.from = nil; dd.to = nil; dd.stays = nil }
        if livedRoughPick == false, months { dd.livedRough = nil }
        // (the pair settling one time counts as a change; dd's own lived flag and cut fields are not compared here)
        let settled = dd.from != d.from || dd.stays != d.stays || dd.livedRough != d.livedRough
        let changed = (start.map { $0.0 != d || $0.1 != times || $0.2 != lived } ?? false) || (start != nil && settled)
        return (dd, changed)
    }

    /// KEPT ON THE WAY OUT (critic 17 Dec, data loss 4: edits lived only in memory until the sheet closed, so a long
    /// note and a switch to another app that iOS then ended lost it). The app going inactive puts what is in the open
    /// Details in a draft file, nothing more: no write, no "saved", no undo step while you are still typing (critic
    /// 18 Dec: Control Center or a permission alert brought "Japan saved" up over the sheet, and one visit became two
    /// undo steps). Closed as ever, the draft goes and the visit is written once. Ended by iOS with the sheet open,
    /// the draft is written at the next launch, as its close would have been
    private struct Draft: Codable {
        var key: PlaceKey
        var name: String
        var d: StampDetails?
        var times: Int?
        var lived: Bool?
        var wd: WishDetails?
        var want: Int?
    }
    private static var draftURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appending(path: "details-draft.json")
    }
    private static func forgetDraft() {
        if let u = draftURL { try? FileManager.default.removeItem(at: u) }
    }
    func keep() {
        guard let key, let u = Self.draftURL else { return }
        // (rows still rolling out taken out first, as closing does, or the draft would bring them back)
        let drops = pendingDrops; pendingDrops = [:]
        drops.values.forEach { $0() }
        var dr = Draft(key: key, name: name)
        if wish {
            guard wishStart.map({ $0.0 != wd || $0.1 != want }) ?? false else { Self.forgetDraft(); return }
            dr.wd = wd; dr.want = want
        } else {
            let (dd, changed) = settled()
            guard changed else { Self.forgetDraft(); return }
            dr.d = dd; dr.times = times; dr.lived = lived
        }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(dr) { try? data.write(to: u, options: .atomic) }
    }
    /// at launch, once the marks are read: a draft left by an app that was ended with Details open, written now
    static func keepDraft() async {
        guard let u = draftURL, let data = try? Data(contentsOf: u),
              let dr = try? JSONDecoder().decode(Draft.self, from: data) else { return }
        // (the draft goes only once its write is kept: it went first, so a store not open or a failed save left the
        // words in memory only, and ending the app lost them, critic 18 Dec)
        var ok = true
        if let w = dr.wd, let k = dr.want {
            ok = await MarkStore.shared.setWishDetails(dr.key, name: dr.name, details: w, want: k)
        } else if let d = dr.d, let t = dr.times, let l = dr.lived {
            ok = await MarkStore.shared.setDetails(dr.key, name: dr.name, details: d, times: t, lived: l)
        }
        if ok { forgetDraft() }
    }

    /// closed (pulled down, a tap off): kept, written once; nothing changed, nothing written (no undo drop)
    /// rows whose × was tapped and that are still rolling out: taken out of the details now if Details closes first
    /// (the copy written on close kept them, and the row came back)
    @ObservationIgnored var pendingDrops: [String: () -> Void] = [:]
    func close(water: Water, now: Bool = false) {
        guard let key else { return }
        let drops = pendingDrops; pendingDrops = [:]
        drops.values.forEach { $0() }
        let rolled = rollingOut
        if !now {
            guard !rollingOut else { return }
            if StampedList.backFromDetails && water.stampedList {
                withAnimation(.smooth(duration: 0.26)) { rollingOut = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
                    self?.close(water: water, now: true)
                    self?.rollingOut = false
                }
                return
            }
        }
        let n = name
        if wish {
            let changed = wishStart.map { $0.0 != wd || $0.1 != want } ?? false
            Self.forgetDraft()
            let (w, k) = (wd, want)
            self.key = nil
            wishStart = nil
            water.closeDetails(rolled: rolled)
            // (a wish's Details said nothing either: the book's capsule says Saved, as a stamped place's does, film 272)
            if changed { Task {
                let kept = await MarkStore.shared.setWishDetails(key, name: n, details: w, want: k)
                if kept, Passport.shared.isOpen { Passport.shared.showSaved(key) }
            } }
            return
        }
        let (dd, changed) = settled()
        Self.forgetDraft()
        let (t, l) = (times, lived)
        self.key = nil
        start = nil
        water.closeDetails(rolled: rolled)
        dayAsk &+= 1
        // (the day shown is let go once the write has landed: let go before, the stamp went back to its old day and
        // then forward again)
        if changed { Task {
            let kept = await MarkStore.shared.setDetails(key, name: n, details: dd, times: t, lived: l)
            Passport.shared.endShownDays()
            if kept, Passport.shared.isOpen { Passport.shared.showSaved(key) }
        } }
        else { Passport.shared.endShownDays() }
    }
}

/// DETAILS IN THE WATER (Part 4.4): the record of one stamped place, at 50%, pullable to full; no Done, no Save.
/// Laid out as Map settings are: black and
/// white only; rows 52 pt with their name on the left and their value on the right; a choice is its word, the chosen
/// one a black capsule with white words that just appears; section
/// names 17 pt semibold black; every word lines up on one 16 pt edge. Haptics only.
/// Not here yet (logged): a visit's exact dates (they wait for our own calendar), Photos,
/// the letters rolling at a limit. (A lived time and a place you
/// went come and go by A4.14 / A4.15 as built: see `arrive`, `removeRow`.)
struct DetailsSheet: View {
    let water: Water
    /// the map, for the regions a town stamped from here stamps with it
    var map: MapController?
    @State private var s = DetailsState.shared
    @State private var marks = MarkStore.shared
    @FocusState private var typing: String?
    @State private var kb: CGFloat = 0
    /// the keyboard on its way down (its time and a frame more): the rows are still growing back to their height
    @State private var kbGoing = false
    @State private var kbGoingJob = 0
    @State private var kind: String?
    @State private var placeName = ""
    @State private var scrolled = false
    /// the gaps between rows (content coordinates) a list may end in (0.7)
    @State private var cuts: [CGFloat] = []
    /// the rows' spans (rows inside rows merged), for the soft edge at the foot (EdgeRows.foot)
    @State private var spans: [EdgeRows.Span] = []
    /// the foot's soft edge: 16 pt, or the gap it ends in when that gap is narrower (EdgeRows.foot)
    @State private var foot: CGFloat = 16
    /// A4.14 / A4.15: a lived row's identity (the stays carry none), and the rows whose space is open but whose
    /// words and circle are not in yet (`arriving`), are on their way out (`leaving`), or are drawn as plain words
    /// for the roll (`rolling`: a field cannot roll its words, so it is swapped for a Text that looks the same)
    @State private var livedIDs: [String] = []
    @State private var tripIDs: [String] = []
    /// the visits whose adding raised Times, and from what to what
    @State private var raisedTimes: [String: (from: Int, to: Int)] = [:]
    /// the block on screen while a Lived swap runs (nil: the one Lived says)
    @State private var shownLived: Bool?
    /// the block under Lived here shut while it swaps (a drawer)
    @State private var blockClosed = false
    /// A4.21's Details end: opened from a Stamped list row, the sheet's words start as blanks and roll in (its shapes
    /// grow); closing back to the list they roll out first (`DetailsState.rollingOut`), then the list rises
    @State private var sheetGone = StampedList.backFromDetails
    /// how far below its place the sheet still is, coming up from the list (0 in place)
    @State private var rise: CGFloat = StampedList.backFromDetails ? 900 : 0
    /// every word blank and every shape at 0: the Lived block swapping, or the whole sheet coming from / going to the list
    private var out: Bool { sheetGone || s.rollingOut }
    /// the visits' or the lived block's words blank (the sheet's own roll; the Lived swap is a drawer, not a roll)
    private var blockOut: Bool { out }
    @State private var swapJob = 0
    @State private var placeIDs: [String] = []
    @State private var arriving: Set<String> = []
    @State private var leaving: Set<String> = []
    @State private var rolling: Set<String> = []
    /// A VISIT, TIME OR PLACE ADDED OR TAKEN AWAY ROLLS ITS WORDS, as the sheet's own open and close do (its words came
    /// whole in one frame after its space had opened, and went in one, film 217); otherwise words change at once
    private func rollT(_ blank: Bool) -> ContentTransition { rolling.isEmpty ? .identity : .numericText(value: blank ? 0 : 1) }

    static let modes = ["visit", "airport", "through", "other"]
    static let purposes = ["holiday", "work", "family", "study", "other"]
    /// HOW LONG a visit was when its days aren't known: a number of days, never a range or a word (13 Sep); kept as
    /// the number (12). A length picked before in words reads as its days until it is changed.
    static let wordDays: [String: Int] = ["day": 1, "days": 3, "week": 7, "weeks": 14, "month": 30, "longer": 60]
    static func lengthDays(_ v: String?) -> Int? { v.flatMap { Int($0) ?? wordDays[$0] } }
    static let whys = ["grew-up", "work", "study", "family", "partner", "other"]
    static let kinds = ["city", "area", "landmark", "mountain", "water", "nature", "spot", "stay", "station", "route", "event", "other"]
    static func word(_ k: String) -> String {
        switch k {
        case "family": return "Family and friends"
        case "grew-up": return "Grew up"
        default: return k.prefix(1).uppercased() + k.dropFirst()
        }
    }

    /// A PLACE THAT IS NOT SOMEWHERE YOU STAY (a mountain, a museum, a park, a sea, a place of your own): nobody lives
    /// on Mount Everest or is there . Its Details are when you were there, how often, your notes,
    /// your rating and who with: no Lived here, no How, no Trip, no places inside it. A country, a region and a town
    /// keep them all.
    /// the sheet's name (or what it is) and Done, over the rows
    @ViewBuilder private var headRow: some View {
        // the place's name heads the sheet only when no card shows above it (at full the card has gone)
        // (the passport too: its name capsule stands over Details, and Spain read twice, 10 Dec 04:40)
        // DONE AT THE TOP ROW'S END, at every stop (10 Dec 15:51): closing
        // was only a tap on the map, which says nothing; Done closes the same way, writes, and the book's
        // Details capsule (or, with no book, the undo drop) says it was saved
        HStack(alignment: .center, spacing: 12) {
            // (under a card or the book, whose capsule already names the place, the row says what the
            // sheet is, so Done never stands alone at the end of an empty row)
            // (the words roll out as settings' do before the water is given back: with .identity they went
            // in one frame and World 9 cut in after them, film 192)
            DetailsTitle(water: water, name: s.name, wish: s.wish, blank: sheetGone || s.rollingOut, out: out)
            Spacer(minLength: 0)
            Button { Feel.tap(); s.close(water: water) } label: {
                Text(out ? Caption.blank("Done", "\u{2002}") : "Done")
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
        // (a bar's words, as the app's other bars: at the largest sizes Done filled its 44 pt capsule top to bottom, 23 Dec)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var aThing: Bool { s.key?.kind == .thing || s.key?.kind == .yours }

    var body: some View {
        let L = water.layout
        // THE HEAD ROW STAYS (10 Dec 15:51): the name and Done were the list's first
        // row, so typing at full, the list scrolled to the field took Done off the top, and nothing said how to finish.
        // They stand over the rows now, as a sheet's bar does in Apple's apps: 4 over them, 44 tall, 24 to the rows (the
        // list's own 4 on its top making the 28 between rows); at rest everything stands where it stood
        let lead: CGFloat = 72
        // whole rows only at rest (0.7): the visible height ends in the gap between two rows, the soft edge over that
        // gap, and a scroll stops where the bottom lands in a gap (the top passes under the water's soft edge, 4.4.2)
        let wide = water.stop == .full
        // BELOW FULL THE ROWS RUN DOWN TO THE TABS (10 Dec):
        // cut to whole rows, the sheet under the passport ended after How with 180 pt of empty water under it and
        // nothing to say 13 more parts were below. Now the rows fill the water and the last one goes under a soft
        // edge, as Apple's own half sheets show there is more; a drag up takes the water to full, where they scroll
        // (not over the keyboard, 10 Dec: the cut is measured from the list's top, and with the list scrolled to the
        // field being typed in it left up to 155 pt of empty water above the keyboard; the keyboard's edge is the foot)
        // (the rows' place is read from the water each frame by DetailsPlace, not here: made here, every frame of a
        // rise rebuilt the whole sheet, and with the keyboard being made on the same thread the water stood still
        // 100 ms and then jumped up to 160 pt, films 274 to 282)
        DetailsPlace(water: water, kb: kb, lead: lead, cuts: cuts, rise: rise, band: rowsScroll, head: headRow) {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 28) {
                    if s.wish {
                        wishBlock
                    } else {
                        // LIVED HERE IS THE FIRST ROW, A BAND SIDE TO SIDE (10 Dec): on it turns black, and the sheet becomes the
                        // lived record (its times and why), the visit rows put away (kept, back when it is turned off: living there is
                        // not a visit). On 19 Nov it had become a row with a plus under Add a visit, hidden at the sheet's foot
                        if !aThing {
                            band("Lived here", on: s.lived, blank: out) { swapBlock() }
                        }
                        // (the two blocks swap as drawers, one after the other: the one going slides up under the band
                        // and shuts, then the other opens down from under it, its rows uncovered from the top, 10 Dec)
                        // (both blocks are built always and only shut by their height: built at the swap, the lived rows
                        // took 65 ms to make and the drawer's first frames were lost, so they stood whole at once, film 159)
                        let livedShown = !aThing && (shownLived ?? s.lived)
                        VStack(alignment: .leading, spacing: 0) {
                            shutter(!blockClosed && !livedShown) { visitsBlock }
                            if !aThing { shutter(!blockClosed && livedShown) { livedBlock } }
                        }
                        if !aThing { placesBlock }
                        // ONE NOTES FIELD (10 Dec): what you did, anything else and links are all notes; the three already
                        // written were joined into this one as Details opened
                        section("Notes", blank: out, box: true) {
                            if out { fieldWords("Add a note", s.d.note, gone: out) }
                            else { field("Add a note", name: "Notes", id: "note", max: 2000, lines: true, \.note) }
                        }
                        // THE STARS ACROSS THE WHOLE ROW, large, with no label (10 Dec: they were small and hard to see)
                        stars.opacity(out ? 0 : 1).transaction { $0.disablesAnimations = true; $0.animation = nil }
                        photosBlock
                        // WITH AS ONE FIELD THE ROWS' WIDTH, as Places' (10 Dec: it was a word at the left and a Names capsule
                        // at the far right)
                        section("With", blank: out, box: true) {
                            if out { fieldWords("Names", s.d.with, gone: out) }
                            else { field("Names", name: "With", id: "with", max: 120, \.with) }
                        }
                        // THE COUNTRY'S REGIONS LAST (18 Dec: Russia's 83 federal subjects stood above Places, Notes,
                        // the stars, Photos and With, three long swipes down; what you wrote comes first, the long list
                        // of chips after it). A drawer: read late, it opens down at the foot, the rows above it still
                        // (above Places it pushed them down as it opened, film 241)
                        drawer(!aThing && !regionUnits.isEmpty) { regionsBlock }
                    }
                }
                // (a tap on the water between rows puts the keyboard away, 10 Dec 06:50: a month's number pad has no
                // return key, and only a scroll closed it)
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { if typing != nil { typing = nil } })
                // (a pull down from the list's top at full brings the water down, Water/WaterHandoff)
                .background(WaterHandoff())
                .background(RowsScrollProbe(box: rowsScroll).frame(width: 0, height: 0).allowsHitTesting(false))
                .padding(.horizontal, 16 + (wide ? L.sheetInset : 0))
                .padding(.top, 4)
                .padding(.bottom, 24)
                .id(Self.topRow)
                .coordinateSpace(name: EdgeRows.space)
                .onPreferenceChange(EdgeRows.self) { spans = EdgeRows.spans($0); cuts = EdgeRows.cuts($0, narrow: true); settleRows() }
            }
            .scrollBlur()
            .scrollIndicators(.hidden)
            // (each row's grey on the map stays inside the list: out of it, it stood over the map above the sheet)
            .greyClipped()
            // from the Stamped list: the sheet comes up through its bottom soft edge as one block, its words in place,
            // as the list went down through it (21 Nov: it stood there whole in one frame; its words' roll was never seen)
            .offset(y: rise)
            // THE ROWS SCROLL AT HALF TOO (10 Dec): below full a drag on the rows was the water's, so the 13 parts under the
            // passport could only be reached by taking the water to full. Now they scroll at half; a pull down from
            // their top still brings the water down (WaterHandoff), and the water's top edge raises it
            .scrollDismissesKeyboard(.interactively)
            // the water's top blurs only once content scrolls under it (4.4.2); neither edge cuts a word sharply
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: scrolled ? 20 : 0)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: wide ? foot : 44)
                }
                .animation(Motion.reduce ? nil : .easeInOut(duration: 0.15), value: foot)
            }
            // (not while typing, 10 Dec: the keyboard's edge is the foot then, as in settleRows, and the list goes where
            // the field being typed in is revealed)
            // (nor while the keyboard is still going down, film 229: the rows grow back over its 0.25 s and the rule
            // took each height on the way as the list's, aiming it at a new gap each frame; the list shook and came to
            // rest 70 to 240 pt lower, the field just typed in and the rows under it carried off down the screen)
            .scrollTargetBehavior(GapSnap(cuts: cuts, off: typing != nil || kbGoing))
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > 1 }) { _, v in scrolled = v }
            .onScrollGeometryChange(for: CGFloat.self, of: { [spans] g in EdgeRows.foot(g.contentOffset.y + g.containerSize.height, spans) }) { _, v in foot = v }
            .onChange(of: scrollAsk) { _, id in
                guard let id else { return }
                withAnimation(Motion.quick) { proxy.scrollTo(id, anchor: .top) }
                scrollAsk = nil
            }
            .onChange(of: typing) { _, id in
                // (typing ended by a row taken away stays where it is: the list is being worked on)
                if id == nil, quietBlur { quietBlur = false; return }
                // typing takes Details to full, card or not (the card goes back as the water rises; 30 Oct
                // 10:59); the field scrolls above the keyboard; keyboard down, back to 50%
                if let id {
                    // (the keyboard coming shortens the rows; their frame leaves the safe area under them, and UIKit moved
                    // the list 112 pt down in one frame for that inset, 10 Dec: held still until the field is revealed)
                    // the field rises with the keyboard (kb's change below); with the keyboard already up, at once; and
                    // once more after, should no keyboard come (a hardware one)
                    if kb == 0 { rowsScroll.hold(0.7) }
                    if water.stop != .full { raisedForTyping = true; water.go(.full) }
                    if kb > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { revealTyping() } }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { revealTyping() }
                } else if water.details, water.stop == .full, !water.stampedList, calOpen == nil, raisedForTyping {
                    raisedForTyping = false
                    // (not with a calendar open: below full it could not be scrolled to)
                    // (opened from the Stamped list it stays at full, the list's height: lower was the list's pull down)
                    // the rows go home to their top as the water comes down: below full they cannot be scrolled,
                    // and they stayed wherever the typing had left them (10 Dec 05:54: mid-Provinces under the passport)
                    withAnimation(Motion.quick) { proxy.scrollTo(Self.topRow, anchor: .top) }
                    water.go(.half)
                }
            }
        }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // (the rows' foot moves with the keyboard, in its time: set at once, the rows under it went in one frame
            // while the keyboard was still coming up from the screen's foot, 10 Dec)
            let t = (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.35
            withAnimation(Motion.reduce || t <= 0 ? nil : .easeOut(duration: t)) { kb = f.minY >= L.H - 1 ? 0 : L.H - f.minY }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { n in
            let t = (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.35
            kbGoing = true
            kbGoingJob &+= 1
            let job = kbGoingJob
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.1) { if job == kbGoingJob { kbGoing = false } }
            withAnimation(Motion.reduce || t <= 0 ? nil : .easeOut(duration: t)) { kb = 0 }
        }
        // the keyboard arriving: the field being typed in goes up with it (just after the rows take their new height)
        .onChange(of: kb) { was, now in
            if was == 0, now > 0, typing != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { revealTyping() } }
        }
        // the rows' identities follow the stored rows (a change from outside, an undo, makes them fresh)
        .onChange(of: livedTimes.count, initial: true) { _, n in livedIDs = Self.synced(livedIDs, n) }
        // the place no longer stamped (or no longer wished) under it: undone by a shake or a three-finger swipe, or
        // taken off another way. Details closes rather than stand open for a record that is gone (what was typed could
        // no longer be kept)
        .onChange(of: s.key.map { k in s.wish ? marks.state(k).wished : marks.state(k).stamped } ?? true) { _, still in
            if !still { s.close(water: water, now: true) }
        }
        .onAppear {
            // (a country whose Provinces were read already, as its card opened: there from the first frame)
            if regionUnits.isEmpty, let k = s.key, k.kind == .country, !s.wish, let e = DetailsRegions.cache[k.id.lowercased()] {
                applyRegions(e, k.id.lowercased())
            }
            // from the list: the words roll in once the list has gone (they start as blanks, see `sheetGone`)
            guard sheetGone else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { sheetGone = false; rise = water.layout.capsule.minY - 24 - max(water.form().top + 20, water.layout.headBottom + 8) }
                DispatchQueue.main.async { withAnimation(Motion.quick) { rise = 0 } }
            }
        }
        // BACK TO THE LIST, the way they came: the rows go down through the bottom edge as their words roll out
        // (film 241: the words rolled out where they stood and the empty glass faded away with the water's room)
        .onChange(of: s.rollingOut) { _, v in
            guard v, StampedList.backFromDetails, water.stampedList, !Motion.reduce else { return }
            withAnimation(.smooth(duration: 0.26)) { rise = water.layout.capsule.minY - 24 - max(water.form().top + 20, water.layout.headBottom + 8) }
        }
        .onChange(of: 1 + (s.d.trips?.count ?? 0), initial: true) { _, n in tripIDs = Self.synced(tripIDs, n) }
        .task(id: s.key) { await loadRegions() }
        .onChange(of: s.key) { _, k in
            livedPick = nil; raisedForTyping = false
            // THE KEYBOARD GOES WITH DETAILS (Done or a map tap while typing, film 268): it stood over the book for
            // 0.6 s after the water had gone and then vanished in one frame, the field it served taken away with the
            // rows; now it is sent down as Details starts going, so the two go down together (quietly: no water stop)
            if k == nil, typing != nil { quietBlur = true; typing = nil }
        }
        .onAppear { Self.test = { driver($0) } }
        .onChange(of: s.d.places?.count ?? 0, initial: true) { _, n in placeIDs = Self.synced(placeIDs, n) }
    }

    // MARK: the blocks

    /// A WISHED PLACE (4.4.5): how badly (5 stars, feeding Wishlist+; a wish is at least 1), when (Someday /
    /// Sometime soon / Next trip, or in your own words), what you'd do there, notes
    private var wishBlock: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 0) {
                // THE STARS ACROSS THE WHOLE ROW, no word, as Rating's (10 Dec: small stars at the row's right end were
                // hard to see and needed no word): 24 pt after "How badly" at the row's right end, the same fault on a wish
                wishStars
                choiceWords("When", [("someday", "Someday"), ("soon", "Sometime soon"), ("next", "Next trip")],
                            chosen: s.wd.prio) { s.wd.prio = $0 }
                // the time in your words (40), empty as a visit's Rough line (10 Dec: it said When again
                // under When's choices, the row's name twice); a box at the part's end gives 4 back, as section(box:)
                wishField("In words", id: "wishWhen", max: 40, \.when)
            }
            .padding(.bottom, -4)
            section("Notes", box: true) {
                wishField("Add a note", id: "wishNote", max: 2000, lines: true, \.note)
            }
        }
    }
    /// 1 to 5 stars; a wish never goes below 1 (the first star refuses to clear)
    private var wishStars: some View {
        HStack(spacing: 0) {
            ForEach(1 ... 5, id: \.self) { n in
                RatingStar(on: n <= s.want)
                    .frame(width: Self.starSize, height: Self.starSize)
                    .frame(height: 64)
                    .contentShape(Rectangle().inset(by: -16))
                    .onTapGesture {
                        if n == s.want && n == 1 { Feel.refuse(); return }
                        Feel.tap(); s.want = n == s.want ? 1 : n
                    }
                if n < 5 { Spacer(minLength: 8) }
            }
        }
        .edgeRow()
        .accessibilityElement()
        .accessibilityLabel("How badly")
        .accessibilityValue("\(s.want) of 5")
        .accessibilityAdjustableAction { dir in s.want = max(1, min(5, s.want + (dir == .increment ? 1 : -1))) }
    }
    private func wishField(_ empty: String, id: String, max: Int, lines: Bool = false,
                           _ k: WritableKeyPath<WishDetails, String?>) -> some View {
        TextField(empty, text: Binding(get: { s.wd[keyPath: k] ?? "" }, set: { v in
            // (a note already longer, its why joined in, is never cut by the next key: only kept from growing)
            let lim = Swift.max(max, (s.wd[keyPath: k] ?? "").count)
            if v.count > lim { Feel.refuse() }
            let c = String(v.prefix(lim))
            s.wd[keyPath: k] = c.isEmpty ? nil : c
        }), prompt: Text(empty).foregroundStyle(Palette.ink.opacity(0.5)), axis: lines ? .vertical : .horizontal)
        .font(.body)
        .foregroundStyle(Palette.ink)
        .lineLimit(lines ? 1 ... 12 : 1 ... 1)
        .boxed(true, gone: false) { typing = id }
        .edgeRow()
        .focused($typing, equals: id)
        .id(id)
    }

    /// the visit whose calendar is open under its When row
    @State private var calOpen: Int?
    /// EXACT / ROUGH (4.4.3's pair, per visit): Rough picked in the open drawer (nil: as the visit is, Rough when it has
    /// words and no days)
    @State private var roughPick: Bool?
    /// the pair's swap under way: the part going has closed and the one coming has not opened yet
    @State private var roughSwap = false
    /// the same for Lived here's pair
    @State private var livedSwap = false
    /// I STILL LIVE HERE's swap (flipNow): what the last time's moving out shows, its words blanked, Add time's drawer
    @State private var nowShown: Bool?
    @State private var nowBlank = false
    @State private var nowRows: Bool?
    @State private var nowJob = 0
    /// Lived here's pick as the view holds it (the shared state's copy is for the write); held only there, the drawers
    /// swapped in one frame, never sliding (film 75)
    @State private var livedPick: Bool?
    /// the water was below full when typing began and the typing took it up: only then does the keyboard going take it
    /// back to half (pulled to full by hand, it stayed there no more: put the keyboard away and the list jumped to its
    /// top and the water fell to half, film 76)
    @State private var raisedForTyping = false
    /// the rows' own scroll view, for the water under them (RowsScrollBand)
    @State private var rowsScroll = RowsScroll()
    @State private var settleJob = 0
    /// typing ended by a row taken away, not by the person: the water stays where it is
    @State private var quietBlur = false
    /// a lived row's month column: (71 pt) and (80 pt) at the body size, with a little to spare,
    /// growing with the text size
    @ScaledMetric(relativeTo: .body) private var monthColumn: CGFloat = 88
    private var visitsBlock: some View {
        let n = 1 + (s.d.trips?.count ?? 0)
        return VStack(alignment: .leading, spacing: 0) {
            row("Times", blank: blockOut) { stepper }
            // one row per trip (4.4.3): each visit its time in words (until our own calendar
            // exists), how and why; the × only when there is more than one
            ForEach(0 ..< n, id: \.self) { i in
                visitRows(i, key: Self.key(tripIDs, i, "trip"), count: n)
                    .padding(.top, i == 0 ? 0 : 28)   // a part's gap between one visit and the next (now headed)
            }
            // (its plus says it adds, as Pins' New layer: the bare words read as a label, 15 Nov)
            // (10 Dec: on its clear glass circle, the steppers' and date's column; a bare plus floated at the edge)
            row("Add a visit", blank: blockOut) {
                Icon5(key: "plus", ink: Palette.ink, size: 15).frame(width: 36, height: 36)
                    .glassEffect(out ? .identity : Glass.see, in: .circle)
                    .opacity(out ? 0 : 1)
            }
                .contentShape(Rectangle())
                .onTapGesture { addTrip() }
                // (one button: its plus was read as a second, unnamed one)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Add a visit")
                .accessibilityAddTraits(.isButton)
        }
    }

    /// visit i's key paths: the first visit is the record's own fields, the others its `trips`
    private func tk(_ i: Int, _ field: WritableKeyPath<StampDetails.Trip, String?>) -> WritableKeyPath<StampDetails, String?> {
        let visit: WritableKeyPath<StampDetails, StampDetails.Trip> = \StampDetails.[trip: i]
        return visit.appending(path: field)
    }
    @ViewBuilder
    private func visitRows(_ i: Int, key k: String, count n: Int) -> some View {
        let gone = blockOut || arriving.contains(k) || leaving.contains(k)
        let plain = blockOut || shownLived != nil || rolling.contains(k)
        let rough = tk(i, \.whenRough), mode = tk(i, \.mode), purpose = tk(i, \.purpose)
        VStack(alignment: .leading, spacing: 0) {
            // A VISIT'S NAME (10 Dec): with two or more, each opens with Visit 2 and its × (the second visit was a
            // second When under the first's Why, nothing to say a new one began, and its × beside the date pushed the
            // date out of the controls' column)
            // (as a drawer: inserted bare, Visit 1 stood over When for six frames while its space opened)
            drawer(n > 1) {
                HStack(spacing: 12) {
                    Text(gone ? Caption.blank("Visit \(i + 1)", "\u{2002}") : "Visit \(i + 1)")
                        .font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        .contentTransition(rollT(gone))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    xCircle("visit \(i + 1)") { removeTrip(k) }
                        // (there or not, in the frame its words start to roll: never growing out of a point)
                        .modifier(RollsWith(out: gone))
                        // (no -8 here: the circle already stands on the rows' edge in its 44, and with it the visit's ×
                        // stood 8 pt past every capsule and plus, film 218)
                }
                .frame(minHeight: 44).edgeRow()
            }
            // (at the accessibility sizes the word over its date, as every row's name over its value: beside it the
            // date broke in two inside its capsule, "9 Dec" over "2026", AX5 19 Dec)
            let ax = typeSize.isAccessibilitySize
            (ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))) {
                Text(gone ? Caption.blank("When", "\u{2002}") : "When").font(.body).foregroundStyle(Palette.ink)
                    .contentTransition(rollT(gone))
                    // (VoiceOver: the date button is named When; the word was read once more before it)
                    .accessibilityHidden(true)
                    .frame(minHeight: 44).contentShape(Rectangle())
                    // A VISIT HELD by its first word (11.5; never over its text field, whose own hold moves the
                    // cursor): Duplicate (a new visit with its how, why and time in words) · Delete (only with more
                    // than one, as its ×). Copy the dates waits for our own calendar.
                    .contextMenu {
                        Section(n > 1 ? "Visit \(i + 1)" : "Visit") {
                            Button("Duplicate") { addTrip(copy: i) }
                            if n > 1 { Button("Delete", role: .destructive) { Passport.afterMenu { removeTrip(k) } } }
                        }
                    }
                Spacer(minLength: 8)
                // the visit's days (our own calendar, under this row), else its time in words, else Add; a tap opens
                // or closes the calendar
                let days = VisitCalendar.range(s.d[keyPath: tk(i, \.from)], s.d[keyPath: tk(i, \.to)])
                // THE DAY IT ALREADY HAS, never Add (10 Dec 15:51): the first visit
                // shows the day inked on its stamp until its days are picked; another visit, the word for picking them
                let stamped = i == 0 ? VisitCalendar.range(s.stampDay, nil) : nil
                let v = days ?? s.d[keyPath: rough] ?? ""
                let w = v.isEmpty ? (stamped ?? "Pick the days") : v
                // (10 Dec: the date on a clear glass capsule, as Apple's own date button, in the column of the
                // steppers' capsules; Add in grey at the far edge read as a placeholder, not a thing to press)
                // THE DAYS COUNTED IN THE SAME LINE, one text: as a text of its own beside the date it came in one
                // frame on the second day's tap, and in grey on the open black it was never seen at all (the pill
                // stood wider than its words, film 225). A day picked rolls the date and the count, the capsule
                // following their width (they changed whole in one frame)
                let n = VisitCalendar.days(s.d[keyPath: tk(i, \.from)], s.d[keyPath: tk(i, \.to)])
                let ink = calOpen == i && !gone ? Palette.white : Palette.ink
                Text({ () -> AttributedString in
                    var a = AttributedString(gone ? Caption.blank(w, "\u{2002}") : w)
                    a.font = .body; a.foregroundColor = ink
                    if let n, !gone {
                        var b = AttributedString("  " + n)
                        b.font = .subheadline; b.foregroundColor = ink.opacity(0.5)  // (the one grey: it was 60%, 18 Dec)
                        a += b
                    }
                    return a
                }())
                .contentTransition(rolling.isEmpty ? .numericText() : rollT(gone))
                .lineLimit(2)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .glassEffect(gone || calOpen == i ? .identity : Glass.see, in: .capsule)
                .background { Capsule().fill(Palette.ink).opacity(calOpen == i && !gone ? 1 : 0) }
                .animation(Motion.quick, value: w + (n ?? ""))
                // (the black in one frame, words and all: it faded over the calendar's 0.26 s, the date white on clear
                // glass for two frames and grey on grey after, film 213)
                .transaction(value: calOpen) { $0.animation = nil }
                .frame(minHeight: 44).edgeRow()
                .contentShape(Rectangle())
                .onTapGesture { guard !plain else { return }; Feel.tap(); typing = nil; toggleCal(i) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("When")
                // (what is shown: the stamp's own day read as "Not set", 18 Dec)
                .accessibilityValue(w)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens the calendar")
                .frame(maxWidth: ax ? .infinity : nil, alignment: .trailing)
            }
            .frame(minHeight: 52).edgeRow()
            // THE CALENDAR OPENS AS A DRAWER (21 Nov): it stood whole at once over How long, How and Why while
            // they slid down under it. Now its own lasting holder grows to it and is cut to its height, so the
            // month is uncovered from the top as the rows below move; shutting, it slides up under the edge
            VStack(alignment: .leading, spacing: 0) {
                if calOpen == i, !plain {
                    // EXACT | ROUGH (4.4.3, 31 Jul / 3 Aug): which time the visit has, a pair over the drawer; Exact
                    // its days on our calendar, Rough one line in words (40 letters). One time a visit:
                    // a day picked clears the words, words written clear the days. (10 Dec: the words sat under the
                    // month as , the pair not there at all)
                    let from = tk(i, \.from), to = tk(i, \.to)
                    let roughOn = roughPick ?? (s.d[keyPath: from] == nil && !(s.d[keyPath: rough] ?? "").isEmpty)
                    VStack(alignment: .leading, spacing: 0) {
                        chips([("exact", "Exact"), ("rough", "Rough")], chosen: roughOn ? "rough" : "exact") { id in
                            // ONE AFTER THE OTHER: the part going closes, then the other opens (both at once, the month
                            // slid up over the new In words row for two frames, film 73); the black moves at once
                            let to = id == "rough"
                            typing = nil
                            guard to != roughOn else { if to { typing = "rough\(i)" }; return }
                            withAnimation(Motion.quick) { roughPick = to; roughSwap = true }
                            // (after the close's 0.26 s whole: at 0.24 the month's top line was still in for a frame)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                withAnimation(Motion.quick) { roughSwap = false }
                                // (focused once its field is in: at once, it took the keyboard only some of the time)
                                if to { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { typing = "rough\(i)" } }
                            }
                        }
                        .padding(.bottom, 8)
                        drawer(!roughOn && !roughSwap) {
                            VStack(alignment: .leading, spacing: 0) {
                                VisitCalendar(from: Binding(get: { s.d[keyPath: from] }, set: { s.d[keyPath: from] = $0 }),
                                              to: Binding(get: { s.d[keyPath: to] }, set: { s.d[keyPath: to] = $0 }))
                                if s.d[keyPath: from] != nil {
                                    row("Clear the days", blank: false) { EmptyView() }
                                        .contentShape(Rectangle())
                                        .onTapGesture { Feel.tap(); s.d[keyPath: from] = nil; s.d[keyPath: to] = nil }
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel("Clear the days")
                                        .accessibilityAddTraits(.isButton)
                                }
                            }
                        }
                        drawer(roughOn && !roughSwap) {
                            HStack(spacing: 12) {
                                Text("In words").font(.body).foregroundStyle(Palette.ink).frame(minHeight: 44)
                                Spacer(minLength: 8)
                                // the time in words (40 characters); the empty field says only Add
                                // (10 Dec: on a glass capsule as When's date beside it, the capsule as wide as its words; a bare
                                // grey word at the row's end did not read as a place to type)
                                capsuleField("Add", id: "rough\(i)", max: 40, rough)
                            }
                            .frame(minHeight: 52).edgeRow()
                        }
                    }
                    .onChange(of: s.d[keyPath: from]) { _, v in if v != nil, s.d[keyPath: rough] != nil { s.d[keyPath: rough] = nil } }
                    .onChange(of: s.d[keyPath: rough]) { _, v in
                        if let v, !v.isEmpty, s.d[keyPath: from] != nil { s.d[keyPath: from] = nil; s.d[keyPath: to] = nil }
                    }
                    .padding(.bottom, 8)
                    .transition(.asymmetric(insertion: .identity,
                                            removal: .modifier(active: DrawerSlide(y: -24), identity: DrawerSlide(y: 0))))
                }
            }
            // the water's width always (empty, the holder had none, so its cut grew sideways too and the month
            // came in from the left, N, Novemb, one column at a time): only its foot moves
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .clipShape(SideOpenRect())
            // how long: the days counted when they're known (on the When row), else picked in words
            if VisitCalendar.days(s.d[keyPath: tk(i, \.from)], s.d[keyPath: tk(i, \.to)]) == nil {
                row("How long", blank: gone) { longStepper(i, blank: gone) }
            }
            if !aThing {
            choice("How", Self.modes, chosen: s.d[keyPath: mode], blank: gone) { s.d[keyPath: mode] = $0 }
            drawer(s.d[keyPath: mode] == "other") {
                if plain { fieldWords("How", s.d[keyPath: tk(i, \.modeOther)], gone: gone) }
                else { field("How", name: "Other way", id: "modeOther\(i)", max: 60, tk(i, \.modeOther)) }
            }
            // (Why, not the old field's name Trip: the row asks why you went, after When and How)
            choice("Why", Self.purposes, chosen: s.d[keyPath: purpose], blank: gone) { s.d[keyPath: purpose] = $0 }
            }
            if !aThing {
            drawer(s.d[keyPath: purpose] == "other") {
                if plain { fieldWords("Why", s.d[keyPath: tk(i, \.purposeOther)], gone: gone) }
                else { field("Why", name: "Other reason", id: "purposeOther\(i)", max: 60, tk(i, \.purposeOther)) }
            }
            }
        }
    }
    /// A BLOCK THAT IS ALWAYS BUILT, OPENED AND SHUT BY ITS HEIGHT: cut to nothing from its foot, uncovered from the
    /// top as it opens, the rows below moving with its edge; nothing to make at the moment it opens
    private func shutter<V: View>(_ open: Bool, @ViewBuilder _ c: () -> V) -> some View {
        c()
            .modifier(Shutter(open: open ? 1 : 0))
            .allowsHitTesting(open)
            .accessibilityHidden(!open)
    }
    /// A PART THAT OPENS UNDER A ROW AS A DRAWER (21 Nov): a lasting holder the water's width, cut to its own height,
    /// so what comes in is uncovered from the top as the rows below move, and what goes slides up under the edge
    /// (inserted bare, it stood whole over the rows sliding down under it)
    private func drawer<V: View>(_ open: Bool, @ViewBuilder _ c: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if open {
                c().transition(.asymmetric(insertion: .identity,
                                           removal: .modifier(active: DrawerSlide(y: -16), identity: DrawerSlide(y: 0))))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .clipShape(SideOpenRect())
    }
    /// THE FIELD BEING TYPED IN COMES UP ABOVE THE KEYBOARD, to the middle of the rows left visible (10 Dec: the
    /// reader's scrollTo did nothing here, and With, Photos, Links stayed under the keyboard while typed in). Aimed at
    /// where the keyboard ends, not where it is: the rows' foot follows the keyboard up, so it rises with it
    private func revealTyping() {
        guard typing != nil, let sv = rowsScroll.view else { return }
        func focused(_ v: UIView) -> UIView? {
            if v.isFirstResponder { return v }
            for c in v.subviews { if let f = focused(c) { return f } }
            return nil
        }
        guard let f = focused(sv) else { return }
        let w = sv.convert(sv.bounds, to: nil)
        let inset = sv.adjustedContentInset
        let topY = w.minY + inset.top
        let botY = kb > 0 ? min(w.maxY, water.layout.H - kb - 8) : w.maxY - inset.bottom
        let r = f.convert(f.bounds, to: nil)
        // already wholly in view, well clear of both edges: left where it is
        if r.minY > topY + 24, r.maxY < botY - 24 { return }
        let lo = -inset.top
        let hi = max(lo, sv.contentSize.height + (kb > 0 ? 0 : inset.bottom) - (botY - w.minY))
        let to = min(hi, max(lo, sv.contentOffset.y + r.midY - (topY + botY) / 2))
        rowsScroll.put(to, time: Motion.reduce ? 0 : 0.35)
    }
    /// visit i's calendar opened or closed; opening it below full takes the water to full, as typing does (below
    /// full the rows don't scroll, and a month is taller than the room there)
    /// ROWS THAT CHANGED UNDER A SCROLLED LIST (10 Dec 06:35): a scroll ends with the visible end in a gap between rows
    /// (GapSnap), but a calendar opening or a day picked moves the rows without a scroll, and the foot then cut a row
    /// in half under its soft edge (How long's buttons, flat-topped). Once the rows are still, the list eases to the
    /// nearest gap, as a scroll would have landed; at its top, or under a finger, it is left alone
    private func settleRows() {
        settleJob &+= 1
        let job = settleJob
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            guard job == settleJob, let sv = rowsScroll.view, !sv.isTracking, !sv.isDecelerating, !sv.isDragging else { return }
            // (never while typing, 10 Dec 07:13: the keyboard's edge is the foot then, and rows meet it as anywhere on
            // iPhone; a new time's row rolling in moved the list back a moment after it had scrolled to the field)
            guard typing == nil else { return }
            let inset = sv.adjustedContentInset.top
            let y = sv.contentOffset.y + inset
            guard y > 0.5 else { return }
            let to = GapSnap.rest(y, H: sv.bounds.height - inset - sv.adjustedContentInset.bottom, content: sv.contentSize.height, cuts: cuts)
            guard abs(to - y) > 0.5 else { return }
            UIView.animate(withDuration: Motion.reduce ? 0 : 0.28, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                sv.contentOffset.y = to - inset
            }
        }
    }
    private func toggleCal(_ i: Int) {
        let opening = calOpen != i
        withAnimation(Motion.quick) { calOpen = opening ? i : nil; roughPick = nil; roughSwap = false }
        if opening, water.stop != .full { water.go(.full) }
    }
    /// LIVED HERE TAPPED: the band turns black (or back) in one frame, the app's way for what is chosen; the block under
    /// it swaps as two drawers, the going one shutting up under the band, then the coming one opening down from it.
    /// (10 Dec 15:59, filmed: the old swap blanked the words, held an empty sheet for 0.3 s while Add time's plus faded
    /// in alone, then put every lived word in at once in one frame)
    private func swapBlock() {
        typing = nil
        // (a visit's calendar open goes with its block)
        calOpen = nil
        let was = shownLived ?? s.lived
        s.lived.toggle()
        swapJob += 1
        let job = swapJob
        if Motion.reduce { shownLived = nil; return }
        shownLived = was
        withAnimation(Motion.quick) { blockClosed = true }
        // (once shut whole: Motion.quick is 0.26 s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard job == swapJob else { return }
            shownLived = nil
            // (the open on the next turn: in the same update as the block's change it took that change's no-animation,
            // and the lived rows stood whole in one frame, film 158 frame 147)
            DispatchQueue.main.async {
                guard job == swapJob else { return }
                // (the open on the chrome curve, the one for what a tap moves: on the quick one the lived rows, much
                // taller than the half sheet shows, were 77% open after 0.115 s, two frames of film 161; 57% on this)
                withAnimation(Motion.chrome) { blockClosed = false }
            }
        }
    }
    /// a text field drawn as plain words while its row rolls (a field can't): its value, or its placeholder
    private func fieldWords(_ empty: String, _ v: String?, gone: Bool, trailing: Bool = false) -> some View {
        let t = (v ?? "").isEmpty ? empty : v!
        return Text(gone ? Caption.blank(t, "\u{2002}") : t).font(.body)
            .foregroundStyle((v ?? "").isEmpty ? Palette.ink.opacity(0.5) : Palette.ink)
            .contentTransition(rollT(gone))
            .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
            .boxed(!trailing, gone: out)
            .frame(maxWidth: .infinity, minHeight: trailing ? 44 : nil, alignment: trailing ? .trailing : .leading).edgeRow()
    }

    /// A4.14: the space opens, then the visit's words roll in; Times goes up to the visits there are when it was lower
    /// `copy`: a visit to duplicate (its row's hold menu, 11.5): the new one takes its how, why and time in words
    private func addTrip(copy: Int? = nil) {
        Feel.tap()
        let k = UUID().uuidString
        let n = 1 + (s.d.trips?.count ?? 0)
        tripIDs = Self.synced(tripIDs, n)
        arriving.insert(k); rolling.insert(k)
        withAnimation(Motion.quick) {
            tripIDs.append(k)
            s.d.trips = (s.d.trips ?? []) + [copy.map { var t = s.d[trip: $0]; t.from = nil; t.to = nil; return t } ?? StampDetails.Trip()]
        }
        if s.times < n + 1 { raisedTimes[k] = (s.times, n + 1); s.times = n + 1 }
        arrive(k)
    }
    /// A4.15: its words roll out and its × shrinks, then the rows below move up; the first visit going takes the
    /// second's place in the record's own fields
    private func removeTrip(_ k: String) {
        let n = 1 + (s.d.trips?.count ?? 0)
        tripIDs = Self.synced(tripIDs, n)
        guard n > 1, tripIDs.contains(k) else { return }
        // an open calendar closes: the visits after the removed one move up a place
        calOpen = nil
        removeRow(k, index: { tripIDs.firstIndex(of: k) }) { j in
            var all = [s.d[trip: 0]] + (s.d.trips ?? [])
            guard j < all.count else { return }
            all.remove(at: j)
            s.d[trip: 0] = all.first ?? StampDetails.Trip()
            let rest = Array(all.dropFirst())
            s.d.trips = rest.isEmpty ? nil : rest
            tripIDs.remove(at: j)
            // (Times shown is the larger of what was typed and the visits there are, BUILD-BOOK 4.4: a visit that
            // raised it gives the raise back as it goes, unless Times was changed since; 10 Dec 06:25, Add a visit
            // then its ×, and Times stayed at 2)
            if let r = raisedTimes.removeValue(forKey: k), s.times == r.to { s.times = max(r.from, timesFloor) }
        }
    }

    /// every time you lived there, in order: the record's own from/to first, then `stays` (the old app's layout)
    private var livedTimes: [StampDetails.Stay] {
        [StampDetails.Stay(from: s.d.from ?? "", to: s.d.to ?? "")] + (s.d.stays ?? [])
    }
    private func setLived(_ t: [StampDetails.Stay]) {
        let first = t.first ?? StampDetails.Stay(from: "", to: "")
        s.d.from = first.from.isEmpty ? nil : first.from
        s.d.to = first.to.isEmpty ? nil : first.to
        let rest = Array(t.dropFirst())
        s.d.stays = rest.isEmpty ? nil : rest
    }

    /// (21 Nov) one lasting part, never a swap: closed it was a row and open a header, swapped in one frame, so the ×
    /// cut the whole part away. Now the words stay where they are (only their weight turns), the plus and the × change
    /// about their own middle, and the part under them opens and shuts as a drawer: its rows are there at once,
    /// shown as the part's edge moves down, and on the × they stay, sliding up under the edge as it closes
    @ViewBuilder private var livedSection: some View {
        let on = s.lived
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(out ? Caption.blank("Lived here", "\u{2002}") : "Lived here")
                    .font(.body.weight(on ? .semibold : .regular)).foregroundStyle(Palette.ink)
                    .contentTransition(out ? .identity : .interpolate)
                    .accessibilityAddTraits(on ? .isHeader : [])
                Spacer(minLength: 8)
                // one mark, not two swapped: the plus turns an eighth into the × (two marks swapped sat apart while
                // the row moved, the leaving one where the row had been); no circle under it, nothing grows from a point
                Icon5Still(key: "plus", progress: 0, ink: Palette.ink, size: 15)
                .rotationEffect(.degrees(on ? 45 : 0))
                .frame(width: 36, height: 36)
                .glassEffect(out ? .identity : Glass.see, in: .circle)
                .opacity(out ? 0 : 1)
                .frame(width: 36, height: 44)
            }
            .frame(minHeight: on ? 44 : 52).edgeRow()
            .contentShape(Rectangle())
            .onTapGesture {
                if s.lived { Feel.lift(); typing = nil } else { Feel.notch() }
                withAnimation(Motion.quick) { s.lived.toggle() }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(on ? "Closes Lived here" : "Opens Lived here")
            if on {
                livedBlock
                    .transition(.asymmetric(insertion: .identity,
                                            removal: .modifier(active: DrawerSlide(y: -16), identity: DrawerSlide(y: 0))))
            }
        }
        .clipShape(SideOpenRect())
    }

    private var livedBlock: some View {
        let t = livedTimes.enumerated().map { (Self.key(livedIDs, $0.offset, "lived"), $0.element) }
        let now = s.d.livesNow == true
        // EXACT | ROUGH FOR A LIVED TIME (3 Aug spec, the old app's livedWhen; lost in the rebuild, 10 Dec): Exact
        // the Moved in / Moved out rows, Rough one line in words (40 letters). The pair as a
        // visit's, the parts swapping one after the other; which one is kept is settled when Details closes
        let roughOn = livedPick ?? ((s.d.from ?? "").isEmpty && !(s.d.livedRough ?? "").isEmpty)
        let plainAll = blockOut || shownLived != nil
        return VStack(alignment: .leading, spacing: 0) {
            chips([("exact", "Exact"), ("rough", "Rough")], chosen: roughOn ? "rough" : "exact", blank: blockOut) { id in
                let to = id == "rough"
                // (the pair tapped while typing: the list is being worked on, it stays where it is)
                if typing != nil { quietBlur = true }
                typing = nil
                guard to != roughOn else { if to { typing = "livedRough" }; return }
                s.livedRoughPick = to
                withAnimation(Motion.quick) { livedPick = to; livedSwap = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation(Motion.quick) { livedSwap = false }
                    if to { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { typing = "livedRough" } }
                }
            }
            .padding(.bottom, 8)
            drawer(roughOn && !livedSwap) {
                HStack(spacing: 12) {
                    Text(out ? Caption.blank("In words", "\u{2002}") : "In words").font(.body).foregroundStyle(Palette.ink)
                        .contentTransition(.identity).frame(minHeight: 44)
                    Spacer(minLength: 8)
                    // (as a visit's In words: a glass capsule as wide as its words, a W of room ahead of the typing)
                    capsuleField("Add", id: "livedRough", max: 40, plain: plainAll, \.livedRough)
                }
                .frame(minHeight: 52).edgeRow()
            }
            drawer(!roughOn && !livedSwap) {
            VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(t.enumerated()), id: \.element.0) { i, row in
                let stay = row.1
                let k = row.0
                let last = i == t.count - 1
                let gone = blockOut || arriving.contains(k) || leaving.contains(k)
                let plain = blockOut || shownLived != nil || rolling.contains(k)
                // the last time's moving out as I still live here turns: what it showed until its words have rolled out
                let cellNow = (nowShown ?? now) && last
                let toGone = gone || (last && nowBlank)
                // (the first time's × comes and goes with the second time, about its own centre: it stood whole in
                // one frame as the second time's space began to open, film 231)
                let xGone = gone || (t.count == 2 && t.contains { arriving.contains($0.0) || leaving.contains($0.0) })
                // (the months in columns of one width, 10 Dec 06:50: two columns sharing what the length left
                // moved Now 74 pt left the moment a month was typed and the length came; the length takes the rest)
                // (at the accessibility sizes one under another, as a row's name over its value: side by side the two
                // months were about 570 pt, and as these rows are built even while shut, every row of the sheet was
                // laid that wide and cut at both edges, AX5 19 Dec)
                let lay = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 12))
                lay {
                    Group {
                    if plain {
                        monthWords(stay.from, empty: "Moved in", gone: gone)
                    } else {
                        MonthField(empty: "Moved in", value: stay.from, focus: $typing, id: "in\(i)") { v in
                            var x = livedTimes; guard i < x.count else { return }; x[i].from = v; setLived(x)
                        }
                    }
                    }
                    .frame(width: monthColumn, alignment: .center)
                    // (10 Dec: a month on its clear glass capsule, as When's date: two grey words side by side did
                    // not read as two things to type in)
                    .padding(.horizontal, 12)
                    .background { Color.clear.frame(height: 36).glassEffect(gone ? .identity : Glass.see, in: .capsule) }
                    Group {
                    if cellNow {
                        Text(toGone ? Caption.blank("Now", "\u{2002}") : "Now").font(.body).foregroundStyle(Palette.ink)
                            .contentTransition(rollT(toGone))
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).edgeRow()
                    } else if plain {
                        monthWords(stay.to, empty: "Moved out", gone: toGone)
                    } else {
                        MonthField(empty: "Moved out", value: stay.to, focus: $typing, id: "out\(i)", notBefore: stay.from) { v in
                            var x = livedTimes; guard i < x.count else { return }; x[i].to = v; setLived(x)
                        }
                    }
                    }
                    .frame(width: monthColumn, alignment: .center)
                    .padding(.horizontal, 12)
                    .background { Color.clear.frame(height: 36).glassEffect(toGone || cellNow ? .identity : Glass.see, in: .capsule) }
                    Spacer(minLength: 0)
                    if let len = Self.length(stay.from, cellNow ? nil : stay.to, toNow: cellNow) {
                        // (on one line always, 10 Dec 07:00: beside a × it broke as over and
                        // made its row taller than the rest; where the words do not fit)
                        ViewThatFits(in: .horizontal) {
                            ForEach([len, Self.shortLength(len)], id: \.self) { w in
                                Text(toGone ? Caption.blank(w, "\u{2002}") : w).font(.body).foregroundStyle(Palette.ink)
                                    .lineLimit(1).fixedSize().contentTransition(rollT(toGone))
                            }
                        }
                    }
                    if t.count > 1 {
                        xCircle("lived time \(i + 1)") { removeLived(i) }
                            // the first row's × comes and goes with the second row, in one frame: never a fade, never
                            // growing out of a point
                            .modifier(RollsWith(out: xGone))
                            .transition(.modifier(active: RollsWith(out: true), identity: RollsWith(out: false)))
                    }
                }
            }
            band("I still live here", on: now, blank: blockOut) { flipNow(now) }
            // (Add time shuts as Moved out rolls away, and opens as it rolls back: it went and came in one frame, Why
            // jumping a row)
            drawer(!(nowRows ?? now)) {
                // (its plus on glass, as Add a visit's: the bare words read as a label, 10 Dec)
                row("Add time", blank: blockOut) {
                    Icon5(key: "plus", ink: Palette.ink, size: 15).frame(width: 36, height: 36)
                        .glassEffect(out ? .identity : Glass.see, in: .circle)
                        .opacity(out ? 0 : 1)
                }
                    .contentShape(Rectangle())
                    .onTapGesture { addLived() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Add time")
                    .accessibilityAddTraits(.isButton)
            }
            }
            }
            // (here family is Family, not the trip's )
            choiceWords("Why", Self.whys.map { ($0, $0 == "family" ? "Family" : Self.word($0)) }, chosen: s.d.livedWhy,
                        blank: blockOut) {
                s.d.livedWhy = $0
            }
            drawer(s.d.livedWhy == "other") {
                if blockOut || shownLived != nil { fieldWords("Why", s.d.livedWhyOther, gone: blockOut) }
                else { field("Why", name: "Other reason", id: "whyOther", max: 60, \.livedWhyOther) }
            }
        }
    }

    /// REGIONS YOU WENT TO (the web's ): the country's first level of regions as choices, one tap
    /// stamping or unstamping it as the Regions map does (its parents too), so the chips and the map always agree
    struct RegionChoice: Sendable {
 let id: String; let name: String; let parent: String? }
    @State private var regionUnits: [RegionChoice] = []
    /// the test driver's : a row brought to the top
    @State private var scrollAsk: String?
    private static let topRow = "detailsTop"
    @State private var regionLevel: (row: Int, name: String)?
    @State private var regionCC: String?
    private var regionsBlock: some View {
        let on = Set(regionUnits.map(\.id).filter { marks.state(PlaceKey(.region, $0)).stamped })
        return VStack(alignment: .leading, spacing: 0) {
            // (at the accessibility sizes the count under the name, as every row's value: beside it "Governorates" broke
            // in two, 23 Dec)
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())) {
                Text(out ? Caption.blank(regionLevel?.name ?? "", "\u{2002}") : regionLevel?.name ?? "")
                    .font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                    .contentTransition(.identity)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                let n = "\(on.count) of \(regionUnits.count)"
                Text(out ? Caption.blank(n, "\u{2002}") : n).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                    .contentTransition(.numericText(value: Double(on.count)))
            }
            .frame(minHeight: 32, alignment: .bottom).edgeRow()
            .id("regions")
            chips(regionUnits.map { ($0.id, $0.name) }, chosen: nil, on: on, blank: out) { toggleRegion($0) }
                .padding(.top, 4)
        }
    }
    private func toggleRegion(_ id: String) {
        guard let u = regionUnits.first(where: { $0.id == id }), let lv = regionLevel, let cc = regionCC,
              cc == s.key?.id.lowercased() else { return }
        Task {
            if marks.state(PlaceKey(.region, id)).stamped {
                await RegionStamps.unstamp(id: u.id, name: u.name, parent: u.parent, cc: cc, row: lv.row)
            } else {
                await RegionStamps.stamp(id: u.id, name: u.name, parent: u.parent, cc: cc, row: lv.row, source: .hand)
            }
        }
    }
    /// the country's bundled first level, read off the main thread (the biggest is 1 MB), names in order
    /// (18 Nov, D14: read once and kept, and begun as the country's card opens, so the Provinces are there from Details'
    /// first frame; read only once Details was up, they pushed in above Places and Notes a moment later)
    private func loadRegions() async {
        guard let k = s.key, k.kind == .country, !s.wish else { regionUnits = []; regionLevel = nil; regionCC = nil; return }
        let cc = k.id.lowercased()
        if let e = DetailsRegions.cache[cc] { applyRegions(e, cc); return }
        regionUnits = []; regionLevel = nil; regionCC = nil
        let e = await DetailsRegions.read(cc)
        // (another place opened while this one was read: its own read decides)
        guard !Task.isCancelled, s.key == k, let e else { return }
        withAnimation(Motion.reduce ? nil : Motion.quick) { applyRegions(e, cc) }
    }
    /// what was read, kept read (one region is the country itself: nothing to choose)
    private func applyRegions(_ e: DetailsRegions.Entry, _ cc: String) {
        regionUnits = e.units.count > 1 ? e.units : []
        regionLevel = (e.row, e.name)
        regionCC = cc
    }

    /// PHOTOS (4.4.3): the plus circle (44 pt, solid black, white plus) opens Apple's picker (no permission asked); each
    /// photo a 72 pt postage stamp after it; hold one for Remove. (The camera, and in the hold menu,
    /// are not built yet.)
    @State private var photoPicking = false
    @State private var picked: [PhotosPickerItem] = []
    /// (10 Dec: the camera, BUILD-BOOK 4.4.3 ; held, the plus offers it)
    /// photos sliding back under the add stamp before they are taken out
    @State private var photosLeaving: Set<String> = []
    /// photos just added, still under the add stamp
    @State private var photosArriving: Set<String> = []
    @State private var cameraOpen = false
    private var photosBlock: some View {
        section("Photos", blank: out) {
            // ONE STRIP, SIDEWAYS (10 Dec: adding photos made a mess, 72 pt squares wrapped
            // into uneven rows round a circle): the add stamp first, the photos after it newest first, one height, a
            // drag sideways for more, running to the sheet's edges rather than cut at the rows'
            ScrollView(.horizontal) {
            HStack(alignment: .center, spacing: 10) {
                Button { Feel.tap(); typing = nil; photoPicking = true } label: {
                    AddPhotoStamp(gone: out).transaction { $0.disablesAnimations = true; $0.animation = nil }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add photos")
                // held: from the library or the camera ()
                .contextMenu {
                    Button("Photos") { Feel.tap(); typing = nil; photoPicking = true }
                    if CameraPicker.available { Button("Camera") { Feel.tap(); typing = nil; cameraOpen = true } }
                }
                // (over the photos, which slide out from under it)
                .zIndex(1)
                HStack(alignment: .center, spacing: 10) {
                ForEach(photoRow, id: \.ph.file) { i, ph, x in
                    PhotoStampTile(file: ph.file)
                        // (coming and going: slid out from and back under the add stamp as plain changes of state, cut
                        // at its edge, and inside the held menu, which draws the photo in a layer of its own: put
                        // outside it, the cut was ignored and the photo slid over the add stamp, films 174-179)
                        .modifier(FromUnderPlus(t: photosLeaving.contains(ph.file) || photosArriving.contains(ph.file) ? 1 : 0,
                                                x: x, w: PhotoStampTile.width(ph.file)))
                        .opacity(out ? 0 : 1)
                        // (lifted as the stamp it is, perforations and all, not a rounded box)
                        .contentShape(.contextMenuPreview, PostageEdge())
                        .contextMenu {
                            // (10 Dec: BUILD-BOOK 4.4.3's Use to verify, never built: a photo taken there proves it)
                            if let la = ph.lat, let lo = ph.lon, !s.wish { Button("Use to verify") { useToVerify(la, lo) } }
                            // (after the menu has put the photo back: taken out at once, the menu's lifted copy flew
                            // back over the add stamp, sat on it half a second and vanished in one frame, film 174)
                            Button("Remove", role: .destructive) {
                                let f = ph.file
                                Task { try? await Task.sleep(for: .milliseconds(450)); removePhoto(f) }
                            }
                        }
                        .accessibilityLabel("Photo \(i + 1)")
                        // (a photo added slides out from under the plus, never from a point, never faded, 26 Nov)
                        .transition(.identity)
                }
                }
                // (each photo is cut at the add stamp's right edge as it comes and goes, FromUnderPlus: the stamp is
                // clear glass, and sliding under it they showed through it stacked, film 170 frames 1163-1168)
            }
            .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            // (held at its left end when it gets shorter: a photo taken out slid the whole strip, the add stamp too,
            // one stamp to the left and back in one frame, film 176)
            .defaultScrollAnchor(.leading)
            .defaultScrollAnchor(.leading, for: .sizeChanges)
            // (a tap on the strip's empty run puts the keyboard away as the water between rows does: the sideways
            // scroll took it, so the keyboard stayed up under a tap right of the add stamp, film 227)
            .simultaneousGesture(TapGesture().onEnded { if typing != nil { typing = nil } })
            .edgeRow()
        }
        .id("photos")
        .fullScreenCover(isPresented: $cameraOpen) {
            CameraPicker { d in
                cameraOpen = false
                guard let d else { return }
                let forKey = s.key
                Task {
                    let f = await Task.detached(priority: .userInitiated) { DetailPhotos.keep(d) }.value
                    guard let f, s.key == forKey, s.key != nil else { return }
                    addPhotos([StampDetails.Photo(file: f, asset: nil)])
                }
            }.ignoresSafeArea()
        }
        .photosPicker(isPresented: $photoPicking, selection: $picked, maxSelectionCount: 20, matching: .images,
                      photoLibrary: .shared())
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            // the place they were picked for: Details closed or opened on another place meanwhile, they are not added
            // (to the wrong place, or to a record already written)
            let forKey = s.key
            Task {
                var add: [StampDetails.Photo] = []
                for it in items {
                    guard let d = try? await it.loadTransferable(type: Data.self) else { continue }
                    // (decoded, shrunk and written off the main thread: twenty photos made the sheet stutter)
                    let kept = await Task.detached(priority: .userInitiated, operation: { () -> (String, Double?, Double?)? in
                        guard let f = DetailPhotos.keep(d) else { return nil }
                        let g = PhotosReader.sample(imageData: d)
                        return (f, g?.lat, g?.lon)
                    }).value
                    if let (f, la, lo) = kept {
                        add.append(StampDetails.Photo(file: f, asset: it.itemIdentifier, lat: la, lon: lo))
                    }
                }
                picked = []
                guard s.key == forKey, s.key != nil else { return }
                // (said, not a buzz alone: the picker closed and nothing came, an iCloud photo not yet on the phone, 19 Dec)
                guard !add.isEmpty else { Water.refuse(items.count == 1 ? "Can’t read this photo" : "Can’t read these photos"); return }
                addPhotos(add)
            }
        }
    }
    /// a photo's place handed to Verify: Details closes (written as on any close), Verify opens on the same place
    /// and tests it at once
    /// (its country from the stamp's own record: the key's first two letters were "wh" for a sight, "wd" for another,
    /// a uuid's for your own place, so it did nothing for them, critic 17 Dec; a town's key starts with its country)
    private func useToVerify(_ la: Double, _ lo: Double) {
        guard let key = s.key, let map, let w = map.world else { return }
        let n = s.name
        Task {
            var cc: String? = key.kind == .country ? key.id : nil
            if cc == nil { cc = await MarkStore.shared.country(of: key) }
            if cc == nil, key.kind == .town { cc = key.id.split(separator: "/").first.map(String.init) }
            if cc == nil, key.kind == .thing { cc = ThingStore.shared.thing(key.id)?.cc }
            if cc == nil, key.kind == .yours { cc = OwnPlaces.shared.place(key.id)?.cc }
            guard let cc, let i = w.places.firstIndex(where: { $0.id.lowercased() == cc.lowercased() }) else {
                Water.refuse("Can’t verify this place"); return
            }
            Feel.tap()
            s.close(water: water)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                VerifyState.shared.pendingPoint = (la, lo)
                VerifyState.shared.open(key, name: n, place: i, water: water)
            }
        }
    }
    /// the photos newest first, each with its number and its left edge in the strip (after the add stamp and the
    /// photos before it), worked out rather than measured: a photo being taken out is no longer in the strip to measure
    private var photoRow: [(i: Int, ph: StampDetails.Photo, x: CGFloat)] {
        var x = FromUnderPlus.cut + 4
        return Array((s.d.photos ?? []).enumerated()).reversed().map { i, ph in
            defer { x += PhotoStampTile.width(ph.file) + 10 }
            return (i, ph, x)
        }
    }
    /// photos added come in under the add stamp, then slide out of it while the ones there move along
    private func addPhotos(_ add: [StampDetails.Photo]) {
        Feel.tap()
        let files = Set(add.map(\.file))
        withAnimation(Motion.quick) {
            photosArriving.formUnion(files)
            s.d.photos = (s.d.photos ?? []) + add
        }
        DispatchQueue.main.async { withAnimation(Motion.quick) { photosArriving.subtract(files) } }
    }
    /// a photo taken out goes back under the add stamp, then the ones after it close up
    private func removePhoto(_ file: String) {
        Feel.lift()
        withAnimation(Motion.quick) { _ = photosLeaving.insert(file) }
        Task {
            // (the rest start closing up as its last sliver goes in: at 280 ms the gap stood empty a sixth of a
            // second, film 180)
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(Motion.quick) {
                let rest = (s.d.photos ?? []).filter { $0.file != file }
                s.d.photos = rest.isEmpty ? nil : rest
            }
            photosLeaving.remove(file)
        }
    }

    private var placesBlock: some View {
        section("Places", blank: out, box: placeName.trimmingCharacters(in: .whitespaces).isEmpty) {
            ForEach(Array((s.d.places ?? []).enumerated()).map { (Self.key(placeIDs, $0.offset, "place"), $0.element) }, id: \.0) { k, p in
                let gone = out || arriving.contains(k) || leaving.contains(k)
                HStack(spacing: 12) {
                    Text(gone ? Caption.blank(p.n, "\u{2002}") : p.n).font(.body).foregroundStyle(Palette.ink).lineLimit(2)
                        .contentTransition(rollT(gone))
                    Spacer(minLength: 8)
                    let w = Self.word(p.k)
                    Text(gone ? Caption.blank(w, "\u{2002}") : w).font(.body).foregroundStyle(Palette.ink)
                        .contentTransition(rollT(gone))
                    xCircle(p.n) { if let j = placeIDs.firstIndex(of: k) { removePlace(j) } }
                    // (there in the frame the words start to roll in, gone in the frame they start to roll out: it stood
                    // whole two frames before the words began, film 222; then it grew out of a point, A4.14, against
                    // the rule that nothing grows from a point or shrinks to one; then
                    // in one frame, a cut, critic 19 Dec: it rolls with the words now)
                    .modifier(RollsWith(out: gone))
                }
                .frame(minHeight: 52).edgeRow()
            }
            HStack(spacing: 12) {
                if out { fieldWords("Add a place", placeName, gone: true) } else {
                TextField("", text: Binding(get: { placeName }, set: { v in
                    // (never cut off while typing, 24 Sep: the count turns red past 60, and what fits is added)
                    // (the kinds open with the first letter and close with the last, as drawers do)
                    if v.trimmingCharacters(in: .whitespaces).isEmpty != placeName.trimmingCharacters(in: .whitespaces).isEmpty {
                        withAnimation(Motion.quick) { placeName = v }
                    } else { placeName = v }
                }), prompt: Text("Add a place").foregroundStyle(Palette.ink.opacity(0.5)))
                .accessibilityLabel("Add a place")
                // (a place's own name, never the keyboard's word: "Rila" came in as "Rola", filmed 19 Dec; as search's field)
                .autocorrectionDisabled()
                .font(.body).foregroundStyle(Palette.ink)
                .boxed(true, gone: false) { typing = "place" }
                .focused($typing, equals: "place").id("place")
                .submitLabel(.done)
                .onAppear { if s.key?.kind == .country { TownIndex.shared.load() } }
                .onSubmit { addPlace() }
                if placeName.count > 60 {
                    Text("\(placeName.count)/60").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.red)
                }
                }
                // Add only once there is something to add (a name and its kind); no greyed-out button
                if canAdd {
                    // (clear glass as every control; black is only what is chosen, and Add beside the chosen kind
                    // was a second black, 10 Dec)
                    Text("Add").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        .padding(.horizontal, 16).frame(height: 36).glassEffect(Glass.see, in: .capsule)
                        .frame(minHeight: 44).contentShape(Rectangle()).edgeRow()
                        .onTapGesture { addPlace() }
                        .accessibilityAddTraits(.isButton)
                        // (there in one frame, as the place row's ×: it faded and grew from 85%, then grew out of a
                        // point, restudy 17 and 18 Dec, against the rule that nothing grows from a point; then cut in
                        // one frame, critic 19 Dec: it rolls up into its place
                        // and down out of it, as the words do)
                        .transition(.modifier(active: RollsWith(out: true), identity: RollsWith(out: false)))
                }
            }
            .frame(minHeight: 52).edgeRow()
            // its kind, asked once a name is being typed
            // (a drawer, 10 Dec: Add cleared the name and the 12 kinds went in one frame, the rows under them jumping
            // up 50 pt and sliding down again as the new place's row opened)
            drawer(!placeName.trimmingCharacters(in: .whitespaces).isEmpty) {
                // (Add comes in beside the name as the name's box gives way, 10 Dec: it stood there in one frame)
                chips(Self.kinds.map { ($0, Self.word($0)) }, chosen: kind) { k in withAnimation(Motion.quick) { kind = kind == k ? nil : k } }
            }
        }
    }
    private var canAdd: Bool { kind != nil && !placeName.trimmingCharacters(in: .whitespaces).isEmpty }
    private func addPlace() {
        guard canAdd, let k = kind else { Feel.refuse(); return }
        Feel.tap()
        let id = UUID().uuidString
        placeIDs = Self.synced(placeIDs, s.d.places?.count ?? 0)
        let went = StampDetails.Went(n: String(placeName.trimmingCharacters(in: .whitespaces).prefix(60)), k: k)
        // ONE AFTER THE OTHER (A4.14): the kinds shut up under the field and Add goes, then the new row's space opens
        // over the field and its words roll in. All at once, the field slid down over the kinds still standing where
        // they were, Add stood on the new row's ×, and the row's words came whole in one frame (film 221)
        arriving.insert(id); rolling.insert(id)
        withAnimation(Motion.quick) { placeName = ""; kind = nil }
        // (kept with the drops Details runs as it closes: closed inside the wait, the place is still written)
        s.pendingDrops[id] = { placeIDs.append(id); s.d.places = (s.d.places ?? []) + [went] }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            guard let put = s.pendingDrops.removeValue(forKey: id) else { return }
            withAnimation(Motion.quick) { put() }
            arrive(id)
        }
        if k == "city", let c = s.key, c.kind == .country { stampTown(went.n, cc: c.id) }
    }
    /// A TOWN WRITTEN INTO A COUNTRY'S PLACES is a town you went to: stamped too, with its regions (as the town's own
    /// Stamp does), one shake taking it back; a name the towns don't know, or a town already stamped, is just the row
    private func stampTown(_ n: String, cc: String) {
        let ix = TownIndex.shared
        ix.load()
        let place = map?.world?.placeIndex[cc]
        Task {
            for _ in 0 ..< 40 where !ix.ready { try? await Task.sleep(for: .milliseconds(100)) }
            guard let h = ix.named(n, in: cc) else { return }
            let key = PlaceKey(.town, h.id)
            guard !MarkStore.shared.state(key).stamped else { return }
            Feel.stamp()
            await TownStamps.stamp(key, name: h.name, cc: cc, source: .hand, place: place,
                                   at: EqualEarth.project(lon: h.lon, lat: h.lat))
        }
    }

    // MARK: A4.14 / A4.15 a row comes and goes
    // A row comes: its space opens first (the rows below move down, quick curve), then its words roll in and its
    // circle grows about its own centre (0.26 s). A row goes: its words roll out and its circle shrinks into its centre
    // (0.26 s), then the rows below move up. One after the other, never both at once (the book has them together and
    // the shapes travelling from the Add control: not kept, so nothing crosses anything).
    static func key(_ ids: [String], _ i: Int, _ p: String) -> String { i < ids.count ? ids[i] : "\(p)\(i)" }
    /// identities lined up with the rows (the stored rows carry none: made fresh when the counts differ)
    static func synced(_ ids: [String], _ n: Int) -> [String] { ids.count == n ? ids : (0 ..< n).map { _ in UUID().uuidString } }
    private func arrive(_ k: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
            withAnimation(.smooth(duration: 0.26)) { _ = arriving.remove(k) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { _ = rolling.remove(k) }
        }
    }
    /// I STILL LIVE HERE TAPPED (film 231: the band, Moved out's capsule turned to "Now", Add time and the rows under
    /// it all changed in one frame): the band black or clear in one frame (the fill rule); the last time's moving out
    /// rolls out, with Add time shutting when turning on; then the other rolls in, with Add time opening when off
    private func flipNow(_ was: Bool) {
        Feel.tap()
        typing = nil
        let k = Self.key(livedIDs, livedTimes.count - 1, "lived")
        nowJob &+= 1
        let job = nowJob
        if Motion.reduce {
            s.d.livesNow = was ? nil : true
            if !was { var x = livedTimes; x[x.count - 1].to = ""; setLived(x) }
            return
        }
        rolling.insert(k)
        nowShown = was; nowRows = was
        s.d.livesNow = was ? nil : true
        DispatchQueue.main.async {
            guard job == nowJob else { return }
            withAnimation(Motion.quick) { nowBlank = true; if !was { nowRows = true } }
        }
        // (once rolled out whole: Motion.quick is 0.26 s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard job == nowJob else { return }
            if !was { var x = livedTimes; x[x.count - 1].to = ""; setLived(x) }
            nowShown = nil
            DispatchQueue.main.async {
                guard job == nowJob else { return }
                withAnimation(Motion.quick) { nowBlank = false; nowRows = nil }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { if job == nowJob { rolling.remove(k) } }
            }
        }
    }
    private func addLived() {
        Feel.tap()
        let k = UUID().uuidString
        livedIDs = Self.synced(livedIDs, livedTimes.count)
        arriving.insert(k); rolling.insert(k)
        let i = livedTimes.count
        withAnimation(Motion.quick) { livedIDs.append(k); setLived(livedTimes + [StampDetails.Stay(from: "", to: "")]) }
        arrive(k)
        // the new time's Moved in takes the typing once it has rolled in (10 Dec 07:00: the typing stayed in the row
        // above, as if Add time had done nothing for the keys; adding a field on iPhone puts the caret in it)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if livedIDs.last == k { typing = "in\(i)" } }
    }
    private func removeLived(_ i: Int) {
        livedIDs = Self.synced(livedIDs, livedTimes.count)
        guard i < livedIDs.count, livedTimes.count > 1 else { return }
        let k = livedIDs[i]
        removeRow(k, index: { livedIDs.firstIndex(of: k) }) { j in
            var x = livedTimes; x.remove(at: j)
            // (still living there and the last time taken away: the time before it is now, so its moving out goes;
            // it stayed kept under Now and read as both, 15 Nov)
            if s.d.livesNow == true, j == x.count, !x.isEmpty { x[x.count - 1].to = "" }
            setLived(x); livedIDs.remove(at: j)
        }
    }
    private func removePlace(_ i: Int) {
        placeIDs = Self.synced(placeIDs, s.d.places?.count ?? 0)
        guard i < placeIDs.count else { return }
        let k = placeIDs[i]
        removeRow(k, index: { placeIDs.firstIndex(of: k) }) { j in
            var x = s.d.places ?? []; x.remove(at: j); s.d.places = x.isEmpty ? nil : x; placeIDs.remove(at: j)
        }
    }
    /// the test driver's hands on the rows (simulator checks): lived, addtime, removelived N, addplace <kind> <name>, removeplace N|last,
    /// places (logs the place rows)
    @MainActor static var test: (([String]) -> Void)?
    private func driver(_ p: [String]) {
        switch p.first {
        case "lived": swapBlock()
        case "addvisit": addTrip()
        // cal [i]: visit i's calendar opened or closed (its When value tapped); calday i yyyy-mm-dd: that day tapped on it;
        // calback / calnext: the month arrows
        case "cal": toggleCal(Int(p.count > 1 ? p[1] : "0") ?? 0)
        case "calday":
            if p.count > 2, let i = Int(p[1]), let d = LocalDay(p[2]) {
                let f = tk(i, \.from), t = tk(i, \.to)
                if let lo = s.d[keyPath: f].flatMap(LocalDay.init), s.d[keyPath: t] == nil {
                    if d < lo { s.d[keyPath: f] = d.description; s.d[keyPath: t] = lo.description } else { s.d[keyPath: t] = d.description }
                } else { s.d[keyPath: f] = d.description; s.d[keyPath: t] = nil }
            }
        // calclear i: visit i's dates taken away again (a test's own dates)
        case "calclear":
            if let i = Int(p.count > 1 ? p[1] : "0") { s.d[keyPath: tk(i, \.from)] = nil; s.d[keyPath: tk(i, \.to)] = nil }
        case "removevisit": tripIDs = Self.synced(tripIDs, 1 + (s.d.trips?.count ?? 0)); if let i = Int(p.count > 1 ? p[1] : "1"), i < tripIDs.count { removeTrip(tripIDs[i]) }
        // photo test: a made-up picture added as if picked (the picker can't be driven); photo remove N
        case "photo":
            if p.count > 1, p[1] == "remove", let i = Int(p.count > 2 ? p[2] : "0"), let all = s.d.photos, i < all.count { removePhoto(all[i].file) }
            else if p.count > 1, p[1] == "test" {
                let img = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).image { c in
                    UIColor(red: 0.35, green: 0.6, blue: 0.85, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
                    UIColor(red: 0.85, green: 0.9, blue: 0.4, alpha: 1).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 300, y: 150, width: 300, height: 300))
                }
                if let d = img.jpegData(compressionQuality: 0.9), let f = DetailPhotos.keep(d) { addPhotos([StampDetails.Photo(file: f, asset: nil)]) }
            }
        // scroll <id>: that row to the top (regions, place, did, with)
        case "scroll": scrollAsk = p.count > 1 ? p[1] : nil
        // region <name>: that region's chip tapped
        case "region": if let u = regionUnits.first(where: { $0.name == p.dropFirst().joined(separator: " ") }) { toggleRegion(u.id) }
        case "addtime": addLived()
        case "removelived": removeLived(Int(p.count > 1 ? p[1] : "0") ?? 0)
        case "addplace": kind = p.count > 1 ? p[1] : "city"; placeName = p.dropFirst(2).joined(separator: " "); addPlace()
        case "removeplace": removePlace(p.count > 1 && p[1] == "last" ? (s.d.places?.count ?? 1) - 1 : Int(p.count > 1 ? p[1] : "0") ?? 0)
        case "places": NSLog("wya details places: %@", (s.d.places ?? []).map { "\($0.n) (\($0.k))" }.joined(separator: ", "))
        default: break
        }
    }

    private func removeRow(_ k: String, index: @escaping () -> Int?, drop: @escaping (Int) -> Void) {
        Feel.lift()
        // a row taken away ends any typing (10 Dec 07:07: the field typed in went with its row, the keyboard went, and
        // the typing was still taken to be in it; the next tap that ended typing then dropped the water to half with
        // the rows sent to their top, seconds later and out of nowhere). Ended quietly: the water stays where it is.
        if typing != nil { quietBlur = true; typing = nil }
        rolling.insert(k)
        s.pendingDrops[k] = { if let j = index() { drop(j) } }
        DispatchQueue.main.async {
            withAnimation(.smooth(duration: 0.26)) { _ = leaving.insert(k) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
                // (not if Details closed meanwhile and took it out already)
                if s.pendingDrops.removeValue(forKey: k) != nil, let j = index() { withAnimation(Motion.quick) { drop(j) } }
                leaving.remove(k); rolling.remove(k)
            }
        }
    }
    /// a month field drawn as plain words for the roll, looking as the field does (its value, or its placeholder)
    private func monthWords(_ v: String, empty: String, gone: Bool) -> some View {
        let p = v.split(separator: "-")
        let shown: String? = p.count >= 2 ? "\(p[1]) / \(p[0])" : (p.count == 1 && p[0].count == 4 ? "00 / \(p[0])" : nil)
        let w = shown ?? empty
        return Text(gone ? Caption.blank(w, "\u{2002}") : w).font(.body)
            .foregroundStyle(shown == nil ? Palette.ink.opacity(0.5) : Palette.ink)
            .contentTransition(rollT(gone))
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).edgeRow()
    }

    // MARK: the parts

    /// a section: its name (17 pt semibold, black), then its rows
    /// `box`: the part ends in a glass box. A box keeps 8 pt over and under it (grown boxes 16 apart), capsules 4; the
    /// box gives 4 back at the part's end, so every part's last edge stands as far over the next name (10 Dec: the
    /// gap over Notes and Rating was 4-8 pt taller than over Places and Photos)
    private func section<C: View>(_ name: String, blank: Bool = false, box: Bool = false, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(blank ? Caption.blank(name, "\u{2002}") : name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                .contentTransition(rollT(blank))
                .frame(minHeight: 32, alignment: .bottom).edgeRow()
                .accessibilityAddTraits(.isHeader)
            c()
        }
        .padding(.bottom, box ? -4 : 0)
    }

    /// a row: its name on the left, its value on the right, 52 pt; at the accessibility text sizes its value on the
    /// right under its name (the two no longer fit side by side), and 4 pt above and below so rows never touch
    /// `part`: the row is a part of its own (Rating, With), its name semibold as Places', Notes' and Photos' names
    /// (10 Dec: two parts in plain weight between three in semibold read as rows that had lost their section)
    private func row<V: View>(_ name: String, blank: Bool = false, part: Bool = false, @ViewBuilder _ value: () -> V) -> some View {
        let label = Text(blank ? Caption.blank(name, "\u{2002}") : name).font(part ? .body.weight(.semibold) : .body).foregroundStyle(Palette.ink)
            .contentTransition(rollT(blank))
            // (VoiceOver: the value carries the name, Times and How long, or the row is one button of that name; read
            // as a word of its own as well, each was said twice)
            .accessibilityHidden(true)
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    label
                    HStack(spacing: 0) { Spacer(minLength: 0); value() }
                }
            } else {
                HStack(spacing: 12) {
                    label
                    Spacer(minLength: 8)
                    value()
                }
            }
        }
        // (a part's row, Rating and With, is 44 with nothing over or under it, as a part's name is: the 4 + 4 that
        // keeps list rows from touching stood 8-12 pt more water round those two than round the others, 10 Dec)
        // (its words and stars centred in 44 leave 11 under them where a box or capsule leaves 4: the 7 is given back,
        // so the gap under Rating is the gap under Notes)
        .padding(.vertical, part ? 0 : 4)
        .frame(minHeight: part ? 44 : 52).edgeRow()
        .padding(.bottom, part ? -7 : 0)
    }

    /// a two-state row as Map settings' current choice: on = a black band the water's width with white words,
    /// appearing in one frame
    private func band(_ name: String, sub: String? = nil, on: Bool, blank: Bool = false, tap: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(blank ? Caption.blank(name, "\u{2002}") : name)
                .contentTransition(.numericText(value: blank ? 0 : 1))
                .font(.body)
            // what it does, under it (the old app said what Lived here does)
            if let sub {
                Text(blank ? Caption.blank(sub, "\u{2002}") : sub).font(.subheadline)
                    .contentTransition(rollT(blank))
                    .opacity(0.5)
            }
        }
            .foregroundStyle(on ? .white : Palette.ink)
            // (the words 16 in from the rows' edge, on and off: they never move as it turns)
            // (and 8 over and under them: nothing at the standard sizes, whose row is taller; at the largest the capsule
            // grows round its words, which touched its top and bottom, 23 Dec)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: sub == nil ? 52 : 60, alignment: .leading)
            // OFF, A CLEAR GLASS CAPSULE THE ROWS' WIDTH (10 Dec 15:59: off it was plain words, nothing to say it could
            // be pressed, as every other choice here is a glass capsule); on, the black band
            .background {
                Capsule().fill(.clear)
                    .glassEffect(on || blank ? .identity : Glass.see, in: .capsule)
                    .greysMap(on: !(on || blank))
                    // (outside the glass: inside it, the glass took the padding too and stood 52 high)
                    .padding(.vertical, sub == nil ? 4 : 8)
            }
            .edgeRow()
            // edge to edge of the screen, no gap at the sides
            .screenWide(on && !blank ? Palette.ink : .clear)
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// a row of choices under its name: the words wrap; the chosen one sits on a black capsule with white words; the
    /// chosen one tapped again clears
    private func choice(_ name: String, _ ids: [String], chosen: String?, blank: Bool = false, set: @escaping (String?) -> Void) -> some View {
        choiceWords(name, ids.map { ($0, Self.word($0)) }, chosen: chosen, blank: blank, set: set)
    }
    /// `blank`: the words as blanks of their length, for a row coming or going (they roll, never fade)
    private func choiceWords(_ name: String, _ items: [(String, String)], chosen: String?, blank: Bool = false,
                             set: @escaping (String?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(blank ? Caption.blank(name, "\u{2002}") : name).font(.body).foregroundStyle(Palette.ink)
                .contentTransition(rollT(blank))
                .frame(minHeight: 44, alignment: .leading)
            // (animated: a choice that opens or shuts its field moves the rows under it, 21 Nov;
            // before, they jumped a row in one frame)
            // (16 under the capsules: name 44 + capsules 44 + 16 = 104, two rows' height, 31 Jul: one vertical
            // amount of space or double it; 96 put every row after it off the 52 pt beat)
            chips(items, chosen: chosen, blank: blank) { id in withAnimation(Motion.quick) { set(chosen == id ? nil : id) } }
                .padding(.bottom, 16)
        }
        // the name and its choices are one row: the sheet's edge never stops under a name with its choices cut off
        // (Trip stood alone at the bottom of Details at 50%)
        .edgeRow()
    }
    /// 17 pt words, 36 pt capsules with 44 pt touch areas, 8 pt apart; the first word lines up with the names above
    /// `on`: more than one chosen (the regions)
    private func chips(_ items: [(String, String)], chosen: String?, on: Set<String> = [], blank: Bool = false,
                       tap: @escaping (String) -> Void) -> some View {
        // four or fewer: equal capsules across the water's width (nothing sized by its words; How's four left ~90 pt
        // bare at the right); where the words don't fit a quarter (the largest type), they wrap as before
        ViewThatFits(in: .horizontal) {
            if items.count <= 4 {
                HStack(spacing: 8) {
                    ForEach(items, id: \.0) { id, word in
                        chip(id, word, picked: chosen == id || on.contains(id), blank: blank, fill: true, tap: tap)
                    }
                }
            }
            // 8 pt between capsules both ways, as across the four in one row (4 beside, 12 between lines before;
            // each capsule already carries 4 pt above and below, so no further line gap)
            FlowLayout(spacing: 8, lineSpacing: 0) {
                ForEach(items, id: \.0) { id, word in
                    chip(id, word, picked: chosen == id || on.contains(id), blank: blank, fill: false, tap: tap)
                }
            }
        }
        // (no pull to the left: with every choice a visible capsule, the capsules' edge lines up with the names above)
    }
    private func chip(_ id: String, _ word: String, picked: Bool, blank: Bool, fill: Bool, tap: @escaping (String) -> Void) -> some View {
        Text(blank ? Caption.blank(word, "\u{2002}") : word)
            .contentTransition(rollT(blank))
            .font(.body)
            .lineLimit(fill ? 1 : nil)
            // (across: one line each, or the row is not taken; wrapping: a long name wraps inside its capsule, never
            // past the screen's edge)
            .fixedSize(horizontal: fill, vertical: true)
            .foregroundStyle(picked ? .white : Palette.ink)
            .padding(.horizontal, 12)
            .frame(maxWidth: fill ? .infinity : nil)
            .frame(minHeight: 36)
            // the black of the chosen one comes and goes in one frame, never a fade, but moves with its capsule
            // (the whole fill kept from animating stood still while its row moved)
            .animation(nil) { $0.background { Capsule().fill(picked ? Palette.ink : .clear).opacity(blank ? 0 : 1) } }
            // the others are clear glass capsules, so every choice reads as a control (F46, F54)
            .glassEffect(picked || blank ? .identity : Glass.see, in: .capsule)
            .greysMap(on: !(picked || blank))
            .padding(.vertical, 4)
            .edgeRow()
            .contentShape(Rectangle())
            .onTapGesture { Feel.tap(); tap(id) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// Times: an exact number from 1; drag on the number or its − / + circles (36 pt drawn, 44 pt touch, solid black,
    /// white glyphs); the number rolls; refuse at the floor
    @State private var dragFrom: Int?
    /// How long's days as its drag began
    @State private var longFrom: Int?
    static let valueSlot: CGFloat = 72
    /// the slot grows with the text size (3 Dec: at the accessibility sizes 0 days broke onto two lines in 72 pt and
    /// pushed How long's minus out of Times' column)
    @ScaledMetric(relativeTo: .body) private var slot: CGFloat = DetailsSheet.valueSlot
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var atFloor = false
    /// the visit's length in days: minus, the number, plus; minus at one day clears it (nothing picked)
    private func longStepper(_ i: Int, blank: Bool) -> some View {
        let k = tk(i, \.long)
        let n = Self.lengthDays(s.d[keyPath: k])
        return stepperGlass(blank: blank) {
            circle("minus", blank: blank, dim: n == nil) {
                guard let n else { Feel.refuse(); return }
                Feel.tap(); s.d[keyPath: k] = n > 1 ? String(n - 1) : nil
            }
            // (no length yet: Days at 50%, as the stepper it is, not Add between its circles; 0 days read as a
            // length given for a visit that happened)
            Text(blank ? Caption.blank("Days", "\u{2002}") : n.map { $0 == 1 ? "1 day" : "\($0) days" } ?? "Days")
                .font(.body.weight(n == nil ? .regular : .semibold))
                .foregroundStyle(Palette.ink.opacity(n == nil ? 0.5 : 1))
                .contentTransition(.numericText(value: Double(n ?? 0)))
                .animation(Motion.quick, value: n)
                // (one 72 pt slot for the value in both steppers, so Times' and How long's circles share their
                // columns: 1 and 0 days put the minuses 28 pt apart, 25 Nov)
                .lineLimit(1).fixedSize()
                .frame(minWidth: slot - 16, minHeight: 36)
                // A DRAG ON THE NUMBER, as Times has (critic 17 Dec: one day a tap, a six-week trip was 42 taps): up adds,
                // faster the further it goes (16 pt a day at first; six weeks in about 190 pt); below one day, none
                .contentShape(Rectangle())
                .highPriorityGesture(blank ? nil : DragGesture(minimumDistance: 4).onChanged { g in
                    let base = longFrom ?? (n ?? 0)
                    longFrom = base
                    let steps = -g.translation.height / 16
                    let v = base + Int((steps < 0 ? -1 : 1) * pow(abs(steps), 1.5).rounded())
                    if v < 1 {
                        if !atFloor { atFloor = true; if base > 0 { Feel.refuse() } }
                        if s.d[keyPath: k] != nil { s.d[keyPath: k] = nil }
                        return
                    }
                    atFloor = false
                    if v != n { s.d[keyPath: k] = String(v) }
                }.onEnded { _ in
                    longFrom = nil
                    atFloor = false
                })
            circle("plus", blank: blank) { Feel.tap(); s.d[keyPath: k] = String((n ?? 0) + 1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("How long")
        // (as its words: VoiceOver said "1 days", critic 19 Dec)
        .accessibilityValue(n.map { $0 == 1 ? "1 day" : "\($0) days" } ?? "Not set")
        .accessibilityAdjustableAction { dir in
            if dir == .increment { s.d[keyPath: k] = String((n ?? 0) + 1) } else if let n { s.d[keyPath: k] = n > 1 ? String(n - 1) : nil }
        }
    }

    private var stepper: some View {
        stepperGlass(blank: blockOut) {
            // the floor is the number of visit rows
            circle("minus", blank: blockOut, dim: s.times <= timesFloor) { if s.times > timesFloor { s.times -= 1; Feel.tap() } else { Feel.refuse() } }
            Text(blockOut ? Caption.blank("\(s.times)", "\u{2002}") : "\(s.times)").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                .contentTransition(.numericText(value: blockOut ? -1 : Double(s.times)))
                .animation(Motion.quick, value: s.times)
                .frame(minWidth: slot - 16, minHeight: 36).edgeRow()
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 4).onChanged { g in
                    let base = dragFrom ?? s.times
                    dragFrom = base
                    let v = base + Int((-g.translation.height / 16).rounded())
                    // no haptic while it runs; one refuse when it hits the floor
                    if v < timesFloor { if !atFloor { atFloor = true; Feel.refuse() }; if s.times != timesFloor { s.times = timesFloor }; return }
                    atFloor = false
                    if v != s.times { s.times = v }
                }.onEnded { _ in
                    dragFrom = nil
                    atFloor = false
                })
            circle("plus", blank: blockOut) { s.times += 1; Feel.tap() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Times")
        .accessibilityValue("\(s.times)")
        .accessibilityAdjustableAction { dir in
            if dir == .increment { s.times += 1 } else if s.times > timesFloor { s.times -= 1 }
        }
    }
    /// Times never goes below the visit rows there are
    private var timesFloor: Int { 1 + (s.d.trips?.count ?? 0) }
    /// `dim`: it can do nothing now (the minus at the floor): its glyph at 30%
    /// (10 Dec, of the sheet, and 31 Jul : two solid
    /// black discs and a grey one, the heaviest things under the passport, for a count. Now the glyphs only, inside
    /// one clear glass capsule with the number, as iOS 26's own stepper: black stays for what is chosen)
    private func circle(_ g: String, blank: Bool = false, dim: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Icon5Still(key: g, progress: 0, ink: Palette.ink, size: 15)
                .opacity(blank ? 0 : dim ? 0.5 : 1)
                .animation(nil, value: dim)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    /// the stepper's one capsule: clear glass round minus, value, plus (36 pt drawn in a 44 pt row)
    private func stepperGlass<V: View>(blank: Bool, @ViewBuilder _ c: () -> V) -> some View {
        HStack(spacing: 0) { c() }
            // (36 at the least, taller with its words: at the accessibility sizes the number stood out over the
            // capsule's top and foot, AX5 19 Dec)
            .frame(minHeight: 36)
            .glassEffect(blank ? .identity : Glass.see, in: .capsule)
            .greysMap(on: !blank)
            .frame(minHeight: 44)
    }
    /// × on a row (only where there is more than one): solid black, white ×, 24 pt drawn, 44 pt touch
    /// `what`: what it takes away, as VoiceOver says it ("Remove visit 2", "Remove Paris")
    /// A × OR ADD ROLLING WITH THE WORDS BESIDE IT (critic 19 Dec: they were there or gone in one frame while the words
    /// rolled): it comes up into its own bounds from under them and goes down out of them, as the words' digits do, cut
    /// only by its own edges; never a fade, never a growth (his 30 Oct)
    struct RollsWith: ViewModifier {
        let out: Bool
        func body(content: Content) -> some View {
            content
                .offset(y: out && !Motion.reduce ? 40 : 0)
                .opacity(out && Motion.reduce ? 0 : 1)
                .clipped()
                .allowsHitTesting(!out)
                .animation(Motion.reduce ? nil : Motion.quick, value: out)
        }
    }
    private func xCircle(_ what: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Icon5Still(key: "cross", progress: 0, ink: Palette.ink, size: 12)
                .frame(width: 28, height: 28).glassEffect(Glass.see, in: .circle)
                // (its edge on the rows' edge, as every plus's: centred in its 44 it stood 8 pt in, 10 Dec)
                .frame(width: 44, height: 44, alignment: .trailing)
                // the whole 44 pt touches (only the 24 pt circle did)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(what)")
    }

    static let starSize: CGFloat = 52
    /// 5 stars, a normal five-pointed star; yellow up to the rating, the rest clear glass (1 Oct); the same star
    /// again clears
    /// (10 Dec: they were small and hard to see, with a Rating word. Now 52 pt, the first on the rows' left edge and
    /// the last on their right, the gaps between them equal, each star's touch reaching half way to the next)
    private var stars: some View {
        HStack(spacing: 0) {
            ForEach(1 ... 5, id: \.self) { n in
                RatingStar(on: n <= (s.d.stars ?? 0))
                    .frame(width: Self.starSize, height: Self.starSize)
                    .frame(height: 64)
                    // (a touch reaches half way to the next star)
                    .contentShape(Rectangle().inset(by: -16))
                    .onTapGesture { Feel.tap(); s.d.stars = s.d.stars == n ? nil : n }
                if n < 5 { Spacer(minLength: 8) }
            }
        }
        .edgeRow()
        .accessibilityElement()
        .accessibilityLabel("Rating")
        .accessibilityValue("\(s.d.stars ?? 0) of 5")
        .accessibilityAdjustableAction { dir in
            let v = (s.d.stars ?? 0) + (dir == .increment ? 1 : -1)
            s.d.stars = v <= 0 ? nil : min(5, v)
        }
    }

    /// a field: its empty word in black 50% (the system's own placeholder) inside a clear glass box (TextBox), or at a
    /// row's end on its capsule (capsuleField);
    /// past the limit the words go on, the count under them in red; what fits is kept when Details closes
    private func field(_ empty: String, name: String? = nil, id: String, max: Int, lines: Bool = false, trailing: Bool = false,
                       web: Bool = false, scrollID: Bool = true, _ k: WritableKeyPath<StampDetails, String?>) -> some View {
        s.limits[k] = max
        let n = (s.d[keyPath: k] ?? "").count
        return VStack(alignment: trailing ? .trailing : .leading, spacing: 0) {
            TextField("", text: Binding(get: { s.d[keyPath: k] ?? "" }, set: { v in
                // (past the limit the words go on and the count under them turns red, 24 Sep; one refuse as it passes)
                if v.count > max, (s.d[keyPath: k] ?? "").count <= max { Feel.refuse() }
                s.d[keyPath: k] = v.isEmpty ? nil : v
            }), prompt: Text(empty).foregroundStyle(Palette.ink.opacity(0.5)), axis: lines ? .vertical : .horizontal)
            // (VoiceOver: a field with no name was read only by its grey words; named, its words follow as the hint)
            .accessibilityLabel(name ?? empty)
            .font(.body)
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(trailing ? .trailing : .leading)
            .lineLimit(lines ? 1 ... 12 : 1 ... 1)
            .keyboardType(web ? .URL : .default)
            .textInputAutocapitalization(web ? .never : .sentences)
            .autocorrectionDisabled(web)
            .boxed(!trailing, gone: out) { typing = id }
            // (nil, never 0, for a box: a frame given only a least height takes the height it is offered up to its
            // own, and a drawer offers 0, so Other's How and Why fields opened with no height at all, 10 Dec)
            .frame(minHeight: trailing ? 44 : nil)
            if n > max {
                Text("\(n)/\(max)").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.red).padding(.bottom, 6)
            }
        }
        .edgeRow()
        .focused($typing, equals: id)
        .id(scrollID ? id : "\(id).in")
    }

    /// A FIELD AT A ROW'S END ON A GLASS CAPSULE as wide as its words (When's date beside it is one; a bare grey word
    /// there did not read as a place to type, 10 Dec). Room for one more letter, a W: filmed typing, each letter scrolled
    /// the words inside the field for a frame before the capsule grew; the left padding gives that room back.
    /// `plain`: drawn as words (the sheet's words rolling), its glass gone with `out`
    private func capsuleField(_ empty: String, id: String, max: Int, plain: Bool = false,
                              _ k: WritableKeyPath<StampDetails, String?>) -> some View {
        let v = s.d[keyPath: k] ?? ""
        return Text(v.isEmpty ? empty : String(v.suffix(22)) + "W").font(.body).lineLimit(1).hidden()
            .fixedSize()
            .overlay {
                if plain { fieldWords(empty, s.d[keyPath: k], gone: out, trailing: true) }
                else { field(empty, id: id, max: max, trailing: true, scrollID: false, k) }
            }
            .padding(.leading, v.isEmpty ? 16 : 4)
            .padding(.trailing, 16)
            .background { Color.clear.frame(height: 36).glassEffect(out ? .identity : Glass.see, in: .capsule) }
            // (the scroll to a field being typed in finds the capsule: an id inside its overlay was not found, and
            // With, the last row, stayed under the keyboard while names were typed, 10 Dec)
            .id(id)
    }

    /// a length's short words, for a narrow row: 
    static func shortLength(_ w: String) -> String {
        w.replacingOccurrences(of: " years", with: " yr").replacingOccurrences(of: " year", with: " yr")
            .replacingOccurrences(of: " months", with: " mo").replacingOccurrences(of: " month", with: " mo")
            .replacingOccurrences(of: "Under a mo", with: "Under 1 mo")
    }
    /// between two YYYY-MM (or to now)
    static func length(_ a: String, _ b: String?, toNow: Bool) -> String? {
        func months(_ s: String) -> Int? {
            let p = s.split(separator: "-")
            guard let y = p.first.flatMap({ Int($0) }) else { return nil }
            let m = p.count > 1 ? Int(p[1]) ?? 1 : 1
            return y * 12 + (m - 1)
        }
        guard let x = months(a) else { return nil }
        let end: Int
        if toNow {
            let c = Calendar.current.dateComponents([.year, .month], from: Date())
            end = (c.year ?? 0) * 12 + (c.month ?? 1) - 1
        } else {
            guard let b, let e = months(b) else { return nil }
            end = e
        }
        let n = end - x
        guard n >= 0 else { return nil }
        let y = n / 12, m = n % 12
        var parts: [String] = []
        if y > 0 { parts.append(y == 1 ? "1 year" : "\(y) years") }
        if m > 0 { parts.append(m == 1 ? "1 month" : "\(m) months") }
        return parts.isEmpty ? "Under a month" : parts.joined(separator: ", ")
    }
}

/// MM / YYYY typed on the number pad; a bad month turns red (d94f3d) and only the year is kept (YYYY-MM or YYYY);
/// a year before 1900 or past this one turns red and nothing is kept, and a month after this one is a bad month
struct MonthField: View {
    let empty: String
    let value: String
    var focus: FocusState<String?>.Binding
    let id: String
    /// the month this one may not be before (YYYY-MM or YYYY; a move-out is never before its move-in)
    var notBefore: String = ""
    let set: (String) -> Void
    @State private var digits = ""
    @State private var bad = false
    @State private var blink = false
    /// a year kept alone ("2019": a month that was no month, or an import that had only the year): shown as that year,
    /// in ink, until something is typed (it opened as a red "00 / 2019" every time, critic 17 Dec)
    @State private var yearOnly: String?

    var body: some View {
        // THE FIELD HOLDS ONLY THE DIGITS TYPED, and MM / YYYY is drawn over it (10 Dec 06:55): the field's own text
        // rewritten as MM / YYYY after each key lost keys typed in between (032019 typed fast stood as 03 / 2, and
        // quick deletes left 03 behind, read as the year 0320 and 1706 years); a field never rewritten loses none.
        // Its own digits and caret are clear; the caret is drawn after the shown words.
        // (the empty words in the one soft ink, 50% black: the system's placeholder grey was paler than any we use)
        let on = focus.wrappedValue == id
        let shown = digits.isEmpty ? yearOnly ?? "" : Self.show(digits)
        // (a year standing alone is one unseen letter in the field: an empty field sends no backspace, so "2019" could
        // not be cleared, critic 18 Dec; the year itself as the field's text was kept there after the clear, and the
        // next keys added to it, "20105")
        TextField("", text: Binding(get: { yearOnly == nil ? digits : Self.held }, set: { take($0) }),
                  prompt: Text(yearOnly == nil ? empty : "").foregroundStyle(Palette.ink.opacity(0.5)))
        .keyboardType(.numberPad)
        .font(.body)
        .foregroundStyle(.clear)
        .tint(.clear)
        .overlay(alignment: .leading) {
            HStack(spacing: 1) {
                Text(shown).font(.body).foregroundStyle(bad ? Palette.red : Palette.ink)
                    .contentTransition(.identity)
                if on {
                    // the caret: the black of the other fields' carets, the system's width, blinking as it does
                    RoundedRectangle(cornerRadius: 1).fill(Palette.ink)
                        .frame(width: 2, height: 22)
                        .opacity(blink ? 0 : 1)
                        .animation(Motion.reduce ? nil : .easeInOut(duration: 0.5).repeatForever(autoreverses: true), value: blink)
                        .onAppear { blink = true }
                        .onDisappear { blink = false }
                }
            }
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).edgeRow()
        .focused(focus, equals: id)
        // (VoiceOver reads the month as it is drawn: the field's own digits, or nothing for the year alone)
        .accessibilityValue(Text(shown.isEmpty ? empty : shown))
        .id(id)
        .onAppear {
            let p = value.split(separator: "-")
            if p.count >= 2, p[0].count == 4 { digits = String(p[1].prefix(2)) + p[0] }
            else if p.count == 1, p[0].count == 4 { yearOnly = String(p[0]) }
        }
    }

    private func take(_ v0: String) {
        var v = v0
        // the year standing alone: a backspace clears the month whole; a digit typed after it starts a new one
        if yearOnly != nil {
            guard v != Self.held else { return }
            yearOnly = nil
            v = v.replacingOccurrences(of: Self.held, with: "")
            if v.filter(\.isNumber).isEmpty { digits = ""; bad = false; set(""); return }
        }
        let d = String(v.filter(\.isNumber).prefix(6))
        guard d != digits else { return }
        digits = d
        guard d.count == 6, let m = Int(d.prefix(2)), let y = Int(d.suffix(4)) else {
            bad = false; if d.isEmpty { set("") }; return
        }
        let now = Calendar.current.dateComponents([.year, .month], from: Date())
        let thisYear = now.year ?? 2100, thisMonth = now.month ?? 12
        if y < 1900 || y > thisYear {
            bad = true; set("")
        } else {
            bad = !(1 ... 12).contains(m) || (y == thisYear && m > thisMonth)
            let v = "\(d.suffix(4))-\(d.prefix(2))"
            if !bad, !notBefore.isEmpty, v < (notBefore.count == 4 ? notBefore + "-01" : notBefore) {
                // (moved out before moving in, 10 Dec 06:58: it stood in black with no length, and was kept)
                bad = true; set("")
            } else {
                set(bad ? String(d.suffix(4)) : v)
            }
        }
        if bad { Feel.refuse() }
    }
    /// the unseen letter that stands in the field for a year alone
    static let held = "\u{200B}"
    static func show(_ d: String) -> String {
        d.count <= 2 ? d : d.prefix(2) + " / " + d.dropFirst(2)
    }
}

/// A RATING STAR (1 Oct): a full star always, never an outline; clear Liquid Glass until it is picked, then yellow
struct RatingStar: View {
    var on: Bool
    var body: some View {
        // (filled in one frame and emptied in one, as every filled thing in the app: the Wish page's stars crossfaded
        // glass and yellow, half of each for a frame, critic 17 Dec; Rating's already changed at once)
        ZStack {
            Color.clear.glassEffect(Glass.see, in: Star()).opacity(on ? 0 : 1)
            Star().fill(Palette.yellow).opacity(on ? 1 : 0)
        }
        .transaction { $0.animation = nil }
    }
}

/// SHUT BY ITS HEIGHT, ITS OPENING A NUMBER (0 shut, 1 open) that SwiftUI steps frame by frame: the block keeps its
/// own height measured, shows the top `open` of it and is cut below. (10 Dec 16:10, film 160: as a frame height from 0
/// to nil the opening began and then stood whole in the next frame; a number the animation steps cannot jump)
struct Shutter: ViewModifier, Animatable {
    var open: CGFloat
    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }
    @State private var h: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h = $0 }
            // (shut at 2% from shut, not at 0: the spring's last 1% of a 600 pt block left a 6 pt sliver of the black
            // Exact capsule under the band for four frames, film 161 frames 231 to 234)
            // (open, the rows' own height, animated with them: the measured height took a visit's 400 pt at once, so
            // Regions and all under it jumped out of sight in one frame and back in one as it went, film 217)
            .frame(height: open >= 0.999 ? nil : max(0, h * (open - 0.02) / 0.98), alignment: .top)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .clipShape(SideOpenRect())
            // (a shut block's rows are not rows: they still told EdgeRows where they lay, 600 pt of lived rows under
            // Add a visit, and at full the rows were cut to end there, Regions to Photos left as empty water, 16:15)
            .transformPreference(EdgeRows.self) { if open < 0.001 { $0 = [] } }
    }
}

/// a normal five-pointed star
struct Star: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), R = min(r.width, r.height) / 2, q = R * 0.382
        for i in 0 ..< 10 {
            let a = Double(i) * .pi / 5 - .pi / 2
            let rr = i % 2 == 0 ? R : q
            let pt = CGPoint(x: c.x + CGFloat(cos(a)) * rr, y: c.y + CGFloat(sin(a)) * rr)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

/// chips that wrap to the next line
struct FlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 8
    /// the gap between lines, the same as between things unless asked (wrapped lines sat touching, 25 Nov)
    var lineSpacing: CGFloat? = nil
    private var lineGap: CGFloat { lineSpacing ?? spacing }
    /// a thing at its own width, or the line's where it is wider (its words wrap inside it): "Family and friends" at
    /// the largest type ran past the screen's edge, AX5 19 Dec
    private func size(_ v: LayoutSubview, in w: CGFloat) -> CGSize {
        let s = v.sizeThatFits(.unspecified)
        return s.width > w ? v.sizeThatFits(ProposedViewSize(width: w, height: nil)) : s
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = size(v, in: w)
            if x > 0, x + s.width > w { y += row + lineGap; x = 0; row = 0 }
            x += s.width + spacing; row = max(row, s.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(w, widest), height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for v in subviews {
            let s = size(v, in: b.width)
            if x > b.minX, x + s.width > b.maxX { y += row + lineGap; x = b.minX; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

/// WHOLE ROWS ONLY (0.7: nothing sits cut off at rest), for content whose rows differ in height: each row reports its
/// frame; the gaps between them are where a list's visible height may end
struct EdgeRows: PreferenceKey {
    static let space = "edgeRows"
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
    struct Span: Equatable { var top: CGFloat; var bottom: CGFloat }
    /// the rows top to bottom, rows inside rows merged into one
    static func spans(_ rects: [CGRect]) -> [Span] {
        let r = rects.filter { $0.height > 0 }.sorted { $0.minY < $1.minY }
        var out: [Span] = []
        for x in r {
            if let last = out.last, x.minY < last.bottom - 0.5 { out[out.count - 1].bottom = max(last.bottom, x.maxY) }
            else { out.append(Span(top: x.minY, bottom: x.maxY)) }
        }
        return out
    }
    /// THE FOOT'S SOFT EDGE where the visible end is (10 Dec 06:47): 16 pt, centred on a gap between rows; where the
    /// end rests in a gap narrower than that (rows that touch, as the lived rows; pills 12 pt apart) the edge is that
    /// gap, so it fades only empty water: I still live here's black band had its lower 16 pt faded to nothing, and
    /// touching rows now end on a clean line between them, which cuts nothing
    static func foot(_ end: CGFloat, _ spans: [Span]) -> CGFloat {
        guard spans.count > 1 else { return 16 }
        for k in 1 ..< spans.count {
            let a = spans[k - 1].bottom, b = spans[k].top
            if b - a < 16, end >= a - 0.5, end <= b + 0.5 { return max(0, min(16, end - a)) }
        }
        return 16
    }
    /// the middle of every gap between rows (rows inside rows merge into one)
    /// `narrow`: a list whose foot's soft edge fits a narrow gap (`foot`, Details only so far)
    static func cuts(_ rects: [CGRect], narrow: Bool = false) -> [CGFloat] {
        let spans = Self.spans(rects).map { ($0.top, $0.bottom) }
        var out: [CGFloat] = []
        // (a gap narrower than the 16 pt soft edge, as between two rows of pills 12 pt apart: the visible end comes at
        // the next row's top, not 2 pt into it, 10 Dec 06:38: the next pills' tops showed as a faint line at the foot)
        for k in 1 ..< max(1, spans.count) {
            let mid = (spans[k - 1].1 + spans[k].0) / 2
            out.append(narrow ? min(mid, spans[k].0 - 8) : mid)
        }
        if let end = spans.last?.1 { out.append(end + 8) }
        return out
    }
    /// the tallest visible height that fits the room and ends 8 pt past a gap (the 16 pt soft edge centred on it);
    /// the whole room when everything fits or nothing has been measured yet
    static func fit(_ room: CGFloat, cuts: [CGFloat]) -> CGFloat {
        guard let end = cuts.last, end + 8 > room else { return room }
        guard let c = cuts.last(where: { $0 + 8 <= room }), c > 60 else { return room }
        return c + 8
    }
}
extension View {
    /// A TEXT BOX (10 Dec, the 08:45 : the notes, links and own-words fields
    /// were bare grey words on the water, read as labels, not places to type). Clear glass, rounded as every other box
    /// (the words: why were the input boxes square when the others were rounded), labelled only by its empty word
    /// inside, as search is; 36 pt at one line as the capsules beside it, its corners holding as it grows; a tap
    /// anywhere on it types (the text's own line was all that took one). `gone`: the glass goes with the words
    @ViewBuilder func boxed(_ on: Bool, gone: Bool, tap: (() -> Void)? = nil) -> some View {
        if on {
            self.padding(.horizontal, 16).padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .background { Color.clear.glassEffect(gone ? .identity : Glass.see, in: .rect(cornerRadius: 18)) }
                .contentShape(.rect(cornerRadius: 18))
                .simultaneousGesture(TapGesture().onEnded { tap?() })
                // 8 pt over and under, a 52 pt row at one line: grown with its lines, the next box stays 16 pt away
                .padding(.vertical, 8)
        } else { self }
    }
    /// a row whose frame a list keeps whole at rest (EdgeRows)
    func edgeRow() -> some View {
        background(GeometryReader { g in Color.clear.preference(key: EdgeRows.self, value: [g.frame(in: .named(EdgeRows.space))]) })
    }
}
/// the scroll view of a sheet's rows, found from inside them (RowsScrollProbe) for the water under them
@MainActor final class RowsScroll {
    weak var view: UIScrollView? { didSet { if let v = view, v !== oldValue { watch(v) } } }
    private var seen: NSKeyValueObservation?
    private var until = Date.distantPast
    private var putting = false
    /// the list stays where it is for a moment, whatever moves it but a finger (the keyboard arriving)
    func hold(_ s: TimeInterval) { until = Date().addingTimeInterval(s) }
    /// the list moved on purpose (a hold lets this through): in the keyboard's time and curve, so they move as one
    func put(_ y: CGFloat, time: TimeInterval) {
        guard let v = view else { return }
        putting = true
        UIView.animate(withDuration: time, delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
            v.contentOffset.y = y
        }
        putting = false
    }
    private func watch(_ v: UIScrollView) {
        seen = v.observe(\.contentOffset, options: [.old, .new]) { [weak self] sv, ch in
            MainActor.assumeIsolated {
                guard let self, !self.putting, Date() < self.until, !sv.isTracking, !sv.isDragging, !sv.isDecelerating,
                      let o = ch.oldValue, let n = ch.newValue, o != n else { return }
                self.putting = true
                sv.contentOffset = o
                self.putting = false
            }
        }
    }
}
/// put inside the rows: finds the scroll view they are in
struct RowsScrollProbe: UIViewRepresentable {
    let box: RowsScroll
    func makeUIView(context: Context) -> UIView { let v = Probe(); v.box = box; return v }
    func updateUIView(_ u: UIView, context: Context) { (u as? Probe)?.box = box }
    final class Probe: UIView {
        var box: RowsScroll?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                var s = self?.superview
                while let v = s, !(v is UIScrollView) { s = v.superview }
                guard let sv = s as? UIScrollView else { return }
                self?.box?.view = sv
                // (a tap on the water under the rows puts the keyboard away, 10 Dec 06:55: the band hands that touch to
                // this scroll view, below its rows, where no SwiftUI tap is; a month's number pad has no return key)
                if !(sv.gestureRecognizers ?? []).contains(where: { $0 is EndTyping }) {
                    let t = EndTyping(target: EndTyping.self, action: #selector(EndTyping.fire(_:)))
                    t.cancelsTouchesInView = false
                    sv.addGestureRecognizer(t)
                }
            }
        }
    }
    /// ends typing for a tap on the water below a scroll view's rows (never one on them: a row's own tap is its own)
    final class EndTyping: UITapGestureRecognizer {
        // never in the way of a row's own tap (10 Dec 07:07: on the rows' scroll view it took the tap on the words
        // , which then did nothing): it takes only touches below the rows, and never stops another
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if let sv = view as? UIScrollView, let t = touches.first {
                let y = t.location(in: sv).y
                if !(y > sv.bounds.maxY || y > sv.contentSize.height) { state = .failed; return }
            }
            super.touchesBegan(touches, with: event)
        }
        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
        @objc static func fire(_ g: UITapGestureRecognizer) {
            guard let sv = g.view as? UIScrollView else { return }
            // (below the rows shown, in the band under them, or below the last row of a short list)
            let y = g.location(in: sv).y
            if y > sv.bounds.maxY || y > sv.contentSize.height { sv.window?.endEditing(true) }
        }
    }
}
/// WHERE DETAILS' ROWS AND HEAD STAND, read from the water each frame. The rows are made once by DetailsSheet and
/// handed in whole, so a rise or a fall of the water moves and sizes them without making them again (made in
/// DetailsSheet's body from the water's form, every frame of a rise rebuilt the whole sheet, 10 Dec)
private struct DetailsPlace<Head: View, Rows: View>: View {
    let water: Water
    let kb: CGFloat
    let lead: CGFloat
    let cuts: [CGFloat]
    let rise: CGFloat
    let band: RowsScroll
    let head: Head
    let rows: Rows
    init(water: Water, kb: CGFloat, lead: CGFloat, cuts: [CGFloat], rise: CGFloat, band: RowsScroll, head: Head,
         @ViewBuilder rows: () -> Rows) {
        self.water = water; self.kb = kb; self.lead = lead; self.cuts = cuts; self.rise = rise; self.band = band
        self.head = head; self.rows = rows()
    }
    var body: some View {
        let L = water.layout
        let top = max(water.form().top + 20, L.headBottom + 8)
        let bottom = kb > 0 ? L.H - kb - 8 : L.capsule.minY - 24
        let room = max(60, bottom - top - lead)
        let wide = water.stop == .full
        // whole rows only at rest at full (0.7); over the keyboard its edge is the foot
        let h = wide && kb == 0 ? EdgeRows.fit(room, cuts: cuts) : room
        rows
            // at full the water meets the screen's edges, so the rows' area does too (a band or a calendar week runs
            // edge to edge); below full it stops at the water's rounded sides
            .frame(width: wide ? L.W : L.W - 2 * L.sheetInset, height: h)
            .position(x: L.W / 2, y: top + lead + h / 2)
            .overlay(alignment: .topLeading) {
                head
                    .padding(.horizontal, 16 + (wide ? L.sheetInset : 0))
                    .frame(width: wide ? L.W : L.W - 2 * L.sheetInset, height: 44)
                    .offset(x: wide ? 0 : L.sheetInset, y: top + 4 + rise)
            }
            // THE WATER UNDER THE ROWS (10 Dec 06:31): at rest the rows end in a gap between two rows (whole rows only,
            // 0.7), and with a tall block next (a visit's Why) that left 60 pt of empty water above the tabs where a drag
            // did nothing: after Add a visit the list looked cut off and would not scroll from there. A drag that starts
            // in that water scrolls the rows, as one on them does (at full only: below full a drag is the water's own)
            .overlay(alignment: .topLeading) {
                if wide, room - h > 8 {
                    // (under the rows, from their foot: at top + h it lay over their last 72 pt, the lead, and took every touch
                    // there for the scroll view; with a visit's days picked, the rows cut to whole rows and Clear the days
                    // sat under it, dead to taps, 11 Dec)
                    RowsScrollBand(box: band).frame(width: L.W, height: room - h).offset(y: top + lead + h)
                }
            }
    }
}

/// the sheet's name, or what it is: the place's name only when no card shows above it (at full the card has gone);
/// read from the water each frame on its own, so the rows are not made again for it
struct DetailsTitle: View {
    let water: Water
    let name: String
    let wish: Bool
    let blank: Bool
    let out: Bool
    /// what the sheet is, under a card (Verify's "Verify"; Details' own by default)
    var what: String? = nil
    var body: some View {
        let named = water.form().page > 0.5 || !(CardState.shared.isOpen || Passport.shared.isOpen || RegionCardState.shared.isOpen)
        let head = named ? PlacePageState.curled(name) : (what ?? "Details")
        Text(blank ? Caption.blank(head, "\u{2002}") : head).font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
            .lineLimit(1)
            .contentTransition(.numericText(value: out ? 0 : 1))
            .accessibilityAddTraits(.isHeader)
    }
}

/// empty water beside a sheet's rows: a touch there is the rows' scroll view's (its drag scrolls them, its pull down
/// from the top brings the water down as on the rows); with no rows to scroll it is the water's as before
struct RowsScrollBand: UIViewRepresentable {
    let box: RowsScroll
    func makeUIView(context: Context) -> UIView { let v = Band(); v.box = box; v.backgroundColor = .clear; return v }
    func updateUIView(_ u: UIView, context: Context) { (u as? Band)?.box = box }
    final class Band: UIView {
        var box: RowsScroll?
        override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? {
            guard bounds.contains(p), let sv = box?.view, sv.window != nil, sv.isScrollEnabled else { return nil }
            return sv
        }
    }
}

/// a scroll stops where the visible height's end lands in a gap between rows
struct GapSnap: ScrollTargetBehavior {
    var cuts: [CGFloat]
    /// a list that runs on under the tab capsule to the screen's foot has no end of its own to land in a gap (and its
    /// resting place is above zero, under its top bar: snapped to zero it rested 13 pt too high, 26 Nov)
    var off = false
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if off { return }
        // a list at its top stays there (10 Dec 05:50): as the water rose or sank, its height changed and this rule
        // moved a resting list to the nearest gap, so a wish's Details opened a row down with How badly under the
        // water's edge, and the rows slid up as Details went away
        target.rect.origin.y = Self.rest(target.rect.minY, H: context.containerSize.height, content: context.contentSize.height, cuts: cuts)
    }
    /// where a list scrolled to y comes to rest: its visible end in the nearest gap between rows (at its top, it stays)
    static func rest(_ y: CGFloat, H: CGFloat, content: CGFloat, cuts: [CGFloat]) -> CGFloat {
        if y <= 0.5 { return 0 }
        let top = max(0, content - H)
        let want = y + H - 8
        // (and the list's very end, 21 Nov: a lazy list measures only the rows it has drawn, so the gaps past them
        // were never among the cuts, and every scroll snapped back before the last row; the Oceans list never showed
        // the Arctic)
        // (and past the drawn rows, the gaps go on at the drawn rows' own pitch, 3 Dec: Italy's 62 World Heritage sites
        // drew six rows, the sixth's end was taken for the list's, and every scroll fell back to it with empty water
        // below; the 56 others could never be reached)
        var ends = cuts
        // (only where a whole row more is missing: a list's own foot under its last row keeps that row's end, 3 Dec)
        if ends.count >= 3, let last = ends.last {
            let pitch = ends[ends.count - 2] - ends[ends.count - 3]
            if pitch > 20, content > last + pitch {
                ends.removeLast()
                var c = ends[ends.count - 1] + pitch
                while c < content - pitch / 2 { ends.append(c); c += pitch }
            }
        }
        ends.append(content + 8)
        guard let c = ends.min(by: { abs($0 - want) < abs($1 - want) }) else { return y }
        return min(max(0, c - H + 8), top)
    }
}


/// A COUNTRY'S FIRST-LEVEL REGIONS FOR DETAILS, read once and kept (18 Nov, D14), begun as its card opens
@MainActor
enum DetailsRegions {
    struct Entry: Sendable { let units: [DetailsSheet.RegionChoice]; let row: Int; let name: String }
    static private(set) var cache: [String: Entry] = [:]
    private static var reading: [String: Task<Entry?, Never>] = [:]
    static func read(_ cc: String) async -> Entry? {
        if let e = cache[cc] { return e }
        if let t = reading[cc] { return await t.value }
        guard let first = RegionCatalog.shared.first(cc) else { return nil }
        let row = first.row, name = first.level.many
        let t = Task { () -> Entry? in
            // (each named in English as the map, its card, search and the Stamped list name it, and stamped by that
            // name as the map stamps it: Zanzibar's regions were Mjini Magharibi, Unguja North and Unguja South here,
            // Zanzibar Urban/West, Zanzibar North and Zanzibar South & Central in search)
            let names = Task { await RegionNames.load(cc) }
            let raw = await Task.detached(priority: .userInitiated) { () -> [DetailsSheet.RegionChoice]? in
                guard let f = RegionCatalog.shared.file(cc, row: row) else { return nil }
                var seen = Set<String>(), out: [DetailsSheet.RegionChoice] = []
                for u in f.units where seen.insert(u.id).inserted { out.append(DetailsSheet.RegionChoice(id: u.id, name: u.name, parent: u.parent)) }
                return out
            }.value
            guard let raw else { return nil }
            // (begun as the card opens, so this is mostly done; never held long for a server that does not answer)
            for _ in 0 ..< 20 where !(RegionNames.settled(cc) && RegionIndex.shared.ready) { try? await Task.sleep(for: .milliseconds(100)) }
            _ = names
            let out = raw.map { DetailsSheet.RegionChoice(id: $0.id, name: RegionNames.english(cc, $0.name), parent: $0.parent) }
            return Entry(units: out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, row: row, name: name)
        }
        reading[cc] = t
        let e = await t.value
        reading[cc] = nil
        if let e { cache[cc] = e }
        return e
    }
    static func prefetch(_ cc: String) { Task { _ = await read(cc) } }
}

/// a drawer's rows leaving: kept while it shuts, sliding up under its edge
struct DrawerSlide: ViewModifier {
    var y: CGFloat
    func body(content: Content) -> some View { content.offset(y: y) }
}

/// a photo added in Details slides out from under the add stamp to its place, whole (never from a point, never
/// blurred in, 26 Nov); taken out, it slides back under it (FromUnderPlus, given its place in the strip)

/// how far a photo stamp still is from its place, as a part of the way from wholly under the add stamp (its right edge
/// at the add stamp's) to its place; whatever of it is left of the add stamp's right edge is cut off, so it comes out
/// from that edge and goes back in at it. The cut is the stamp's own, not the strip's (10 Dec, films 174-175: a strip
/// mask cut photos coming in but not one going out, which slid over the clear add stamp, sat on it and vanished in one
/// frame); and the slide is the stamp's whole width, not its distance from the row's start (wide photos ended it
/// still half out beside the add stamp and then vanished)
struct FromUnderPlus: ViewModifier, Animatable {
    var t: CGFloat
    /// its left edge in the strip and its width
    var x: CGFloat
    var w: CGFloat
    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }
    /// the add stamp's right edge in the strip, 4 pt short of the first photo so a photo at rest keeps its shadow
    static var cut: CGFloat { (PhotoStampTile.height * 0.75).rounded() + 6 }
    func body(content: Content) -> some View {
        let travel = max(0, x + w - Self.cut)
        // (the cut in the stamp's own coordinates, before the slide moves it)
        let inset = Self.cut - x + t * travel
        content
            .mask(alignment: .leading) {
                Rectangle().padding(.vertical, -12).padding(.trailing, -12).padding(.leading, max(-12, min(inset, w + 12)))
            }
            .offset(x: -t * travel)
    }
}
