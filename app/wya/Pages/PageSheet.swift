import SwiftUI

/// THE PAGE'S OWN SHEET (16.6): pulled up from the tab capsule, or Sources tapped, the water comes to 50% over the page
/// (the page does not move) holding, in order: the page's actions as rows (the same as the name's hold menu, 16.7: Share,
/// Show in passport when stamped; Add to a list and Its book wait for Lists and the books), then Sources under its name
/// (every data credit, each photo's author and licence), then Report a mistake. Report a mistake changes the sheet in
/// place to the six reasons as chips, a note and Send. Pull down or tap the page: back.
struct PageSheet: View {
    let water: Water
    let map: MapController
    let form: Water.Form
    @State private var stack = PlacePageState.shared
    @State private var marks = MarkStore.shared
    @State private var credits: [String: String] = [:]
    @State private var reporting = false
    @State private var reason: String?
    @State private var note = ""
    @State private var sent = false
    @FocusState private var noteFocused: Bool
    @State private var scrolled = false
    /// the rows taller than the room they stand in
    @State private var tall = false
    /// the gaps between the list's rows: its visible height ends in one (whole rows only, as every list's)
    @State private var cuts: [CGFloat] = []

    static let reasons = ["Wrong number", "Wrong place", "Wrong photo", "Bad text", "Missing", "Something else"]

    var body: some View {
        let L = water.layout
        // (never under the head: at full the rows start below it)
        let top = max(L.headBottom + 12, form.top + 20)
        let bottom = L.capsule.minY - 16
        let w = L.W - 2 * L.sheetInset
        if let page = stack.top {
            let room = max(0, bottom - top)
            // WHOLE ROWS ONLY (as Stats and Details): the visible height ends in a gap between rows, under the 16 pt soft
            // foot, and a scroll stops on one (the sources ran on to the capsule's edge with a credit cut through its
            // middle, 26 Nov); the report's form keeps the whole room
            let h = reporting ? room : EdgeRows.fit(room, cuts: cuts)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if reporting { report(page, width: w - 32) } else { list(page) }
                }
                .coordinateSpace(name: EdgeRows.space)
                .onPreferenceChange(EdgeRows.self) { cuts = EdgeRows.cuts($0) }
                // (a pull down from the list's top at full brings the water down, Water/WaterHandoff)
                .background(WaterHandoff())
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .frame(width: w, alignment: .leading)
            }
            .scrollTargetBehavior(GapSnap(cuts: cuts, off: reporting || water.stop != .full))
            .keysClear(kept: L.H - bottom + 24, under: note.count > 300 ? 108 : 84)  // (its Send too)
            .scrollBlur()
            .scrollIndicators(.hidden)
            // below full a drag on the rows is the water's (it rises to full, or comes down), as in Apple's sheets
            // and the Places shelf; at full they scroll
            // (but not while the report's note is typed in: a drag there puts the keys away and brings its Back into sight, 24 Dec)
            .scrollDisabled(water.stop != .full && !noteFocused && !(reporting && tall))
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > 1 }) { _, v in scrolled = v }
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentSize.height > $0.containerSize.height + 1 }) { _, v in tall = v }
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    // (soft at the top once its rows go under it, as Details')
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: scrolled ? 20 : 0)
                    Color.black
                    if !reporting { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16) }
                }
            }
            .frame(width: w, height: h, alignment: .top)
            .frame(width: w, height: room, alignment: .top)
            .position(x: L.W / 2, y: top + room / 2)
            .onChange(of: stack.reportTest) { _, r in reporting = true; reason = Self.reasons.contains(r) ? r : nil }
            .onChange(of: stack.sendTest) { _, _ in send(page) }
            // a report asked while the sheet is already up (a fact held, 11.5)
            .onChange(of: stack.reportAsked) { _, r in
                guard let r else { return }
                stack.reportAsked = nil
                reporting = true; reason = Self.reasons.contains(r) ? r : nil
            }
            .task(id: page.key.description) {
                reporting = false; reason = nil; note = ""; sent = false
                if let r = stack.reportAsked { stack.reportAsked = nil; reporting = true; reason = Self.reasons.contains(r) ? r : nil }
                if let f = page.facts { credits = await SourcesRow.credits(f) }
            }
            // (a photo that came after the sheet read the credits is credited too: read again for it)
            .task(id: SourcesRow.photos(page.facts)) {
                guard let f = page.facts, SourcesRow.photos(f).contains(where: { credits[$0] == nil }) else { return }
                let more = await SourcesRow.credits(f)
                credits.merge(more) { a, _ in a }
            }
        }
    }

    // MARK: the actions, Sources and the report row

    @ViewBuilder private func list(_ page: PlacePageState.OnePage) -> some View {
        let key = page.key
        // Share: the system share sheet with the page's own link and its name
        if let u = PlaceShare.url(name: page.name, key: key, cc: page.country) {
            ShareLink(item: u, subject: Text(page.name), message: Text(page.name)) { actionWords("Share", icon: "share") }
                .buttonStyle(.plain)
                .edgeRow()
        }
        // Show in passport (a stamped country): the page closes and the passport opens on its stamp (the book is under
        // the page in the screen's layers, so it can't open over it)
        if key.kind == .country, marks.state(key).stamped {
            Button {
                Feel.tap()
                water.pageSheet = false
                PlacePageState.shared.closeAll()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { BookState.shared.open(showing: key.id) }
            } label: { actionWords("Show in passport", icon: "forward", line: true) }
            .buttonStyle(.plain)
            .edgeRow()
        }
        // SOURCES, 24 pt below under its name
        Text("Sources").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink.opacity(0.5))
            .padding(.top, 24).padding(.bottom, 4)
            .edgeRow()
        if let f = page.facts {
            ForEach(Array(SourcesRow.lines(f, kind: key.kind, credits: credits, id: key.id).enumerated()), id: \.offset) { _, l in
                VStack(alignment: .leading, spacing: 1) {
                    Text(l.0).font(.subheadline).foregroundStyle(Palette.ink)
                    Text(l.1).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(2)
                }
                // (one gap between every two, whatever their lines: a 44 pt floor gave one-line credits air and set a
                // wrapped one tight under the row above)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .edgeRow()
            }
        }
        // REPORT A MISTAKE, last
        Button {
            Feel.tap()
            reporting = true  // (the form simply replaces the list, no crossfade)
        } label: { actionWords("Report a mistake", icon: "forward") }
        .buttonStyle(.plain)
        .padding(.top, 12)
        .edgeRow()
    }

    /// an action row: its word, and at the right what it does, as an iOS menu's rows carry theirs (the share arrow
    /// for Share, the chevron for one that goes somewhere); `line`, the page's own hairline over it, as between its
    /// facts
    /// ("Share" alone at the sheet's top, a bare word, read as the sheet's heading, not a thing to tap)
    private func actionWords(_ s: String, icon: String, line: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(s).font(.body).foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
            Icon5(key: icon, ink: Palette.ink, size: icon == "share" ? 20 : 15)
                .frame(width: 22)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .overlay(alignment: .top) {
            if line { Rectangle().fill(Palette.ink.opacity(0.5)).frame(height: 0.5) }
        }
        .contentShape(Rectangle())
    }

    // MARK: Report a mistake (16.6): six reasons as chips, two per row, a 300-character note, Send

    @ViewBuilder private func report(_ page: PlacePageState.OnePage, width: CGFloat) -> some View {
        let chipW = (width - 12) / 2
        // (A WAY BACK to the list, the app's back circle: the form had none, only the water's pull, critic 17 Dec)
        HStack(spacing: 12) {
            Button {
                Feel.tap()
                noteFocused = false
                reporting = false; reason = nil; note = ""; sent = false   // (the form simply gives way to the list)
            } label: {
                Icon5(key: "back", ink: Palette.ink, size: 22)
                    .frame(width: 44, height: 44)
                    .glassEffect(PageGlass.control.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            Text("Report a mistake").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(minHeight: 52, alignment: .leading)
        VStack(spacing: 12) {
            ForEach(0 ..< 3, id: \.self) { row in
                HStack(spacing: 12) {
                    ForEach(Self.reasons[row * 2 ..< row * 2 + 2], id: \.self) { r in chip(r, width: chipW) }
                }
            }
        }
        // (as far under the back circle as the rows are apart: it stood 4 pt over them)
        .padding(.top, 8)
        TextField("", text: $note, prompt: Text("Note").foregroundStyle(Palette.ink.opacity(0.5)), axis: .vertical)
            .accessibilityLabel("Note")
            .font(.body)
            .lineLimit(1...)
            .focused($noteFocused)
            .onChange(of: note) { o, n in if n.count > 300, o.count <= 300 { Feel.refuse() } }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(minHeight: 44)
            .glassEffect(PageGlass.on, in: .rect(cornerRadius: 22))
            .padding(.top, 16)
        if note.count > 300 {
            Text("\(note.count)/300").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.red)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 4)
        }
        Button { send(page) } label: {
            // nowhere to send yet: the report waits on the phone for the server's ledger, said plainly (as Verify's)
            Text(sent ? "Waiting to send" : "Send")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .contentTransition(.identity)
                // (half the row, a chip's width, at the right: never a wide bar across the bottom, 16 Oct)
                .frame(width: chipW, height: 44)
                // (not ready yet: 50%, as every control that cannot be used)
                .background(Capsule().fill(Palette.ink.opacity(reason == nil ? 0.5 : 1)))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, 16)
    }

    private func send(_ page: PlacePageState.OnePage) {
        guard let reason, !sent else { Feel.refuse(); return }
        Feel.tap()
        noteFocused = false
        Reports.shared.add(key: page.key.description, name: page.name, reason: reason, note: String(note.prefix(300)))
        withAnimation(Motion.quick) { sent = true }
    }

    private func chip(_ r: String, width: CGFloat) -> some View {
        let on = reason == r
        return Button {
            // (sent, the report is as it was sent: its chips no longer change, critic 17 Dec)
            guard !sent else { Feel.refuse(); return }
            Feel.tap()
            reason = on ? nil : r
        } label: {
            Text(r).font(.subheadline).foregroundStyle(on ? Palette.white : Palette.ink)
                .frame(width: width, height: 44)
                .background { Capsule().fill(on ? Palette.ink : .clear) }
                .glassEffect(on ? .identity : PageGlass.control, in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

/// REPORTS WAITING (16.6): a report of a mistake on a page, kept on the phone until the server takes them (it has no
/// mistakes ledger to receive them yet); each with the page, the reason, the note and when
@MainActor
final class Reports {
    static let shared = Reports()
    struct Report: Codable { let key: String; let name: String; let reason: String; let note: String; let at: Date }
    private var url: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("reports-waiting.json")
    }
    private(set) var all: [Report] = []
    private init() {
        if let d = try? Data(contentsOf: url), let a = try? JSONDecoder().decode([Report].self, from: d) { all = a }
    }
    func add(key: String, name: String, reason: String, note: String) {
        all.append(Report(key: key, name: name, reason: reason, note: note.trimmingCharacters(in: .whitespacesAndNewlines), at: Date()))
        if let d = try? JSONEncoder().encode(all) { try? d.write(to: url, options: .atomic) }
        #if DEBUG
        NSLog("wya report waiting: %@ %@ (%d waiting)", key, reason, all.count)
        #endif
    }
}
