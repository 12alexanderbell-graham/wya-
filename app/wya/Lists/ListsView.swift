import SwiftUI
import MapKit
import UIKit
import UniformTypeIdentifiers
import simd

/// THE LISTS TAB (the square): the living gradient, with its own top row: search on the left, the four kinds (Lists,
/// Plans, Tier lists, Books) as one square in the middle, turned like the Map's wheel, the plus on the right. Lists first: your wishlist always first (the map's own wishlist: what you wished there is
/// what is in it), then your lists, each a row (its first country's flag, its name, how many things are in it). A row
/// opens the list (its things, a note shown only when the row is opened); the plus makes a new list, its name typed at
/// once (a list left without a name is not kept).
@MainActor
@Observable
final class ListsState {
    static let shared = ListsState()
    /// 0 Lists, 1 Plans, 2 Tier lists, 3 Books: the kind the wheel is on, the one the shelf shows
    var kind = 0 { didSet { if kind != oldValue { kindForward = kind > oldValue } } }
    /// the wheel last turned on to a later kind (the shelf slides in from the right) or an earlier one (from the left)
    var kindForward = true
    /// a test's hold on the wheel mid-turn (nil: let go)
    var testDial: CGFloat?
    /// the list open, by id ("wish" is the map's wishlist)
    var open: String? {
        didSet {
            guard open != oldValue else { return }
            forward = open != nil && !goingBack
            // (opened, a list starts at its top; gone back to, where it was)
            if forward, let id = open { ListScroll<EmptyView>.forget(id) }
        }
    }
    /// the last page to change was opened (in from the right) or gone back from (out to the right)
    @ObservationIgnored private(set) var forward = true
    @ObservationIgnored private var goingBack = false
    /// the lists this one was opened from, inside one another (a list inside a list goes back to the list it is in)
    var parents: [String] = []
    /// open a list that sits inside the open one: back returns to this one
    func openInner(_ id: String) {
        if let o = open { parents.append(o) }
        open = id; noted = nil
    }
    /// the open list's name being typed
    var naming = false
    var searching = false
    var query = ""
    /// the thing whose note is shown
    var noted: String?
    /// the plan the AI is making right now (PlanAI)
    var planning: String?
    /// a day of the plan being opened to show, hour by hour (the next trip's line during the trip: today)
    var showDay: Int?

    static let kinds = ["lists-lists", "lists-plans", "lists-tiers", "lists-books"]
    static let words = ["Lists", "Plans", "Tier lists", "Books"]

    /// a new list, its name typed at once
    func newList() {
        let l = MyList(name: "")
        ListsStore.shared.change { $0.lists.append(l) }
        open = l.id
        naming = true
    }
    /// a new plan: (no days yet set), its name typed at once
    func newPlan() {
        let pl = Plan(name: "", start: "", days: [PlanDay()])
        ListsStore.shared.change { $0.plans.append(pl) }
        open = pl.id
        naming = true
    }
    /// a new book: no pages yet, its name typed at once (25 Nov)
    func newBook() {
        let b = PhotoBook(name: "")
        ListsStore.shared.change { $0.books.append(b) }
        open = b.id
        naming = true
    }
    /// a new tier list: S to D, nothing ranked yet, its name typed at once
    func newTier() {
        let t = TierList.blank()
        ListsStore.shared.change { $0.tiers.append(t) }
        open = t.id
        naming = true
    }
    /// leaving a list: one left with no name and nothing in it is not kept
    func close() {
        // (a book never named and with no pages is not kept)
        if let id = open, let bk = ListsStore.shared.book.books.first(where: { $0.id == id }),
           bk.name.trimmingCharacters(in: .whitespaces).isEmpty, bk.pages.isEmpty {
            ListsStore.shared.change { $0.books.removeAll { $0.id == id } }
        }
        if let id = open, let t = ListsStore.shared.book.tiers.first(where: { $0.id == id }),
           t.name.trimmingCharacters(in: .whitespaces).isEmpty, t.has.isEmpty {
            ListsStore.shared.change { $0.tiers.removeAll { $0.id == id } }
        }
        if let id = open, let pl = ListsStore.shared.book.plans.first(where: { $0.id == id }),
           pl.name.trimmingCharacters(in: .whitespaces).isEmpty, pl.count == 0, pl.start.isEmpty {
            ListsStore.shared.change { $0.plans.removeAll { $0.id == id } }
        }
        if let id = open, id != "wish",
           let l = ListsStore.shared.book.lists.first(where: { $0.id == id }),
           l.name.trimmingCharacters(in: .whitespaces).isEmpty, l.items.isEmpty {
            ListsStore.shared.change { $0.lists.removeAll { $0.id == id } }
        }
        // (back from a list opened inside another: to that one, not the shelf)
        goingBack = true
        open = parents.popLast()
        goingBack = false
        naming = false
        noted = nil
    }
}

/// a row's thing: what it is called, its country (for the flag), what a tap shows
struct ListsThing: Identifiable {
    let id: String
    let name: String
    let cc: String?
    let note: String
    /// a link it holds (a web page put in the list): a tap opens it
    var link: String = ""
    /// a list inside this list: the inner list's id (it sits like a country and opens as a list, any depth)
    var ref: String? = nil
}

struct ListsWater: View {
    /// the text size the page is drawn at (the plan's From and To choose one line or two by it)
    @Environment(\.dynamicTypeSize) private var typeSize
    let water: Water
    let map: MapController
    @Environment(\.displayScale) private var scale
    @State private var s = ListsState.shared
    @State private var store = ListsStore.shared
    @State private var marks = MarkStore.shared
    @FocusState private var typing: Bool
    @FocusState private var naming: Bool
    /// the row whose note has the keys (a tap on a thing with no note yet puts them there at once)
    @FocusState private var noteTyping: String?
    /// a calendar file being picked for the open plan
    @State private var importingICS = false
    /// the thing whose sheet is up (PlanItemSheet)
    @State private var editingItem: PlanItemRef?
    /// a blank thing being put away: off the plan's page from the Back tap, out of the plan once its page has gone
    @State private var leavingItem: String?
    /// the left circle's glyph: 0 search, 1 back (a list, a plan, its page or the archive open)
    @State private var backP: CGFloat = 0
    /// the plan thing going to another day this moment (it travels there, rather than going and coming)
    @State private var movingItem: String?
    @Namespace private var planThings
    /// where the open plan is scrolled to: another plan opened starts at its top
    @State private var planPos = ScrollPosition(edge: .top)
    /// the days open hour by hour
    @State private var hourDays: Set<String> = []
    /// what the last calendar file did
    @State private var icsWords: String?
    /// a row being swiped out (its id, how far), and the last thing taken out, for Undo
    @State private var swiping: (id: String, x: CGFloat)?
    /// a plan made shorter with things on its last days: the plan as it was, and how many things went to its Ideas,
    /// said with an Undo for 8 s (critic 18 Dec: they went to Ideas, below the page's fold, with no word)
    /// why Add to Calendar can't act yet, said in it for a moment
    @State private var addWords: String?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// the list whose own sheet is up (name, cover, who can see it, archive, hide, delete)
    @State private var infoFor: String?
    /// how far a list's page is pulled down past its top: its cover grows up into it and springs back with the scroll
    @State private var pagePull: CGFloat = 0
    #if DEBUG
    /// the test driver's `lists pull <pt>`: a pull held, as a finger would (the simulator's dragged touches don't scroll it)
    nonisolated(unsafe) static var testPull: CGFloat?
    #endif
    /// the archive sheet is up (archived and hidden lists)
    @State private var archiveOpen = false
    /// where the shelf stood when a list or the archive was opened from it: it comes back there (it is made again on the
    /// way back, and stood at its top, 25 Dec)
    @State private var shelfPos = ScrollPosition(edge: .top)
    @State private var shelfAt = ShelfAt()
    @MainActor private final class ShelfAt { var y: CGFloat = 0 }
    /// the shelf starts under the trip's line (kept as it was while the shelf goes out)
    @State private var shelfLine = false
    /// the search field's growth out of its circle (0 shut, 1 open), and the wheel rolled out of the row for it
    @State private var searchP: CGFloat = 0
    @State private var wheelAway = false

    var body: some View {
        let L = water.layout
        let w = L.W - 2 * L.sheetInset - 32
        let top = L.safeTop
        // the next trip's line, under the square on the shelves (NextTripLine)
        // (the shelf itself showing: a list's own page or the archive opened over the shelf took it away too, and the line
        // stood on over the page, across its name)
        let onShelf = s.open == nil && infoFor == nil && editingItem == nil && !archiveOpen
        let trip = onShelf && !s.searching ? NextTripLine.current() : nil
        // (the shelf's own: kept while a list is opened, so the shelf goes out left as it stood, its line with it; the
        // tiles jumped up 18 pt as the line went in one frame and only then went)
        let shelfTrip = !s.searching ? NextTripLine.current() : nil
        // (24 pt under the row of circles, as a place page's words start 24 under the head; it was 8, the shelf's tiles
        // and a list's map pressed up against the circles, 25 Nov)
        let gap: CGFloat = 24
        // (pushed by the whole screen's width: moved by their own column's width, edge to edge, a leaving page stopped
        // with its first letters and tiles still in at the right edge for half a second, then went in one frame, and
        // a coming one started already showing there)
        let fromRight = AnyTransition.offset(x: L.W), fromLeft = AnyTransition.offset(x: -L.W)
        ZStack(alignment: .topLeading) {
            // THE GROUND: the living gradient, the app's own (never the map: the Lists tab is not the map)
            LivingField.quiet()
                .frame(width: L.W, height: L.H)
                .allowsHitTesting(false)
            Group {
                // A LIST OPENS AS A PAGE PUSHED IN: the list comes in from the right while the shelf goes out to the
                // left, and back the other way
                ZStack(alignment: .top) {
                    // A LIST'S PAGE STAYS UNDER A PAGE PUSHED OVER IT (a thing of a plan, the list's own page), moved off
                    // to the left, as a stack of pages does: taken down and made again on the way back, it came in late,
                    // off the screen for the first frames of its slide and then nearly in place in one ; kept,
                    // it is also where it was scrolled to (back from a thing made at 14:00 the plan stood at its top)
                    // (the archive the same, under a thing opened from it: shut as the thing opened, it left to the right
                    // through the page coming in from there, and back went to the top of the shelf, 25 Dec)
                    if archiveOpen {
                        let over = s.open != nil || infoFor != nil || editingItem != nil
                        ListArchiveSheet(open: { id in s.parents = []; withAnimation(Motion.quick) { s.open = id } },
                                         back: { archiveOpen = false })
                            .frame(width: w)
                            .offset(x: over ? -L.W : 0)
                            .allowsHitTesting(!over)
                            .accessibilityHidden(over)
                            .transition(over ? .identity : fromRight)
                    }
                    if let id = s.open {
                        let over = editingItem != nil || infoFor != nil
                        listPage(id, w: w)
                            .offset(x: over ? -L.W : 0)
                            .allowsHitTesting(!over)
                            .accessibilityHidden(over)
                            // (made with its own page over it, + on the shelf: straight to its place on the left, never
                            // across the shelf)
                            // (each list a page of its own: one opened inside another changed in place, its name and rows
                            // for the other's, 25 Dec; now it pushes in as every page, and back to where it was)
                            .id(id)
                            .transition(over ? .identity : .asymmetric(
                                insertion: .modifier(active: ListSlide(on: true, leaving: false, w: L.W), identity: ListSlide(on: false, leaving: false, w: L.W)),
                                removal: .modifier(active: ListSlide(on: true, leaving: true, w: L.W), identity: ListSlide(on: false, leaving: true, w: L.W))))
                    }
                    // A LIST'S OWN PAGE AND THE ARCHIVE PUSHED IN THE SAME WAY (25 Nov: never Apple's pop-up sheet with
                    // its grabber line): over the list or the shelf, from the right, the back circle taking it away
                    // (a thing of a plan, its page, 25 Nov: it was Apple's pop-up sheet)
                    if let r = editingItem {
                        PlanItemSheet(planID: r.plan, day: r.day, itemID: r.item) { closeItem() }
                            .frame(width: w)
                            .transition(fromRight)
                    } else if let id = infoFor {
                        ListInfoSheet(id: id, close: { ListsPush.back { infoFor = nil } }, rowW: w)
                            .frame(width: w)
                            .transition(fromRight)
                    } else if s.open == nil, !archiveOpen {
                        rows(w)
                            // (with a trip the shelf starts under its line, and scrolls up under it: the line floats)
                            .contentMargins(.top, shelfLine || sortable ? 48 : 0, for: .scrollContent)
                            .transition(fromLeft)
                    }
                }
                // EVERY PAGE SCROLLS UP UNDER THE HEAD TO THE TOP OF THE SCREEN (26 Nov: cut off at a line under the
                // circles, with no blur; floating buttons, words scrolling away under them with the soft edge): the room above where it starts is the scroll's own top edge, so it rests
                // where it did and Apple's soft edge shows over the status bar and the circles once scrolled
                // (a bar the head's height that is there and not seen, as on a place page: as padding the soft edge faded
                // out over the room and was gone by the circles, so words scrolled up stood sharp under the back circle,
                // cut by it)
                .safeAreaBar(edge: .top, spacing: 0) {
                    Rectangle().fill(Palette.white.opacity(0.002)).frame(height: top + 44 + gap).frame(maxWidth: .infinity)
                        .padding(.horizontal, -40).allowsHitTesting(false)
                }
                // AND DOWN UNDER THE TABS (26 Nov: the tabs are glass): it rests above the
                // capsule as before, and scrolls on under its glass to the screen's foot
                .safeAreaPadding(.bottom, L.H - (L.capsule.minY - 8))
                // (the scroll as wide as the screen, its margins inside it: Apple's soft edge then runs side to side
                // over the black bars, never a frosted box with hard sides the page's width)
                .safeAreaPadding(.horizontal, L.sheetInset + 16)
                .frame(width: L.W, height: L.H, alignment: .top)
                // (the shelf's room for the trip's line, taken from the line only while the shelf is showing: the line's
                // book made and opened, the line went, and the leaving shelf jumped up 48 pt as it went)
                .onChange(of: shelfTrip?.1.id, initial: true) { _, v in if s.open == nil { shelfLine = v != nil } }
                .onChange(of: onShelf) { _, on in if !on { shelfPos = ScrollPosition(y: shelfAt.y) } }
                // (another kind turned to while a list was open: its shelf from the top)
                .onChange(of: s.kind) { _, _ in if !onShelf { shelfAt.y = 0; shelfPos = ScrollPosition(edge: .top) } }
                .onChange(of: s.open == nil) { _, shelf in
                    if shelf { shelfLine = shelfTrip != nil }
                    // (the last thing away put back or deleted from its own page: no empty archive left under it)
                    if shelf, archiveOpen, store.book.away.isEmpty { withAnimation(Motion.quick) { archiveOpen = false } }
                }
            }
            // THE PAGE GOES OUT JUST ABOVE THE TABS (3 Dec): with the tabs on the water itself, one glass with the
            // page, words scrolled on under the circle, square and triangle sat on their line with nothing between;
            // the page now ends in the same 16 pt soft edge the Map's sheets end in, above the tabs
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    Rectangle().frame(height: max(0, L.capsule.minY - 24))
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                    Spacer(minLength: 0)
                }
                .frame(width: L.W, height: L.H, alignment: .top)
            }
            // (its circles where every tab's head has them, 16 pt in from the screen: in the shelf's own 24 pt they
            // stood 8 pt in from where they are on the Map and Profile, and jumped as the tabs changed, 25 Nov)
            topRow(w + 16)
                .padding(.horizontal, -8)
                .frame(width: w)
                .offset(x: L.sheetInset + 16, y: top)
            // THE NEXT TRIP'S LINE, OVER THE PAGE, out of the square (NextTripLine)
            // (kept while a list is open, off the left edge with the shelf: taken away, its glass went in one frame
            // while the shelf was still there; gone at once for search, as before)
            if let (t, p) = shelfTrip {
                NextTripLine(trip: t, plan: p)
                    // (clear of the filter at the row's right, the same room kept on its left so it stays in the middle)
                    .frame(maxWidth: sortable ? w - 2 * 52 : w)
                    .frame(width: w, height: 40)
                    .offset(x: L.sheetInset + 16 - (onShelf ? 0 : L.W), y: top + 44 + gap)
                    .allowsHitTesting(trip != nil)
                    .accessibilityHidden(trip == nil)
            }
            // THE FILTER, IN ITS OWN PLACE, WITHOUT A CIRCLE: the bare glyph at the shelf's
            // top right, on the trip line's row, under the plus; a tap, Apple's menu of the shelf's orders. Only where
            // there are two things to order; gone at once for search, and out with the shelf when a list opens
            if sortable && !s.searching {
                shelfOrder
                    .frame(width: w + 16, height: 40, alignment: .trailing)
                    .padding(.horizontal, -8)
                    .frame(width: w)
                    .offset(x: L.sheetInset + 16 - (onShelf ? 0 : L.W), y: top + 44 + gap)
                    .allowsHitTesting(onShelf)
                    .accessibilityHidden(!onShelf)
            }
        }
        .frame(width: L.W, height: L.H, alignment: .topLeading)
    }

    /// two or more things on the shelf the wheel is on (the wishlist always first; the passport always first among books)
    private var sortable: Bool {
        let b = store.book
        switch s.kind {
        case 0: return b.lists.filter { !$0.wish && !$0.arch && !$0.hid }.count >= 2
        case 1: return b.shownPlans.count >= 2
        case 2: return b.shownTiers.count >= 2
        default: return b.shownBooks.count >= 2
        }
    }
    static let orderWords: [ThingOrder: String] = [.old: "Oldest first", .new: "Newest first", .az: "A to Z", .own: "Your order"]
    /// the filter's glyph and its menu: the orders the shelf can take, the one it is in marked as Apple's menus mark it
    private var shelfOrder: some View {
        Menu {
            Picker("Order", selection: Binding(get: { store.book.order }, set: { o in
                guard o != store.book.order else { return }
                Feel.tap()
                // (forward: the old order out to the left, the new in from the right)
                s.kindForward = true
                withAnimation(Motion.quick) { ListsStore.shared.change { $0.order = o } }
            })) {
                ForEach(store.book.orders, id: \.self) { o in Text(Self.orderWords[o] ?? "").tag(o) }
            }
        } label: {
            Icon5(key: "filter", ink: Palette.ink, size: 22)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Order")
        .accessibilityValue(Self.orderWords[store.book.order] ?? "")
    }

    /// the hold menu's Delete: its own menu asking once
    private func deleteMenu(_ id: String) -> some View {
        let n: String = name(of: id)
        return Menu {
            Section("This can\u{2019}t be undone.") {
                Button("Delete \u{201C}" + n + "\u{201D}", role: .destructive) { Passport.afterMenu { delete(id) } }
            }
        } label: { Text("Delete") }
    }

    /// DELETED (asked once in its hold menu): the thing and its own files go
    private func delete(_ id: String) {
        Feel.lift()
        let files = store.book.books.first { $0.id == id }?.files ?? []
        withAnimation(Self.shelfGo) { ListsStore.shared.change { $0.delete(id) } }
        if let u = ListCoverPhotos.url(id) { try? FileManager.default.removeItem(at: u) }
        for f in files { if let u = BookPhotos.url(f) { try? FileManager.default.removeItem(at: u) } }
        if s.open == id { s.open = nil }
    }

    /// the name of what is being deleted
    private func name(of id: String) -> String {
        store.book.away.first { $0.id == id }?.name
            ?? store.book.lists.first { $0.id == id }.map { $0.name.isEmpty ? "New list" : $0.name }
            ?? store.book.plans.first { $0.id == id }.map { $0.name.isEmpty ? "New plan" : $0.name }
            ?? store.book.tiers.first { $0.id == id }.map { $0.name.isEmpty ? "New tier list" : $0.name }
            ?? store.book.books.first { $0.id == id }.map { $0.name.isEmpty ? "New book" : $0.name } ?? ""
    }

    /// a thing's note in the open list, typed in place under it
    private func itemNote(_ t: ListsThing, ink: Color = Palette.ink) -> some View {
        LimitedField(text: t.note, max: 500, set: { n in
            ListsStore.shared.change { b in
                guard let li = b.lists.firstIndex(where: { $0.id == s.open }),
                      let ii = b.lists[li].items.firstIndex(where: { $0.id == t.id }) else { return }
                b.lists[li].items[ii].note = n
            }
        }) { words in
        TextField("", text: words, prompt: Text("Note").foregroundStyle(ink.opacity(0.5)), axis: .vertical)
            .accessibilityLabel("Note")
            // (the name's second line: the same left edge, the smaller size, 50%; never a box or an indent of its own)
            .font(.subheadline).foregroundStyle(ink.opacity(0.5))
            // (whole, as every note: five lines scrolled inside themselves, its first words gone under its place's country,
            // 24 Dec; the page follows the line as it grows)
            .lineLimit(1...)
            .onChange(of: words.wrappedValue) { if noteTyping == t.id { DispatchQueue.main.async { KeysLift.line() } } }
            .submitLabel(.done)
            .focused($noteTyping, equals: t.id)
            .keysLiftField("note|" + t.id, typing: noteTyping == t.id)
        }
    }
    /// A LIST INSIDE A LIST: its own cover, small, rounded as its tile
    private func innerThumb(_ r: String, side: CGFloat = 44, corner: CGFloat = 10) -> some View {
        let inner = store.book.lists.first { $0.id == r }
        return Color.clear.frame(width: side, height: side)
            .overlay { if let inner { listCoverOrGlass(inner) } }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    /// HOW A ROW'S PICTURE SITS (26 Nov: flag tiles read cheap): 1, a 44 pt rounded square; 2, a square
    /// the row's full 56 pt height, square corners, against the screen's left edge, so the pictures of a list run down
    /// its side as one strip (photos square unless inside rounded cards). The driver's `listpics` flips it.
    nonisolated(unsafe) static var picStyle = 1
    /// A COUNTRY'S PICTURE IN A LIST: its best known sight's photo (France the Eiffel Tower, Japan Mount Fuji), as the
    /// country's page opens on it; its flag only where it has none
    static func countrySight(_ cc: String) -> String? {
        // (kept once found: every row of a country asked again, each time the list drew, through all its sights)
        if let known = sightKept[cc] { return known }
        guard ThingStore.shared.things(cc) != nil else { return nil }
        let found = findSight(cc)
        sightKept[cc] = .some(found)
        return found
    }
    @MainActor private static var sightKept: [String: String?] = [:]
    private static func findSight(_ cc: String) -> String? {
        let skip = "border|between|universit|college|school|stadium|arena|airport|station|territory|concentration|camp\\b|memorial|genocide|cemetery|prison"
        return (ThingStore.shared.things(cc) ?? []).enumerated().filter { _, o in
            o.fame >= 3 && (2...6).contains(o.kind) && o.kind != 4 && !o.photo.isEmpty && PlacePageState.photo(o.photo) != nil
                && !PlacePageState.isStudy(o.name) && !PlacePageState.isVenue(o.name, o.line)
                && (o.name + " " + o.line).range(of: skip, options: [.regularExpression, .caseInsensitive]) == nil
        }.min { a, b in a.element.fame != b.element.fame ? a.element.fame > b.element.fame : a.offset < b.offset }?.element.id
    }

    /// a row's picture, in the style above: a list inside its cover, a place its photo (a country its best known
    /// sight's), else its flag (a country or one of our towns); a thing with no place its first letter on clear glass
    @ViewBuilder private func rowPicture(_ t: ListsThing, been: Bool) -> some View {
        let side: CGFloat = Self.picStyle == 2 ? 56 : 44
        let corner: CGFloat = Self.picStyle == 2 ? 0 : 10
        let (own, wd0) = Self.rowPhoto(t)
        let cc = (t.cc ?? "").lowercased()
        // (a country takes its best known sight, its flag only where none has a photo; a thing that only has a country,
        // Ramen in Japan, Pasta in Italy, is no sight and no flag: it showed Mount Fuji and the Colosseum, 26 Nov, and
        // flags before that; its letter, in the same rounded square)
        let isCountry = !cc.isEmpty && (map.world.flatMap { w in
            (w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()]).map { w.places[$0].n.townFolded == t.name.townFolded }
        } ?? false)
        let wd = wd0 ?? (isCountry ? Self.countrySight(cc) : nil)
        // (its country's sights and the towns still being read: no letter yet, a photo or a flag may be coming; Bondi
        // Beach was "B", then a flag, then its photo within a second, 25 Dec)
        let _ = ThingStore.shared.version
        let coming = !cc.isEmpty && (ThingStore.shared.waiting(cc) || !(TownIndex.shared.ready || TownIndex.shared.failed)
                                     || !(ThingIndex.shared.ready || ThingIndex.shared.failed))
        if let r = t.ref {
            innerThumb(r, side: side, corner: corner)
        } else if !cc.isEmpty, (wd != nil || !own.isEmpty), SetPlaceThumb.file(own: own, thing: wd ?? "") != nil {
            SetPlaceThumb(own: own, thing: wd ?? "", cc: cc, side: side, corner: corner)
        } else {
            Group {
                // (a town of ours with no photo, Coogee, Palm Beach: its country's flag, as it showed when it was picked;
                // it stood as its first letter, like a dish)
                if isCountry || ListTicks.town(t.name, cc) != nil, let f = Flags.square(cc) {
                    f.resizable().interpolation(.high).scaledToFill()
                } else {
                    // (a link: its site's first letter, never the "h" of https)
                    Text(coming ? "" : String((t.link.isEmpty ? t.name : Self.linkName(t.link)).trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                        .font(.body.weight(.semibold)).foregroundStyle((been ? Palette.white : Palette.ink).opacity(0.5))
                        .frame(width: side, height: side)
                        .glassEffect(Glass.see, in: .rect(cornerRadius: corner))
                        // (a picture, not words: VoiceOver read the row "T, Tamarama", 18 Dec)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .onAppear { if !cc.isEmpty { ThingStore.shared.load(cc); ThingIndex.shared.load(); TownIndex.shared.load() } }
        }
    }
    /// its name, and "List" with how many things are in it
    private func innerLabel(_ r: String, name: String) -> some View {
        let names = store.book.lists.first { $0.id == r }.map { things($0).map(\.name) } ?? []
        return VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
            Text(names.isEmpty ? "List" : "List · " + Self.whatsIn(names)).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                .lineLimit(1)
        }
    }
    /// a plan's thing put away: back to the plan, and a thing left with no words taken out
    private func closeItem() {
        guard let r = editingItem else { return }
        // (a thing left with no words taken out once its page has gone: taken out at once, the page going out had nothing
        // left to show and went blank in one frame)
        let it = store.book.plans.first { $0.id == r.plan }?.days.flatMap(\.items).first { $0.id == r.item }
        // (only the thing closed, and only as a tap on an hour made it: nothing in it but its start. Every blank thing
        // in the plan went each time any thing was closed, a nameless 14:00 to 16:00 kept on purpose with them, critic
        // 18 Dec; an end time is something put in)
        let empty = it.map { $0.blank && $0.until == nil } ?? false
        if empty { leavingItem = r.item }
        ListsPush.back({ editingItem = nil }) {
            leavingItem = nil
            guard empty else { return }
            withAnimation(Motion.quick) {
                // (only a thing with nothing in it at all: one with no title but a place, a note, a link or a time kept
                // them and was taken out with them, critic 17 Dec, data loss 2)
                changePlan(r.plan) { pl in for k in pl.days.indices { pl.days[k].items.removeAll { $0.id == r.item && $0.blank && $0.until == nil } } }
            }
        }
    }

    // MARK: the top row

    private func topRow(_ w: CGFloat) -> some View {
        // ONE CIRCLE IN EACH CORNER THAT STAYS: the circle stays where it is and its mark changes; the wheel in the
        // middle shrinks away while a list is open and grows back
        let open = s.open
        // (a list open: nothing in the right corner, 25 Nov; it was View on map, the Map tab's circle in a glass circle;
        // the list's own cover at its top is now what you tap to see it on the map)
        // (a list's own page or the archive pushed in: back, as for a list)
        let inner = infoFor != nil || archiveOpen || editingItem != nil
        let rightKey: String? = open == nil && !inner ? "plus" : nil
        let shut = open != nil || inner
        // SEARCH AS ON THE MAP (3 Dec: here it was bare words between the circles, no field, and its own circle was
        // the only way out while the plus stayed a plus): its circle grows to the right into one capsule of the same
        // clear glass, up to the plus, the glyph staying where it is and the words uncovered as it grows; the plus is
        // the cross meanwhile, and closes it. The wheel rolls out of the row first and comes back once the field has
        // drawn back, so the two never overlap (as the map's dot goes into the island)
        let fieldW = w - 44 - 8
        // THE SQUARE GOES UP INTO THE ISLAND AND COMES BACK OUT OF IT, as the map's dot does (11 Dec: it rolled up out
        // of its own row and was cut at the row's top, 11 pt under the island, so for three frames of a list opening it
        // stood as a flat black dash in the gap, then went): black into black, then gone; a notch takes it the same way,
        // and a phone with neither sees it leave by the screen's top
        let L = water.layout
        let cut = L.island != .zero ? L.island : L.notch
        let rise = cut != .zero ? L.headY - cut.midY : L.headY + 30
        return ZStack(alignment: .leading) {
            ZStack {
                if !shut && !wheelAway {
                    ListsWheel(s: s)
                        .transition(.offset(y: -rise))
                }
            }
            .frame(width: w, height: 44)
            // cut only at the screen's top: held, the wheel's kinds ride its rim below the row and its kind's name
            // stands under it (3 Dec: a clip to the row cut the rim's shapes in half and hid the name)
            .mask(alignment: .top) { Rectangle().frame(width: w, height: 400 + L.headY).offset(y: -L.headY) }
            HStack(spacing: 0) {
                // ONE CIRCLE IN THE LEFT CORNER for search and for back (a list open: its way back where search was, in the
                // same glass, 19 Nov)
                Animated(p: searchP) { p in
                    ZStack(alignment: .leading) {
                        if p > 0.001 || (s.searching && !shut) {
                            // (the shelf it searches named: a search here looks through this kind only)
                            TextField("", text: $s.query, prompt: Text("Search \(ListsState.words[min(3, max(0, s.kind))])").foregroundStyle(Palette.ink.opacity(0.5)))
                                .accessibilityLabel("Search \(ListsState.words[min(3, max(0, s.kind))])")
                                .font(.body).foregroundStyle(Palette.ink)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .focused($typing)
                                .submitLabel(.done)
                                .padding(.leading, 44)
                                .padding(.trailing, 14)
                                .frame(width: fieldW, height: 44, alignment: .leading)
                                .allowsHitTesting(s.searching)
                        }
                        Button {
                            Feel.tap()
                            if editingItem != nil { closeItem() }
                            else if infoFor != nil { ListsPush.back { infoFor = nil } }
                            else if open != nil {
                                withAnimation(Motion.quick) {
                                    s.close()
                                    // (nothing left in the archive it was opened from: the shelf)
                                    if s.open == nil, store.book.away.isEmpty { archiveOpen = false }
                                }
                            }
                            else if archiveOpen { withAnimation(Motion.quick) { archiveOpen = false } }
                            else if !s.searching { s.searching = true }
                            // (open, the glyph is the field's own: it puts the keyboard back)
                            else { typing = true }
                        } label: {
                            // (search rolls down out of the circle as back comes in from the top, as the map's head
                            // swaps its glyphs: it changed in one frame as a list or the archive opened, film back 19 Dec)
                            Animated(p: backP) { q in IconRoll(from: "search", to: "back", p: q, ink: Palette.ink) }
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(width: 44 + (fieldW - 44) * p, height: 44, alignment: .leading)
                    .clipShape(Capsule())
                    .glassEffect(PageGlass.head.interactive(), in: .capsule)
                }
                .accessibilityLabel(shut ? "Back" : "Search")
                Spacer(minLength: 0)
                // the plus makes one of the kind the wheel is on (books' making comes with their page); with search open
                // it is the cross, as the map's three dots are
                if let key = rightKey {
                    // (the plus turns a quarter into the cross as the field grows, and back, as the map's plus turns
                    // into its cross: it changed in one frame)
                    circle(key, turn: searchP) {
                        Feel.tap()
                        if s.searching { s.searching = false; s.query = ""; return }
                        withAnimation(Motion.quick) { [s.newList, s.newPlan, s.newTier, s.newBook][min(s.kind, 3)]() }
                        // A NEW LIST STARTS ON ITS OWN PAGE OF INFORMATION (you can always just continue): its sheet,
                        // name first, over the empty list
                        if s.kind == 0, let id = s.open { s.naming = false; withAnimation(Motion.quick) { infoFor = id } }
                    }
                    .accessibilityLabel(s.searching ? "Close search" : ["New list", "New plan", "New tier list", "New book"][s.kind])
                    // (a list opened: the plus goes off its own side of the screen whole, glass and all, and comes back in
                    // from there; never blurred away in place, 26 Nov)
                    .transition(.offset(x: 16 + 44 + 40))
                }
            }
        }
        .frame(width: w, height: 44)
        .onAppear { backP = shut ? 1 : 0 }
        .onChange(of: shut) { _, on in withAnimation(Motion.quick) { backP = on ? 1 : 0 } }
        .onChange(of: s.searching && !shut) { _, on in
            if on {
                withAnimation(Motion.tight) { wheelAway = true }
                withAnimation(Motion.chrome.delay(0.06)) { searchP = 1 }
                DispatchQueue.main.async { typing = true }
            } else {
                typing = false
                withAnimation(Motion.chrome) { searchP = 0 } completion: {
                    guard !(s.searching && s.open == nil) else { return }
                    withAnimation(Motion.quick) { wheelAway = false }
                }
            }
        }
        // (the wishlist's things and the towns named by the indexes, read once)
        .onAppear { ThingIndex.shared.load(); TownIndex.shared.load() }
    }

    private func circle(_ key: String, dim: Bool = false, turn: CGFloat = 0, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Icon5(key: key, ink: dim ? Palette.ink.opacity(0.5) : Palette.ink, size: 22)
                .rotationEffect(.degrees(45 * turn))
                .frame(width: 44, height: 44)
                .glassEffect(PageGlass.head.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
    }

    // MARK: your lists

    /// the map's wishlist, as things: every place you wished, countries by the map's names
    private var wishThings: [ListsThing] { Self.wished(map.world) }
    static func wished(_ w: World?) -> [ListsThing] {
        // (read so the rows are named again once the indexes have come)
        _ = ThingIndex.shared.ready; _ = TownIndex.shared.ready
        return MarkStore.shared.marks.filter(\.value.wished).keys.sorted { $0.description < $1.description }.map { k in
            switch k.kind {
            case .country:
                let n = w.flatMap { w in w.placeIndex[k.id].map { w.places[$0].n } } ?? k.id.uppercased()
                return ListsThing(id: k.description, name: n, cc: k.id, note: "")
            case .thing:
                // (a thing, else a collection's stop that is not among the things: a sea, a range, a circuit)
                let h = ThingIndex.shared.hit(k.id)
                let t = ThingStore.shared.thing(k.id)
                let c = CollectionStore.shared.item(k)
                return ListsThing(id: k.description, name: t?.thing.name ?? h?.name ?? c?.name ?? k.id,
                                  cc: t?.cc ?? h?.file ?? c.map { $0.cc.isEmpty ? nil : $0.cc } ?? nil, note: "")
            case .town:
                let h = TownIndex.shared.hit(k.id)
                return ListsThing(id: k.description, name: h?.name ?? k.id, cc: String(k.id.prefix { $0 != "/" }), note: "")
            default:
                return ListsThing(id: k.description, name: k.id, cc: nil, note: "")
            }
        }
        .sorted { $0.name < $1.name }
    }
    /// A ROW'S PHOTO: its own (a set's place, Petra) and its sight's id (a known sight, by its key or its name in its
    /// country); the row and the shelf's photos made ahead read it here, so they never differ
    static func rowPhoto(_ t: ListsThing) -> (own: String, wd: String?) {
        let key = PlaceKey(t.id).flatMap { $0.kind == .thing ? $0 : nil }
        // (a set's place added by its name, Petra: its own photo, 20 Nov)
        let set = key == nil ? t.cc.flatMap { ListSuggestions.setPlace(t.name, $0) } : nil
        let own = key.flatMap { CollectionStore.shared.item($0)?.photo } ?? set?.item.photo ?? ""
        let wd = key.map { $0.id.hasPrefix("wd:") ? String($0.id.dropFirst(3)) : $0.id }
            ?? t.cc.flatMap { ListSuggestions.sight(t.name, $0) } ?? set?.item.id
        return (own, wd)
    }

    private func things(_ l: MyList) -> [ListsThing] {
        l.items.filter { $0.k != .section }.compactMap { it in
            if it.k == .mine, it.t == .list, let r = it.ref {
                // (a list inside: its own name, as it is now; gone if that list was deleted)
                guard let inner = store.book.lists.first(where: { $0.id == r }) else { return nil }
                return ListsThing(id: it.id, name: inner.name.isEmpty ? "New list" : inner.name, cc: nil, note: it.note, ref: r)
            }
            return ListsThing(id: it.id, name: it.n, cc: it.cc, note: it.note, link: it.link)
        }
    }

    /// A LINK AS IT READS IN A ROW: its site and page, no "https://" or "www." ("tiktok.com/@someone/video/…")
    static func linkName(_ s: String) -> String {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), let h = u.host() else { return s }
        let host = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
        let path = u.path() == "/" ? "" : u.path()
        return path.isEmpty ? host : host + (path.count > 28 ? String(path.prefix(28)) + "…" : path)
    }
    /// a link opened in the phone's browser (or the app it belongs to)
    static func openLink(_ s: String) {
        var t = s.trimmingCharacters(in: .whitespaces)
        if !t.lowercased().hasPrefix("http") { t = "https://" + t }
        // (said, as every refusal: a link that is no address was a buzz alone, 19 Dec)
        guard let u = URL(string: t) else { Water.refuse("Can’t open this link"); return }
        Feel.tap()
        UIApplication.shared.open(u)
    }

    @ViewBuilder private func rows(_ w: CGFloat) -> some View {
        let q = s.query.trimmingCharacters(in: .whitespaces).lowercased()
        ScrollView {
            // THE SHELF SLIDES WITH THE WHEEL: the kind turned to comes in from the side the wheel turned toward, the
            // one left goes out the other side (in a box that stays, so the change is inside it: the scroll view's
            // own content took no transition)
            ZStack(alignment: .topLeading) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    shelf(q)
                }
                .frame(width: w, alignment: .leading)
                // (the last row rests clear of the soft edge over the tabs: scrolled to the end, its names stood in that
                // edge's blur, half there)
                .padding(.bottom, 24)
                // (and a new order is a new shelf, slid in as a turn of the wheel brings one: its tiles moved each to
                // their new place, across each other, one over another mid-way, 18 Dec)
                .id("\(s.kind)|\(store.book.order.rawValue)")
                // (the side read while it moves: a shelf leaving kept the side of the turn that brought it, and went out
                // the same way the next one came in)
                .transition(.asymmetric(insertion: .modifier(active: ShelfSlide(on: true, leaving: false, w: w + 24),
                                                             identity: ShelfSlide(on: false, leaving: false, w: w + 24)),
                                        removal: .modifier(active: ShelfSlide(on: true, leaving: true, w: w + 24),
                                                           identity: ShelfSlide(on: false, leaving: true, w: w + 24))))
            }
            .frame(width: w, alignment: .topLeading)
        }
        .scrollPosition($shelfPos)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            if s.open == nil, !archiveOpen, infoFor == nil { shelfAt.y = max(0, y) }
        }
        .scrollBlur()
        .scrollIndicators(.hidden)
        // THE OTHER KINDS' COVERS MADE AHEAD: the plans' map covers at the tiles' own size, so they are there when
        // the wheel turns to them (once the towns' and sights' indexes are in: a cover's key and its dots wait for
        // them, and a plan with no places yet finds its town by them)
        .task(id: "\(Int(w))|\(TownIndex.shared.ready && ThingIndex.shared.ready)|\(ThingStore.shared.version)") {
            TownIndex.shared.load(); ThingIndex.shared.load()
            // THE ROWS' PHOTOS MADE AHEAD too (a row shows its flag until its photo is in memory, then the photo: Seoul
            // was Korea's flag for a frame on opening its list, 26 Nov): each list's countries' sights read, and each
            // row's photo fetched (from the phone's own copy when it has one) into the pages' photo memory
            let all = [wishThings] + store.book.lists.filter({ !$0.arch && !$0.hid }).map({ things($0) })
            for th in all { for cc in Set(th.compactMap { $0.cc?.lowercased() }) where !cc.isEmpty { ThingStore.shared.load(cc) } }
            guard TownIndex.shared.ready && ThingIndex.shared.ready else { return }
            for th in all {
                for t in th where t.ref == nil && t.cc != nil {
                    let (own, wd) = Self.rowPhoto(t)
                    if let file = SetPlaceThumb.file(own: own, thing: wd ?? ""), let url = SetPlaceThumb.commons(file) {
                        await PagePhoto.prefetch(url, focus: false)
                    }
                }
            }
            let side = (w - 12) / 2
            for p in store.book.plans where !p.arch && !p.hid && !p.ai {
                let (ccs, spots) = Self.planCover(p)
                guard !ccs.isEmpty else { continue }
                _ = await ListMapCovers.image(ccs, spots: spots, world: map.world, size: CGSize(width: side, height: side), scale: scale)
                _ = await ListMapCovers.image(ccs, spots: spots, world: map.world, size: CGSize(width: w, height: 180), scale: scale)
            }
            let pages = [("Wishlist", wishThings)] + store.book.lists.filter { !$0.arch && !$0.hid && !$0.wish }.map { ($0.name, things($0)) }
            for (title, th) in pages {
                let (ccs, spots) = Self.pageCover(title: title, things: th)
                // (a list of no places too: its world, the slowest cover to draw, came six seconds after its page;
                // every such list shares the one)
                _ = await ListMapCovers.image(ccs, spots: spots, world: map.world, size: CGSize(width: w, height: 180), scale: scale)
            }
        }
    }

    /// THE SHELF OF THE KIND THE WHEEL IS ON, each kind as what it is (never one card for all): Lists, the wishlist
    /// first and then the lists as tiles two across; Plans with their days; Tier lists with their tiers; Books. A kind
    /// with nothing in it says so, quietly, in the middle.
    @ViewBuilder private func shelf(_ typed: String) -> some View {
        // DID YOU MEAN: with no results, as the map's search does it, the nearest one shown as itself, its line under
        // the name saying "Did you mean?", never a sentence
        let guessed = guess(typed)
        let q = guessed ?? typed
        let note: String? = guessed == nil ? nil : "Did you mean?"
        let match = { (n: String) in q.isEmpty || n.lowercased().contains(q) }
        switch s.kind {
        case 0:
            let lists = store.book.lists.filter { l in
                !l.arch && !l.hid && (match(l.name) || (!q.isEmpty && (l.wish ? wishThings.map(\.name) : things(l).map(\.name)).contains { match($0) }))
            }
            if !q.isEmpty, lists.isEmpty { noResults }
            // ONE TILE FOR EVERY LIST, the wishlist first among them: two across, each its square map cover, its name
            // and how many under it, never on it
            // (in the shelf's order, the filter's: it was kept and never used, 18 Dec; A to Z by the name the tile shows,
            // an unnamed list's "New list": by its empty name it came first)
            let ordered = lists.filter(\.wish) + store.book.inOrder(lists.filter { !$0.wish }, name: { $0.name.isEmpty ? "New list" : $0.name })
            if !ordered.isEmpty {
                // (a tile archived, hidden or deleted goes in one frame as the others slide over, as a colour swatch: it
                // faded where it stood while the next tile slid in under it, filmed 18 Dec)
                LazyVGrid(columns: shelfColumns, alignment: .leading, spacing: 20) {
                    ForEach(ordered) { l in (l.wish ? AnyView(wishTile(l, note: note)) : AnyView(listTile(l, note: note))).transition(Self.tileGoes) }
                }
                .padding(.top, 4)
            }
            // THE ARCHIVE (25 Nov): archived or hidden lists left the shelf and could never be seen again; one quiet line
            // at the shelf's foot when there are any (every kind's, 26 Nov)
            archiveLine(q)
        // PLANS AND TIER LISTS AS TILES, the same shape as Lists': a plan's cover the map of where it goes, or its
        // days as a little calendar while it has no places; a tier list's its tiers in full colour
        case 1:
            let plans = store.book.inOrder(store.book.plans.filter { !$0.arch && !$0.hid && !$0.ai && match($0.name) }, name: { $0.name.isEmpty ? "New plan" : $0.name })
            if plans.isEmpty { if q.isEmpty { none("No plans yet", "Plan a trip day by day.\nTap + to start one.") } else { noResults } }
            if !plans.isEmpty {
                LazyVGrid(columns: shelfColumns, alignment: .leading, spacing: 20) {
                    ForEach(plans) { p in
                        let (ccs2, spots2) = Self.planCover(p)
                        tile(p.id, name: p.name.isEmpty ? "New plan" : p.name, dim: p.name.isEmpty, count: p.count, ccs: ccs2,
                             cover: ccs2.isEmpty ? AnyView(PlanCalendarCover(plan: p)) : nil, words: note ?? Self.shortWhen(p), spots: spots2)
                            .transition(Self.tileGoes)
                    }
                }
                .padding(.top, 4)
            }
            archiveLine(q)
        case 2:
            let tiers = store.book.inOrder(store.book.tiers.filter { !$0.arch && !$0.hid && match($0.name) }, name: { $0.name.isEmpty ? "New tier list" : $0.name })
            if tiers.isEmpty { if q.isEmpty { none("No tier lists yet", "Rank places from best to worst.\nTap + to start one.") } else { noResults } }
            if !tiers.isEmpty {
                LazyVGrid(columns: shelfColumns, alignment: .leading, spacing: 20) {
                    ForEach(tiers) { t in
                        tile(t.id, name: t.name.isEmpty ? "New tier list" : t.name, dim: t.name.isEmpty, count: t.count, ccs: [],
                             cover: AnyView(TierBandsCover(tiers: t)),
                             words: note ?? (t.count == 0 ? "" : "\(t.count) ranked"))
                            .transition(Self.tileGoes)
                    }
                }
                .padding(.top, 4)
            }
            archiveLine(q)
        default:
            // BOOKS AS TILES, as every kind: its cover (its first photo), its name, how many pages
            let books = store.book.inOrder(store.book.books.filter { !$0.arch && !$0.hid && match($0.name) }, name: { $0.name.isEmpty ? "New book" : $0.name })
            // YOUR PASSPORT, FIRST AMONG BOOKS: its
            // first page as its cover; tapped, the map with the passport open on it
            let passportShown = q.isEmpty || match("Passport")
            if books.isEmpty && !passportShown { noResults }
            if !books.isEmpty || passportShown {
                LazyVGrid(columns: shelfColumns, alignment: .leading, spacing: 20) {
                    if passportShown {
                        tile("passport", name: "Passport", dim: false, count: map.stamped.count, ccs: [],
                             cover: AnyView(PassportCover()),
                             words: note ?? "\(map.stamped.count) " + (map.stamped.count == 1 ? "stamp" : "stamps"),
                             tap: {
                                 // (on Countries, where the passport is at home)
                                 if let h = AIContext.head, h.mode != .countries { h.mode = .countries }
                                 NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: 0)
                                 Task { try? await Task.sleep(for: .milliseconds(450)); BookState.shared.open() }
                             })
                            .transition(Self.tileGoes)
                    }
                    ForEach(books) { b in
                        tile(b.id, name: b.name.isEmpty ? "New book" : b.name, dim: b.name.isEmpty, count: b.pages.count, ccs: [],
                             cover: AnyView(BookCover(book: b)),
                             // (empty, nothing under its name, as an empty list's tile: no "nothing yet" words, 26 Sep)
                             words: note ?? (b.pages.isEmpty ? "" : "\(b.pages.count) " + (b.pages.count == 1 ? "page" : "pages")))
                            .transition(Self.tileGoes)
                    }
                }
                .padding(.top, 4)
            }
            archiveLine(q)
        }
    }
    /// the archive's line at a shelf's foot: how many things of every kind are archived or hidden; tapped, the archive
    @ViewBuilder private func archiveLine(_ q: String) -> some View {
        let away = store.book.away.count
        if q.isEmpty, away > 0 {
            Button { Feel.tap(); withAnimation(Motion.quick) { archiveOpen = true } } label: {
                Text("Archived and hidden · \(away)").font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
    }

    /// a search that found nothing says so, as the map's search does
    private var noResults: some View {
        // (no results: said in black)
        // (and where: it looks through the shelf it was opened on only; a bare "No results" for "fr" on Lists left
        // open whether France was searched for at all)
        Text("No results in \(ListsState.words[min(3, max(0, s.kind))])").font(.body).foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 120)
    }
    /// what was typed matches nothing on this shelf: the nearest name on it (the map search's own measure: a third of
    /// the letters off at most, three letters typed at least), lowercased, to search by instead; nil while anything matches
    private func guess(_ typed: String) -> String? {
        guard typed.count >= 3 else { return nil }
        let names: [String]
        switch s.kind {
        case 0: names = store.book.lists.filter { !$0.arch && !$0.hid }.flatMap { l in [l.name] + (l.wish ? wishThings.map(\.name) : things(l).map(\.name)) }
        case 1: names = store.book.plans.filter { !$0.arch && !$0.hid && !$0.ai }.map(\.name)
        case 2: names = store.book.tiers.filter { !$0.arch && !$0.hid }.map(\.name)
        default: names = store.book.books.filter { !$0.arch && !$0.hid }.map(\.name) + ["Passport"]
        }
        let all = names.filter { !$0.isEmpty }
        if all.contains(where: { $0.lowercased().contains(typed) }) { return nil }
        let q = Array(typed.townFolded)
        var best: (String, Int)?
        for n in all {
            let f = Array(n.townFolded)
            let d = min(SearchResults.distance(q, f), SearchResults.distance(q, Array(f.prefix(q.count))))
            if d < (best?.1 ?? Int.max) { best = (n, d) }
        }
        guard let b = best, b.1 > 0, b.1 <= max(1, q.count / 3) else { return nil }
        return b.0.lowercased()
    }
    /// a kind with nothing in it: its words, quiet, in the middle of the shelf (: no words (R01): an empty kind is
    /// simply empty, its "+" is how to start)
    /// AN EMPTY KIND SAYS WHAT IT IS FOR (critic 11 Dec: Tiers was an empty page under one line, no word of what a tier
    /// list is or how one starts): its name, and under it, in the notes' grey, what it holds and the + that makes one,
    /// as Apple's empty pages say
    private func none(_ t: String, _ how: String) -> some View {
        VStack(spacing: 6) {
            Text(t).font(.headline).foregroundStyle(Palette.ink)
            Text(how).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, minHeight: 240)
        .accessibilityElement(children: .combine)
    }

    /// A LIST ON THE SHELF: a tile, its cover (until covers come: the flags of its first four countries, side by side;
    /// none, the glass), its name at the bottom left and how many things at the right
    private func listTile(_ l: MyList, note: String? = nil) -> some View {
        let (ccs, spots) = Self.listCover(l)
        return tile(l.id, name: l.name.isEmpty ? "New list" : l.name, dim: l.name.isEmpty, count: things(l).count,
             ccs: ccs, ticks: ListTicks.count(l.items.filter { $0.k != .section }), cover: listOwnCover(l), words: note,
             spots: spots,
             places: l.items.filter { $0.k != .section }.allSatisfy { $0.k == .place },
             names: things(l).map { $0.link.isEmpty || $0.name != $0.link ? $0.name : Self.linkName($0.link) })
    }
    /// A LIST'S COVER'S PLACES, for its tile and for every small picture of it (its details, the archive, a list inside a
    /// list: those stood a dot at each country's middle, another picture than the shelf's, drawn from nothing while its
    /// place stayed empty, 24 Dec); no places in it yet: the town or country its name says, as a plan's (20 Nov)
    static func listCover(_ l: MyList) -> (ccs: [String], spots: [String]) {
        let spots = l.items.filter { $0.k != .section && !($0.k == .mine && $0.t == .list) }.compactMap { t in t.cc.map { t.n + "|" + $0 } }
        let named = spots.isEmpty ? namedTown(l.name) : nil
        let land = spots.isEmpty && named == nil ? namedCountry(l.name) : nil
        return (named.map { [$0.file.lowercased()] } ?? land.map { [$0] } ?? Array(l.countries.prefix(4)),
                named.map { [$0.name + "|" + $0.file.lowercased()] } ?? spots)
    }
    /// the Wishlist's: the places you wished
    static func wishCover(_ w: World?) -> (ccs: [String], spots: [String]) {
        let t = wished(w)
        return (Array(NSOrderedSet(array: t.compactMap(\.cc)).array.compactMap { $0 as? String }.prefix(4)),
                t.compactMap { t in t.cc.map { t.name + "|" + $0 } })
    }
    /// what a list holds, in words: its first two and how many more ("Ramen, Seoul and 2 more"), as Pins' maps say
    /// their countries
    static func whatsIn(_ names: [String], show: Int = 2) -> String {
        let n = names.filter { !$0.isEmpty }
        guard !n.isEmpty else { return "" }
        let k = max(1, min(show, n.count))
        let first = n.prefix(k)
        if n.count > k { return first.joined(separator: ", ") + " and \(n.count - k) more" }
        return first.count == 2 ? first.joined(separator: " and ") : first.joined(separator: ", ")
    }
    /// a town of 100,000 people or more that a plan's name says, one word or two (: Lisbon), or nil A LIST PAGE'S
    /// COVER'S PLACES: its first four countries and its things where they are; with no places yet, the town or
    /// country its name says, as its tile shows; never while it is being named
    static func pageCover(title: String, things: [ListsThing], naming: Bool = false) -> (ccs: [String], spots: [String]) {
        let ccs0 = Array(NSOrderedSet(array: things.compactMap(\.cc)).array.compactMap { $0 as? String }.prefix(4))
        let named = ccs0.isEmpty && !naming ? namedTown(title) : nil
        let land = ccs0.isEmpty && !naming && named == nil ? namedCountry(title) : nil
        let spots0 = things.compactMap { t in t.cc.map { t.name + "|" + $0 } }
        return (named.map { [$0.file.lowercased()] } ?? land.map { [$0] } ?? ccs0,
                named.map { [$0.name + "|" + $0.file.lowercased()] } ?? spots0)
    }

    /// the shelves' two columns, each tile from the top (3 Dec: a name on two lines, at a larger text size or a long
    /// name, centred its neighbour, so the two covers stood 24 pt apart in height)
    static let shelf = [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)]
    /// (one tile to a row at the accessibility sizes, as Photos and Files give fewer columns: two across, a name broke
    /// in its middle, "Beach-es", AX5 19 Dec)
    private var shelfColumns: [GridItem] {
        typeSize.isAccessibilitySize ? [GridItem(.flexible(), spacing: 12, alignment: .top)] : Self.shelf
    }

    /// A PLAN'S COVER'S PLACES: its countries (the first four) and its things where they are; with no places yet, the
    /// town its name says  or the country; none, its little calendar
    static func planCover(_ p: Plan) -> (ccs: [String], spots: [String]) {
        let ccs = Array(NSOrderedSet(array: (p.days.flatMap(\.items) + p.ideas).compactMap { $0.cc?.lowercased() })
            .array.compactMap { $0 as? String }.prefix(4))
        // (each thing's own place, as a list's:, where they are, not Georgia's middle)
        let spots = (p.days.flatMap(\.items) + p.ideas).compactMap { i -> String? in
            guard let cc = i.cc, !cc.isEmpty else { return nil }
            let n = i.place.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return n.isEmpty ? nil : n + "|" + cc.lowercased()
        }
        let named = ccs.isEmpty ? namedTown(p.name) : nil
        // (or the country it says,: its map)
        let land = ccs.isEmpty && named == nil ? namedCountry(p.name) : nil
        return (named.map { [$0.file.lowercased()] } ?? land.map { [$0] } ?? ccs,
                named.map { [$0.name + "|" + $0.file.lowercased()] } ?? spots)
    }

    static func namedTown(_ name: String) -> TownIndex.Hit? {
        TownIndex.shared.load()
        guard TownIndex.shared.ready else { return nil }
        // (each plan's answer kept: asked again for every plan each time a page loaded its country's sights)
        if let m = townKept[name] { return m }
        let r = findTown(name)
        townKept[name] = .some(r)
        return r
    }
    @MainActor private static var townKept: [String: TownIndex.Hit?] = [:]
    private static func findTown(_ name: String) -> TownIndex.Hit? {
        let w = name.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "-" }).map(String.init)
        let tries = (w.indices.dropLast().map { w[$0] + " " + w[$0 + 1] }) + w.filter { $0.count >= 4 }
        for t in tries {
            // (by any name it goes by, the likeliest first: a trip to "Seville" or "Cologne" found no town, 24 Dec)
            if let h = ListAddRow.towns(t).first, h.people >= 100_000 { return h }
        }
        return nil
    }
    /// a country a plan's name says by the map's name for it (: jp), or nil
    @MainActor static func namedCountry(_ name: String) -> String? {
        guard let w = AIContext.map?.world else { return nil }
        let f = " " + name.townFolded + " "
        return w.places.first { pl in pl.n.count >= 4 && f.contains(" " + pl.n.townFolded + " ") }?.id.lowercased()
    }
    /// THE WISHLIST (LS01): a tile the shelf's full width, first, its cover made from the places you wished
    private func wishTile(_ l: MyList, note: String? = nil) -> some View {
        let (ccs, spots) = Self.wishCover(map.world)
        return tile(l.id, name: l.name, dim: false, count: wishThings.count, ccs: ccs, cover: listOwnCover(l), words: note, spots: spots)
    }
    /// A LIST'S TILE: its cover a square, Apple's own map of where its places are; a list with no places yet, plain
    /// glass. Its name under it, one line, and how many things in 50%, as Apple's albums.
    private func tile(_ id: String, name: String, dim: Bool, count n: Int, ccs: [String], ticks: (been: Int, of: Int)? = nil,
                      cover: AnyView? = nil, words: String? = nil, spots: [String] = [], places: Bool = true,
                      names: [String] = [], tap: (() -> Void)? = nil) -> some View {
        // (a list of places only says how many you've been to, or how many places; a list of other things says what is
        // in it, its first two and how many more, as Pins' maps say their countries)
        let unit = n == 1 ? "place" : "places"
        // (an empty list says nothing under its name: no "nothing yet" words, 26 Sep)
        let sub = words ?? (n == 0 ? "" : ticks.map { $0.of == n ? "\($0.been) of \($0.of) been" : nil }
            .flatMap { $0 } ?? (places || names.isEmpty ? "\(n) \(unit)" : Self.whatsIn(names)))
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 2) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { if let cover { cover } else { ListCover(ccs: ccs, world: map.world, spots: spots) } }
                .clipShape(shape)
                // (clear glass on every tile, a blank one too: frost only where words must be read, 25 Nov)
                .glassEffect(Glass.see, in: shape)
                .padding(.bottom, 6)
            // (a list's name may take two lines, never cut mid-word, 14 Oct)
            // (an unnamed one's "New list" in full ink, as Freeform's "Untitled" and Notes' "New Note" stand on their
            // shelves: in 50% it read as switched off; dim stays for the page's own name field)
            Text(name).font(.body.weight(.semibold))
                .foregroundStyle(Palette.ink).lineLimit(2)
            // (what is in it says as much as fits: two names and how many more, else one, so the count is never cut off
            // at a big type size, "Ramen, Seoul and..." at XXXL, 25 Nov)
            if !sub.isEmpty {
            ViewThatFits(in: .horizontal) {
                Text(sub)
                if !places, !names.isEmpty, words == nil, names.count > 1 { Text(Self.whatsIn(names, show: 1)) }
                // (nothing shorter: two lines rather than cut, a plan's "26 Dec to 3 Jan 2027" read "26 Dec 2026 to 3..."
                // at XXXL, 12 Dec)
                Text(sub).lineLimit(2)
            }
            .font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { Feel.tap(); if let tap { tap(); return }; s.parents = []; withAnimation(Motion.quick) { s.open = id } }
        // EVERY TILE'S HOLD MENU (25 Nov lists; 26 Nov plans, tier lists and books too): a list's own sheet, and archive,
        // hide and delete straight from the shelf (delete asks first; never the wishlist or the passport)
        .contextMenu {
            if store.book.lists.contains(where: { $0.id == id }) {
                Button("Edit") { withAnimation(Motion.quick) { infoFor = id } }
            }
            // (never the wishlist: it is the map's own)
            if id != "wish", !(store.book.lists.first(where: { $0.id == id })?.wish ?? false), let a = store.book.awayState(id) {
                Button(a.arch ? "Take out of the archive" : "Archive") {
                    Passport.afterMenu { Feel.tap(); withAnimation(Self.shelfGo) { ListsStore.shared.change { $0.setAway(id, arch: !a.arch) } } }
                }
                Button(a.hid ? "Show again" : "Hide") {
                    Passport.afterMenu { Feel.tap(); withAnimation(Self.shelfGo) { ListsStore.shared.change { $0.setAway(id, hid: !a.hid) } } }
                }
                // (DELETE, ASKED ONCE, the one way the app asks: a menu of its own
                // with its name in red and that it can't be undone)
                deleteMenu(id)
            }
            // (no share pictures for plans or tier lists: share cards are not to be built, 15 Nov)
            // A BOOK'S: shared as a book, a PDF of its pages (BookPDF)
            if let b = store.book.books.first(where: { $0.id == id }), !b.pages.isEmpty {
                Button("Share as a book") {
                    Feel.tap()
                    if let u = BookPDF.file(b) { ShareSheet.present([u]) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + (n > 0 ? ", " + sub : ""))
        .accessibilityAddTraits(.isButton)
    }

    private func row(_ cc: String?, _ name: String, _ sub: String, dim: Bool = false, mark: AnyView? = nil, _ tap: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            if mark != nil || cc != nil {
                Group {
                    if let mark { mark }
                    // (the rounded square the lists' own rows have, never a 4:3 beside them: 26 Nov, two shapes on one page)
                    else if let cc, Flags.square(cc.lowercased()) != nil {
                        FlagSquare(id: cc, side: 28)
                    } else { Color.clear }
                }
                .frame(width: mark == nil ? 28 : 46, height: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink.opacity(dim ? 0.5 : 1)).lineLimit(2)
                if !sub.isEmpty {
                    Text(sub).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        // (never touching the next row at the larger text sizes)
        .padding(.vertical, 4)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: one list

    @ViewBuilder private func listPage(_ id: String, w: CGFloat) -> some View {
        if let pl = store.book.plans.first(where: { $0.id == id }) {
            planPage(pl, w: w)
        } else if let t = store.book.tiers.first(where: { $0.id == id }) {
            TierPage(t: t, w: w, naming: $naming, kept: water.layout.H - (water.layout.capsule.minY - 8))
        } else if store.book.books.contains(where: { $0.id == id }) {
            BookOpenView(id: id, w: w, naming: $naming, water: water)
        } else if id == "wish" {
            page(title: "Wishlist", editable: false, things: wishThings, note: "", w: w,
                 list: store.book.lists.first { $0.wish })
        } else if let l = store.book.lists.first(where: { $0.id == id }) {
            page(title: l.name, editable: true, things: things(l), note: l.note, w: w, list: l)
        }
    }

    /// A LIST (LS03): its cover at the top, wide, rounded, the list's name under it (a list of no places yet: the
    /// world around you, as its tile); then its things, each its square flag at 44, its name.
    /// A note shows when its row is tapped. Taking a thing out is in the row's hold menu, never a button on every row.
    private var shownPull: CGFloat {
        #if DEBUG
        if let t = Self.testPull { return t }
        #endif
        return pagePull
    }
    private func page(title: String, editable: Bool, things: [ListsThing], note: String, w: CGFloat, list: MyList? = nil) -> some View {
        let (ccs, spots) = Self.pageCover(title: title, things: things, naming: s.naming)
        let own = list.flatMap { listOwnCover($0) }
        // (one of yours always has its cover, as its tile on the shelf: with no places yet, the world around you; the
        // page had none, and its first place brought the cover in and pushed everything down, the new row coming in
        // through Add as it went)
        let hasCover = own != nil || !ccs.isEmpty || list != nil
        // (its towns are counted and turned green from the towns' index: read here, the page is drawn again once it has
        // loaded; opened right after launch, "3 of 5 been" was missing and Seattle's row stayed plain)
        let _ = TownIndex.shared.ready
        return ListScroll(id: list?.id ?? "wish", kept: water.layout.H - (water.layout.capsule.minY - 8), pull: $pagePull) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    // (named in place only when asked; a new list is named in its own sheet, 25 Nov)
                    if editable, s.naming {
                        ListNameField(name: store.book.lists.first { $0.id == s.open }?.name ?? "", width: w) { n in
                            ListsStore.shared.change { b in if let i = b.lists.firstIndex(where: { $0.id == s.open }) { b.lists[i].name = n } }
                        }
                        .font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                        .focused($naming)
                        .submitLabel(.done)
                        .onSubmit { s.naming = false }
                        .onAppear { naming = true }
                        .onChange(of: naming) { _, f in if !f { s.naming = false } }
                    } else {
                        Text(title.isEmpty ? "New list" : title).font(.largeTitle.weight(.bold))
                            .foregroundStyle(Palette.ink.opacity(title.isEmpty ? 0.5 : 1))
                            .lineLimit(2)
                            // (its name tapped: the list's own sheet, everything that makes it yours, 25 Nov)
                            .onTapGesture { if let list { Feel.tap(); withAnimation(Motion.quick) { infoFor = list.id } } }
                            .accessibilityHint(list == nil ? "" : "Name, cover, archive")
                            // (the page's title is its heading for VoiceOver, and a button where a tap opens its sheet)
                            .accessibilityAddTraits(list == nil ? .isHeader : [.isHeader, .isButton])
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .bottomLeading)
                .padding(.top, hasCover ? 192 : 0)
                .background(alignment: .top) {
                    if hasCover {
                        Group {
                            if let own { own } else { ListCover(ccs: ccs, world: map.world, spots: spots) }
                        }
                        // (pulled down past its top, the cover grows up into the gap and springs back as the page does:
                        // felt, not looked at)
                        // (the map stays drawn at its own size and is zoomed up from its foot into the taller card, as a
                        // photo header stretches: drawn again at every height, it asked Apple's map for a picture a frame)
                        .frame(height: 180)
                        .scaleEffect((180 + shownPull) / 180, anchor: .bottom)
                        .frame(height: 180 + shownPull, alignment: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .offset(y: -shownPull)
                        // (its cover tapped: the list on the map, where the corner circle was, 25 Nov)
                        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        // (with no places, why in words: a buzz alone read as a dead cover, restudy 17 Dec item 9)
                        .onTapGesture { if let l = s.open.flatMap({ viewable($0) }) { viewOnMap(l) } else { water.refuse("No places in it yet") } }
                        .accessibilityLabel("See it on the map")
                        .accessibilityAddTraits(.isButton)
                    }
                }
                .padding(.bottom, 8)
                // HOW MANY OF ITS PLACES YOU'VE BEEN TO: under its name, "All 20 been" once every one is stamped
                // (only a list of places: as its tile, every thing in it a place counted; a list of dishes said "0 of 2
                // been" for Seoul and a town called Pasta, 25 Nov)
                if let list, !list.wish, case let tk = ListTicks.count(list.items), tk.of > 0,
                   tk.of == list.items.filter({ $0.k != .section }).count {
                    Text(tk.been == tk.of ? "All \(tk.of) been" : "\(tk.been) of \(tk.of) been")
                        .font(tk.been == tk.of ? .body.weight(.semibold) : .body)
                        .foregroundStyle(Palette.ink.opacity(tk.been == tk.of ? 1 : 0.5))
                        .contentTransition(.rolling(Double(tk.been)))
                        .padding(.bottom, 12)
                }
                // WHAT IT'S FOR AND ITS NOTE, under its name, when it has them (both set in its page, 25 Nov)
                if let list, !list.what.isEmpty || !list.note.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        if !list.what.isEmpty { Text(list.what).font(.body).foregroundStyle(Palette.ink.opacity(0.5)) }
                        if !list.note.isEmpty { Text(list.note).font(.body).foregroundStyle(Palette.ink) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 16)
                    .contentShape(Rectangle())
                    .onTapGesture { Feel.tap(); withAnimation(Motion.quick) { infoFor = list.id } }
                }
                ForEach(things) { t in
                    let been = t.ref == nil && ListTicks.been(name: t.name, cc: t.cc) == true
                    let ink = been ? Palette.white : Palette.ink
                    // (its note open: the picture stays beside the name, where it stood, never down the middle of the words)
                    HStack(alignment: s.noted == t.id ? .top : .center, spacing: Self.picStyle == 2 ? 16 : 12) {
                        rowPicture(t, been: been)
                            .padding(.top, s.noted == t.id && Self.picStyle != 2 ? 6 : 0)
                            // (the strip: against the screen's left edge, past the page's margin)
                            .padding(.leading, Self.picStyle == 2 ? -(Screen.width - w) / 2 : 0)
                        VStack(alignment: .leading, spacing: 2) {
                            if let r = t.ref {
                                innerLabel(r, name: t.name)
                            } else {
                                Text(t.link.isEmpty || t.name != t.link ? t.name : Self.linkName(t.link)).font(.body).foregroundStyle(ink).lineLimit(2)
                                // WHERE IT IS, under its name, as every other row with a place says it (search's, a
                                // page's Activities): Seoul, South Korea; Ramen, Japan (3 Dec: only the cover's dots said
                                // where); not on a country, whose name says it already
                                if let cc = t.cc, !cc.isEmpty {
                                    let land = PlacePageState.countryName(cc.lowercased())
                                    if !land.isEmpty, land.townFolded != t.name.townFolded {
                                        Text(land).font(.subheadline).foregroundStyle(ink.opacity(0.5)).lineLimit(1)
                                    }
                                }
                            }
                            // ITS NOTE, opened by a swipe to the right (a tap opens the place itself): a second line
                            // under the name, in the row, never a box of its own (16 Oct: hidden until extended; 26 Nov)
                            if s.noted == t.id {
                                if editable {
                                    itemNote(t, ink: ink)
                                } else if !t.note.isEmpty {
                                    Text(t.note).font(.subheadline).foregroundStyle(ink.opacity(0.5))
                                }
                            }
                        }
                        // (4 pt above and below at least: at the larger text sizes a place and its country fill more
                        // than 56 pt and rows ran into each other; inside the row, so been bars still join)
                        .padding(.vertical, s.noted == t.id ? 8 : 4)
                        Spacer(minLength: 0)
                    }
                    // A PLACE YOU HAVE BEEN TO: its row a black bar, side to side across the screen, joined to the
                    // next one's, white words; never a tick, never green (26 Nov; the app's other black bars)
                    .frame(minHeight: 56, alignment: .leading)
                    .screenWide(been ? Palette.ink : .clear)
                    .accessibilityValue(t.ref == nil && ListTicks.been(name: t.name, cc: t.cc) == true ? "Been" : "")
                    .contentShape(Rectangle())
                    .onTapFrame { row in
                        // (a list inside opens, pushed in as any list)
                        if let r = t.ref { Feel.tap(); withAnimation(Motion.quick) { s.openInner(r) }; return }
                        // A PLACE TAPPED OPENS IT (26 Nov: no Open button); a link, its page
                        if let cc = t.cc, !cc.isEmpty { Feel.tap(); PlanPlaces.open(t.name, cc: cc, from: row); return }
                        if !t.link.isEmpty { Self.openLink(t.link); return }
                        // (a thing that is not a place: its note)
                        guard editable || !t.note.isEmpty else { return }
                        Feel.tap()
                        withAnimation(Motion.quick) { s.noted = s.noted == t.id ? nil : t.id }
                        // (an empty note, yours: the keys at once, as a tap on a reminder writes in it; it took a
                        // second tap on the bare word Note)
                        if editable, t.note.isEmpty, s.noted == t.id {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { noteTyping = t.id }
                        }
                    }
                    // out of the list (yours only: the wishlist is the map's own, changed on the map) SWIPED LEFT, it
                    // comes out (Undo brings it back); the words show behind it as it goes
                    // SWIPED RIGHT, its note opens under its name (or closes); "Note" shows behind it as it goes
                    .offset(x: swiping?.id == t.id ? (editable ? min(110, swiping!.x) : min(110, max(0, swiping!.x))) : 0)
                    .background(alignment: .trailing) {
                        if editable, swiping?.id == t.id, (swiping?.x ?? 0) < -12 {
                            Text("Remove").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.white)
                                .padding(.horizontal, 16).frame(maxHeight: .infinity)
                                .background(Palette.ink, in: .capsule)
                        }
                    }
                    .background(alignment: .leading) {
                        if swiping?.id == t.id, (swiping?.x ?? 0) > 12 {
                            Text(s.noted == t.id ? "Close" : "Note").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    // (sideways only, never the page's scroll: as a drag on the row, a finger on the rows moved the page
                    // neither up nor down; Design/SidewaysPan)
                    .gesture(SidewaysPan(on: editable || !t.note.isEmpty, changed: { x in
                        swiping = (t.id, x)
                    }, ended: { x in
                        if editable, x < -110 { removeThing(t.id) }
                        if x > 80 {
                            Feel.tap()
                            withAnimation(Motion.quick) { s.noted = s.noted == t.id ? nil : t.id }
                            // (an empty one is written in at once, as when a thing is tapped: with Add still typed in, its
                            // words went into Add, 24 Dec)
                            if editable, t.note.isEmpty, s.noted == t.id {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { noteTyping = t.id }
                            }
                        }
                        withAnimation(Motion.quick) { swiping = nil }
                    }))
                    // HELD, it lifts and moves: dropped on another row, it goes in that row's place
                    .draggable(t.id) {
                        Text(t.name).font(.body).foregroundStyle(Palette.ink)
                            .padding(.horizontal, 16).frame(height: 44)
                            .glassEffect(Glass.see, in: .capsule)
                    }
                    .onDrop(of: [.plainText], delegate: MoveDrop { ids in
                        guard editable, let id = ids.first, id != t.id else { return false }
                        moveThing(id, to: t.id)
                        return true
                    })
                    // (no hold menu: holding lifts the row to move it; taking out is the swipe, with Undo)
                    .accessibilityElement(children: .combine)
                    // (Remove, the one verb, as its hold menu says it, critic 18 Dec)
                    .accessibilityAction(named: "Remove") { if editable { removeThing(t.id) } }
                    // (moved without a drag, as VoiceOver can: the rows moved only by holding and dragging, restudy 17 Dec)
                    .accessibilityActions {
                        if editable, let k = things.firstIndex(where: { $0.id == t.id }) {
                            if k > 0 { Button("Move up") { moveThing(t.id, to: things[k - 1].id); UIAccessibility.post(notification: .announcement, argument: "Moved up") } }
                            if k < things.count - 1 { Button("Move down") { moveThing(t.id, to: things[k + 1].id); UIAccessibility.post(notification: .announcement, argument: "Moved down") } }
                        }
                    }
                    // (a new one shows once Add has gone down out of its place: it came in at once where Add still
                    // stood, the two names over each other as Add went down through it)
                    .transition(.asymmetric(insertion: .opacity.animation(Motion.reduce ? nil : .smooth(duration: 0.2).delay(0.14)),
                                            removal: .opacity))
                }
                // adding, in the list (ListEdit)
                if editable, let id = s.open { ListAddRow(listID: id) }
                if s.open == "wish" { ListAddRow(listID: "wish", wish: true) }
                // Suggestions for one of your own lists (AI on; PlanIdeas)
                if editable, MapSettingsStore.shared.value.ai, !things.isEmpty, let id = s.open {
                    ListSuggestions(listID: id, name: title, things: things)
                }
            }
            // (the wishlist's rows come and go with the map's marks, outside any change of ours: a place wished from its
            // Add row stood there in one frame and the rows under it jumped)
            .animation(Motion.reduce ? nil : Motion.quick, value: things.map(\.id))
            // (its rows found by their ids: a note typed in is brought up over the keys)
            .scrollTargetLayout()
            .frame(width: w, alignment: .leading)
            .padding(.bottom, 16)
        }
        .scrollBlur()
        .scrollIndicators(.hidden)
        .onAppear { TownIndex.shared.load() }
        // UNDO, for a few seconds after something is taken out (the store's, one for every page)
    }

    /// the open list, when it has places that are on the map (the wishlist is the map's own already)
    private func viewable(_ id: String) -> MyList? {
        guard id != "wish", let l = store.book.lists.first(where: { $0.id == id }) else { return nil }
        return l.items.contains { $0.k == .place && !($0.cc ?? "").isEmpty } ? l : nil
    }
    /// the list's countries coloured on the Map tab, under them (P06 §3)
    private func viewOnMap(_ l: MyList) {
        let ccs = l.items.filter { $0.k == .place }.compactMap { $0.cc }
        viewOnMap(name: l.name.isEmpty ? "New list" : l.name, ccs: ccs, tint: l.mapc)
    }
    /// countries coloured on the Map tab under a name (a list's or a plan's)
    private func viewOnMap(name: String, ccs: [String], tint: String) {
        guard let w = map.world else { return }
        let places = Set(ccs.map { $0.lowercased() }.filter { !$0.isEmpty }.compactMap { w.placeIndex[$0] })
        // (why in words, and no tap's tick before the refusal's buzz: the two came together, restudy 17 Dec item 9)
        guard !places.isEmpty else { water.refuse("No places in it yet"); return }
        Feel.tap()
        // (the caption's count: of its countries, the ones you have stamped)
        map.viewing = MapController.Viewing(name: name, places: places,
                                            been: places.filter { map.stamped.contains($0) }.count,
                                            tint: ListColours.vector(tint))
        // (on Countries: Pins and Places draw no countries' colours)
        if let h = AIContext.head, h.mode != .countries { h.mode = .countries }
        NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: 0)
    }

    /// a thing taken out of the open list, kept for Undo for 8 s
    private func removeThing(_ id: String) {
        guard let lid = s.open, let l = ListsStore.shared.book.lists.first(where: { $0.id == lid }),
              let at = l.items.firstIndex(where: { $0.id == id }) else { return }
        Feel.lift()
        let item = l.items[at]
        let before = ListsStore.shared.book
        withAnimation(Motion.quick) {
            ListsStore.shared.change { b in
                if let i = b.lists.firstIndex(where: { $0.id == lid }) { b.lists[i].items.removeAll { $0.id == id } }
            }
            ListsStore.shared.offerUndo(ListsStore.removedWords(item.n), before: before)
        }
    }

    /// a thing moved into another's place in the open list
    private func moveThing(_ id: String, to target: String) {
        guard let lid = s.open else { return }
        Feel.notch()
        withAnimation(Motion.quick) {
            ListsStore.shared.change { b in
                guard let i = b.lists.firstIndex(where: { $0.id == lid }),
                      let from = b.lists[i].items.firstIndex(where: { $0.id == id }),
                      let to = b.lists[i].items.firstIndex(where: { $0.id == target }) else { return }
                let it = b.lists[i].items.remove(at: from)
                b.lists[i].items.insert(it, at: to)
            }
        }
    }

    // MARK: one plan

    /// a plan's dates short enough for its tile:,, the year only when it is not this one, or
    static func shortWhen(_ p: Plan) -> String {
        // (each date held together, a line wrapped at XXXL broke "3 | Jan 2027": WhenWords.range breaks only at the dash;
        // the year only when it is not this one, over New Year once at its end)
        guard let a = WhenWords.parts(p.start), let b = WhenWords.parts(p.end.isEmpty ? p.start : p.end) else { return "Someday" }
        return WhenWords.range(a, b, omit: Calendar.current.component(.year, from: Date()))
    }
    /// a plan's dates as you'd say them: "9 Oct 2026 to 12 Oct 2026", or "Someday"
    static func when(_ p: Plan) -> String {
        p.start.isEmpty ? "Someday" : WhenWords.exact(from: p.start, to: p.end) ?? ""
    }
    /// A SHELF TILE LEAVING OR COMING BACK (critic 19 Dec: archived, hidden or taken out of the archive, it went in one
    /// frame): it fades where it stands, and once it has gone the tiles after it slide over into its
    /// place (sliding over it while it faded, its calendar and name showed through their white, filmed arch); back, it
    /// fades in once the others have made its room
    static let tileGoes: AnyTransition = .asymmetric(
        insertion: .opacity.animation(Motion.reduce ? nil : .smooth(duration: 0.2).delay(0.14)),
        removal: .opacity.animation(Motion.reduce ? nil : .easeOut(duration: 0.12))
            .combined(with: .modifier(active: Behind(on: true), identity: Behind(on: false))))
    /// the shelf closing its gap: after a leaving tile's fade
    static var shelfGo: Animation { Motion.reduce ? Motion.quick : Motion.quick.delay(0.12) }
    struct Behind: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { content.zIndex(on ? -1 : 0) }
    }
    private func changePlan(_ id: String, _ f: (inout Plan) -> Void) {
        ListsStore.shared.change { b in if let i = b.plans.firstIndex(where: { $0.id == id }) { f(&b.plans[i]) } }
    }
    /// a plan's thing taken to another of its days, in among that day's things by its time (said, for VoiceOver)
    private func moveItem(_ p: Plan, _ id: String, from i: Int, to j: Int) {
        Feel.notch()
        // (it travels from its day to the other, as one thing: it cut out of the first and faded in on the other, critic
        // 19 Dec)
        movingItem = id
        defer { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { if movingItem == id { movingItem = nil } } }
        withAnimation(Motion.chrome) {
            changePlan(p.id) { q in
                guard q.days.indices.contains(i), q.days.indices.contains(j),
                      let k = q.days[i].items.firstIndex(where: { $0.id == id }) else { return }
                q.days[j].items.append(q.days[i].items.remove(at: k))
                q.sortDay(j)
            }
        }
        UIAccessibility.post(notification: .announcement, argument: "Moved to \(dayName(p, j))")
    }
    /// a day's name: its date ("Fri 9 Oct", "Fri, Oct 9": Dates), or its number while the plan has no dates
    private func dayName(_ p: Plan, _ i: Int) -> String {
        guard !p.start.isEmpty, let d = PlanDates.date(PlanDates.key(p.start, i)) else { return "Day \(i + 1)" }
        return Dates.f("EEEdMMM").string(from: d)
    }

    @ViewBuilder private func datePills(_ p: Plan, half: CGFloat) -> some View {
        // (one way for the pair: where From and its day are too wide for the half, at the larger text sizes, both put the
        // word over the day, so the two capsules stay one height; From broke alone and stood taller than To)
        let split = [("From", p.start), ("To", p.end)].contains { !$0.1.isEmpty && !Self.oneLine($0.0 + "  " + WhenWords.day($0.1), half - 24, typeSize) }
        dateBox(p.start, label: "First day", lead: "From", width: half, split: split) { v in var e = false; changePlan(p.id) { $0.pickFirst(v, endFirst: &e) } }
        dateBox(p.end, label: "Last day", lead: "To", width: half, split: split) { v in
            var e = false
            let before = store.book.plans.first { $0.id == p.id }
            changePlan(p.id) { _ = $0.pickLast(v, endFirst: &e, force: true) }
            guard let before, let after = store.book.plans.first(where: { $0.id == p.id }) else { return }
            let moved = after.ideas.count - before.ideas.count
            guard moved > 0 else { return }
            // A SHORTER PLAN: what went to Ideas said, with Undo (the plan whole as it was, its dates too), in the
            // app's one undo, the drop
            var was = store.book
            if let i = was.plans.firstIndex(where: { $0.id == p.id }) { was.plans[i] = before }
            store.offerUndo(moved == 1 ? "1 thing to Ideas" : "\(moved) things to Ideas", before: was)
        }
    }
    /// the words fit on one line in `width` at the body size of the text size the page is drawn at
    private static func oneLine(_ words: String, _ width: CGFloat, _ size: DynamicTypeSize) -> Bool {
        let tc = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        return (words as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .body, compatibleWith: tc)]).width <= width
    }
    @ViewBuilder private func calendarPills(_ p: Plan, half: CGFloat) -> some View {
        // (the file is written only when it is shared: it was written at every redraw of the plan's page, each keystroke
        // of its name included, critic 17 Dec)
        if !p.start.isEmpty, p.count > 0 {
            ShareLink(item: PlanCalendarFile(plan: p), preview: SharePreview(Self.icsName(p))) {
                Text("Add to Calendar").font(.body).foregroundStyle(Palette.ink)
                    .frame(width: half).frame(minHeight: 44)
                    .glassEffect(PageGlass.control, in: .capsule)
            }
            .buttonStyle(.plain)
        } else {
            // NOT YET (18 Dec: with no dates the three shared a row a third each, too narrow for "Import Calendar",
            // whose words touched both ends, and the row became two the moment a day was picked): there, dimmed, as the
            // map's tools are where they cannot act (the one dim, 50%; it was 35%, restudy 18 Dec); a tap says why in its own words for a moment, as Import does
            Button {
                Feel.refuse()
                // (what to do, not what is missing: "Nothing on it" said neither, critic 18 Dec)
                let w = p.start.isEmpty ? "Pick its days" : "Add something first"
                withAnimation(Motion.quick) { addWords = w }
                // (4 s, the drop's and Import's time: one length for what the app says)
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if addWords == w { withAnimation(Motion.quick) { addWords = nil } } }
            } label: {
                Text(addWords ?? "Add to Calendar").font(.body).foregroundStyle(Palette.ink.opacity(addWords == nil ? 0.5 : 1))
                    .lineLimit(1)
                    .contentTransition(.rolling())
                    .frame(width: half).frame(minHeight: 44)
                    .glassEffect(PageGlass.control, in: .capsule)
            }
            .buttonStyle(.plain)
            // (VoiceOver's own dimmed button, the trait and not the word in its name, its hint saying why; the tap's
            // words are for the eye, critic 18 Dec)
            .disabled(voiceOver)
            .accessibilityLabel("Add to Calendar")
            // (the tap's own words, never other words for the same thing, critic 19 Dec)
            .accessibilityHint(p.start.isEmpty ? "Pick its days" : "Add something first")
        }
        // (what an import did is said in its own button for a moment, "3 added", then "Import" again: a line of words
        // under the pills pushed the whole page down)
        // (named for what it takes in, a calendar's file, as its neighbour says where it gives one: a bare "Import" said
        // nothing of what)
        Button { Feel.tap(); importingICS = true } label: {
            Text(icsWords ?? "Import Calendar").font(.body).foregroundStyle(Palette.ink)
                .lineLimit(1)
                .contentTransition(.rolling())
                .frame(width: half).frame(minHeight: 44)
                .glassEffect(PageGlass.control, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Adds a calendar file’s events to this plan")
    }
    private func planPage(_ p: Plan, w: CGFloat) -> some View {
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // ITS MAP ON TOP, as a list's page has it: where it goes, or the town its name says; a plan with no
                // places yet keeps its calendar on the shelf
                let cover = Self.planCover(p)
                if !cover.ccs.isEmpty {
                    // (stretching into a pull past the top as a list's cover does)
                    ListCover(ccs: cover.ccs, world: map.world, spots: cover.spots)
                        .frame(height: 180)
                        .scaleEffect((180 + shownPull) / 180, anchor: .bottom)
                        .frame(height: 180 + shownPull, alignment: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        // (its cover tapped: THE WHOLE TRIP ON THE MAP, its countries coloured as a list's are, 25 Nov;
                        // a plan's places opened one at a time before)
                        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .onTapGesture { viewOnMap(name: p.name.isEmpty ? "Plan" : p.name, ccs: cover.ccs, tint: "lime") }
                        .accessibilityLabel("See it on the map")
                        .accessibilityAddTraits(.isButton)
                        .padding(.top, -shownPull)
                        .padding(.bottom, 12)
                }
                if s.naming || p.name.isEmpty {
                    ListNameField(name: p.name, width: w) { v in changePlan(p.id) { $0.name = v } }
                    .font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                    .focused($naming)
                    .submitLabel(.done)
                    .onSubmit { s.naming = false }
                    .onAppear { s.naming = true; naming = true }
                    .onChange(of: naming) { _, f in if !f { s.naming = false } }
                    .frame(minHeight: 44)
                } else {
                    // (two lines at most, as a list's: a long plan name ran to four lines of large title, 25 Nov;
                        // tapped, the whole of it to edit)
                    Text(p.name).font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                        .lineLimit(2)
                        .frame(minHeight: 44)
                        .onTapGesture { Feel.tap(); s.naming = true }
                        .accessibilityAddTraits([.isHeader, .isButton])
                        .accessibilityHint("Renames it")
                }
                // its first and last day (none yet: someday), then ITS CALENDAR: a dated plan goes out as a calendar
                // file (Apple's Calendar and Google Calendar both take it); a calendar file comes in as things on the
                // plan's days (an undated plan takes the file's days). One line when they all fit, else the calendar on
                // a second line (25 Nov: an undated plan had Import alone under First day and Last day)
                // (set widths, half the row each, 25 Nov: buttons are never sized by their words; the four were each as
                // wide as their words)
                // (an undated plan has no Add to Calendar: its Import went alone on a second row at half width, 26 Nov;
                // then the three share one row, a third each)
                // (one grid in every state, two by two: Add to Calendar dimmed until it can act)
                // (one to a row, the row's width, at the accessibility sizes: half a row each cut them to "26 D...",
                // "Add to...", AX5 19 Dec)
                let ax = typeSize.isAccessibilitySize
                let half = ax ? w : (w - 12) / 2
                let pair = ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                VStack(alignment: .leading, spacing: ax ? 8 : 0) {
                    pair { datePills(p, half: half); Spacer(minLength: 0) }.padding(.vertical, 6).frame(minHeight: 56)
                    pair { calendarPills(p, half: half); Spacer(minLength: 0) }.frame(minHeight: 56)
                }
                // A DATED PLAN AS ITS CALENDAR: a plan day tapped opens it hour by hour (and the page goes to it); a day
                // just outside makes the plan reach to it
                if !p.start.isEmpty, !p.end.isEmpty {
                    PlanMonths(plan: p, open: { i in
                        withAnimation(Motion.chrome) { _ = hourDays.insert("\(p.id)|\(i)") }
                        withAnimation(Motion.chrome) { reader.scrollTo("\(p.id)|day\(i)", anchor: .top) }
                    }, reach: { k in
                        withAnimation(Motion.chrome) { changePlan(p.id) { $0.reach(k) } }
                    })
                }
                // the AI making it: its needle turning
                if s.planning == p.id {
                    HStack(spacing: 12) {
                        TimelineView(.animation) { tl in
                            ZStack {
                                NeedleHalf(black: false).fill(Palette.white)
                                NeedleHalf(black: true).fill(Palette.ink)
                            }
                            .frame(width: 30, height: 30)
                            .background(Palette.lime, in: .circle)
                            .rotationEffect(.degrees(tl.date.timeIntervalSinceReferenceDate * 300))
                        }
                        Text("Planning").font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                    }
                    .frame(minHeight: 52)
                    .accessibilityElement(children: .combine)
                }
                ForEach(Array(p.days.enumerated()), id: \.offset) { i, day in
                    // (a blank thing on its way out not shown: it stood as "Untitled" through the whole slide back and only
                    // then went, 18 Dec film)
                    let d = PlanDay(items: day.items.filter { $0.id != leavingItem })
                    // (a time column only on a day with a time in it)
                    let timed = d.items.contains { $0.at != nil }
                    let hourly = hourDays.contains("\(p.id)|\(i)")
                    // the day's name: a tap opens the day hour by hour, again closes it
                    Text(dayName(p, i)).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        .padding(.top, 20).padding(.bottom, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("\(p.id)|day\(i)")
                        // (the day's heading, and a button as its tap is: hour by hour and back)
                        .accessibilityAddTraits([.isHeader, .isButton])
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Feel.tap()
                            withAnimation(Motion.chrome) {
                                let k = "\(p.id)|\(i)"
                                if hourDays.contains(k) { hourDays.remove(k) } else { hourDays.insert(k) }
                            }
                        }
                        .accessibilityHint(hourly ? "Shows the day as a list" : "Shows the day hour by hour")
                        .accessibilityAction {
                            let k = "\(p.id)|\(i)"
                            withAnimation(Motion.chrome) { if hourDays.contains(k) { hourDays.remove(k) } else { hourDays.insert(k) } }
                        }
                    if hourly {
                        // THE THINGS WITH NO TIME, above the hours, each a whole-day box in the hours' own form (17 Sep spec;
                        // it was bare words over the hours, 25 Nov): "All day" in the hours' column, the box in its colour
                        // where the timed boxes stand
                        ForEach(d.items.filter { $0.at == nil }) { it in
                            HStack(alignment: .center, spacing: 0) {
                                Text("All day").font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                                    .lineLimit(1).fixedSize()
                                    .frame(width: 52, alignment: .leading)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(it.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                                    if !it.place.isEmpty, it.place.lowercased() != it.title.lowercased() {
                                        Text(it.place).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .background(p.ai ? Color.clear : (it.c.isEmpty ? Palette.white.opacity(0.7) : PlanItemSheet.colour(it.c).opacity(0.85)),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .glassEffect(p.ai ? Glass.see.tint(Palette.lime.opacity(0.55)) : .identity,
                                             in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .padding(.bottom, 6)
                            .contentShape(Rectangle())
                            .onTapGesture { Feel.tap(); withAnimation(Motion.quick) { editingItem = PlanItemRef(plan: p.id, day: i, item: it.id) } }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                        }
                        PlanDayHours(items: d.items, ai: p.ai,
                                     open: { it in withAnimation(Motion.quick) { editingItem = PlanItemRef(plan: p.id, day: i, item: it.id) } },
                                     add: { m in
                                         let item = PlanItem(at: String(format: "%02d:%02d", m / 60, m % 60), what: "", place: "")
                                         changePlan(p.id) { $0.days[i].items.append(item); $0.sortDay(i) }
                                         withAnimation(Motion.quick) { editingItem = PlanItemRef(plan: p.id, day: i, item: item.id) }
                                     })
                    }
                    ForEach(hourly ? [] : d.items) { it in
                        HStack(spacing: 12) {
                            // its colour, a short bar at its start; on a day where any thing has one, every row keeps
                            // the bar's place, so the times and the words stand in one column each (a coloured row's
                            // words started 26 pt right of a plain one's, 19 Dec)
                            if !it.c.isEmpty || d.items.contains(where: { !$0.c.isEmpty }) {
                                Capsule().fill(it.c.isEmpty ? Color.clear : PlanItemSheet.colour(it.c)).frame(width: 4, height: 24)
                                    .accessibilityHidden(it.c.isEmpty)
                            }
                            if timed {
                                // (a thing with no time on a day with times says so, as Apple's calendar does, never a gap)
                                Text(it.at.map(TimeWords.words) ?? "All day").font(it.at == nil ? .subheadline : .body.monospacedDigit())
                                    .foregroundStyle(Palette.ink.opacity(0.5))
                                    // (never smaller type: "14:30" and "All day" fit the 58 pt column as they are;
                                    // "12:30 PM" on a 12-hour phone takes 84)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .frame(width: TimeWords.twelve ? 84 : 58, alignment: .leading)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(it.title).font(.body).foregroundStyle(Palette.ink).lineLimit(2)
                                // its place, at 50%: a tap opens it on the Map (PlanPlaces)
                                if !it.place.isEmpty, it.place.lowercased() != it.title.lowercased() {
                                    Text(it.place).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                                        .contentShape(Rectangle())
                                        .onTapFrame { PlanPlaces.open(it.place, cc: it.cc, from: $0) }
                                        .accessibilityAddTraits(.isButton)
                                        .accessibilityHint("Opens it on the map")
                                }
                                // its link, at 50%, its site and page: a tap opens it
                                if !it.link.isEmpty {
                                    Text(Self.linkName(it.link)).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                                        .contentShape(Rectangle())
                                        .onTapGesture { Self.openLink(it.link) }
                                        .accessibilityAddTraits(.isLink)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        // a tap on the thing opens its page (all day or a time, where, link, note, colour, Take out)
                        .contentShape(Rectangle())
                        .onTapGesture { Feel.tap(); withAnimation(Motion.quick) { editingItem = PlanItemRef(plan: p.id, day: i, item: it.id) } }
                        // (a button for VoiceOver as for a finger: it read the thing as words it could not open)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { withAnimation(Motion.quick) { editingItem = PlanItemRef(plan: p.id, day: i, item: it.id) } }
                        // TAKING IT OUT IS IN ITS HOLD MENU (and its page), never a black cross on every row (25 Nov; as a
                        // list's rows)
                        .contextMenu {
                            // TO ANOTHER DAY (restudy 17 Dec: a thing stayed on the day it was made on): the plan's other
                            // days by name; it goes in among that day's by its time
                            if p.days.count > 1 {
                                Menu("Move to") {
                                    ForEach(Array(p.days.indices.filter { $0 != i }), id: \.self) { j in
                                        // (once Apple's menu has gone: moved at once, its lifted plate went back empty
                                        // to where the thing had been for three frames, filmed 18 Dec)
                                        Button(dayName(p, j)) { Passport.afterMenu { moveItem(p, it.id, from: i, to: j) } }
                                    }
                                }
                            }
                            Button("Remove", role: .destructive) {
                                // (as Move to: once the menu has gone, never its plate empty over the gap; the feel
                                // with it, never a quarter second before, critic 19 Dec)
                                Passport.afterMenu {
                                    Feel.lift()
                                    let before = ListsStore.shared.book
                                    withAnimation(Motion.quick) { changePlan(p.id) { $0.days[i].items.removeAll { $0.id == it.id } } }
                                    ListsStore.shared.offerUndo(ListsStore.removedWords(it.named), before: before)
                                }
                            }
                        }
                        .accessibilityActions {
                            if i > 0 { Button("Move to \(dayName(p, i - 1))") { moveItem(p, it.id, from: i, to: i - 1) } }
                            if i < p.days.count - 1 { Button("Move to \(dayName(p, i + 1))") { moveItem(p, it.id, from: i, to: i + 1) } }
                        }
                        .accessibilityAction(named: "Remove") {
                            let before = ListsStore.shared.book
                            withAnimation(Motion.quick) { changePlan(p.id) { $0.days[i].items.removeAll { $0.id == it.id } } }
                            ListsStore.shared.offerUndo(ListsStore.removedWords(it.named), before: before)
                        }
                        // (gone in one frame, the rows under it sliding up into its place, as a shelf tile: faded, its
                        // words stood under the Add row sliding up through them, filmed 18 Dec, and a quicker fade still
                        // held them solid three frames. Back with Undo it fades in once the rows have made room, as a
                        // list's row: it cut back in, critic 18 Dec; filmed pundo)
                        // MOVED TO ANOTHER DAY it travels there (the same thing, from its old place to its new); TAKEN OUT it
                        // slides away off the page's leading edge as the rows under it come up (critic 19 Dec: it went in
                        // one frame; a fade left its words under the rows sliding up through them, 18 Dec)
                        .matchedGeometryEffect(id: it.id, in: planThings)
                        .transition(movingItem == it.id ? .identity
                                    : .asymmetric(insertion: .opacity.animation(Motion.reduce ? nil : .smooth(duration: 0.2).delay(0.14)),
                                                  removal: Motion.reduce ? .identity : .move(edge: .leading)))
                        // MADE BY THE AI, NOT KEPT YET: each thing on lime glass until Keep
                        .padding(.leading, p.ai ? 14 : 0)
                        .glassEffect(p.ai ? Glass.see.tint(Palette.lime.opacity(0.55)) : .identity,
                                     in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.vertical, p.ai ? 3 : 0)
                    }
                    if !hourly { PlanAddRow(day: i) { at, what in
                        changePlan(p.id) { $0.days[i].items.append(PlanItem(at: at, what: what, place: "")); $0.sortDay(i) }
                    }.id("planadd\(i)") }
                }
                // its Ideas (on no day yet) and Suggestions (PlanIdeas), once it is yours
                if !p.ai, s.planning != p.id, !p.name.isEmpty {
                    PlanIdeasSection(p: p, dayName: { dayName(p, $0) }, change: { f in changePlan(p.id, f) })
                }
                // MADE BY THE AI: why it is shaped this way, and Keep (only then is it among your plans)
                if p.ai, s.planning != p.id, !p.days.isEmpty || !p.note.isEmpty {
                    if !p.note.isEmpty {
                        Text(p.note).font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 24)
                    }
                    if !p.days.isEmpty {
                        Button {
                            Feel.notch()
                            withAnimation(Motion.chrome) { changePlan(p.id) { $0.ai = false } }
                        } label: {
                            Text("Keep").font(.body.weight(.semibold)).foregroundStyle(Palette.white)
                                .padding(.horizontal, 28).frame(height: 48)
                                .background(Palette.ink, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 20)
                        .accessibilityHint("Adds it to your plans")
                    }
                }
            }
            .frame(width: w, alignment: .leading)
            .padding(.bottom, 16)
        }
        .scrollBlur()
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self, of: { max(0, -($0.contentOffset.y + $0.contentInsets.top)) }) { _, v in
            if abs(v - pagePull) > 0.5 || v == 0 { pagePull = v }
        }
        .scrollPosition($planPos)
        // (another plan opened starts at its top)
        .onChange(of: p.id) { _, _ in planPos = ScrollPosition(edge: .top) }
        // a day's Add typed in: brought up over the keys (Design/KeysLift)
        .keysLiftRoom(kept: water.layout.H - (water.layout.capsule.minY - 8)) { id in reader.scrollTo(id, anchor: .bottom) }
        // opened on a day (the next trip's line, during the trip): that day hour by hour, scrolled to
        .task(id: p.id) {
            guard let i = s.showDay else { return }
            s.showDay = nil
            hourDays.insert("\(p.id)|\(i)")
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(Motion.chrome) { reader.scrollTo("\(p.id)|day\(i)", anchor: .top) }
        }
        }
        .fileImporter(isPresented: $importingICS, allowedContentTypes: [.init(filenameExtension: "ics") ?? .data, .data]) { r in
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url), let t = String(data: d, encoding: .utf8) else { said("Can’t read this file"); Feel.refuse(); return }
            let evs = PlanICS.read(t, from: p.start, to: p.end)
            var res = (added: 0, outside: 0, already: 0)
            let before = ListsStore.shared.book
            withAnimation(Motion.chrome) { changePlan(p.id) { res = $0.merge(evs) } }
            // (an import is taken back as any change of a plan is, critic 19 Dec: none was offered)
            if res.added > 0 { ListsStore.shared.offerUndo("\(res.added) added", before: before) }
            // (critic 17 Dec: "Not on its days", "Nothing in it", "Can't read it")
            if res.added > 0 { Feel.notch() } else { Feel.refuse() }
            said(res.added > 0 ? "\(res.added) added" : res.already > 0 ? "Already in this plan"
                 : res.outside > 0 ? "None on this plan’s days" : "No events in this file")
        }
        .onChange(of: p.id) { _, _ in icsWords = nil }
        // (a thing made by tapping an hour and left without words is not kept)
    }
    /// the Import button says what happened, then its own name again after 4 s (the drop's own time: one length for
    /// what the app says, restudy 18 Dec)
    private func said(_ w: String) {
        withAnimation(Motion.quick) { icsWords = w }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if icsWords == w { withAnimation(Motion.quick) { icsWords = nil } }
        }
    }

    /// the plan as a calendar file, written where the share sheet can hand it on
    nonisolated static func icsName(_ p: Plan) -> String {
        let name = p.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Plan" : p.name
        return name.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: " ")
    }
    nonisolated static func icsFile(_ p: Plan) -> URL? {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(icsName(p)).ics")
        guard (try? PlanICS.write(p, now: Date()).data(using: .utf8)?.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    /// a day picked on Apple's own calendar, its words the day, or the label at 50% when not set
    /// the From and To pop-up's calendar: the phone's, its weeks from the phone's first day (Week)
    private static var pickerCal: Calendar { var c = Calendar.current; c.firstWeekday = Week.first; return c }
    /// a plan day ("2026-12-25") as that date at midday in the phone's own zone
    private static func localDay(_ k: String) -> Date? {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }
    private func dateBox(_ v: String, label: String, lead: String? = nil, width: CGFloat? = nil, split: Bool = false,
                         set: @escaping (String) -> Void) -> some View {
        // (the plan's day as that date in the phone's own zone: its UTC midnight, shown in the phone's zone, was the day
        // before west of UTC, 18 Dec; the picker's today is then the phone's today too)
        let shown = v.isEmpty ? Date() : Self.localDay(v) ?? Date()
        // SET, EACH SAYS WHICH END IT IS (11 Dec: the empty boxes' names went as soon as a day was picked, and a
        // one-day plan stood as the same date twice, side by side, nothing to say which was which): the word in grey
        // before the day, as Details' When has its count in grey after its dates
        let words: AttributedString = {
            // (the day and the label never broken inside: a second line breaks after the word, over the day)
            let nb = { (t: String) in t.replacingOccurrences(of: " ", with: "\u{00A0}") }
            if v.isEmpty { var a = AttributedString(nb(label)); a.foregroundColor = Palette.ink.opacity(0.5); return a }
            var a = AttributedString(nb(WhenWords.day(v))); a.foregroundColor = Palette.ink
            guard let lead else { return a }
            var l = AttributedString(lead + (split ? "\n" : "  ")); l.foregroundColor = Palette.ink.opacity(0.5)
            return l + a
        }()
        // (never smaller type: where the half is too narrow for its word and day, at the larger text sizes, the day goes
        // to a second line and the capsule grows)
        return Text(words).font(.body)
            .lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, width == nil ? 16 : 12).padding(.vertical, 6)
            .frame(width: width).frame(minHeight: 44)
            .glassEffect(PageGlass.control, in: .capsule)
            .overlay {
                // (its weeks begin where the plan's own calendar under it does, the phone's first day: Week)
                DatePicker("", selection: Binding(get: { shown }, set: { d in Feel.tap(); set(PlanDates.key(local: d)) }), displayedComponents: .date)
                    .labelsHidden()
                    .environment(\.calendar, Self.pickerCal)
                    .colorMultiply(.clear)
                    .accessibilityHidden(true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(Capsule())
            }
            // (for VoiceOver the box is one thing, by its name, a day swiped up or down: Apple's picker over it took no
            // name of ours, read today's date for a day not set, and was not hidden by hiding it)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(v.isEmpty ? "Not set" : WhenWords.day(v))
            .accessibilityHint("Swipe up or down to change the day")
            .accessibilityAdjustableAction { dir in
                // (from the plan's day in the phone's zone: from its UTC midnight, west of UTC a swipe up landed on the
                // same day, 18 Dec)
                guard !v.isEmpty else { Feel.tap(); set(PlanDates.key(local: Date())); return }
                let d = Calendar.current.date(byAdding: .day, value: dir == .increment ? 1 : -1, to: shown) ?? shown
                Feel.tap(); set(PlanDates.key(local: d))
            }
            .fixedSize()
    }

}

extension ListsState {
    /// ADD TO LIST (the hold menus of a country, a town and a thing): your lists that don't hold the place yet; then
    /// New list, which makes one holding the place and opens it in the Lists tab with its name being typed; then "Remove
    /// from" each list that holds it (no ticks: a tick is only for approving)
    static func menu(name: String, cc: String?) -> UIMenu {
        let item = ListItem(n: name, cc: cc?.lowercased())
        let lists = ListsStore.shared.book.lists.filter { !$0.wish && !$0.arch && !$0.name.isEmpty }
        let holding = lists.filter { l in l.items.contains { $0.same(item) } }
        var children: [UIMenuElement] = lists.filter { l in !holding.contains { $0.id == l.id } }.map { l in
            UIAction(title: l.name) { _ in
                Feel.tap()
                ListsStore.shared.change { b in
                    guard let i = b.lists.firstIndex(where: { $0.id == l.id }) else { return }
                    b.lists[i].items.append(ListItem(n: name, cc: cc?.lowercased()))
                }
            }
        }
        children.append(UIAction(title: "New list") { _ in
            Feel.tap()
            var l = MyList(name: "")
            l.items = [item]
            ListsStore.shared.change { $0.lists.append(l) }
            let s = ListsState.shared
            s.kind = 0; s.open = l.id; s.naming = true
            NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: 1)
        })
        if !holding.isEmpty {
            children.append(UIMenu(options: .displayInline, children: holding.map { l in
                // (Remove, the one verb, with its undo as every remove has: "Take out of" with none, critic 18 Dec)
                UIAction(title: "Remove from \(l.name.isEmpty ? "New list" : l.name)", attributes: .destructive) { _ in
                    Feel.lift()
                    let before = ListsStore.shared.book
                    ListsStore.shared.change { b in
                        guard let i = b.lists.firstIndex(where: { $0.id == l.id }) else { return }
                        b.lists[i].items.removeAll { $0.same(item) }
                    }
                    ListsStore.shared.offerUndo(ListsStore.removedWords(item.n), before: before)
                }
            }))
        }
        return UIMenu(title: "Add to list", children: children)
    }
}

/// which thing's sheet is up
struct PlanItemRef: Identifiable, Hashable {
    let plan: String
    let day: Int
    let item: String
    var id: String { plan + "|" + item }
}

/// A DAY'S ADD ROW: what you'll do (and, written first, its time:), kept on Return
struct PlanAddRow: View {
    /// a time typed at the start, as "HH:mm" and the words after it: "9:40 Museum", "09.40 Museum", and with AM or PM
    /// ("2:30 PM Dinner", "2pm Dinner", "12 am Flight"): the hours show 12-hour on such a phone, and "2:30 PM Dinner" was
    /// kept as 02:30 called "PM Dinner" (critic 18 Dec). Only a real time; not one, nil and the words stay whole
    static func leadingTime(_ t: String) -> (String, String)? {
        if let m = t.firstMatch(of: #/^(\d{1,2})(?:[:.](\d{2}))?\s*([AaPp])\.?\s?[Mm]\.?\s+/#) {
            guard let h = Int(m.1), (1...12).contains(h) else { return nil }
            let mi = m.2.flatMap { Int($0) } ?? 0
            guard (0...59).contains(mi) else { return nil }
            return (String(format: "%02d:%02d", h % 12 + (m.3.lowercased() == "p" ? 12 : 0), mi), String(t[m.range.upperBound...]))
        }
        guard let m = t.firstMatch(of: #/^(\d{1,2})[:.](\d{2})\s+/#), let h = Int(m.1), let mi = Int(m.2),
              (0...23).contains(h), (0...59).contains(mi) else { return nil }
        return (String(format: "%02d:%02d", h, mi), String(t[m.range.upperBound...]))
    }
    let day: Int
    let add: (String?, String) -> Void
    @State private var text = ""
    @FocusState private var typing: Bool
    var body: some View {
        TextField("", text: $text, prompt: Text("Add").foregroundStyle(Palette.ink.opacity(0.5)))
            .accessibilityLabel(day < 0 ? "Add an idea" : "Add to this day")
            .font(.body).foregroundStyle(Palette.ink)
            .focused($typing)
            .keysLiftField("planadd\(day)", typing: typing)
            .submitLabel(.done)
            .onSubmit {
                let t = text.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty else { return }
                // a time at its start  is the time
                var at: String?, what = t
                // (only a real time: "25:99 Dinner" was kept as a time, shown in the list and nowhere in the hours,
                // critic 17 Dec; not a time, the words stay whole)
                if let (raw, rest) = PlanAddRow.leadingTime(t) { at = raw; what = rest }
                Feel.tap()
                add(at, what)
                text = ""
            }
            .roomToType()
    }
}


/// A TIER LIST: its name, then its tiers edge to edge (square ends, the tier's letter on its own full colour), then the
/// things not ranked yet, and a field to add more. A thing is dragged onto a tier or back under; its hold menu takes it
/// out of the tier list.
struct TierPage: View {
    let t: TierList
    let w: CGFloat
    var naming: FocusState<Bool>.Binding
    /// the room the page keeps under its foot over the tab capsule
    let kept: CGFloat
    @State private var s = ListsState.shared
    @State private var adding = ""
    /// the tier whose own strip is open under it (its name, its colour, Remove)
    @State private var tierOpen: Int?
    /// the tier whose strip is drawn: the open one, and the one closing until another opens
    @State private var stripShown: Int?
    /// the open tier's colour under the finger on the wheel (its band shows it; kept when the finger lifts)
    @State private var tierLive: ColourPick?
    /// a thing is being dragged over the bin
    @State private var overBin = false

    private func change(_ f: (inout TierList) -> Void) {
        ListsStore.shared.change { b in if let i = b.tiers.firstIndex(where: { $0.id == t.id }) { f(&b.tiers[i]) } }
    }
    private static func colour(_ n: String) -> Color { ListColours.shade(n) }

    /// its Add has the keys; the page's scroll, to bring it up over them
    @State private var addTyping = false
    @FocusState private var nameTyping: Bool
    /// counted up when a place tapped under Add went in: Add empties (Design/KeptField)
    @State private var addClears = 0
    @State private var pos = ScrollPosition(edge: .top)
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if s.naming || t.name.isEmpty {
                    // (its title shares the row with the bin, 44 and 8 apart)
                    ListNameField(name: t.name, width: w - 52) { v in change { $0.name = v } }
                    .font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                    .focused(naming)
                    .submitLabel(.done)
                    .onSubmit { s.naming = false }
                    // (being named, so its first letter keeps the field: an unnamed tier list opened from the shelf
                    // swapped the field for the title at the first letter and the rest went nowhere, "Sydne")
                    .onAppear { s.naming = true; naming.wrappedValue = true }
                    .onChange(of: naming.wrappedValue) { _, f in if !f { s.naming = false } }
                    .frame(minHeight: 44)
                } else {
                    HStack(alignment: .center, spacing: 8) {
                        Text(t.name).font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                            .lineLimit(2)
                            .frame(minHeight: 44)
                            .onTapGesture { Feel.tap(); s.naming = true }
                            .accessibilityAddTraits([.isHeader, .isButton])
                            .accessibilityHint("Renames it")
                        Spacer(minLength: 0)
                        // THE BIN, by the name: a thing dragged from anywhere and dropped on it is taken out; red while
                        // one is over it
                        Icon5(key: "bin", ink: overBin ? Palette.white : Palette.ink, size: 22)
                            .frame(width: 44, height: 44)
                            .background { Circle().fill(overBin ? Palette.red : .clear) }
                            .animation(Motion.quick, value: overBin)
                            // (its whole circle takes the drop: only the icon's strokes did, and a thing let go on the
                            // bin fell through to the page and stayed)
                            .contentShape(Circle())
                            .onDrop(of: [.plainText], delegate: MoveDrop(targeted: { on in if on != overBin { overBin = on; if on { Feel.tick() } } }) { names in
                                guard let n = names.first else { return false }
                                Feel.lift()
                                withAnimation(Motion.quick) { change { _ = $0.move(n, to: nil) } }
                                return true
                            })
                            // (named for what it is, as Apple names its controls: it was read as an instruction, critic
                            // 17 Dec; with VoiceOver a thing is taken out by its own Remove action)
                            // (an element of its own: only drawn, its name was never read, 24 Dec)
                            .accessibilityElement()
                            .accessibilityLabel("Bin")
                            // (in the column of the circles over it, 16 from the screen's edge where the page's words
                            // keep 24: it stood 8 to their left)
                            .padding(.trailing, -8)
                    }
                }
                // EDGE TO EDGE, FULL COLOUR: each tier's whole row is its colour, from one side of the screen to the
                // other; its letter in line with the title
                // (12 under the title, as a list's title over its rows: the S band sat on the name's descenders)
                Color.clear.frame(height: 12)
                let m = max(0, (Screen.width - w) / 2)
                // (the letters' column, one width for every tier: 52, or as wide as the longest word of a longer name
                // needs at the smaller size, up to 112, so no word is ever broken or shrunk)
                let labelW = Self.tierLabelWidth(t.rows.map(\.t))
                // (bands flush: 2 pt gaps showed the gradient through as muddy lines between them)
                VStack(spacing: 0) {
                    ForEach(Array(t.rows.enumerated()), id: \.offset) { i, r in
                        HStack(alignment: .top, spacing: 0) {
                            // (never shrunk: a letter or two at its size, a longer name at the app's one
                            // smaller size, on up to three lines, the band growing with it)
                            Text(r.t).font(r.t.count <= 2 ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                                // (never cut: the column is wide enough for three lines, and the band grows for more; a name
                                // of three lines touched the band's own edges and ended "after l...", 24 Dec)
                                .multilineTextAlignment(labelW > 52 ? .leading : .center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, r.t.count <= 2 ? 0 : 8)
                                // (a wider column: every name starts on the title's line, the letters too)
                                .frame(width: labelW, alignment: labelW > 52 ? .leading : .center)
                                .frame(minHeight: 52)
                                .contentShape(Rectangle())
                                // (its letter tapped: its own strip opens under it)
                                .onTapGesture {
                                    Feel.tap()
                                    // (what the drawer holds is there before it opens, and stays while it closes)
                                    if tierOpen != i { stripShown = i }
                                    withAnimation(Motion.quick) { tierLive = nil; tierOpen = tierOpen == i ? nil : i }
                                }
                                .accessibilityLabel("Tier \(r.t)")
                                .accessibilityHint("Its name and colour")
                            // (a full tier wraps to more lines, every place in it seen: one line scrolled sideways cut
                            // its second place in half at the screen's edge, 25 Nov)
                            WrapRows(items: r.items, width: w - labelW - 12, measure: chipWidth) { chip($0) }
                                // (4 over and under: a tier holding one row is as tall as an empty one, its places centred on
                                // its letter; at 8 the band grew as its first place landed and the place sat under the letter)
                                .padding(.horizontal, 6).padding(.vertical, r.items.isEmpty ? 0 : 4)
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        }
                        .padding(.horizontal, m)
                        .background(tierOpen == i ? (tierLive?.color ?? Self.colour(t.colour(i))) : Self.colour(t.colour(i)))
                        .padding(.horizontal, -m)
                        .onDrop(of: [.plainText], delegate: MoveDrop { names in
                            guard let n = names.first else { return false }
                            Feel.tap()
                            withAnimation(Motion.quick) { change { _ = $0.move(n, to: .row(i)) } }
                            return true
                        })
                        // A TIER'S OWN STRIP OPENS AS A DRAWER under its band (26 Nov: nothing fades): it slides down out
                        // from under the band, cut at the band's foot (only top and bottom, so the bands still reach the
                        // screen's sides), and back up under it
                        // (drawn whole at once and where it stays, its drawer's height opening from nothing over it and
                        // closing back: moved in, its wheel came squashed onto its bar, the marker outside the wheel, the
                        // name last; and closing, it went at once and the bands rose over nothing)
                        VStack(spacing: 0) {
                            if stripShown == i { tierStrip(i, r).transaction { $0.animation = nil } }
                        }
                        .frame(height: tierOpen == i ? nil : 0, alignment: .top)
                        .mask { Rectangle().padding(.horizontal, -400) }
                        .allowsHitTesting(tierOpen == i)
                        .accessibilityHidden(tierOpen != i)
                    }
                }
                // ADD A TIER (two at least, as many as wanted)
                Button {
                    Feel.tap()
                    withAnimation(Motion.quick) {
                        change { tl in
                            // (to Z: a tenth tier was called "11", 24 Dec)
                            let letters = "SABCDEFGHIJKLMNOPQRTUVWXYZ".map(String.init)
                            let next = letters.first { l in !tl.rows.contains { $0.t == l } } ?? "\(tl.rows.count + 1)"
                            tl.rows.append(TierRow(t: next, items: []))
                        }
                    }
                } label: {
                    Text("Add a tier").font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                // A TIER LIST ON THE MAP: its places, each in its
                // tier's colour, everything else plain, "Viewing" its name
                if !mapPlaces().isEmpty {
                    Button { seeOnMap() } label: {
                        Text("See on the map").font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                // the things not ranked yet
                // (none: no room kept for them, 2 Dec: an empty 68 pt band stood between "Add a tier" and Add; a thing
                // dragged off its tier can be let go anywhere on the page off the tiers, the whole page takes it)
                // (a thing added comes in once the page has moved up for its row: at once it faded in under Add)
                // (named, as a plan's day is, in the page's heading weight: places sat under "See on the map" with
                // nothing saying they were waiting for a tier)
                if !t.pool.isEmpty {
                    Text("Not ranked").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .padding(.top, 16)
                        .accessibilityAddTraits(.isHeader)
                        // (gone at once with its last place: faded where it stood, Add slid up through it)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
                WrapRows(items: t.pool, width: w, measure: chipWidth) { chip($0) }
                    .frame(minHeight: t.pool.isEmpty ? 0 : 52, alignment: .topLeading)
                    .padding(.top, t.pool.isEmpty ? 0 : 4)
                    .contentShape(Rectangle())
                    .onDrop(of: [.plainText], delegate: MoveDrop { names in
                        guard let n = names.first else { return false }
                        withAnimation(Motion.quick) { change { _ = $0.move(n, to: .pool) } }
                        return true
                    })
                // (Return adds and the keys stay for the next one, as a list's Add: they went down after each, and given
                // back at once they dipped and came back on every add; Design/KeptField. Place names as typed:
                // Maroubra went in as "Marubra")
                KeptField(text: $adding, typing: $addTyping, prompt: "Add", clears: addClears) {
                    let n = adding.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return false }
                    // the place of exactly that name when there is one (its flag comes with it), else the words
                    let f = tierFound.first(where: \.whole)
                    tierAdd(f?.name ?? n, cc: f?.cc)
                    return true
                }
                    .keysLiftField("tieradd", typing: addTyping)
                    // (what it finds comes under it: the page lifts again so they stand over the keys)
                    .onChange(of: adding) { if addTyping { NotificationCenter.default.post(name: KeysLift.again, object: nil) } }
                    .onAppear {
                        TownIndex.shared.load(); RegionIndex.shared.load(); ThingIndex.shared.load(); CollectionStore.shared.load()
                        // (the first tier's strip made, closed, with the page: made on the first tap, its making took the
                        // drawer's first tenth of a second and it jumped open)
                        if stripShown == nil, !t.rows.isEmpty { stripShown = 0 }
                    }
                    // (a new row of things pushes Add down: brought up over the keys again once the row has its place;
                    // lifted at once it was lifted for the old page and went half under the keys)
                    .onChange(of: t.pool.count) {
                        guard addTyping else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { NotificationCenter.default.post(name: KeysLift.again, object: nil) }
                    }
                    .frame(minHeight: 44)
                // PLACES FOUND AS YOU TYPE, as under a list's Add (11 Dec: a tier list's Add took words only, no flags,
                // though it ranks places): one tapped goes in with its flag
                ForEach(tierFound, id: \.self) { f in
                    ListFoundRow(f: f)
                        .contentShape(Rectangle())
                        .onTapGesture { tierAdd(f.name, cc: f.cc); addClears += 1 }
                        .accessibilityAddTraits(.isButton)
                        .transition(.identity)
                }
            }
            .frame(width: w, alignment: .leading)
            .padding(.bottom, 16)
        }
        // (let go off the tiers, anywhere on the page: back with the things not ranked; the page itself takes it, so it
        // never has to be taller than what is on it)
        .onDrop(of: [.plainText], delegate: MoveDrop { names in
            guard let n = names.first else { return false }
            withAnimation(Motion.quick) { change { _ = $0.move(n, to: .pool) } }
            return true
        })
        .scrollPosition($pos)
        // (typing in Add, the page grows upward: a new row of things moves what is above it up and Add stays over the
        // keys; it went down behind them for a moment and came back)
        .defaultScrollAnchor(addTyping ? .bottom : nil, for: .sizeChanges)
        // its Add typed in: brought up over the keys (Design/KeysLift)
        // (a tier's name: only as far as it needs, a list of nine tiers has it behind the keys, 24 Dec)
        .keysLiftRoom(kept: kept) { id in if id == "tiername" { KeysLift.line() } else { pos.scrollTo(edge: .bottom) } }
        .scrollBlur()
        .scrollIndicators(.hidden)
        // (the tiers run past the page's margins to the water's edges)
        .scrollClipDisabled()
    }

    /// the tiers' name column: 52 for letters; for a longer name, its longest word at the smaller size and its margins,
    /// and wider where the name would still take more than three lines, up to 112
    static func tierLabelWidth(_ names: [String]) -> CGFloat {
        let base = UIFont.preferredFont(forTextStyle: .subheadline)
        let f = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        let long = names.filter { $0.count > 2 }
        let widest = long.flatMap { $0.split(separator: " ") }
            .map { ($0 as NSString).size(withAttributes: [.font: f]).width }.max() ?? 0
        var wide = min(112, max(52, (widest + 12).rounded(.up)))
        let three = (f.lineHeight * 3.5).rounded()
        while wide < 112, long.contains(where: {
            ($0 as NSString).boundingRect(with: CGSize(width: wide - 2, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                                          attributes: [.font: f], context: nil).height > three
        }) { wide = min(112, wide + 6) }
        return wide
    }
    /// its ranked things that are countries, with their tier's colour: a country of exactly its name (11 Dec: a town's
    /// own country counted too, and a tier list of Sydney's beaches put all Australia on the map in its D tier's red)
    private func mapPlaces() -> [Int: SIMD4<Float>] {
        guard let w = AIContext.map?.world else { return [:] }
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        var out: [Int: SIMD4<Float>] = [:]
        for (i, r) in t.rows.enumerated() {
            let v = ListColours.srgb(t.colour(i))
            let c = SIMD4<Float>(Float(v.x), Float(v.y), Float(v.z), 1)
            for n in r.items {
                let cc = CountryEntity.all.first { fold($0.name) == fold(n) }?.id.lowercased()
                if let cc, let pi = w.placeIndex[cc], out[pi] == nil { out[pi] = c }
            }
        }
        return out
    }
    private func seeOnMap() {
        guard let map = AIContext.map else { return }
        let tints = mapPlaces()
        // (why in words, as a list's: restudy 17 Dec item 9)
        guard !tints.isEmpty else { if let w = AIContext.head?.water { w.refuse("No places in it yet") } else { Feel.refuse() }; return }
        Feel.tap()
        let places = Set(tints.keys)
        map.viewing = MapController.Viewing(name: t.name.isEmpty ? "Tier list" : t.name, places: places,
                                            been: places.filter { map.stamped.contains($0) }.count, tints: tints)
        if let h = AIContext.head, h.mode != .countries { h.mode = .countries }
        NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: 0)
    }

    /// A TIER'S OWN STRIP, under it: its name, its colour from the app's, and Remove (two tiers at least stay)
    @ViewBuilder private func tierStrip(_ i: Int, _ r: TierRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LimitedField(text: r.t, max: 24, set: { v in change { tl in if tl.rows.indices.contains(i) { tl.rows[i].t = v } } }) { words in
            TextField("", text: words, prompt: Text("Name").foregroundStyle(Palette.ink.opacity(0.5)))
                .accessibilityLabel("Name")
                .font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                .submitLabel(.done)
                .focused($nameTyping)
                .keysLiftField("tiername", typing: nameTyping && tierOpen == i)
                .roomToType()
            }
            // ITS COLOUR ON THE APP'S OWN COLOUR WHEEL (23 Oct: no pre-made colours): the band above takes it as the
            // finger moves, kept when it lifts
            ColourPicker(colour: Binding(get: { tierLive ?? ListColours.start(t.colour(i)) }, set: { tierLive = $0 }),
                         // (its own first colour offered, the way back to it: with no colours of yours yet the row under
                         // the bar stood empty, a 48 pt hole above Remove tier)
                         suggested: ListColours.start(TierList.automatic(i)), width: w) { c in
                tierLive = nil
                ColourStore.shared.add(c)
                change { tl in if tl.rows.indices.contains(i) { tl.rows[i].c = ListColours.name(c) } }
            }
            .padding(.vertical, 6)
            if t.rows.count > 2 {
                Button {
                    Feel.lift()
                    let before = ListsStore.shared.book
                    defer { ListsStore.shared.offerUndo("Tier removed", before: before) }
                    withAnimation(Motion.quick) {
                        tierOpen = nil
                        stripShown = nil
                        change { tl in
                            guard tl.rows.indices.contains(i) else { return }
                            // (its things go back to the ones not ranked yet, never lost)
                            tl.pool.append(contentsOf: tl.rows[i].items)
                            tl.rows.remove(at: i)
                        }
                    }
                } label: {
                    Text("Remove tier").font(.body).foregroundStyle(Palette.red)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 8)
    }

    /// what the tier Add finds: places only (no lists, no ready-made sets), none it has already
    private var tierFound: [ListAddRow.Found] {
        guard addTyping else { return [] }
        let have = t.has
        return ListAddRow.find(adding, listID: "", home: ListAddRow.home(Array(t.cc.values))).filter { $0.ref == nil && $0.set == nil && !$0.cc.isEmpty && !have.contains($0.name) }
    }
    private func tierAdd(_ n: String, cc: String?) {
        Feel.tap()
        withAnimation(Motion.quick) {
            change { $0.add([n], country: cc.map { [n: $0] } ?? [:]) }
            adding = ""
        }
    }

    /// a chip's width as chip() draws it: its words at the subheadline size, its flag, its padding
    private func chipWidth(_ n: String) -> CGFloat {
        let tw = (n as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .subheadline)]).width
        return ceil(tw) + 20 + (t.cc[n].flatMap { Flags.square($0.lowercased()) } != nil ? 26 : 0)
    }

    private func chip(_ n: String) -> some View {
        HStack(spacing: 6) {
            // (a place keeps its flag in the tier list)
            if let cc = t.cc[n], Flags.square(cc.lowercased()) != nil {
                FlagSquare(id: cc, side: 20)
            }
            Text(n).font(.subheadline).foregroundStyle(Palette.ink).lineLimit(1)
        }
            .padding(.horizontal, 10).frame(height: 36)
            .background(Palette.cream, in: .rect(cornerRadius: 6))
            // A PLACE TAPPED OPENS IT (26 Sep), as a list's rows do; held, it is dragged
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapFrame { f in if let cc = t.cc[n] { Feel.tap(); PlanPlaces.open(n, cc: cc, from: f) } }
            .draggable(n)
            .contextMenu {
                Button("Remove", role: .destructive) { Passport.afterMenu { removeChip(n) } }
            }
            // RANKED WITHOUT DRAGGING (critic 17 Dec: drag only, so a tier list could not be ranked with VoiceOver): the
            // thing says its tier, and offers each other tier, Not ranked, and Remove as its actions
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(n)
            .accessibilityValue(tierWords(n))
            .accessibilityAddTraits(.isButton)
            .accessibilityActions {
                ForEach(Array(t.rows.enumerated()), id: \.offset) { k, r in
                    if t.slot(of: n) != .row(k) {
                        Button("Move to tier " + (r.t.isEmpty ? "\(k + 1)" : r.t)) { moveChip(n, to: .row(k)) }
                    }
                }
                if t.slot(of: n) != .pool { Button("Not ranked") { moveChip(n, to: .pool) } }
                Button("Remove") { removeChip(n) }
            }
    }
    private func tierWords(_ n: String) -> String {
        guard case .row(let k)? = t.slot(of: n), t.rows.indices.contains(k) else { return "Not ranked" }
        // (as its tier's own heading is read: "Tier S")
        return "Tier " + (t.rows[k].t.isEmpty ? "\(k + 1)" : t.rows[k].t)
    }
    private func moveChip(_ n: String, to slot: TierList.Slot) {
        Feel.tap()
        withAnimation(Motion.quick) { change { _ = $0.move(n, to: slot) } }
        UIAccessibility.post(notification: .announcement, argument: n + ", " + tierWords(n))
    }
    private func removeChip(_ n: String) {
        Feel.lift()
        let before = ListsStore.shared.book
        withAnimation(Motion.quick) { change { _ = $0.move(n, to: nil) } }
        ListsStore.shared.offerUndo(ListsStore.removedWords(n), before: before)
    }
}

/// THINGS IN ROWS THAT WRAP, EACH KNOWING ITS ROW (11 Dec: a thing taken out of the middle slid every one after it
/// diagonally from row to row, their words passing over each other): one that keeps its row slides along it; one that
/// changes row goes from where it was and fades in where it goes, once the others have moved
struct WrapRows<Content: View>: View {
    let items: [String]
    let width: CGFloat
    var spacing: CGFloat = 6
    let measure: (String) -> CGFloat
    @ViewBuilder let content: (String) -> Content
    private var rows: [[String]] {
        var out: [[String]] = [], row: [String] = [], x: CGFloat = 0
        for n in items {
            let s = measure(n)
            // (2 pt to spare: a word measured a hair short never runs past the edge)
            if !row.isEmpty, x + s + 2 > width { out.append(row); row = []; x = 0 }
            row.append(n); x += s + spacing
        }
        if !row.isEmpty { out.append(row) }
        return out
    }
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, names in
                HStack(spacing: spacing) {
                    ForEach(names, id: \.self) { n in
                        content(n).transition(.asymmetric(
                            insertion: .opacity.animation(Motion.reduce ? nil : .smooth(duration: 0.2).delay(0.14)),
                            // (gone at once: fading, the one sliding in along the row passed over its words)
                            removal: .identity))
                    }
                }
            }
        }
    }
}

/// A PLAN'S DAYS on the shelf: a cell for each of its days (up to three weeks, seven across), filled where something is
/// planned that day; a plan of no days yet (someday) one empty week
struct PlanDays: View {
    let plan: Plan
    var body: some View {
        let days = Array(plan.days.prefix(21))
        let cols = 7, side: CGFloat = 5, gap: CGFloat = 1.5
        // (always at least a week, so a plan of no days or one day still reads as days and not as a speck)
        let shown = max(cols, days.count)
        let rows = max(1, Int(ceil(Double(shown) / Double(cols))))
        VStack(alignment: .leading, spacing: gap) {
            ForEach(0 ..< rows, id: \.self) { r in
                HStack(spacing: gap) {
                    ForEach(0 ..< cols, id: \.self) { c in
                        let i = r * cols + c
                        if i < shown {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(Palette.ink.opacity(i < days.count && !days[i].items.isEmpty ? 1 : 0.15))
                                .frame(width: side, height: side)
                        } else { Color.clear.frame(width: side, height: side) }
                    }
                }
            }
        }
        .frame(width: 46, height: 28, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// A TIER LIST'S COVER: its tiers in full colour, flush, top tier first, the tile's whole square (as its page shows them),
/// and in each tier what is ranked there, as on its page: a place its flag, anything else a little cream chip (11 Dec:
/// two tier lists on the shelf had the same five stripes, and only their names told them apart)
struct TierBandsCover: View {
    let tiers: TierList
    var body: some View {
        let n = max(1, min(tiers.rows.count, 8))
        GeometryReader { g in
            let bandH = g.size.height / CGFloat(n)
            // (a mark six tenths of its band, its gaps a fifth of the mark: the page's chip on its band, small)
            let side = (bandH * 0.6).rounded()
            let gap = max(3, (side / 5).rounded())
            let fits = max(0, Int((g.size.width - 2 * gap * 2 + gap) / (side + gap)))
            VStack(spacing: 0) {
                ForEach(0 ..< n, id: \.self) { i in
                    let v = ListColours.srgb(tiers.colour(i))
                    let items = tiers.rows.indices.contains(i) ? Array(tiers.rows[i].items.prefix(fits)) : []
                    HStack(spacing: gap) {
                        ForEach(items, id: \.self) { t in
                            if let cc = tiers.cc[t], Flags.square(cc.lowercased()) != nil {
                                FlagSquare(id: cc, side: side)
                            } else {
                                // (its first letter, as its chip on the page is its words: a bare cream square read as empty)
                                Text(String(t.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                                    .font(.system(size: side * 0.5, weight: .semibold)).foregroundStyle(Palette.ink)
                                    .frame(width: side, height: side)
                                    .background(Palette.cream, in: RoundedRectangle(cornerRadius: side * 0.25, style: .continuous))
                            }
                        }
                    }
                    .padding(.horizontal, gap * 2)
                    .frame(width: g.size.width, height: bandH, alignment: .leading)
                    .background(Color(red: v.x, green: v.y, blue: v.z))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A PLAN'S COVER while it has no places: its first month as its page draws it, small, as a calendar's month widget
/// is: the month's name, the week's letters, the days' numbers (50% ink), the plan's days under one black shape with
/// white numbers, a day with something planned in semibold. A trip running on past the month runs off the cover's
/// edge, as on the page. A someday plan: its own days only, numbered from 1, no weekdays (it has none yet), its name
/// where a month's stands.
/// (a row of pale squares with one black one read as a loading bar, not a plan)
struct PlanCalendarCover: View {
    let plan: Plan
    private static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    var body: some View {
        let cal = Self.utc
        let dated = !plan.start.isEmpty && PlanDates.date(plan.start) != nil
        // the month shown: the one the plan starts in (first-of-month key), or none for a someday plan
        let first: String? = dated ? PlanDates.date(plan.start).map { d in
            var c = cal.dateComponents([.year, .month], from: d); c.day = 1
            return PlanDates.key(cal.date(from: c) ?? d) } : nil
        let firstDate = first.flatMap { PlanDates.date($0) }
        let n = firstDate.flatMap { cal.range(of: .day, in: .month, for: $0)?.count } ?? max(1, min(28, plan.days.count))
        let lead = firstDate.map { Week.column(cal.component(.weekday, from: $0)) } ?? 0
        let rows = Int(ceil(Double(lead + n) / 7))
        let f = Dates.f("LLLL")
        // a cell's day: in the plan, and planned
        let inPlan: (Int) -> Bool = { i in
            guard let first else { return i < plan.days.count }
            let k = PlanDates.key(first, i)
            return k >= plan.start && k <= plan.end
        }
        let planned: (Int) -> Bool = { i in
            let j = first.map { PlanDates.length(plan.start, PlanDates.key($0, i)) - 1 } ?? i
            return inPlan(i) && plan.days.indices.contains(j) && !plan.days[j].items.isEmpty
        }
        GeometryReader { g in
            let w = g.size.width, pad = (w * 0.1).rounded()
            let cw = (w - 2 * pad) / 7
            let head = (w * 0.085).rounded(), letters = (w * 0.055).rounded(), num = (w * 0.06).rounded()
            let rh = min(cw * 0.92, (g.size.height - 2 * pad - head * 1.5 - letters * 1.8) / CGFloat(rows))
            let gridH = rh * CGFloat(rows)
            // (placed as a five-week month is, so every cover's name stands at one height on the shelf)
            let total = head * 1.5 + letters * 1.8 + rh * CGFloat(max(rows, 5))
            VStack(alignment: .leading, spacing: 0) {
                Text(first == nil ? "Someday" : f.string(from: firstDate ?? Date()))
                    .font(.system(size: head, weight: .semibold)).foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .frame(height: head * 1.5, alignment: .top)
                HStack(spacing: 0) {
                    ForEach(Array(Week.letters.enumerated()), id: \.offset) { _, l in
                        Text(l).font(.system(size: letters)).foregroundStyle(Palette.ink.opacity(0.5)).frame(width: cw)
                    }
                }
                .opacity(first == nil ? 0 : 1)
                .frame(height: letters * 1.8, alignment: .top)
                ZStack(alignment: .topLeading) {
                    // THE PLAN'S DAYS AS ONE SHAPE, as its page draws them (PlanMonths): a rectangle a week, melted
                    let rects: [CGRect] = (0 ..< rows).compactMap { r in
                        let cells = (0 ..< 7).map { c -> Int? in let i = r * 7 + c - lead; return i >= 0 && i < n ? i : nil }
                        let on = cells.map { $0.map(inPlan) ?? false }
                        guard let lo = on.firstIndex(of: true), let hi = on.lastIndex(of: true) else { return nil }
                        let openL = first != nil && cells[..<lo].allSatisfy { $0 == nil } && (cells[lo].map { PlanDates.key(first!, $0) > plan.start } ?? false)
                        let openR = first != nil && cells[(hi + 1)...].allSatisfy { $0 == nil } && (cells[hi].map { PlanDates.key(first!, $0) < plan.end } ?? false)
                        let x0 = openL ? -pad - 8 : CGFloat(lo) * cw + 1
                        let x1 = openR ? w - pad + 8 : CGFloat(hi + 1) * cw - 1
                        return CGRect(x: x0, y: CGFloat(r) * rh + 1, width: x1 - x0, height: rh - 2)
                    }
                    DayGoo(rects: rects, soft: 1.2, corner: (rh - 2) / 2, ink: Palette.ink)
                    VStack(spacing: 0) {
                        ForEach(0 ..< rows, id: \.self) { r in
                            HStack(spacing: 0) {
                                ForEach(0 ..< 7, id: \.self) { c in
                                    let i = r * 7 + c - lead
                                    if i >= 0 && i < n {
                                        Text("\(i + 1)").font(.system(size: num, weight: planned(i) ? .semibold : .regular).monospacedDigit())
                                            .foregroundStyle(inPlan(i) ? Palette.white : Palette.ink.opacity(0.5))
                                            .frame(width: cw, height: rh)
                                    } else { Color.clear.frame(width: cw, height: rh) }
                                }
                            }
                        }
                    }
                }
                .frame(width: cw * 7, height: gridH, alignment: .topLeading)
            }
            .padding(.horizontal, pad)
            .padding(.top, max(pad, (g.size.height - total) / 2))
            .frame(width: w, height: g.size.height, alignment: .topLeading)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

/// A TIER LIST on the shelf: its tiers' colours as thin bands, top tier first
struct TierStrip: View {
    let tiers: TierList
    var body: some View {
        VStack(spacing: 1.5) {
            ForEach(0 ..< min(tiers.rows.count, 6), id: \.self) { i in
                let v = ListColours.srgb(tiers.colour(i))
                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(Color(red: v.x, green: v.y, blue: v.z))
            }
        }
        .frame(width: 46, height: 28)
        .accessibilityHidden(true)
    }
}

/// THE KINDS' WHEEL (the Map's mode wheel, the Lists tab's four kinds): one black square in the middle of the top row,
/// whichever kind you are on, as the Map's is one black circle. Turned, never tapped: while you turn it the kinds ride
/// the rim in their own shapes, the one coming to the top fills in as far as it has come, a tick at each kind it
/// passes, a click when it lands, the kind's name under it while you hold it.
struct ListsWheel: View {
    @Bindable var s: ListsState
    @State private var at: CGFloat = 0
    @State private var dragging = false
    @State private var startAt: CGFloat = 0
    @State private var lastTick = 0
    @State private var reveal: CGFloat = 0
    private let step: CGFloat = 35

    var body: some View {
        ZStack {
            WheelFace(at: at, reveal: reveal, ink: Palette.ink, keys: ListsState.kinds)
                .allowsHitTesting(false)
            let i = Int(at.rounded()).clamped(0, 3)
            let name = ListsState.words[i]
            VStack(spacing: 0) {
                Color.clear.frame(width: 1, height: 100 + 28)
                Text(dragging ? name : String(repeating: "\u{2002}", count: name.count))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .fixedSize()
                    .contentTransition(.rolling(dragging ? Double(i + 1) : 0))
                    .animation(Motion.quick, value: dragging ? i + 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(width: 200, height: 200, alignment: .top)
            .allowsHitTesting(false)
        }
        .frame(width: 88, height: 44)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { g in turn(g.translation.width) }
                .onEnded { g in letGo(g.predictedEndTranslation.width - g.translation.width) }
        )
        .onAppear { at = CGFloat(s.kind); lastTick = s.kind }
        .onChange(of: s.kind) { _, k in
            if Int(at.rounded()) != k && !dragging {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { at = CGFloat(k) }
            }
        }
        .onChange(of: s.testDial) { _, v in
            withAnimation(Motion.chrome) {
                if let v { dragging = true; reveal = 1; at = v } else { dragging = false; reveal = 0; at = CGFloat(s.kind) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Kind")
        .accessibilityValue(ListsState.words[s.kind])
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: choose(min(3, s.kind + 1))
            case .decrement: choose(max(0, s.kind - 1))
            @unknown default: break
            }
        }
    }

    private func turn(_ dx: CGFloat) {
        if !dragging {
            withAnimation(Motion.quick) { dragging = true; reveal = 1 }
            startAt = at
        }
        var v = startAt - dx / step
        if v < 0 { v = -Flow.rubber(-v, 0.5) }
        if v > 3 { v = 3 + Flow.rubber(v - 3, 0.5) }
        at = v
        let i = Int(v.rounded()).clamped(0, 3)
        if i != lastTick { lastTick = i; Feel.tick() }
    }
    private func letGo(_ fling: CGFloat) {
        guard dragging else { return }
        let projected = at - fling / step * 0.3
        choose(Int(projected.rounded()).clamped(0, 3))
        withAnimation(Motion.quick) { dragging = false }
        withAnimation(Motion.chrome.delay(0.12)) { reveal = 0 }
    }
    private func choose(_ i: Int) {
        let changed = i != s.kind
        withAnimation(Motion.quick) { s.kind = i; s.query = "" }
        lastTick = i
        withAnimation(Motion.chrome) { at = CGFloat(i) }
        if changed { Feel.notch() }
    }
}

/// A LIST'S COVER until covers come: the flags of its first four countries side by side, each cropped to its share,
/// a soft white rising from the foot so words sit on it. It fills whatever it is given and never sets its own size.
struct ListCover: View {
    let ccs: [String]
    var world: World? = nil
    /// its places, "name|cc": each dot at its own town or sight where one is found, else its country's middle
    var spots: [String] = []
    @State private var img: UIImage?
    /// the cover before this one, whole under it while it fades in (both fading at once went pale halfway, 25 Dec)
    @State private var under: UIImage?
    /// nothing to draw it from
    @State private var none = false
    @Environment(\.displayScale) private var scale

    private func now(_ size: CGSize) -> UIImage? {
        img ?? ListMapCovers.cached(ccs, spots: spots, size: size) ?? ListMapCovers.similar(ccs, spots: spots, size: size)
    }

    var body: some View {
        GeometryReader { g in
            ZStack {
                // (its place is the map's own sea from the first frame: a list opened by a link had a hole over its name
                // until its first map was drawn, and the map popped into it, 25 Dec)
                if !none { ListOwnMap.ground }
                if let under { Image(uiImage: under).resizable().scaledToFill() }
                // (a cover already made shows from its first frame: it was blank until its task ran, 21 Nov)
                if let shown = now(g.size) {
                    Image(uiImage: shown).resizable().scaledToFill()
                        // (a place added or taken out: the old cover stays until the new one is drawn and the new one
                        // fades in over it; the cover stood blank for half a second and then popped in, 11 Dec)
                        .id(ObjectIdentifier(shown))
                        .transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
            // (made again once the towns' and sights' indexes have come: their dots move to their own places)
            .task(id: ccs.joined(separator: ",") + "|" + spots.joined(separator: ",") + "|\(Int(g.size.width))x\(Int(g.size.height))"
                  + ListMapCovers.readyMark) {
                let was = now(g.size)
                var next = ListMapCovers.cached(ccs, spots: spots, size: g.size)
                // (drawn once, its dots in their own places: begun before the indexes were in, it was drawn again a
                // second later. This task starts over as each comes; after two seconds it is drawn without them)
                if next == nil, !spots.isEmpty, !(TownIndex.shared.ready && ThingIndex.shared.ready) {
                    try? await Task.sleep(for: .seconds(2))
                    if Task.isCancelled { return }
                }
                if next == nil { next = await ListMapCovers.image(ccs, spots: spots, world: world, size: g.size, scale: scale) }
                if Task.isCancelled { return }
                none = next == nil && was == nil
                guard let next, next !== img else { return }
                // (the one on show already)
                if next === was { img = next; return }
                under = was
                withAnimation(.smooth(duration: 0.4)) { img = next }
            }
        }
        .accessibilityHidden(true)
        .onAppear { if !spots.isEmpty { TownIndex.shared.load(); ThingIndex.shared.load() } }
    }
}

/// A LIST'S COVER FROM THE APP'S OWN MAP (2 Dec): the world's relief in the Map tab's own inks (its flat blue sea, a
/// paler shelf along the coasts, its grey-white land shaded from the north-west), on Apple's flat map's grid so the
/// framing stays one, with a small black dot on each place
nonisolated enum ListOwnMap {
    /// its sea, under a cover on its way
    static let ground = Color(.sRGB, red: 0.651, green: 0.804, blue: 0.949)
    /// frame: x, y, width, height in Apple's map points; dots in the same
    /// `details`: countries' finer relief (the Map tab's own, eight times the world's), read inside their boxes
    /// THE COUNTRIES' OUTLINES IN A FRAME, as the Map tab draws its borders (11 Dec: a cover all land had nothing on it
    /// but a dot; with its borders it is a piece of the map you know): each country's rings that cross the frame, in
    /// Apple's map points, broken where a ring crosses the date line
    /// `wide`: the picture's width in points (what is nearer to the point before than a seventh of one is left out)
    static func borders(_ world: World, in cover: MKMapRect, wide: CGFloat) -> [[SIMD2<Double>]] {
        var lo = SIMD2<Float>(.infinity, .infinity), hi = SIMD2<Float>(-.infinity, -.infinity)
        for fx in [0.0, 0.5, 1.0] {
            for fy in [0.0, 0.5, 1.0] {
                let c = MKMapPoint(x: cover.minX + cover.width * fx, y: cover.minY + cover.height * fy).coordinate
                let q = EqualEarth.project(lon: c.longitude, lat: c.latitude)
                lo = simd_min(lo, q); hi = simd_max(hi, q)
            }
        }
        var lines: [[SIMD2<Double>]] = []
        let fine = (hi.x - lo.x) / Float(max(1, wide)) / 7
        for r in world.rings where r.unit >= 0 && r.box.x <= hi.x && r.box.z >= lo.x && r.box.y <= hi.y && r.box.w >= lo.y {
            var line: [SIMD2<Double>] = [], first: SIMD2<Double>?, broke = false
            var kept: SIMD2<Float>?
            for j in r.start ..< r.start + r.count {
                let p = SIMD2<Float>(Float(world.points[j].x), Float(world.points[j].y))
                if let k = kept, j < r.start + r.count - 1, abs(p.x - k.x) < fine, abs(p.y - k.y) < fine { continue }
                kept = p
                let ll = EqualEarth.unproject(SIMD2(Double(p.x), Double(p.y)))
                let m = MKMapPoint(CLLocationCoordinate2D(latitude: max(-85, min(85, ll.lat)), longitude: ll.lon))
                if first == nil { first = SIMD2(m.x, m.y) }
                if let last = line.last, abs(m.x - last.x) > MKMapSize.world.width / 2 { lines.append(line); line = []; broke = true }
                line.append(SIMD2(m.x, m.y))
            }
            // (closed back to the ring's own start, never a piece's: the last piece of a ring cut at the date line was
            // closed on itself, a straight line across Mongolia)
            if !broke, let f = first { line.append(f) }
            if line.count > 1 { lines.append(line) }
        }
        return lines
    }

    static func draw(_ frame: SIMD4<Double>, dots: [SIMD2<Double>], size: CGSize, scale: CGFloat,
                     details: [ReliefDetail] = [], borders: [[SIMD2<Double>]] = []) -> UIImage? {
        guard let r = BadgeFlat.relief else { return nil }
        let W = max(8, Int(size.width * scale)), H = max(8, Int(size.height * scale))
        var z = [Double](repeating: 0, count: W * H)
        // (a column has one longitude and a row one latitude: asked for at every dot, a cover took seconds)
        let lons = (0 ..< W).map { MKMapPoint(x: frame.x + frame.z * (Double($0) + 0.5) / Double(W), y: frame.y).coordinate.longitude }
        let lats = (0 ..< H).map { MKMapPoint(x: frame.x, y: frame.y + frame.w * (Double($0) + 0.5) / Double(H)).coordinate.latitude }
        r.bytes.withUnsafeBytes { b in
            for j in 0 ..< H {
                for i in 0 ..< W { z[j * W + i] = BadgeFlat.height(r, b, lon: lons[i], lat: lats[j]) }
            }
        }
        // (close up, a country's own finer heights where it has them: from the world's alone a city's cover was a
        // soft coast on flat grey land)
        for d in details {
            d.bytes.withUnsafeBytes { b in
                for j in 0 ..< H {
                    for i in 0 ..< W {
                        let c = (longitude: lons[i], latitude: lats[j])
                        // (eased in over its box's outer twentieth, never a straight seam where it stops)
                        if let e = height(d, b, lon: c.longitude, lat: c.latitude) {
                            let u = min(c.longitude - d.west, d.east - c.longitude) / (d.east - d.west)
                            let v = min(c.latitude - d.south, d.north - c.latitude) / (d.north - d.south)
                            let t = min(1, min(u, v) / 0.05)
                            z[j * W + i] += (e - z[j * W + i]) * t
                        }
                    }
                }
            }
        }
        // (metres one point spans, at the frame's middle)
        let mid = MKMapPoint(x: frame.x + frame.z / 2, y: frame.y + frame.w / 2)
        let metres = frame.z / Double(W) * MKMetersPerMapPointAtLatitude(mid.coordinate.latitude)
        let lift = min(30, max(4, metres / 420))
        let light = simd_normalize(SIMD3<Double>(-1, -1, 1.35))
        // (the map's own inks of 10 Dec: its paler sea, A6CDF2, the shelf its shallows, the land neutral white to grey;
        // the cover's land was a cool lavender the map never had, and its sea the wish's blue)
        let sea = SIMD3(0.651, 0.804, 0.949), shelf = SIMD3(0.755, 0.863, 0.965)
        let landLight = SIMD3(0.975, 0.975, 0.97), land = SIMD3(0.90, 0.90, 0.895), landDeep = SIMD3(0.56, 0.56, 0.56)
        var px = [UInt8](repeating: 255, count: W * H * 4)
        for j in 0 ..< H {
            for i in 0 ..< W {
                let k = j * W + i, e = z[k]
                func at(_ a: Int, _ b: Int) -> Double { z[min(H - 1, max(0, b)) * W + min(W - 1, max(0, a))] }
                var c: SIMD3<Double>
                if e > 0 {
                    let dx = (at(i + 1, j) - at(i - 1, j)) / (2 * metres) * lift
                    let dy = (at(i, j + 1) - at(i, j - 1)) / (2 * metres) * lift
                    let n = simd_normalize(SIMD3<Double>(-dx, -dy, 1))
                    let lit = max(0, simd_dot(n, light)) / simd_dot(SIMD3(0, 0, 1), light)
                    c = lit >= 1 ? simd_mix(land, landLight, SIMD3(repeating: min(1, (lit - 1) * 2.2)))
                                 : simd_mix(landDeep, land, SIMD3(repeating: max(0, lit)))
                } else {
                    // (the shelf: the first 200 m down, fading into the open sea's blue)
                    c = simd_mix(shelf, sea, SIMD3(repeating: min(1, max(0, -e / 200))))
                }
                px[k * 4] = UInt8(max(0, min(255, c.x * 255)))
                px[k * 4 + 1] = UInt8(max(0, min(255, c.y * 255)))
                px[k * 4 + 2] = UInt8(max(0, min(255, c.z * 255)))
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: space,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let f = UIGraphicsImageRendererFormat(); f.scale = scale; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            UIImage(cgImage: img, scale: scale, orientation: .up).draw(in: CGRect(origin: .zero, size: size))
            let g = ctx.cgContext
            // (the borders a hairline of ink, as the Map tab's)
            g.setStrokeColor(UIColor.black.withAlphaComponent(0.3).cgColor)
            g.setLineWidth(0.6); g.setLineJoin(.round)
            for l in borders {
                for (n, d) in l.enumerated() {
                    let p = CGPoint(x: (d.x - frame.x) / frame.z * size.width, y: (d.y - frame.y) / frame.w * size.height)
                    if n == 0 { g.move(to: p) } else { g.addLine(to: p) }
                }
            }
            g.strokePath()
            g.setFillColor(UIColor.black.cgColor)
            let q = dotR(size)
            for d in dots {
                let p = CGPoint(x: (d.x - frame.x) / frame.z * size.width, y: (d.y - frame.y) / frame.w * size.height)
                g.fillEllipse(in: CGRect(x: p.x - q, y: p.y - q, width: 2 * q, height: 2 * q))
            }
        }
    }
}

extension ListOwnMap {
    /// a dot's radius: 2.5 pt on a tile, less on a row's little picture (at 56 pt a tile's dots ran into one blot, 25 Dec)
    nonisolated static func dotR(_ size: CGSize) -> CGFloat { min(2.5, max(1.5, size.width / 36)) }
    /// metres at a longitude and latitude from a country's finer relief, read between its points as the world's is;
    /// nil outside its box
    nonisolated static func height(_ d: ReliefDetail, _ b: UnsafeRawBufferPointer, lon: Double, lat: Double) -> Double? {
        guard lon >= d.west, lon <= d.east, lat >= d.south, lat <= d.north else { return nil }
        let w = d.width, h = d.height
        let x = min(Double(w) - 1.001, max(0, (lon - d.west) / (d.east - d.west) * Double(w) - 0.5))
        let y = min(Double(h) - 1.001, max(0, (d.north - lat) / (d.north - d.south) * Double(h) - 0.5))
        let x0 = Int(x), y0 = Int(y), fx = x - Double(x0), fy = y - Double(y0)
        func at(_ px: Int, _ py: Int) -> Double {
            let i = (py * w + px) * 2
            return b[i + 1] > 0 ? BadgeFlat.rise[Int(b[i + 1])] : BadgeFlat.fall[Int(b[i])]
        }
        let a = at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx
        let c = at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx
        return a * (1 - fy) + c * fy
    }
}

/// THE LISTS' MAP COVERS: Apple's own map, its realistic land and its relief, framed on the countries a list holds,
/// made once a size and kept; no names, no places of interest, nothing drawn over it
@MainActor
enum ListMapCovers {
    private static var cache: [String: UIImage] = [:]
    private static func key(_ ccs: [String], _ spots: [String], _ size: CGSize) -> String {
        ccs.sorted().joined(separator: ",") + "|" + spots.joined(separator: ",") + "|\(Int(size.width))x\(Int(size.height))"
            + readyMark
    }
    /// which of the indexes a place's dot is found in had come when a cover was drawn: each on its own (11 Dec: as one
    /// mark for both, the towns' alone coming changed the dots but not the cover's name, and a tile drawn at launch kept
    /// every place at its country's middle while the list's own page had them on the coast)
    static var readyMark: String { (TownIndex.shared.ready ? "|t" : "") + (ThingIndex.shared.ready ? "|s" : "") }
    static func cached(_ ccs: [String], spots: [String] = [], size: CGSize) -> UIImage? {
        if let c = cache[key(ccs, spots, size)] { return c }
        // (a cover finished in an earlier run, from the phone's caches: after every launch the covers were drawn again,
        // and one with places across the world stood a blank pale square for seconds before its map came)
        let b = base(ccs, spots, size)
        if let c = cache[b] { return c }
        // (looked for once a run: the tiles ask in every drawing of the shelf)
        guard !missed.contains(b) else { return nil }
        guard let u = diskURL(b), let img = UIImage(contentsOfFile: u.path) else { missed.insert(b); return nil }
        cache[b] = img
        return img
    }
    private static var missed: Set<String> = []
    /// a cover's name without which indexes had come: the one kept on disk is the one drawn with both
    private static func base(_ ccs: [String], _ spots: [String], _ size: CGSize) -> String {
        "v1|" + ccs.sorted().joined(separator: ",") + "|" + spots.joined(separator: ",") + "|\(Int(size.width))x\(Int(size.height))"
            // (a little picture's smaller dots: not the one kept before them)
            + (ListOwnMap.dotR(size) < 2.5 ? "|d" : "")
    }
    private static func diskURL(_ base: String) -> URL? {
        var h: UInt64 = 0xcbf29ce484222325
        for b in base.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("covers-2", isDirectory: true).appendingPathComponent(String(h, radix: 16) + ".png")
    }
    /// a cover just drawn: kept for this run, and on disk once its dots stand at their own places (`whole`: both indexes
    /// had come WHEN ITS PLACES WERE LOOKED UP; asked only as it was done, a cover begun a moment before they came was
    /// kept for good with Telavi in the middle of Georgia, 24 Dec)
    private static func keep(_ img: UIImage, _ k: String, _ ccs: [String], _ spots: [String], _ size: CGSize, whole: Bool) {
        cache[k] = img
        guard whole else { return }
        let b = base(ccs, spots, size)
        cache[b] = img
        guard let u = diskURL(b), let png = img.pngData() else { return }
        Task.detached(priority: .utility) {
            let dir = u.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? png.write(to: u, options: .atomic)
            // (the covers kept before, some with their dots in the wrong place: gone)
            try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().appendingPathComponent("covers", isDirectory: true))
        }
    }
    /// the same cover already drawn at another size of the same shape, to show at once while this size is drawn (11 Dec:
    /// a new list's own page showed a blank square beside its name for seconds, its shelf tile's world already drawn)
    static func similar(_ ccs: [String], spots: [String] = [], size: CGSize) -> UIImage? {
        guard size.width > 4, size.height > 4 else { return nil }
        let head = ccs.sorted().joined(separator: ",") + "|" + spots.joined(separator: ",") + "|"
        let aspect = size.width / size.height
        // (a bigger one made small, never a small one blown up: the details' little picture stood on the shelf with
        // dots three times their size, 24 Dec)
        return cache.filter { k, v in
            k.hasPrefix(head) && v.size.height > 0 && abs(v.size.width / v.size.height - aspect) < 0.02 && v.size.width >= size.width * 0.9
        }.min { $0.value.size.width < $1.value.size.width }?.value
    }

    /// A PLACE OF A LIST, WHERE IT IS: a town of that name in that country, else a sight of exactly that name there,
    /// else nil (its country's middle)
    static func spot(_ name: String, _ cc: String) -> CLLocationCoordinate2D? {
        // (a town of some size: "Pasta" in a list of dishes is not the hamlet of Pasta near Turin)
        if let t = ListTicks.town(name, cc) { return CLLocationCoordinate2D(latitude: t.lat, longitude: t.lon) }
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        if ThingIndex.shared.ready, let h = ThingIndex.shared.hits(name, open: cc, limit: 6, near: false)
            .first(where: { $0.file.lowercased() == cc.lowercased() && fold($0.name) == fold(name) }) {
            return CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon)
        }
        return nil
    }

    /// the covers being drawn, so two tiles of the same cover wait for one drawing (11 Dec: three new lists on a shelf
    /// drew the same world three times side by side, three seconds each)
    private static var drawing: [String: Task<UIImage?, Never>] = [:]
    static func image(_ ccs: [String], spots: [String] = [], world: World?, size: CGSize, scale: CGFloat) async -> UIImage? {
        let k = key(ccs, spots, size)
        if let c = cache[k] { return c }
        if TownIndex.shared.ready, ThingIndex.shared.ready, let c = cached(ccs, spots: spots, size: size) { return c }
        if let t = drawing[k] { return await t.value }
        let t = Task { await make(ccs, spots: spots, world: world, size: size, scale: scale, k: k) }
        drawing[k] = t
        let out = await t.value
        drawing[k] = nil
        return out
    }
    private static func make(_ ccs: [String], spots: [String], world: World?, size: CGSize, scale: CGFloat, k: String) async -> UIImage? {
        guard let world, size.width > 4, size.height > 4 else { return nil }
        let whole = TownIndex.shared.ready && ThingIndex.shared.ready
        // the countries' frames, as Apple's map points (the frames are in our own map's units: Equal Earth)
        var rect = MKMapRect.null
        var mids: [CLLocationCoordinate2D] = []
        var frames: [String: MKMapRect] = [:], midOf: [String: CLLocationCoordinate2D] = [:]
        // (the countries of all its places, not only the first four: the Wishlist's Madagascar and Namibia had no dot)
        var all = ccs.map { $0.lowercased() }
        for s in spots { if let c = s.split(separator: "|").last.map({ String($0).lowercased() }), !all.contains(c) { all.append(c) } }
        for cc in all {
            guard let i = world.placeIndex[cc.lowercased()] ?? world.placeIndex[cc], let f = world.frame(of: i) else { continue }
            let m = EqualEarth.unproject(SIMD2(Double(f.x + f.z) / 2, Double(f.y + f.w) / 2))
            let mid = CLLocationCoordinate2D(latitude: max(-80, min(80, m.lat)), longitude: m.lon)
            mids.append(mid); midOf[cc.lowercased()] = mid
            var r = MKMapRect.null
            for q in [SIMD2(f.x, f.y), SIMD2(f.z, f.w)] {
                let ll = EqualEarth.unproject(SIMD2(Double(q.x), Double(q.y)))
                // (framed between 60 S and 78 N, where people are: Chile's frame down to its Antarctic claim made a list
                // of Portugal, Peru and Chile so tall the cover was capped at the world's width and cut Portugal off its
                // top, 25 Nov)
                let p = MKMapPoint(CLLocationCoordinate2D(latitude: max(-60, min(78, ll.lat)), longitude: ll.lon))
                r = r.union(MKMapRect(origin: p, size: MKMapSize(width: 0, height: 0)))
            }
            frames[cc.lowercased()] = r
            rect = rect.union(r)
        }
        // A LIST WITH NOTHING IN IT YET (a new account's Wishlist, a list just made): the whole world where people are,
        // no dots, so its tile is a map like every other list's and not an empty pane of glass that reads as broken
        if all.isEmpty, spots.isEmpty {
            let a = MKMapPoint(CLLocationCoordinate2D(latitude: 78, longitude: -180))
            let b = MKMapPoint(CLLocationCoordinate2D(latitude: -60, longitude: 180))
            rect = MKMapRect(x: 0, y: a.y, width: MKMapSize.world.width, height: b.y - a.y)
        }
        guard !rect.isNull else { return nil }
        // (each place at its own town or sight where found; a country of none of them keeps its middle)
        if !spots.isEmpty {
            var placed: [CLLocationCoordinate2D] = [], placedCC = Set<String>(), seen = Set<String>()
            for s in spots.prefix(40) {
                let parts = s.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2, seen.insert(s.lowercased()).inserted else { continue }
                if let c = spot(parts[0], parts[1]) { placed.append(c); placedCC.insert(parts[1].lowercased()) }
            }
            let rest = all.filter { !placedCC.contains($0) }
            mids = placed + rest.compactMap { midOf[$0] }
            // (framed on the places themselves, and on the whole of a country only where nothing in it is placed: a
            // list of Vladivostok framed on all of Russia ended in the north, Vladivostok under its edge)
            if !placed.isEmpty {
                rect = .null
                for m in placed { rect = rect.union(MKMapRect(origin: MKMapPoint(m), size: MKMapSize(width: 0, height: 0))) }
                for cc in rest { if let r = frames[cc] { rect = rect.union(r) } }
            }
        }
        // room round them, and the cover's own shape (never stretched)
        let aspect = size.width / size.height
        // (a sixtieth of the world at the least was some 8° across: one place inland was a blank square with a dot;
        // a twenty-fourth holds a coast or a neighbour round it)
        var w = max(rect.size.width, MKMapSize.world.width / 24) * 1.4, h = max(rect.size.height, MKMapSize.world.height / 24) * 1.4
        if w / h < aspect { w = h * aspect } else { h = w / aspect }
        if w > MKMapSize.world.width { w = MKMapSize.world.width; h = w / aspect }
        if h > MKMapSize.world.height { h = MKMapSize.world.height; w = h * aspect }
        // (kept inside the world across too: a wide cover nearly the world's width began west of its edge, and Apple's map
        // then shifted the view and cut Portugal off a list of Portugal, Peru and Chile, 25 Nov)
        // (centred on its places, not on its countries' whole outlines: Apple's map goes only so far out, showing the
        // middle of what was asked, and Chile's outline down to Tierra del Fuego pulled that middle south of Portugal)
        let pts = mids.map { MKMapPoint($0) }
        var cx = pts.isEmpty ? rect.midX : (pts.map(\.x).min()! + pts.map(\.x).max()!) / 2
        var cy = pts.isEmpty ? rect.midY : (pts.map(\.y).min()! + pts.map(\.y).max()!) / 2
        // A LIST ROUND THE WORLD: wider than Apple's map shows at a cover's size (about two fifths of the world), the
        // cover is where most of its places are, not the middle of them all (a list from Peru to Japan to New Zealand
        // was framed on the mid-Atlantic, nearly every dot off its edges, 25 Nov)
        // (and the same up and down: a list from Iceland and Finland to Namibia and Madagascar was taller than Apple's
        // map shows at the cover's shape, so it showed the middle and only two of six dots, 26 Nov; the window is the
        // one holding most of its places, across and up and down at once)
        // (measured on a cover: Apple's map showed about half the world across and, at the cover's shape, a quarter of
        // it up and down)
        let reach = MKMapSize.world.width * 0.4, reachY = MKMapSize.world.width * 0.5 / aspect
        let spanX = pts.isEmpty ? 0 : pts.map(\.x).max()! - pts.map(\.x).min()!
        let spanY = pts.isEmpty ? 0 : pts.map(\.y).max()! - pts.map(\.y).min()!
        if pts.count > 2, spanX > reach || spanY * 1.15 > reachY {
            let winX = reach, winY = reachY / 1.15
            var best = (n: 0, x: cx - winX / 2, y: cy - winY / 2)
            for p in pts {
                for q in pts {
                    let n = pts.filter { $0.x >= p.x && $0.x <= p.x + winX && $0.y >= q.y && $0.y <= q.y + winY }.count
                    if n > best.n { best = (n, p.x, q.y) }
                }
            }
            let inside = pts.filter { $0.x >= best.x && $0.x <= best.x + winX && $0.y >= best.y && $0.y <= best.y + winY }
            if !inside.isEmpty {
                let x0 = inside.map(\.x).min()!, x1 = inside.map(\.x).max()!
                let y0 = inside.map(\.y).min()!, y1 = inside.map(\.y).max()!
                cx = (x0 + x1) / 2; cy = (y0 + y1) / 2
                // (and only as wide as those places: a frame the world's width can only sit at the world's middle)
                w = max(x1 - x0, MKMapSize.world.width / 60) * 1.4; h = max(y1 - y0, MKMapSize.world.height / 60) * 1.4
                if w / h < aspect { w = h * aspect } else { h = w / aspect }
                if h > MKMapSize.world.height { h = MKMapSize.world.height; w = h * aspect }
            }
        }
        // OUR OWN MAP FOR A WIDE LIST (2 Dec): framed wider than a country, the cover is drawn from the app's own map (its
        // sea, its relief, as the Map tab shows them) and holds every place at once; Apple's map, at a cover's size,
        // showed at most two fifths of the world, its land grainy, the tropics as dashed lines and its name in a corner.
        // (close up too, 2 Dec: a city's cover, "Lisbon weekend", was Apple's map with PORTUGAL, Lisbon and Tangier
        // written on it and Apple's name in its corner, beside covers with no words at all; Apple's map can't leave its
        // names out.) With the Map set to Apple, Apple's map as before
        if MapSettingsStore.shared.value.map != "apple" {
            let pts = mids.map { MKMapPoint($0) }
            var r = rect
            if !pts.isEmpty {
                let x0 = pts.map(\.x).min()!, x1 = pts.map(\.x).max()!, y0 = pts.map(\.y).min()!, y1 = pts.map(\.y).max()!
                r = MKMapRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            }
            // (at least two fifths of its places' own country round them: one place in Siberia was 8 degrees of white
            // relief and a dot, nothing on it to say where; Paris in a list still shows France, not Europe)
            let own = all.compactMap { frames[$0] }
            let cw = own.map(\.size.width).max() ?? 0, ch = own.map(\.size.height).max() ?? 0
            var ow = max(r.size.width, MKMapSize.world.width / 60, cw * 0.4) * 1.4, oh = max(r.size.height, MKMapSize.world.height / 60, ch * 0.4) * 1.4
            if ow / oh < aspect { ow = oh * aspect } else { oh = ow / aspect }
            if ow > MKMapSize.world.width { ow = MKMapSize.world.width; oh = ow / aspect }
            if oh > MKMapSize.world.height { oh = MKMapSize.world.height; ow = oh * aspect }
            var ox = min(max(0, r.midX - ow / 2), MKMapSize.world.width - ow)
            var oy = min(max(0, r.midY - oh / 2), MKMapSize.world.height - oh)
            // A LIST WITH NOTHING IN IT YET, OUR OWN MAP: the band where people are (72 N, past Iceland and Norway's
            // north, to 56 S, Cape Horn), the cover's shape, round your own part of the world (the phone's region); the
            // whole square of the map showed its top edge and an Antarctica a third of the cover (11 Dec)
            if all.isEmpty, spots.isEmpty {
                let a = MKMapPoint(CLLocationCoordinate2D(latitude: 72, longitude: 0))
                let b = MKMapPoint(CLLocationCoordinate2D(latitude: -56, longitude: 0))
                oh = b.y - a.y; ow = min(MKMapSize.world.width, oh * aspect); oh = ow / aspect
                var lon = 15.0
                if let cc = Locale.current.region?.identifier.lowercased(), let i = world.placeIndex[cc], let f = world.frame(of: i) {
                    lon = EqualEarth.unproject(SIMD2(Double(f.x + f.z) / 2, Double(f.y + f.w) / 2)).lon
                }
                let mx = MKMapPoint(CLLocationCoordinate2D(latitude: 0, longitude: lon)).x
                ox = min(max(0, mx - ow / 2), MKMapSize.world.width - ow)
                oy = (a.y + b.y) / 2 - oh / 2
            }
            let frame = SIMD4(ox, oy, ow, oh), dots = pts.map { SIMD2($0.x, $0.y) }
            // (close up, a country's finer relief, the one the Map tab draws when it is open: its first two countries)
            // (and its neighbours in the frame: with Portugal's alone, Spain beside it stayed soft past a straight seam)
            var details: [ReliefDetail] = []
            if ow < MKMapSize.world.width / 9 {
                let cover = MKMapRect(x: ox, y: oy, width: ow, height: oh)
                // (the neighbours filling most of the frame first, not the first found: Spain behind a cover of Lisbon)
                var near = Array(all.prefix(2)), others: [(cc: String, area: Double)] = []
                for (i, pl) in world.places.enumerated() {
                    let cc = pl.id.lowercased()
                    guard !near.contains(cc), let f = world.frame(of: i) else { continue }
                    let a = EqualEarth.unproject(SIMD2(Double(f.x), Double(f.y))), b = EqualEarth.unproject(SIMD2(Double(f.z), Double(f.w)))
                    let pa = MKMapPoint(CLLocationCoordinate2D(latitude: max(-80, min(80, a.lat)), longitude: a.lon))
                    let pb = MKMapPoint(CLLocationCoordinate2D(latitude: max(-80, min(80, b.lat)), longitude: b.lon))
                    let r = MKMapRect(x: min(pa.x, pb.x), y: min(pa.y, pb.y), width: abs(pb.x - pa.x), height: abs(pb.y - pa.y))
                    let o = r.intersection(cover)
                    if !o.isNull, o.size.width > 0, o.size.height > 0 { others.append((cc, o.size.width * o.size.height)) }
                }
                near += others.sorted { $0.area > $1.area }.prefix(max(0, 4 - near.count)).map(\.cc)
                for cc in near { if let d = await ReliefDetail.fetch(cc).detail { details.append(d) } }
            }
            let fine = details
            #if DEBUG
            let t0 = CACurrentMediaTime()
            defer { NSLog("wya cover drawn in %.2f s, %.0f x %.0f", CACurrentMediaTime() - t0, size.width, size.height) }
            #endif
            if let own = await Task.detached(priority: .userInitiated, operation: {
                ListOwnMap.draw(frame, dots: dots, size: size, scale: scale, details: fine,
                                borders: ListOwnMap.borders(world, in: MKMapRect(x: ox, y: oy, width: ow, height: oh), wide: size.width))
            }).value {
                keep(own, k, ccs, spots, size, whole: whole)
                return own
            }
        }
        let o = MKMapPoint(x: min(max(0, cx - w / 2), MKMapSize.world.width - w), y: max(0, cy - h / 2))
        let opt = MKMapSnapshotter.Options()
        opt.mapRect = MKMapRect(origin: o, size: MKMapSize(width: w, height: h))
        opt.size = size
        opt.scale = scale
        let conf = MKStandardMapConfiguration(elevationStyle: .realistic, emphasisStyle: .default)
        conf.pointOfInterestFilter = .excludingAll
        conf.showsTraffic = false
        opt.preferredConfiguration = conf
        // (the whole world: Apple's standard map draws the equator and both tropics as dashed lines across it, which it
        // cannot leave out; its satellite picture has none)
        if all.isEmpty, spots.isEmpty { opt.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat) }
        guard let snap = try? await MKMapSnapshotter(options: opt).start() else { return nil }
        // A DOT ON EACH OF ITS PLACES: what makes one list's map its own. Small and plain black, no halo (25 Nov: they
        // were 8 pt on a 12 pt white ring, too big and loud)
        let out = UIGraphicsImageRenderer(size: snap.image.size, format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = snap.image.scale; return f
        }()).image { ctx in
            snap.image.draw(at: .zero)
            let c = ctx.cgContext, q = ListOwnMap.dotR(size)
            for m in mids {
                let p = snap.point(for: m)
                c.setFillColor(UIColor(Palette.ink).cgColor)
                c.fillEllipse(in: CGRect(x: p.x - q, y: p.y - q, width: 2 * q, height: 2 * q))
            }
        }
        keep(out, k, ccs, spots, size, whole: whole)
        return out
    }
}

/// a list's page pushed in from the right or gone back to from the left, the page it leaves going the same way: the side
/// is the last change's, read while it moves
struct ListSlide: ViewModifier {
    let on: Bool
    let leaving: Bool
    let w: CGFloat
    func body(content: Content) -> some View {
        content.offset(x: on ? (ListsState.shared.forward == leaving ? -w : w) : 0)
    }
}

/// a list page's scroll, one for each list, begun where that list was left (a list inside a list goes back to its row)
struct ListScroll<Rows: View>: View {
    let id: String
    let kept: CGFloat
    @Binding var pull: CGFloat
    let rows: Rows
    @State private var pos: ScrollPosition
    init(id: String, kept: CGFloat, pull: Binding<CGFloat>, @ViewBuilder rows: () -> Rows) {
        self.id = id; self.kept = kept; _pull = pull; self.rows = rows()
        let y = ListScrollAt.y[id] ?? 0
        _pos = State(initialValue: y > 0 ? ScrollPosition(y: y) : ScrollPosition(edge: .top))
    }
    static func forget(_ id: String) { ListScrollAt.y[id] = nil }
    var body: some View {
        ScrollView { rows }
            .scrollPosition($pos)
            #if DEBUG
            .onChange(of: ScrollTest.shared.y) { _, y in pos.scrollTo(y: y) }
            #endif
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { _, y in
                if ListsState.shared.open == id { ListScrollAt.y[id] = max(0, y) }
                let v = max(0, -y)
                if abs(v - pull) > 0.5 || (v == 0 && pull != 0) { pull = v }
            }
            // ADD TYPED IN: brought up over the keys (Design/KeysLift)
            .keysLiftRoom(kept: kept) { id in
                // (a row's note: that row a little over the middle, clear of the keys; Add: the page's foot over them)
                if id.hasPrefix("note|") { pos.scrollTo(id: String(id.dropFirst(5)), anchor: UnitPoint(x: 0.5, y: 0.4)) }
                else { pos.scrollTo(edge: .bottom) }
            }
    }
}
@MainActor enum ListScrollAt { static var y: [String: CGFloat] = [:] }

/// a shelf moving in or out with the kinds' wheel: the side is the wheel's last turn, read while it moves
struct ShelfSlide: ViewModifier {
    let on: Bool
    let leaving: Bool
    let w: CGFloat
    func body(content: Content) -> some View {
        let fwd = ListsState.shared.kindForward
        content.offset(x: on ? (leaving ? (fwd ? -w : w) : (fwd ? w : -w)) : 0)
    }
}

/// A PAGE OVER A LIST TAKEN AWAY
@MainActor enum ListsPush {
    /// the keys go down with it (they stood over the list for two thirds of a second after the page had gone, then went
    /// in one frame)
    static func back(_ change: @escaping () -> Void, then done: (() -> Void)? = nil) {
        let resigned = UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let go = { withAnimation(Motion.quick, completionCriteria: .removed) { change() } completion: { done?() } }
        // (with the keys up, the page's slide waits for the keys' first frame, which is slow to draw: started at once,
        // the page stood still for five frames and then crossed the screen in two)
        if resigned { DispatchQueue.main.async(execute: go) } else { go() }
    }
}

/// A PLAN TO SHARE AS A CALENDAR FILE: the .ics is made only when the share sheet asks for it
struct PlanCalendarFile: Transferable {
    let plan: Plan
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType(filenameExtension: "ics") ?? .calendarEvent) { f in
            guard let url = ListsWater.icsFile(f.plan) else { throw CocoaError(.fileWriteUnknown) }
            return SentTransferredFile(url)
        }
    }
}

