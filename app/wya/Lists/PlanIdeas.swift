import SwiftUI

/// UNDER A PLAN'S DAYS: its Ideas and its Suggestions. IDEAS (audit D672-D688:): things you might do on the trip, on
/// no day yet. Typed in, or added from Suggestions. Its plus puts it on a day; its place opens it on the map; held,
/// it can be taken out. SUGGESTIONS: when the section comes on screen, the AI offers up to three things the plan
/// doesn't have, near where it goes, each with why it suits you. A plus puts one in Ideas. With the AI off it is not
/// there at all.
struct PlanIdeasSection: View {
    let p: Plan
    let dayName: (Int) -> String
    let change: ((inout Plan) -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ideas").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 28).padding(.bottom, 4)
            ForEach(p.ideas) { it in idea(it) }
            PlanAddRow(day: -1) { at, what in
                change { $0.ideas.append(PlanItem(at: at, what: what, place: "")) }
            }
            if MapSettingsStore.shared.value.ai, p.count + p.ideas.count > 0 {
                PlanSuggestions(p: p, change: change)
            }
        }
    }

    private func idea(_ it: PlanItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(it.title).font(.body).foregroundStyle(Palette.ink).lineLimit(2)
                if !it.place.isEmpty, it.place.lowercased() != it.title.lowercased() {
                    Text(it.place).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                        .contentShape(Rectangle())
                        .onTapFrame { PlanPlaces.open(it.place, cc: it.cc, from: $0) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Opens it on the map")
                }
            }
            Spacer(minLength: 0)
            // put on a day: the plan's days, by name
            Menu {
                ForEach(Array(p.days.indices), id: \.self) { i in
                    Button(dayName(i)) {
                        Feel.notch()
                        withAnimation(Motion.quick) {
                            change { pl in
                                guard let k = pl.ideas.firstIndex(where: { $0.id == it.id }), pl.days.indices.contains(i) else { return }
                                pl.days[i].items.append(pl.ideas.remove(at: k))
                                pl.sortDay(i)
                            }
                        }
                    }
                }
            } label: {
                Icon5(key: "plus", ink: Palette.ink, size: 22)
                    .frame(width: 44, height: 44)
                    .glassEffect(PageGlass.control, in: .circle)
            }
            .accessibilityLabel("Put on a day")
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Remove", role: .destructive) {
                // (the feel with the change, once the menu has gone: it came a quarter second before, critic 19 Dec)
                Passport.afterMenu {
                    Feel.lift()
                    let before = ListsStore.shared.book
                    withAnimation(Motion.quick) { change { $0.ideas.removeAll { $0.id == it.id } } }
                    ListsStore.shared.offerUndo(ListsStore.removedWords(it.named), before: before)
                }
            }
        }
    }
}

/// the plan's Suggestions, asked for once the section is on screen; kept for this plan until it changes
private struct PlanSuggestions: View {
    let p: Plan
    let change: ((inout Plan) -> Void) -> Void
    @State private var picks: [AIService.PlanPick] = []
    @State private var asked: String?

    /// what was suggested for a plan as it was (its id and what is in it), for this run of the app
    @MainActor static var kept: [String: [AIService.PlanPick]] = [:]

    var body: some View {
        // (only what isn't already in the plan or its ideas)
        let have = Set((p.days.flatMap(\.items) + p.ideas).map { $0.what.lowercased() })
        let shown = picks.filter { !have.contains($0.what.lowercased()) }
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: 0)
            if !shown.isEmpty {
                Text("Suggestions").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                    .padding(.top, 28)
            }
            ForEach(shown, id: \.self) { pk in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pk.what).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                        Text(pk.place.isEmpty ? pk.why : "\(pk.place) · \(pk.why)").font(.subheadline)
                            .foregroundStyle(Palette.ink.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button {
                        Feel.tap()
                        withAnimation(Motion.quick) {
                            change { $0.ideas.append(PlanItem(at: nil, what: pk.what, place: pk.place, cc: pk.cc.isEmpty ? nil : pk.cc.lowercased())) }
                        }
                    } label: {
                        Icon5(key: "plus", ink: Palette.ink, size: 22)
                            .frame(width: 44, height: 44)
                            .glassEffect(PageGlass.control, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add \(pk.what) to Ideas")
                }
                .padding(.vertical, 6)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
                .onTapFrame { f in if !pk.place.isEmpty { PlanPlaces.open(pk.place, cc: pk.cc, from: f) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { [h = Screen.height] g in
            let f = g.frame(in: .global)
            return f.minY < h && f.maxY > 0
        } action: { on in if on { load() } }
    }

    /// the plan in words: its name, dates and each day's things
    private var words: String {
        var out = "\"\(p.name)\"" + (p.start.isEmpty ? " (no dates yet)" : " (\(p.start) to \(p.end))") + "."
        for (i, d) in p.days.enumerated() where !d.items.isEmpty {
            out += " Day \(i + 1): " + d.items.map { $0.what + ($0.place.isEmpty ? "" : " (\($0.place))") }.joined(separator: ", ") + "."
        }
        if !p.ideas.isEmpty { out += " Ideas, no day yet: " + p.ideas.map(\.title).joined(separator: ", ") + "." }
        return out
    }

    private func load() {
        // asked once per plan as it is: the plan's id and its first thing (adding one of the picks does not ask again)
        let key = p.id + "|" + (p.days.flatMap(\.items).first?.what ?? "")
        guard asked != key else { return }
        asked = key
        if let k = Self.kept[key] { picks = k; return }
        let w = words
        Task {
            if case .success(let ps) = await AIService.planSuggestions(w, context: AIContext.current()) {
                Self.kept[key] = ps
                withAnimation(Motion.chrome) { picks = ps }
            }
        }
    }
}


/// SUGGESTIONS ON ONE OF YOUR LISTS: up to three more of what the list is, each with why for you; a plus puts it in the
/// list (a place with its country, for its flag). Asked once the section is on screen; with the AI off, not there.
struct ListSuggestions: View {
    /// a pick that is a known sight of its country (its name exactly): its Wikidata id, for its photo
    @MainActor static func sight(_ pk: AIService.PlanPick) -> String? { sight(pk.what, pk.cc) }
    /// a name that is a known sight of that country (exactly): its Wikidata id
    @MainActor static func sight(_ name: String, _ cc: String) -> String? {
        guard ThingIndex.shared.ready, !cc.isEmpty else { return nil }
        // (each answer kept: the lists' rows asked again for every row each time a page loaded its country's sights,
        // and the screen held still as the page opened, 2 Dec)
        let k = name + "|" + cc.lowercased()
        if let m = sightKept[k] { return m }
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let r = ThingIndex.shared.hits(name, open: cc.lowercased(), limit: 6, near: false)
            .first { $0.file.lowercased() == cc.lowercased() && fold($0.name) == fold(name) }?.id
        sightKept[k] = .some(r)
        return r
    }
    @MainActor private static var sightKept: [String: String?] = [:]
    /// a name that is one of the Places sets' places in that country: its set and record
    @MainActor static func setPlace(_ name: String, _ cc: String) -> CollectionStore.Found? {
        guard CollectionStore.shared.ready, !cc.isEmpty else { return nil }
        // (each answer kept, as the sights': every row asked through every set's places on each drawing of the page, and
        // a place added held the screen still for a fifth of a second before anything moved, 11 Dec)
        let k = name + "|" + cc.lowercased()
        if let m = setKept[k] { return m }
        let n = name.townFolded, c = cc.lowercased()
        var r: CollectionStore.Found?
        for col in CollectionStore.shared.all {
            if let it = col.items.first(where: { ($0.cc == c || $0.ccs.contains(c)) && $0.name.townFolded == n }) { r = .init(list: col.id, item: it); break }
        }
        setKept[k] = .some(r)
        return r
    }
    @MainActor private static var setKept: [String: CollectionStore.Found?] = [:]
    let listID: String
    let name: String
    let things: [ListsThing]
    @State private var picks: [AIService.PlanPick] = []
    @State private var asked: String?
    @MainActor static var kept: [String: [AIService.PlanPick]] = [:]

    var body: some View {
        let have = Set(things.map { $0.name.lowercased() })
        let shown = picks.filter { !have.contains($0.what.lowercased()) }
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: 0)
            if !shown.isEmpty {
                Text("Suggestions").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
                    .padding(.top, 28)
            }
            ForEach(shown, id: \.self) { pk in
                HStack(spacing: 12) {
                    if let wd = Self.sight(pk), SetPlaceThumb.file(own: "", thing: wd) != nil {
                        SetPlaceThumb(own: "", thing: wd, cc: pk.cc)
                    } else if let f = Self.setPlace(pk.what, pk.cc), SetPlaceThumb.file(own: f.item.photo, thing: f.item.id) != nil {
                        SetPlaceThumb(own: f.item.photo, thing: f.item.id, cc: pk.cc)
                    } else {
                        // (its flag's square crop in the rows' one picture shape, 25 Nov)
                        Group {
                            if let f = Flags.square(pk.cc.lowercased()) { f.resizable().interpolation(.high).scaledToFill() } else { Color.clear }
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pk.what).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                        Text(pk.place.isEmpty ? pk.why : "\(pk.place) · \(pk.why)").font(.subheadline)
                            .foregroundStyle(Palette.ink.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button {
                        Feel.tap()
                        let item = ListItem(n: pk.what, cc: pk.cc.isEmpty ? nil : pk.cc.lowercased(),
                                            note: pk.place.isEmpty ? "" : pk.place)
                        withAnimation(Motion.quick) {
                            ListsStore.shared.change { b in
                                if let i = b.lists.firstIndex(where: { $0.id == listID }) { b.lists[i].items.append(item) }
                            }
                        }
                    } label: {
                        Icon5(key: "plus", ink: Palette.ink, size: 22)
                            .frame(width: 44, height: 44)
                            .glassEffect(PageGlass.control, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add \(pk.what) to \(name)")
                }
                .padding(.vertical, 6)
                .frame(minHeight: 56)
                // (its country's sights, for its photo)
                .onAppear { if !pk.cc.isEmpty { ThingStore.shared.load(pk.cc.lowercased()); ThingIndex.shared.load() } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { [h = Screen.height] g in
            let f = g.frame(in: .global)
            return f.minY < h && f.maxY > 0
        } action: { on in if on { load() } }
    }

    private func load() {
        // asked once per list as it first was (adding a pick does not ask again)
        let key = listID + "|" + (things.first?.name ?? "")
        guard asked != key, !things.isEmpty else { return }
        asked = key
        if let k = Self.kept[key] { picks = k; return }
        let words = "\"\(name)\": " + things.prefix(40).map { $0.name }.joined(separator: ", ") + "."
        Task {
            if case .success(let ps) = await AIService.listSuggestions(words, context: AIContext.current()) {
                Self.kept[key] = ps
                withAnimation(Motion.chrome) { picks = ps }
            }
        }
    }
}
