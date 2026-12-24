import SwiftUI
import PhotosUI
import PencilKit
import AVFoundation
import UniformTypeIdentifiers
import ImageIO

/// BOOKS (25 Nov, step one): a book works like a book without having to look like one; it is its pages, each one photo
/// or up to six, with words on it if you like. Pages turn by
/// a swipe; a page held: words, take out.

/// where a book's photos are kept: their own copies, so a book stays whole when a photo leaves your library
enum BookPhotos {
    static func url(_ name: String) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("book-photos").appendingPathComponent(name)
    }
    static func image(_ name: String) -> UIImage? { url(name).flatMap { UIImage(contentsOfFile: $0.path) } }
    /// a page's sketch (PencilKit's own drawing, kept as its data)
    static func drawing(_ name: String) -> PKDrawing? {
        guard let u = url(name), let d = try? Data(contentsOf: u) else { return nil }
        return try? PKDrawing(data: d)
    }
    static func saveDrawing(_ d: PKDrawing, as name: String) {
        guard let u = url(name) else { return }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.dataRepresentation().write(to: u)
    }
    /// WHERE A PHOTO WAS TAKEN, from its own GPS (as Photos keeps it); nil when it has none
    static func whereTaken(_ data: Data) -> (lat: Double, lon: Double)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              var lat = gps[kCGImagePropertyGPSLatitude] as? Double, var lon = gps[kCGImagePropertyGPSLongitude] as? Double
        else { return nil }
        if (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" { lat = -lat }
        if (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" { lon = -lon }
        return (lat, lon)
    }
    /// where a video was filmed, from its ISO 6709 location ("+38.7139-009.1394+012.000/")
    static func whereFilmed(_ url: URL) async -> (lat: Double, lon: Double)? {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata),
              let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierLocation).first,
              let iso = try? await item.load(.stringValue) else { return nil }
        let nums = iso.matches(of: /[+-][0-9.]+/).compactMap { Double(String($0.output)) }
        return nums.count >= 2 ? (nums[0], nums[1]) : nil
    }
    /// A PLACE'S NAME FOR A SPOT, from the app's own towns (offline): the biggest town within 12 km and its country
    /// ("Lisbon, Portugal"), else the country under it; nil at sea or before the map is there
    @MainActor
    static func placeName(lat: Double, lon: Double) async -> String? {
        let towns = TownIndex.shared
        towns.load()
        for _ in 0 ..< 40 where !towns.ready { try? await Task.sleep(for: .milliseconds(150)) }
        guard let w = AIContext.map?.world else { return nil }
        let land = w.place(at: EqualEarth.project(lon: lon, lat: lat))
        // (the biggest town within 12 km, not the nearest name: a photo at the Sagrada Família is "Barcelona", one in
        // the Baixa is "Lisbon", as a person says it)
        let k = cos(lat * .pi / 180), reach = 12.0 / 111.2
        let near = towns.nearest(lat: lat, lon: lon, count: 40).filter { h in
            let dx = (h.lon - lon) * k, dy = h.lat - lat
            return dx * dx + dy * dy <= reach * reach
        }
        if let t = near.max(by: { $0.people < $1.people }) {
            let c = (w.placeIndex[t.file] ?? w.placeIndex[t.file.uppercased()]).map { w.places[$0].n }
            return [t.name, c].compactMap { $0 }.joined(separator: ", ")
        }
        return land.map { w.places[$0].n }
    }
    /// a picked video kept as its own copy, and its first frame kept as a photo (the page's picture while it is not
    /// playing, and a cover); their file names, or nil
    static func saveVideo(from src: URL) async -> (video: String, poster: String)? {
        let name = UUID().uuidString + "." + (src.pathExtension.isEmpty ? "mov" : src.pathExtension.lowercased())
        guard let u = url(name) else { return nil }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try FileManager.default.copyItem(at: src, to: u) } catch { return nil }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: u))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 2000, height: 2000)
        guard let cg = try? await gen.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image,
              let jpg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85), let poster = save(jpg)
        else { try? FileManager.default.removeItem(at: u); return nil }
        return (name, poster)
    }
    /// a picked photo kept (no bigger than a page needs); its file name, or nil
    static func save(_ data: Data) -> String? {
        guard let img = UIImage(data: data) else { return nil }
        let side: CGFloat = 2000, k = min(1, side / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * k, height: img.size.height * k)
        let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        let name = UUID().uuidString + ".jpg"
        guard let u = url(name), let jpg = small.jpegData(compressionQuality: 0.85) else { return nil }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? jpg.write(to: u)) != nil ? name : nil
    }
}

/// a video from the photo picker, as a file (copied into the book before the picker's own copy goes)
struct BookMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { got in
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "." + got.file.pathExtension)
            try FileManager.default.copyItem(at: got.file, to: tmp)
            return BookMovie(url: tmp)
        }
    }
}

/// A VIDEO PAGE PLAYING: on the page you are on it plays by itself, quietly, round and round, as a memory in Photos
/// does; its sound only when you ask for it (a page held: Sound on)
struct BookVideo: UIViewRepresentable {
    let name: String
    let playing: Bool
    let sound: Bool
    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var looper: AVPlayerLooper?
        var name = ""
    }
    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.playerLayer.videoGravity = .resizeAspectFill
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: PlayerView, context: Context) {
        if v.name != name, let u = BookPhotos.url(name) {
            let q = AVQueuePlayer()
            v.looper = AVPlayerLooper(player: q, templateItem: AVPlayerItem(url: u))
            v.playerLayer.player = q
            v.name = name
        }
        guard let q = v.playerLayer.player else { return }
        q.isMuted = !sound
        if playing { q.play() } else { q.pause() }
    }
    static func dismantleUIView(_ v: PlayerView, coordinator: ()) { v.playerLayer.player?.pause() }
}

/// a photo of a book, filling its frame
struct BookPhoto: View {
    let name: String
    var body: some View {
        Color.clear.overlay {
            if let img = BookPhotos.image(name) { Image(uiImage: img).resizable().scaledToFill() }
            else { Palette.ink.opacity(0.06) }
        }
        .clipped()
    }
}

/// ONE PAGE: its photos laid out to fill it (one whole; two side by side; three, one big and two; four in a square;
/// five or six in pairs), its words over the foot of it; a page of words alone is white with its words in the middle
/// (a blank page is white)
struct BookPageView: View {
    let page: BookPage
    /// the words left off (while they are being moved, drawn by the mover)
    var noWords = false
    /// the page you are on: a video plays (elsewhere its first frame stands still), with its sound if asked
    var live = false
    var sound = false
    /// room kept under words at the foot (full screen: above the home bar)
    var foot: CGFloat = 0
    var body: some View {
        GeometryReader { g in
            let p = page.photos, gap: CGFloat = 3
            // (a video's first frame counts as its photo: words over it white, as over a photo)
            let pictured = !p.isEmpty || page.poster != nil
            ZStack(alignment: .bottomLeading) {
                Palette.white
                switch p.count {
                case 0:
                    if let v = page.video, live {
                        ZStack {
                            if let po = page.poster { BookPhoto(name: po) }
                            BookVideo(name: v, playing: true, sound: sound)
                        }
                    } else if let po = page.poster {
                        BookPhoto(name: po)
                    }
                case 1:
                    BookPhoto(name: p[0])
                case 2:
                    HStack(spacing: gap) { ForEach(p, id: \.self) { BookPhoto(name: $0) } }
                case 3:
                    VStack(spacing: gap) {
                        BookPhoto(name: p[0]).frame(height: g.size.height * 0.6)
                        HStack(spacing: gap) { BookPhoto(name: p[1]); BookPhoto(name: p[2]) }
                    }
                default:
                    let rows = stride(from: 0, to: p.count, by: 2).map { Array(p[$0 ..< min($0 + 2, p.count)]) }
                    VStack(spacing: gap) {
                        ForEach(rows.indices, id: \.self) { r in
                            HStack(spacing: gap) { ForEach(rows[r], id: \.self) { BookPhoto(name: $0) } }
                        }
                    }
                }
                // ITS SKETCH, over whatever else is on the page
                if let d = page.drawing, let dr = BookPhotos.drawing(d), !dr.bounds.isEmpty {
                    Image(uiImage: dr.image(from: CGRect(origin: .zero, size: g.size), scale: Screen.scale))
                        .resizable().frame(width: g.size.width, height: g.size.height)
                }
                // WORDS PUT WHERE YOU WANT THEM: at their place on
                // the page, a soft shadow under white words on a photo
                if !noWords, let t = page.text, !t.isEmpty, let at = page.words {
                    BookWordsBox(text: t, onPhoto: pictured, width: g.size.width * 0.8)
                        .position(x: at.tx * g.size.width, y: at.ty * g.size.height)
                } else if !noWords, let t = page.text, !t.isEmpty, !pictured {
                    Text(t)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center)
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                // A PHOTO'S FOOT: where it was, small, and
                // its words under it when they are not put somewhere else; white, read by a soft dark foot, as Photos'
                // memories do
                if pictured {
                    let words = !noWords && page.words == nil ? (page.text ?? "") : ""
                    let place = page.place ?? ""
                    if !words.isEmpty || !place.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            if !place.isEmpty {
                                Text(place).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.white)
                            }
                            if !words.isEmpty {
                                Text(words).font(.body.weight(.semibold)).foregroundStyle(Palette.white)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .padding(16)
                        .padding(.bottom, foot)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(alignment: .bottom) {
                            LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                        }
                    }
                } else if let place = page.place, !place.isEmpty {
                    // (a page of words or a sketch: where it was, small, in 50% ink at its foot)
                    Text(place).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink.opacity(0.5))
                        .padding(16).padding(.bottom, foot)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// A BOOK'S COVER for the shelf: its cover photo, else its first page's first photo, else plain glass
struct BookCover: View {
    let book: PhotoBook
    var body: some View {
        let first = book.cover ?? book.pages.first(where: { $0.picture != nil })?.picture
        if let first { BookPhoto(name: first) }
        else if let page = book.pages.first {
            // NO PHOTO ANYWHERE: its first page as it is (words, a sketch), drawn at a page's size and taken down into
            // the tile from its top, as a thumbnail of the page; an empty glass tile read as broken (critic, 25 Nov)
            GeometryReader { g in
                let pw: CGFloat = 300, ph: CGFloat = 400
                let k = max(g.size.width / pw, g.size.height / ph)
                BookPageView(page: page)
                    .frame(width: pw, height: ph)
                    .scaleEffect(k, anchor: .topLeading)
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                    .allowsHitTesting(false)
            }
            .clipped()
        } else {
            // NO PAGES YET: an empty page of six, its photos' places faint, as a plan with nothing in it is its weeks
            // faint (11 Dec: the tile was bare glass, the empty glass tile read as broken on the critic's walk of 25 Nov)
            GeometryReader { g in
                let gap: CGFloat = 4
                let ph = g.size.height - 64, pw = ph * 0.75
                let cw = (pw - gap) / 2, ch = (ph - gap * 2) / 3
                VStack(spacing: gap) {
                    ForEach(0 ..< 3, id: \.self) { _ in
                        HStack(spacing: gap) {
                            ForEach(0 ..< 2, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: min(cw, ch) * 0.22, style: .continuous)
                                    .fill(Palette.ink.opacity(0.12))
                                    .frame(width: cw, height: ch)
                            }
                        }
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
            }
            .accessibilityHidden(true)
        }
    }
}

/// A BOOK OPEN: its name, its pages one at a time (swiped), the page you are on's words, and Add a page
struct BookOpenView: View {
    let id: String
    let w: CGFloat
    var naming: FocusState<Bool>.Binding
    /// the water, its tabs drawn in to their middle while a page is drawn on (Apple's pen sits where the capsule's left
    /// end was: the two lay over each other, 25 Nov)
    let water: Water
    @State private var store = ListsStore.shared
    @State private var s = ListsState.shared
    @State private var at = 0
    @State private var picking = false
    @State private var picked: [PhotosPickerItem] = []
    /// the page whose place is being set by hand (its id), what is typed, and the field's focus
    @State private var whereFor: String?
    @State private var whereQuery = ""
    @FocusState private var whereTyping: Bool
    /// the cover being picked (a book's first step after its name)
    @State private var coverPicking = false
    @State private var coverItem: PhotosPickerItem?
    /// every page shown at once, small, to go to one or put them in order
    @State private var overview = false
    /// the page being drawn on (its id): the page becomes Apple's canvas with Apple's tools
    @State private var sketching: String?
    /// the page whose words are being moved (its id), and where the finger has them now (0...1 of the page)
    @State private var placing: String?
    @State private var placeAt: CGPoint?
    /// where the words were when the finger took them (they move by how far the finger goes, not jump under it)
    @State private var placeFrom: CGPoint?
    /// the video page whose sound is on (its id); a video plays without it until asked
    @State private var soundFor: String?
    /// the sketch's ink, from our colours (nil: whatever Apple's tool picker has), and a count bumped to clear it
    @State private var sketchInk: String?
    @State private var sketchClears = 0
    /// the book read full screen, grown out of its page (Apple's zoom, as a photo opens in Photos)
    @State private var reading = false
    @Namespace private var zoom
    /// the page whose words are being changed from its hold menu (a page with words shows them once, on itself)
    @State private var wordsFor: String?
    @FocusState private var wordsTyping: Bool

    private var book: PhotoBook? { store.book.books.first { $0.id == id } }
    /// a page's height: 3 to 4 of its width, but never more than about half the screen, so what is under it (its words,
    /// Photos, Words, Sketch) is above the tabs at rest (they sat half under the capsule, 25 Nov)
    private var pageH: CGFloat { min(w * 4 / 3, Screen.height * 0.5) }
    private var pageRoll: AnyTransition {
        let d = pageH + 220
        return .asymmetric(insertion: .offset(y: d), removal: .offset(y: -d))
    }
    private func change(_ f: (inout PhotoBook) -> Void) {
        ListsStore.shared.change { b in if let i = b.books.firstIndex(where: { $0.id == id }) { f(&b.books[i]) } }
    }

    var body: some View {
        if let b = book {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if s.naming || b.name.isEmpty {
                        ListNameField(name: b.name, width: w) { v in change { $0.name = v } }
                            .font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                            .focused(naming)
                            .submitLabel(.done)
                            .onSubmit { s.naming = false }
                            .onAppear { s.naming = true; naming.wrappedValue = true }
                            .onChange(of: naming.wrappedValue) { _, f in if !f { s.naming = false } }
                            .frame(minHeight: 44)
                    } else {
                        Text(b.name).font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                            .lineLimit(2)
                            .frame(minHeight: 44)
                            .onTapGesture { Feel.tap(); s.naming = true }
                            .accessibilityAddTraits([.isHeader, .isButton])
                            .accessibilityHint("Renames it")
                    }
                    // THE BOOK'S PAGE GIVES WAY TO ANOTHER (all pages, the words moved, a sketch, the place): the one leaving
                    // rolls up out of the top under the name, the one coming up from below, cut top and bottom; never faded
                    // (26 Nov: all pages blurred in over a page that faded out); both go the same way, further than the
                    // tallest of them, so they travel as one strip and never slide over each other
                    ZStack(alignment: .topLeading) {
                    if b.pages.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                        // A NEW BOOK: ITS NAME, ITS COVER, THEN ITS PAGES: the cover's place as big as a page, tapped for a
                        // photo; under it the first page's kinds
                        Button { Feel.tap(); coverPicking = true } label: {
                            ZStack {
                                if b.cover != nil {
                                    BookCover(book: b)
                                } else {
                                    Text("Pick a cover").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink.opacity(0.5))
                                }
                            }
                            .frame(width: w, height: pageH)
                            .glassEffect(PageGlass.control, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(.press)
                        .accessibilityLabel(b.cover == nil ? "Pick a cover" : "Change the cover")
                        .photosPicker(isPresented: $coverPicking, selection: $coverItem, matching: .images, photoLibrary: .shared())
                        .onChange(of: coverItem) { _, it in
                            guard let it else { return }
                            Task {
                                if let d = try? await it.loadTransferable(type: Data.self), let n = BookPhotos.save(d) {
                                    Feel.tap()
                                    withAnimation(Motion.quick) { change { $0.cover = n } }
                                } else { Water.refuse("Can’t read this photo") }
                                coverItem = nil
                            }
                        }
                        addPage
                        }.transition(pageRoll)
                    } else if let wid = whereFor {
                        VStack(alignment: .leading, spacing: 12) {
                        // WHERE IT WAS, BY HAND: for a page of words or a sketch, or a photo
                        // with none of its own; the app's own towns, as Places' search finds them, offline
                        whereSetter(wid)
                        }.transition(pageRoll)
                    } else if let mid = placing, let pg = b.pages.first(where: { $0.id == mid }) {
                        VStack(alignment: .leading, spacing: 12) {
                        // THE WORDS MOVED: the page alone (no turning under the finger), its words dragged where you
                        // want them; Done keeps the place
                        // (they start where the page has them: the middle of a words page, the foot of a photo, no jump)
                        let start = pg.words.map { CGPoint(x: $0.tx, y: $0.ty) }
                            ?? CGPoint(x: 0.5, y: pg.picture == nil ? 0.5 : 0.9)
                        let now = placeAt ?? start
                        ZStack {
                            BookPageView(page: pg, noWords: true)
                            GeometryReader { g in
                                BookWordsBox(text: pg.text ?? "", onPhoto: pg.picture != nil, width: g.size.width * 0.8)
                                    .position(x: now.x * g.size.width, y: now.y * g.size.height)
                                    .gesture(DragGesture(minimumDistance: 0)
                                        .onChanged { v in
                                            let from = placeFrom ?? now
                                            if placeFrom == nil { placeFrom = now }
                                            placeAt = CGPoint(x: min(0.95, max(0.05, from.x + v.translation.width / g.size.width)),
                                                              y: min(0.95, max(0.05, from.y + v.translation.height / g.size.height)))
                                        }
                                        .onEnded { _ in placeFrom = nil })
                            }
                        }
                        .frame(width: w, height: pageH)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        HStack {
                            pill("Done") {
                                let p = placeAt ?? start
                                change { bk in if let i = bk.pages.firstIndex(where: { $0.id == mid }) {
                                    bk.pages[i].words = BookWords(text: "", tx: p.x, ty: p.y) } }
                                withAnimation(Motion.quick) { placing = nil; placeAt = nil; placeFrom = nil }
                            }
                            // (no line telling you to drag: "Move the words" was what you picked)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 52)
                        }.transition(pageRoll)
                    } else if let sid = sketching, let pg = b.pages.first(where: { $0.id == sid }) {
                        VStack(alignment: .leading, spacing: 12) {
                        // A SKETCH: Apple's canvas over the page, Apple's tool picker (any colour, the rubber, thickness)
                        // under it; Done keeps it
                        ZStack {
                            BookPageView(page: BookPage(photos: pg.photos, text: pg.text, poster: pg.poster))
                            SketchCanvas(name: pg.drawing ?? (pg.id + ".drawing"),
                                         ink: sketchInk.map { UIColor(ListColours.colour($0)) }, clears: sketchClears) { name in
                                change { bk in if let i = bk.pages.firstIndex(where: { $0.id == sid }) { bk.pages[i].drawing = name } }
                            }
                        }
                        .frame(width: w, height: pageH)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        // OUR COLOURS FIRST, Apple's picker for the rest: tapped, the pen you hold takes it; any other colour is in
                        // Apple's picker below
                        HStack(spacing: 10) {
                            ForEach(Self.inks, id: \.self) { n in
                                Button { Feel.tap(); sketchInk = n } label: {
                                    Circle().fill(ListColours.colour(n))
                                        .overlay(Circle().strokeBorder(Palette.ink.opacity(0.18), lineWidth: 0.5))
                                        .padding(4)
                                        .overlay(Circle().strokeBorder(Palette.ink, lineWidth: sketchInk == n ? 1.5 : 0))
                                        .frame(width: 36, height: 36)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.press)
                                .accessibilityLabel(n)
                            }
                            Spacer(minLength: 0)
                        }
                        .transaction { $0.animation = nil }
                        HStack {
                            pill("Done") {
                                // (a page made for a sketch and left blank is not kept)
                                let blank = pg.photos.isEmpty && pg.video == nil && (pg.text ?? "").isEmpty
                                    && (pg.drawing.flatMap { BookPhotos.drawing($0) }.map { $0.strokes.isEmpty } ?? true)
                                withAnimation(Motion.quick) {
                                    if blank {
                                        change { $0.pages.removeAll { $0.id == sid } }
                                        at = max(0, min(at, (book?.pages.count ?? 1) - 1))
                                    }
                                    sketching = nil; sketchInk = nil
                                }
                            }
                            Spacer(minLength: 8)
                            // (Clear: the drawing taken off this page)
                            lineButton("Clear") { sketchClears += 1 }
                        }
                        .frame(minHeight: 52)
                        }.transition(pageRoll)
                    } else if overview {
                        VStack(alignment: .leading, spacing: 12) {
                        // ALL PAGES, to go to one or put them in order: small, three
                        // across, in order; tapped, that page; held, earlier, later, out
                        // (rows drawn whole, not a lazy grid: a lazy grid stopped drawing its tiles the moment it began
                        // to roll away, so they vanished in one frame and its buttons slid over them, 26 Nov)
                        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 10) {
                          ForEach(Array(stride(from: 0, to: b.pages.count, by: 3)), id: \.self) { row in
                           GridRow {
                            ForEach(Array(b.pages.enumerated()).filter { $0.offset / 3 == row / 3 }, id: \.element.id) { i, pg in
                                VStack(spacing: 4) {
                                    BookPageView(page: pg)
                                        .aspectRatio(3 / 4, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(Palette.ink, lineWidth: i == at ? 2 : 0)
                                        }
                                    Text("\(i + 1)").font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                                }
                                .frame(width: (w - 20) / 3)
                                .contentShape(Rectangle())
                                .onTapGesture { Feel.tap(); at = i; withAnimation(Motion.quick) { overview = false } }
                                .contextMenu {
                                    // (MOVE TO and where, as a plan's days and a tier list's tiers say it: "Move earlier" was a verb of its own, critic
                                    // 19 Dec)
                                    if i > 0 { Button("Move to page \(i)") { Passport.afterMenu { move(pg.id, by: -1) } } }
                                    if i < b.pages.count - 1 { Button("Move to page \(i + 2)") { Passport.afterMenu { move(pg.id, by: 1) } } }
                                    Button("Remove page", role: .destructive) {
                                        Passport.afterMenu {
                                            Feel.lift()
                                            let before = ListsStore.shared.book
                                            withAnimation(Motion.quick) { change { $0.pages.removeAll { $0.id == pg.id } } }
                                            at = max(0, min(at, b.pages.count - 2))
                                            ListsStore.shared.offerUndo("Page removed", before: before)
                                        }
                                    }
                                }
                            }
                           }
                          }
                        }
                        HStack {
                            Spacer(minLength: 0)
                            lineButton("Back to the page") { overview = false }
                        }
                        addPage
                        }.transition(pageRoll)
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                        // THE PAGES, TURNED AS APPLE BOOKS TURNS THEM: the page curls over under the finger; a page
                        // held: make it the cover, take it out
                        PageCurl(pages: b.pages.map(\.id), at: $at) { pid in
                            AnyView(
                                Group {
                                    if let pg = book?.pages.first(where: { $0.id == pid }) {
                                        BookPageView(page: pg, live: b.pages.indices.contains(at) && b.pages[at].id == pid,
                                                     sound: soundFor == pid)
                                            .contextMenu {
                                                if pg.video != nil {
                                                    Button(soundFor == pid ? "Sound off" : "Sound on") {
                                                        Feel.tap(); soundFor = soundFor == pid ? nil : pid
                                                    }
                                                }
                                                if let first = pg.picture {
                                                    // THE COVER, changed any time
                                                    Button("Make it the cover") { Feel.tap(); change { $0.cover = first } }
                                                }
                                                // (any page drawn on, a photo's too)
                                                Button("Draw on it") { withAnimation(Motion.quick) { sketching = pid } }
                                                if !(pg.text ?? "").isEmpty {
                                                    Button("Change the words") { Feel.tap(); wordsFor = pid }
                                                    Button("Move the words") { withAnimation(Motion.quick) { placing = pid } }
                                                }
                                                Button(pg.place == nil ? "Location" : "Change the location") {
                                                    Feel.tap(); whereQuery = ""
                                                    withAnimation(Motion.quick) { whereFor = pid }
                                                }
                                                if pg.place != nil {
                                                    Button("Take off the place") {
                                                        Feel.tap()
                                                        change { bk in if let i = bk.pages.firstIndex(where: { $0.id == pid }) { bk.pages[i].place = nil } }
                                                    }
                                                }
                                                Button("Remove page", role: .destructive) {
                                                    Feel.lift()
                                                    let n = book?.pages.count ?? 1
                                                    let before = ListsStore.shared.book
                                                    withAnimation(Motion.quick) { change { $0.pages.removeAll { $0.id == pid } } }
                                                    at = max(0, min(at, n - 2))
                                                    ListsStore.shared.offerUndo("Page removed", before: before)
                                                }
                                            }
                                    }
                                }
                            )
                        }
                        .frame(width: w, height: pageH)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .matchedTransitionSource(id: id, in: zoom) { $0.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)) }
                        // where you are, in words (no dots), and All pages at its right (four pills in a row wrapped
                        // "All pages" onto two lines, 25 Nov); FULL SCREEN beside it
                        HStack(spacing: 20) {
                            // (a book of one page says nothing of where you are: its count was noise)
                            if b.pages.count > 1 {
                                Text("Page \(min(at, b.pages.count - 1) + 1) of \(b.pages.count)")
                                    .font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                                    .contentTransition(.rolling(Double(at)))
                            }
                            Spacer(minLength: 0)
                            Button { Feel.tap(); reading = true } label: {
                                Text("Full screen").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                                    .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if b.pages.count > 1 { lineButton("All pages") { overview = true } }
                        }
                        // THE WORDS ON THIS PAGE, typed here while the page has none (or they are being changed: its hold
                        // menu's Change the words); once it has them they are on the page alone, not again under it
                        // (shown twice, critic 25 Nov)
                        if b.pages.indices.contains(at),
                           (b.pages[at].text ?? "").isEmpty || wordsFor == b.pages[at].id || wordsTyping {
                            let pid = b.pages[at].id
                            LimitedField(text: book?.pages.first { $0.id == pid }?.text ?? "", max: 300, set: { v in
                                change { bk in if let i = bk.pages.firstIndex(where: { $0.id == pid }) { bk.pages[i].text = v } }
                            }) { words in
                            TextField("", text: words, prompt: Text("Words").foregroundStyle(Palette.ink.opacity(0.5)), axis: .vertical)
                                .accessibilityLabel("Words")
                                .font(.body).foregroundStyle(Palette.ink)
                                .lineLimit(1 ... 4)
                                .frame(minHeight: 44)
                                .focused($wordsTyping)
                                .onAppear { if wordsFor == pid { wordsTyping = true } }
                                .onChange(of: wordsFor) { _, v in if v == pid { wordsTyping = true } }
                                .onChange(of: wordsTyping) { _, t in if !t { wordsFor = nil } }
                            }
                            .id(pid)
                                .submitLabel(.done)
                        }
                        addPage
                        }.transition(pageRoll)
                    }
                    }
                    // (open below, to the screen's own edge: a page rolling in was cut in a straight line above the tabs, 24 Dec)
                    .mask { Rectangle().padding(.horizontal, -400).padding(.bottom, -900) }
                }
                .frame(width: w, alignment: .leading)
                .padding(.bottom, 140)
            }
            .keysClear(kept: 140)
            .scrollBlur()
            .scrollIndicators(.hidden)
            .onChange(of: sketching) { _, v in
                let want: CGFloat = v == nil ? 0 : 1
                water.setMini(want)
            }
            .onDisappear { water.setMini(0) }
            // A BOOK OPENS WHERE YOU LEFT IT (as Apple's Books does): the page you were on, kept on the phone
            .onAppear { at = max(0, min(UserDefaults.standard.integer(forKey: "wya.bookAt." + id), b.pages.count - 1)) }
            .onChange(of: at) { _, v in UserDefaults.standard.set(v, forKey: "wya.bookAt." + id) }
            .fullScreenCover(isPresented: $reading) {
                BookFullView(id: id, at: $at) { reading = false }
                    .navigationTransition(.zoom(sourceID: id, in: zoom))
            }
            // (videos too, as Apple's Photos keeps them with the photos)
            .photosPicker(isPresented: $picking, selection: $picked, maxSelectionCount: 6,
                          matching: .any(of: [.images, .videos]), photoLibrary: .shared())
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    // the photos picked share one page; each video picked is a page of its own, after them
                    // (each page named where its first photo, or its video, was taken: the app's own towns)
                    var names: [String] = []
                    var photoAt: (lat: Double, lon: Double)?
                    var videos: [BookPage] = []
                    for it in items {
                        if it.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                            if let m = try? await it.loadTransferable(type: BookMovie.self) {
                                let at = await BookPhotos.whereFilmed(m.url)
                                if let v = await BookPhotos.saveVideo(from: m.url) {
                                    let place = if let at { await BookPhotos.placeName(lat: at.lat, lon: at.lon) } else { String?.none }
                                    videos.append(BookPage(video: v.video, poster: v.poster, place: place))
                                }
                                try? FileManager.default.removeItem(at: m.url)
                            }
                        } else if let d = try? await it.loadTransferable(type: Data.self), let n = BookPhotos.save(d) {
                            names.append(n)
                            if photoAt == nil { photoAt = BookPhotos.whereTaken(d) }
                        }
                    }
                    picked = []
                    let photoPlace = if let photoAt { await BookPhotos.placeName(lat: photoAt.lat, lon: photoAt.lon) } else { String?.none }
                    let new = (names.isEmpty ? [] : [BookPage(photos: names, place: photoPlace)]) + videos
                    // (said: the picker closed and no page came, an iCloud photo not yet on the phone, 19 Dec)
                    guard !new.isEmpty else { Water.refuse("Can’t read these photos"); return }
                    Feel.tap()
                    withAnimation(Motion.quick) { change { $0.pages.append(contentsOf: new) } }
                    at = (book?.pages.count ?? 1) - new.count
                }
            }
        }
    }

    /// the field and the towns it finds; a town tapped names the page ("Lisbon, Portugal")
    private func whereSetter(_ pid: String) -> some View {
        let world = AIContext.map?.world
        let q = whereQuery.trimmingCharacters(in: .whitespaces)
        // (the town called just that first, by where the book's other pages are, as a list's Add: "Seville" gave the ones
        // in the United States, 24 Dec)
        let lands = (book?.pages ?? []).compactMap { p in p.place?.components(separatedBy: ", ").last }
            .compactMap { n in world?.places.first { $0.n == n }?.id }
        let called = q.count >= 2 ? Array(ListAddRow.towns(q, home: ListAddRow.home(lands)).prefix(3)) : []
        let found = q.count >= 2
            ? Array((called + TownIndex.shared.hits(q, open: nil, limit: 6).filter { !called.contains($0) }).prefix(6)) : []
        func country(_ h: TownIndex.Hit) -> String {
            guard let w = world, let i = w.placeIndex[h.file] ?? w.placeIndex[h.file.uppercased()] else { return "" }
            return w.places[i].n
        }
        func take(_ h: TownIndex.Hit) {
            let c = country(h)
            let name = c.isEmpty || c == h.name ? h.name : "\(h.name), \(c)"
            change { bk in if let i = bk.pages.firstIndex(where: { $0.id == pid }) { bk.pages[i].place = name } }
        }
        func close() { whereTyping = false; withAnimation(Motion.quick) { whereFor = nil } }
        return VStack(alignment: .leading, spacing: 0) {
            TextField("", text: $whereQuery, prompt: Text("Location").foregroundStyle(Palette.ink.opacity(0.5)))
                .accessibilityLabel("Location")
                .font(.body).foregroundStyle(Palette.ink)
                .autocorrectionDisabled()
                .focused($whereTyping)
                .submitLabel(.done)
                // (a town typed whole is taken by Return and by Done, as a list's Add takes it: they dropped it, 24 Dec)
                .onSubmit { if let h = called.first { Feel.tap(); take(h); close() } }
                .roomToType(52)
                .onAppear { TownIndex.shared.load(); whereTyping = true }
            ForEach(found, id: \.self) { h in
                let c = country(h)
                Button {
                    Feel.tap()
                    take(h)
                    close()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        if !c.isEmpty {
                            // (its region in English, as a town's card says it, 3 Dec)
                            let r = TownIndex.shared.regionName(h.region, cc: h.file)
                            Text(r.isEmpty ? c : "\(r), \(c)").font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack {
                pill("Done") { if let h = called.first { take(h) }; close() }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 52)
            .padding(.top, 8)
        }
    }

    /// our colours for a sketch, ink first
    static let inks = ["ink", "lime", "teal", "blue", "yellow", "red", "brown", "grey"]

    /// a page moved one place earlier (-1) or later (+1), the place you are on following it
    private func move(_ pid: String, by d: Int) {
        Feel.tap()
        withAnimation(Motion.quick) {
            change { bk in
                guard let i = bk.pages.firstIndex(where: { $0.id == pid }), bk.pages.indices.contains(i + d) else { return }
                bk.pages.swapAt(i, i + d)
                at = i + d
            }
        }
    }

    /// a page of up to six photos, or a page of words alone; and every page at once
    private var addPage: some View {
        HStack(spacing: 12) {
            pill("Photos") { picking = true }
            pill("Words") {
                let pg = BookPage(text: "")
                withAnimation(Motion.quick) { change { $0.pages.append(pg) } }
                at = (book?.pages.count ?? 1) - 1
                // (its words typed at once, when the page has come to rest: Words made an empty page and stopped there, 24 Dec)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { wordsFor = pg.id }
            }
            pill("Sketch") {
                let pg = BookPage()
                withAnimation(Motion.quick) { change { $0.pages.append(pg) } }
                at = (book?.pages.count ?? 1) - 1
                withAnimation(Motion.quick) { sketching = pg.id }
            }
        }
        .frame(minHeight: 52)
    }
    /// a quiet word to tap, on a line of its own words (All pages, Back to the page)
    private func lineButton(_ t: String, _ act: @escaping () -> Void) -> some View {
        Button { Feel.tap(); withAnimation(Motion.quick) { act() } } label: {
            Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    // THE ROW'S WIDTH IN EQUAL THIRDS (11 Dec: three capsules as wide as their words stood at the left with the
    // right third of the row empty, where every other pair on a page, a plan's dates and its calendar, Exact and
    // Rough, shares its row in equal halves)
    private func pill(_ t: String, _ act: @escaping () -> Void) -> some View {
        Button { Feel.tap(); act() } label: {
            // (never smaller type: one word in a third, up to the largest standard size as the caption is, where it
            // still fits; past it a word broke between its letters; it was set at 80%, 12 Dec)
            Text(t).font(.body).foregroundStyle(Palette.ink)
                .lineLimit(1)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(maxWidth: .infinity).frame(height: 44)
                .glassEffect(PageGlass.control.interactive(), in: .capsule)
        }
        .buttonStyle(.press)
    }
}

/// A BOOK READ FULL SCREEN: its pages to the screen's edges, turned as before (a video plays on the page you are on);
/// back in the app's glass circle where the Lists' back always is, or a swipe down, and it shrinks into its page again
struct BookFullView: View {
    let id: String
    @Binding var at: Int
    let close: () -> Void
    @State private var store = ListsStore.shared
    var body: some View {
        let pages = store.book.books.first { $0.id == id }?.pages ?? []
        ZStack(alignment: .topLeading) {
            Palette.white.ignoresSafeArea()
            if !pages.isEmpty {
                PageCurl(pages: pages.map(\.id), at: $at) { pid in
                    AnyView(
                        Group {
                            if let pg = store.book.books.first(where: { $0.id == id })?.pages.first(where: { $0.id == pid }) {
                                BookPageView(page: pg, live: pages.indices.contains(at) && pages[at].id == pid, foot: 28)
                            }
                        }
                        .ignoresSafeArea()
                    )
                }
                .ignoresSafeArea()
            }
            Button { Feel.tap(); close() } label: {
                Icon5(key: "back", ink: Palette.ink, size: 22)
                    .frame(width: 44, height: 44)
                    .glassEffect(PageGlass.head.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            // (16 pt in, where every tab's head circles are)
            .padding(.leading, 16)
            .accessibilityLabel("Back")
        }
        .statusBarHidden()
    }
}

/// APPLE'S PAGE CURL (UIPageViewController, .pageCurl): each page a hosted SwiftUI page, keyed by its id, turned by a
/// drag at its edge or a tap at its side, as in Books
struct PageCurl: UIViewControllerRepresentable {
    let pages: [String]
    @Binding var at: Int
    let content: (String) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIPageViewController {
        let pvc = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                       options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)])
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator
        pvc.isDoubleSided = false
        pvc.view.backgroundColor = .clear
        if let first = context.coordinator.page(at: min(at, pages.count - 1)) {
            pvc.setViewControllers([first], direction: .forward, animated: false)
        }
        return pvc
    }
    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        let c = context.coordinator
        c.parent = self
        // (a page added or taken out, or the place moved from outside: shown at once, the other pages rebuilt)
        let shown = (pvc.viewControllers?.first as? Hosted)?.pid
        let want = pages.indices.contains(at) ? pages[at] : pages.last
        if shown != want || c.lastPages != pages, let w = want, let i = pages.firstIndex(of: w), let vc = c.page(at: i) {
            let back = shown.flatMap { pages.firstIndex(of: $0) }.map { $0 > i } ?? false
            pvc.setViewControllers([vc], direction: back ? .reverse : .forward, animated: shown != nil && c.lastPages == pages)
        }
        c.lastPages = pages
        // (the page on show drawn again with what changed on it: its words typed below, the cover made; a hosted page
        // otherwise keeps what it was first made with)
        if let h = pvc.viewControllers?.first as? Hosted { h.rootView = content(h.pid) }
    }

    final class Hosted: UIHostingController<AnyView> {
        var pid = ""
    }
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PageCurl
        var lastPages: [String] = []
        init(_ p: PageCurl) { parent = p }
        func page(at i: Int) -> Hosted? {
            guard parent.pages.indices.contains(i) else { return nil }
            let id = parent.pages[i]
            let h = Hosted(rootView: parent.content(id))
            h.pid = id
            h.view.backgroundColor = .white
            return h
        }
        private func index(of vc: UIViewController) -> Int? { (vc as? Hosted).flatMap { parent.pages.firstIndex(of: $0.pid) } }
        func pageViewController(_ pvc: UIPageViewController, viewControllerBefore vc: UIViewController) -> UIViewController? {
            index(of: vc).flatMap { page(at: $0 - 1) }
        }
        func pageViewController(_ pvc: UIPageViewController, viewControllerAfter vc: UIViewController) -> UIViewController? {
            index(of: vc).flatMap { page(at: $0 + 1) }
        }
        // (a page turned with paper, as the passport's: the same found sound as it starts to move)
        func pageViewController(_ pvc: UIPageViewController, willTransitionTo pending: [UIViewController]) {
            Sound.play(.page, volume: 0.8)
        }
        func pageViewController(_ pvc: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted done: Bool) {
            guard done, let v = pvc.viewControllers?.first, let i = index(of: v) else { return }
            Feel.tick()
            parent.at = i
        }
    }
}

/// APPLE'S CANVAS (PencilKit) with Apple's tool picker: pens, colours (any colour, its own picker), the rubber,
/// thickness, undo; a finger draws. Each stroke kept as it is made.
struct SketchCanvas: UIViewRepresentable {
    let name: String
    /// one of our colours for the pen held (its kind and thickness kept), and a count that clears the page when it grows
    var ink: UIColor? = nil
    var clears = 0
    let saved: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> PKCanvasView {
        let v = PKCanvasView()
        v.backgroundColor = .clear
        v.isOpaque = false
        v.drawingPolicy = .anyInput
        v.tool = PKInkingTool(.pen, color: .black, width: 4)
        if let d = BookPhotos.drawing(name) { v.drawing = d }
        v.delegate = context.coordinator
        let picker = PKToolPicker()
        picker.setVisible(true, forFirstResponder: v)
        picker.addObserver(v)
        context.coordinator.picker = picker
        DispatchQueue.main.async { v.becomeFirstResponder() }
        return v
    }
    func updateUIView(_ v: PKCanvasView, context: Context) {
        let c = context.coordinator
        if let ink, ink != c.ink {
            let held = v.tool as? PKInkingTool
            v.tool = PKInkingTool(held?.inkType ?? .pen, color: ink, width: held?.width ?? 4)
        }
        c.ink = ink
        if clears != c.clears {
            c.clears = clears
            v.drawing = PKDrawing()
        }
    }
    static func dismantleUIView(_ v: PKCanvasView, coordinator: Coordinator) {
        coordinator.picker?.setVisible(false, forFirstResponder: v)
        v.resignFirstResponder()
    }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let parent: SketchCanvas
        var picker: PKToolPicker?
        var ink: UIColor?
        var clears: Int
        init(_ p: SketchCanvas) { parent = p; clears = p.clears }
        func canvasViewDrawingDidChange(_ v: PKCanvasView) {
            BookPhotos.saveDrawing(v.drawing, as: parent.name)
            parent.saved(parent.name)
        }
    }
}

/// YOUR PASSPORT AS A BOOK ON THE SHELF: its first page, as the passport book shows it
struct PassportCover: View {
    @State private var order: [String] = []
    var body: some View {
        GeometryReader { g in
            ZStack {
                Palette.white.opacity(0.6)
                if !order.isEmpty {
                    PassportPage(id: "", order: order, hidden: nil, size: g.size, pageIndex: 0, number: false)
                }
            }
        }
        .task { order = await MarkStore.shared.passportOrder() }
    }
}

/// a page's words as a little box: black on a white page, white on a photo with a soft shadow under them
struct BookWordsBox: View {
    let text: String
    let onPhoto: Bool
    /// how wide a line may run (most of the page, so a line does not break anew when the words are taken to move)
    var width: CGFloat = 280
    var body: some View {
        Text(text)
            // (as big as the page's own words: title2 on a words page, a step smaller over a photo)
            .font(onPhoto ? .title3.weight(.semibold) : .title2.weight(.semibold))
            .foregroundStyle(onPhoto ? Palette.white : Palette.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: width)
    }
}

/// A BOOK SHARED AS A BOOK: a PDF of its pages, the cover first, each page as it is on the phone (its photos, words where
/// you put them, its sketch, where it was), three by four, for Apple's share sheet (send it, save it to Files, print it).
/// A video page is its first frame.
@MainActor
enum BookPDF {
    static let page = CGSize(width: 600, height: 800)

    static func file(_ b: PhotoBook) -> URL? {
        let name = (b.name.isEmpty ? "Book" : b.name).replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".pdf")
        let rect = CGRect(origin: .zero, size: page)
        let pdf = UIGraphicsPDFRenderer(bounds: rect)
        do {
            try pdf.writePDF(to: url) { ctx in
                ctx.beginPage()
                draw(BookPDFCover(book: b), in: rect)
                for p in b.pages {
                    ctx.beginPage()
                    draw(BookPageView(page: p), in: rect)
                }
            }
        } catch { return nil }
        return url
    }

    private static func draw(_ v: some View, in rect: CGRect) {
        let r = ImageRenderer(content: v.frame(width: rect.width, height: rect.height))
        r.scale = 2
        // (kept in the PDF as a JPEG: drawn as it was, a page took over a megabyte, a book of thirty some forty)
        guard let img = r.uiImage else { return }
        if let j = img.jpegData(compressionQuality: 0.85), let small = UIImage(data: j) { small.draw(in: rect) }
        else { img.draw(in: rect) }
    }
}

/// the book's cover page: its cover picture (or its first page) filling it, its name at the foot as a photo's words are
struct BookPDFCover: View {
    let book: PhotoBook
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Palette.white
            BookCover(book: book)
            if !book.name.isEmpty {
                Text(book.name)
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(Palette.white)
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(alignment: .bottom) {
                        LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                    }
            }
        }
        .clipped()
    }
}
