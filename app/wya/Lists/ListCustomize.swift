import SwiftUI
import PhotosUI

/// A LIST MADE YOUR OWN (25 Nov): name, what it is for, a cover, when, who can see it; archive, hide, delete. The
/// cover: its map, your photo, or one made from what is in it (its countries' flags, its places' photos).

/// the app's own named colours (kept for what was stored before the colour wheel)
enum ListColours {
    static let names = ["lime", "teal", "blue", "yellow", "red", "brown", "grey", "ink"]
    /// the colour as the map's renderer takes it
    static func vector(_ n: String) -> SIMD4<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(colour(n)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD4(Float(r), Float(g), Float(b), 1)
    }
    /// A COLOUR OF YOUR OWN, from the colour wheel (26 Nov: any colour, never a fixed row of eight): kept in the list as
    /// "pick:hue,light,strength"
    static func pick(_ n: String) -> ColourPick? {
        guard n.hasPrefix("pick:") else { return nil }
        let v = n.dropFirst(5).split(separator: ",").compactMap { Double($0) }
        return v.count == 3 ? ColourPick(hue: v[0], light: v[1], strength: v[2]) : nil
    }
    static func name(_ c: ColourPick) -> String {
        String(format: "pick:%.1f,%.3f,%.3f", c.hue, c.light, c.strength)
    }
    /// any colour a list keeps (one from the wheel, or one of the app's names kept from before the wheel) as sRGB, 0
    /// to 1; grey for none
    static func srgb(_ n: String) -> SIMD3<Double> {
        if let c = pick(n) { return c.srgb }
        return Palette.named[n] ?? SIMD3(0.5, 0.5, 0.5)
    }
    /// the same, to fill with (a wheel colour in its own Display P3)
    static func shade(_ n: String) -> Color {
        if let c = pick(n) { return c.color }
        let v = srgb(n)
        return Color(.sRGB, red: v.x, green: v.y, blue: v.z, opacity: 1)
    }
    /// where the wheel's marker starts for it
    static func start(_ n: String) -> ColourPick { pick(n) ?? ColourPick.from(srgb: srgb(n)) }
    static func colour(_ n: String) -> Color {
        if let c = pick(n) { return c.color }
        return switch n {
        case "teal": Palette.teal
        case "blue": Palette.blue
        case "yellow": Palette.yellow
        case "red": Palette.red
        case "brown": Palette.brown
        case "grey": Palette.grey
        case "ink": Palette.ink
        default: Palette.lime
        }
    }
}

/// where a list's own photo cover is kept
enum ListCoverPhotos {
    static func url(_ id: String) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("list-covers").appendingPathComponent(id + ".jpg")
    }
    static func image(_ id: String) -> UIImage? { url(id).flatMap { UIImage(contentsOfFile: $0.path) } }
    static func save(_ data: Data, for id: String) -> Bool {
        guard let u = url(id), let img = UIImage(data: data) else { return false }
        // (kept no bigger than a cover needs)
        let side: CGFloat = 1200, k = min(1, side / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * k, height: img.size.height * k)
        let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpg = small.jpegData(compressionQuality: 0.85) else { return false }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? jpg.write(to: u)) != nil
    }
}

/// A LIST'S COVER as chosen: its map (the default), its photo, or its icon; nil for the map (drawn by the caller)
@MainActor func listOwnCover(_ l: MyList) -> AnyView? {
    if l.cov == "photo", let img = ListCoverPhotos.image(l.id) {
        return AnyView(Color.clear.overlay { Image(uiImage: img).resizable().scaledToFill() }.clipped())
    }
    if let cc = ListCoverMade.flag(l.cov) { return AnyView(ListFlagCover(cc: cc)) }
    if let it = ListCoverMade.sight(l.cov), let file = ListCoverMade.sights(l).first(where: { $0.id == it })?.file {
        return AnyView(ListSightCover(file: file))
    }
    return nil
}

/// a list's cover for its little pictures (its sheet, the archive): its own, else its map (the whole world while it
/// has no places; a blank gap stood where its picture should be, 25 Nov)
@MainActor func listCoverOrGlass(_ l: MyList) -> AnyView {
    if let own = listOwnCover(l) { return own }
    // (the shelf tile's very picture; no places yet: the whole world, as there)
    let w = AIContext.map?.world
    let (ccs, spots) = l.wish ? ListsWater.wishCover(w) : ListsWater.listCover(l)
    return AnyView(ListCover(ccs: ccs, world: w, spots: spots))
}

/// A LIST'S OWN SHEET (tapping its name, or Edit in its hold menu): everything that makes it yours, with no title and
/// nothing to save (every change is kept as it is made)
struct ListInfoSheet: View {
    let id: String
    var close: () -> Void
    @State private var store = ListsStore.shared
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    /// the map's colour under the finger, before it lifts
    @State private var mapLive: ColourPick?
    @FocusState private var naming: Bool
    /// the page's width, given by the shelf: its pills are a third of it each, never as wide as their words (14 Sep
    /// rule; measured from inside, the pills' own widths fed back into the measure and held the screen, 25 Nov)
    var rowW: CGFloat = 0

    private var l: MyList? { store.book.lists.first { $0.id == id } }
    private func change(_ f: (inout MyList) -> Void) {
        ListsStore.shared.change { b in if let i = b.lists.firstIndex(where: { $0.id == id }) { f(&b.lists[i]) } }
    }
    private func text<F: View>(_ kp: WritableKeyPath<MyList, String>, limit: Int, @ViewBuilder field: @escaping (Binding<String>) -> F) -> some View {
        LimitedField(text: l?[keyPath: kp] ?? "", max: limit, set: { v in change { $0[keyPath: kp] = v } }, field: field)
    }

    var body: some View {
        ScrollView {
            if let l {
                VStack(alignment: .leading, spacing: 24) {
                    // the cover as it will show, at the top (whatever you make looks as it will to others, 26 Sep)
                    HStack(alignment: .top, spacing: 16) {
                        Color.clear.frame(width: 96, height: 96)
                            .overlay { listOwnCover(l) ?? listCoverOrGlass(l) }
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        VStack(alignment: .leading, spacing: 6) {
                            // (as long as two rows of the list's page title, the page's own width)
                            // (the Wishlist's name is the map's own word, as its page says it: not a field, and no title in
                            // its place either, a sheet needs none, restudy 18 Dec)
                            if l.wish {
                                EmptyView()
                            } else {
                            ListNameField(name: l.name, width: rowW) { v in change { $0.name = v } }
                                .font(.title2.weight(.bold)).foregroundStyle(Palette.ink)
                                .focused($naming)
                                .submitLabel(.done)
                                // (a new list: its name first, the keyboard up for it)
                                .onAppear { if l.name.isEmpty { naming = true } }
                            }
                            text(\.what, limit: 140) { words in
                                TextField("", text: words, prompt: Text("Description").foregroundStyle(Palette.ink.opacity(0.5)), axis: .vertical)
                                    .accessibilityLabel("Description")
                                    .font(.body).foregroundStyle(Palette.ink)
                                    // (whole: held to three lines, a long one was left showing its end, 24 Dec)
                                    .lineLimit(1...)
                            }
                        }
                    }
                    section("Note") {
                        text(\.note, limit: 1000) { words in
                            TextField("", text: words, prompt: Text("Add a note").foregroundStyle(Palette.ink.opacity(0.5)), axis: .vertical)
                                .accessibilityLabel("Note")
                                .font(.body).foregroundStyle(Palette.ink).lineLimit(1...)
                                .roomToType()
                        }
                    }
                    section("Cover") { coverPicker(l) }
                    // ITS COLOUR ON THE MAP: its countries in it
                    // when you tap its cover to see it on the map
                    section("On the map") {
                        // (on the app's colour wheel, as its pieces, its plans and its tiers: no row of set colours,
                        // 26 Nov; the map's tint shown as the finger moves, kept when it lifts)
                        ColourPicker(colour: Binding(get: { mapLive ?? ListColours.start(l.mapc) }, set: { mapLive = $0 }),
                                     suggested: nil, width: max(200, rowW)) { c in
                            mapLive = nil
                            change { $0.mapc = ListColours.name(c) }
                        }
                    }
                    section("When") {
                        text(\.when, limit: 60) { words in
                            TextField("", text: words, prompt: Text("Any time").foregroundStyle(Palette.ink.opacity(0.5)))
                                .accessibilityLabel("When")
                                .font(.body).foregroundStyle(Palette.ink)
                                .roomToType()
                        }
                    }
                    // (no "who can see it": nothing is public at launch; it comes with friends)
                    VStack(alignment: .leading, spacing: 0) {
                        // (no share picture: share cards are not to be built, 15 Nov)
                        // (never the Wishlist, as its hold menu: archived or hidden it was gone from the shelf and the
                        // archive alike, critic 17 Dec)
                        if !l.wish {
                        rowButton(l.arch ? "Take out of the archive" : "Archive") {
                            change { $0.arch.toggle() }
                            // (archived: back to the shelf, the list's page closed with the sheet)
                            if self.l?.arch == true { ListsState.shared.open = nil; close() }
                        }
                        rowButton(l.hid ? "Show again" : "Hide") {
                            change { $0.hid.toggle() }
                            if self.l?.hid == true { ListsState.shared.open = nil; close() }
                        }
                        }
                        if !l.wish {
                            // (asked once, the one way the app asks: a menu of its own, its name in red, and that it
                            // can't be undone; gone the one way, the store's own delete, which also takes it out of the
                            // lists that hold it)
                            Menu {
                                Section("This can\u{2019}t be undone.") {
                                    // (a list with no name is "this list", never Delete "", critic 17 Dec)
                                    Button("Delete \u{201C}\(l.name.trimmingCharacters(in: .whitespaces).isEmpty ? "New list" : l.name)\u{201D}", role: .destructive) {
                                        Feel.lift()
                                        ListsStore.shared.change { $0.delete(id) }
                                        if let u = ListCoverPhotos.url(id) { try? FileManager.default.removeItem(at: u) }
                                        ListsState.shared.open = nil
                                        close()
                                    }
                                }
                            } label: {
                                Text("Delete list").font(.body).foregroundStyle(Palette.red)
                                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .simultaneousGesture(TapGesture().onEnded { Feel.tap() })
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 140)
            }
        }
        .keysClear(kept: 140)
        .scrollBlur()
        .scrollIndicators(.hidden)
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images, photoLibrary: .shared())
        .onChange(of: picked) { _, it in
            guard let it else { return }
            Task {
                if let d = try? await it.loadTransferable(type: Data.self), ListCoverPhotos.save(d, for: id) {
                    Feel.tap(); change { $0.cov = "photo" }
                } else { Water.refuse("Can’t read this photo") }
                picked = nil
            }
        }
    }

    // MARK: the cover: its map, your photo, or one made from what is in it (its countries' flags, its places' photos)

    @ViewBuilder private func coverPicker(_ l: MyList) -> some View {
        let made = ListCoverMade.flag(l.cov) != nil || ListCoverMade.sight(l.cov) != nil
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                pill("Map", on: !made && l.cov != "photo") { change { $0.cov = "map" } }
                pill("Photo", on: l.cov == "photo") {
                    if ListCoverPhotos.image(id) != nil && l.cov != "photo" { change { $0.cov = "photo" } } else { picking = true }
                }
                if l.cov == "photo" { pill("New photo", on: false) { picking = true } }
            }
            // FROM WHAT IS IN IT: each country's flag, each place's photo, in the list's own order; nothing here
            // while it holds no places
            let flags = l.countries
            let sights = ListCoverMade.sights(l)
            // (each a third of the page, on the pills' own columns: three fill the row edge to edge, a fourth shows at
            // the screen's edge that the row goes on; never small squares stopping short of the right edge)
            let side = rowW > 0 ? (rowW - 24) / 3 : 64
            if !flags.isEmpty || !sights.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(flags, id: \.self) { cc in
                            choice(on: l.cov == "flag:" + cc, label: PlacePageState.countryName(cc) + " flag", side: side) { ListFlagCover(cc: cc) } pick: { $0.cov = "flag:" + cc }
                        }
                        ForEach(sights, id: \.id) { s in
                            choice(on: l.cov == "sight:" + s.id, label: s.name, side: side) { ListSightCover(file: s.file) } pick: { $0.cov = "sight:" + s.id }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }
    /// one cover to choose: its own picture, as it will show; the chosen one ringed in black
    private func choice<V: View>(on: Bool, label: String, side: CGFloat, @ViewBuilder _ art: () -> V, pick: @escaping (inout MyList) -> Void) -> some View {
        // (the corner as the cover's own at the top, 22 on 96, kept in step with the size)
        let r = side * 22 / 96
        return Color.clear.frame(width: side, height: side)
            .overlay { art() }
            .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay { if on { RoundedRectangle(cornerRadius: r + 4, style: .continuous).strokeBorder(Palette.ink, lineWidth: 2).padding(-4) } }
            .contentShape(Rectangle())
            .onTapGesture { Feel.tap(); change(pick) }
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: parts

    private func section<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink.opacity(0.5))
            content()
        }
    }
    private func pill(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { Feel.tap(); act() } label: {
            Text(t).font(.body.weight(.semibold)).foregroundStyle(on ? Palette.white : Palette.ink)
                .lineLimit(1)
                .padding(.horizontal, rowW > 0 ? 0 : 16)
                .frame(width: rowW > 0 ? (rowW - 24) / 3 : nil, height: 44)
                .background { if on { Capsule().fill(Palette.ink) } }
                .glassEffect(on ? Glass.see : PageGlass.control.interactive(), in: .capsule)
        }
        .buttonStyle(.press)
    }
    private func choices(_ words: [String: String], order: [String], on: String, set: @escaping (String) -> Void) -> some View {
        HStack(spacing: 12) {
            ForEach(order, id: \.self) { k in pill(words[k] ?? k, on: on == k) { set(k) } }
            // (no spacer once the pills are thirds: its own 12 pt gap made the row wider than the page, which then
            // sat 6 pt left of the shelf)
            if rowW == 0 { Spacer(minLength: 0) }
        }
    }
    private func rowButton(_ t: String, red: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button { Feel.tap(); act() } label: {
            Text(t).font(.body).foregroundStyle(red ? Palette.red : Palette.ink)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// THE ARCHIVE (25 Nov): every archived or hidden list, its cover, its name and which it is; tapped, it opens; held,
/// it comes back to the shelf
struct ListArchiveSheet: View {
    var open: (String) -> Void
    /// back to the shelf (the last thing put back on it: the page would be left empty, so it goes to where that thing now is)
    var back: () -> Void = {}
    @State private var store = ListsStore.shared
    /// the rows as they stood when the last one was put back: the page goes as it was, never emptying on its way out
    @State private var leaving: [(id: String, name: String, kind: Int, arch: Bool, hid: Bool)]?
    /// a row put back, on its way off toward the shelf before the rows under it close up
    @State private var going: Set<String> = []
    var body: some View {
        // (every kind, 26 Nov: plans, tier lists and books are archived and hidden too)
        let away = leaving ?? store.book.away
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // (no title: "Archived and hidden" large at the top said again the line that opened it; a list's or a
                // plan's name is its own, to read and change, this was a label. Its rows start where the shelf's do,
                // restudy 17 Dec)
                // (no words for an empty page: it is never seen empty, the shelf's line to it shows only with something
                // away and the last one put back goes back to the shelf; its words showed on the page as it went, 11 Dec)
                ForEach(away, id: \.id) { a in
                    HStack(spacing: 14) {
                        Color.clear.frame(width: 56, height: 56)
                            .overlay { cover(a.id, kind: a.kind) }
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            // (clear glass under it: a plan with no days yet has no cover, and left a hole)
                            .glassEffect(Glass.see, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Text(a.hid && a.arch ? "Archived, hidden" : a.hid ? "Hidden" : "Archived")
                                .font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                        }
                        Spacer(minLength: 0)
                        Button {
                            Feel.tap()
                            // (11 Dec: the last one back left the page empty, its words fading in through the row as it
                            // faded out; the shelf it went back to comes in instead, the thing on it)
                            let last = away.count == 1
                            if last {
                                leaving = away
                                withAnimation(Motion.quick) {
                                    ListsStore.shared.change { $0.setAway(a.id, arch: false, hid: false) }
                                    back()
                                }
                            } else {
                                // (two beats, 11 Dec: it goes off toward the shelf, then the rows under it close up; at
                                // once, the row rising into its place ran under it as it went)
                                withAnimation(Motion.quick) { _ = going.insert(a.id) }
                                Task {
                                    try? await Task.sleep(for: .milliseconds(260))
                                    withAnimation(Motion.quick) { ListsStore.shared.change { $0.setAway(a.id, arch: false, hid: false) } }
                                    going.remove(a.id)
                                }
                            }
                        } label: {
                            // (the thing it does, as Apple's own word: "Back on the shelf" was a phrase, critic 17 Dec)
                            Text("Restore").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                                .padding(.horizontal, 16).frame(height: 44)
                                .glassEffect(PageGlass.control.interactive(), in: .capsule)
                        }
                        .buttonStyle(.press)
                    }
                    .frame(minHeight: 64)
                    .contentShape(Rectangle())
                    .onTapGesture { Feel.tap(); open(a.id) }
                    // (one put back goes off toward the shelf it went back to, by the screen's width as a page goes, and
                    // is gone from there; never faded)
                    .offset(x: going.contains(a.id) ? -UIScreen.main.bounds.width : 0)
                    .transition(.identity)
                }
            }
        }
        .scrollBlur()
        .scrollIndicators(.hidden)
    }

    /// its cover as its shelf shows it: a list's own, a plan's days, a tier list's bands, a book's first photo
    @ViewBuilder private func cover(_ id: String, kind: Int) -> some View {
        switch kind {
        case 0: if let l = store.book.lists.first(where: { $0.id == id }) { listOwnCover(l) ?? listCoverOrGlass(l) }
        case 1: if let p = store.book.plans.first(where: { $0.id == id }) {
            // (its map once it has places, as its tile: its little calendar stood here for every plan)
            let (ccs, spots) = ListsWater.planCover(p)
            if ccs.isEmpty { PlanCalendarCover(plan: p) } else { ListCover(ccs: ccs, world: AIContext.map?.world, spots: spots) }
        }
        case 2: if let t = store.book.tiers.first(where: { $0.id == id }) { TierBandsCover(tiers: t) }
        default: if let b = store.book.books.first(where: { $0.id == id }) { BookCover(book: b) }
        }
    }
}

/// APPLE'S SHARE SHEET as iOS itself brings it up, from the screen (wrapped in a SwiftUI sheet it stood at full height
/// with a blank preview, 25 Nov)
enum ShareSheet {
    @MainActor static func present(_ items: [Any]) {
        guard let root = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController { top = p }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        top.present(vc, animated: true)
        #if DEBUG
        // (the test driver's eye: the picture as sent, kept where the snaps go)
        if let img = items.first as? UIImage, let png = img.pngData() { try? png.write(to: URL(fileURLWithPath: Snap.dir + "/share-card.png")) }
        #endif
    }
}


/// A COVER MADE FROM WHAT IS IN THE LIST: "flag:jp", a country it holds; "sight:<its row>", the photo of a place in it
/// (as that row shows it). Lists stored before kept their old icon names, which now show the list's map.
enum ListCoverMade {
    static func flag(_ cov: String) -> String? { cov.hasPrefix("flag:") ? String(cov.dropFirst(5)) : nil }
    static func sight(_ cov: String) -> String? { cov.hasPrefix("sight:") ? String(cov.dropFirst(6)) : nil }
    /// the places in it with a photo, each once: its row, its name and its photo's file
    @MainActor static func sights(_ l: MyList) -> [(id: String, name: String, file: String)] {
        var seen = Set<String>(), out: [(id: String, name: String, file: String)] = []
        for it in l.items where it.k == .place {
            let cc = (it.cc ?? "").lowercased()
            let t = ListsThing(id: it.id, name: it.n, cc: it.cc, note: it.note, link: it.link)
            let (own, wd0) = ListsWater.rowPhoto(t)
            // (a country takes its best known sight, as its row; a thing that only has a country takes none)
            let isCountry = !cc.isEmpty && (AIContext.map?.world.flatMap { w in
                (w.placeIndex[cc] ?? w.placeIndex[cc.uppercased()]).map { w.places[$0].n.townFolded == it.n.townFolded }
            } ?? false)
            let wd = wd0 ?? (isCountry ? ListsWater.countrySight(cc) : nil)
            guard wd != nil || !own.isEmpty, let file = SetPlaceThumb.file(own: own, thing: wd ?? ""),
                  !seen.contains(file) else { continue }
            seen.insert(file)
            out.append((it.id, it.n, file))
        }
        return out
    }
}

/// a country's flag as a list's cover: the square flag (made to be filled) on a square, the 4:3 flag across a wide
/// cover, drawn at the cover's own size so it stays sharp
struct ListFlagCover: View {
    let cc: String
    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height * 1.1
            if let ui = Flags.cover(cc.lowercased(), size: g.size, wide: wide) {
                Image(uiImage: ui).resizable().interpolation(.high).scaledToFill()
                    .frame(width: g.size.width, height: g.size.height).clipped()
            }
        }
        .accessibilityHidden(true)
    }
}

/// a place's photo as a list's cover, fetched at a cover's size and kept as the pages' photos are
struct ListSightCover: View {
    let file: String
    @State private var photo: UIImage?
    var body: some View {
        let url = Self.url(file)
        let shot = url.flatMap { photo ?? PagePhoto.cached($0) }
        Color.clear
            .overlay { if let shot { Image(uiImage: shot).resizable().scaledToFill() } }
            .clipped()
            .task(id: url) {
                guard let url, shot == nil else { return }
                await PagePhoto.prefetch(url, focus: false); photo = PagePhoto.cached(url)
            }
            .accessibilityHidden(true)
    }
    static func url(_ file: String) -> URL? {
        SetPlaceThumb.commons(file).flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "width=144", with: "width=960")) }
    }
}
