import SwiftUI
import PhotosUI
import CoreLocation
import UniformTypeIdentifiers

/// THE UPLOAD SHEET (Part 9.2 and 9.3): the plus's Upload tool opens it in the water at 25%; two choices side by side,
/// two taps to what is read: Photos (Pick | All) or Location (File | Here). No explanations.
///
/// Motion, one thing at a time and nothing fading: the caption's words roll out, then the pair's icons grow from their
/// own centres (the right one 0.03 s behind) and their words roll in (A9.2); a step changes by the pair going the same
/// way out and the next coming in (A9.3); closing is the exact reverse, then the water goes back to the stop it came
/// from and the caption's words roll back in.
///
/// The icons are bare rings until their glyphs are picked (as the plus's tools); the words are the book's.
/// FINDING (9.4) follows in the same water: the pair goes, the caption comes back reading World / 0 / found with the
/// working mark at its left and a × at its right, and each found country darkens (in one frame) as the number rolls
/// up, at most 10 times a second; × cancels (the finds clear in one frame, the caption back to your count). With
/// nothing found the words say so in the number's place, then the pair comes back.
/// THE REVIEW (9.5) is the go circle: a tap on a found country drops it (its darkening goes, the number rolls down)
/// or keeps it again; the go circle stamps every kept find with its found trips as dated visits, in one write and one
/// undo step (the colours change in one frame; the undo drop says what came in).
/// Pulled to 50% (or full) the review shows its finds as rows under the caption (flag, name, found dates), newest trip
/// first, dropped ones at the end in black 50%; a tap on a row drops or keeps it as a tap on its country does.
/// WAITING FINDS (9.6): a pull down leaves the review and the finds wait, darkened on the map, kept in a small file
/// beside the store (`waiting-finds.json`; the book's Proposal records wait for a store version); a tap on one, or
/// the Upload tool, opens the review again (the caption rolls to "found", the go circle grows at its place).
/// THE SECOND ROUND (9.5): once the countries land, the regions found inside them (UploadState.round).
/// Not here yet (logged): the mode wheel turning to Countries (no other modes yet); the second round's finds waiting
/// when it is left, and towns and places in it.
@MainActor
@Observable
final class UploadState {
    static let shared = UploadState()
    /// 0: Photos | Location; 1: Pick | All; 2: File | Here
    private(set) var step = 0
    /// the pair's icons (left, right) grown, and its words in
    private(set) var shapes = [false, false]
    private(set) var words = false
    /// a choice's word rolled to what it has to say; key step * 2 + side
    private(set) var note: [Int: String] = [:]
    /// Here waiting for its fix: the icon gives way to the working mark
    private(set) var locating = false
    /// Pick's or All's choice (its note key, 2 or 3) while the photos are read: its working mark in the icon's place,
    /// and no other choice taken meanwhile (a second All read the library twice; Pick opened under All's read)
    private(set) var photosBusy: Int?
    var picking = false
    var importing = false
    var picked: [PhotosPickerItem] = []
    /// THE UPLOAD TOOL'S MENU (25 Nov evening; the pair of two icons
    /// and two words over an empty water is gone): Apple's own menu from the tool, its Photos opening Apple's Photos
    /// picker at once, and every source going straight into finding, the working mark on, no page in between
    var pickerUp = false
    var importerUp = false
    var pickerItems: [PhotosPickerItem] = []
    /// opened from the tool's menu: no pair, finding starts at once with the working mark while the source is read
    @ObservationIgnored private var direct = false
    /// finds or a round of regions waiting: the menu's first row opens their review
    var hasWaiting: Bool { !order.isEmpty || waitingRound() != nil }
    enum Source { case all, here }
    func begin(_ s: Source, water w: Water, map m: MapController) {
        // (Location refused: said as Around you says it, its drop opening Settings; the finding's row rolled in for an
        // instant and out again for words that no tap could follow, 25 Dec)
        if s == .here, !w.upload, OneFix.shared.refused {
            w.dropSay("Allow Location in Settings", refused: true) {
                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            }
            return
        }
        guard openDirect(w, m) else { return }
        switch s {
        case .all: all()
        case .here: here()
        }
    }
    func beginPicked(_ items: [PhotosPickerItem], water w: Water, map m: MapController) {
        guard !items.isEmpty, openDirect(w, m) else { return }
        picked(items)
    }
    func beginFile(_ urls: [URL], water w: Water, map m: MapController) {
        guard !urls.isEmpty, openDirect(w, m) else { return }
        imported(urls)
    }
    /// the water takes the upload with nothing chosen on it yet. With the review up, the new read joins it (what Add
    /// more did through the pair): its finds kept, a × on the new read puts them back; false while anything else is up
    private func openDirect(_ w: Water, _ m: MapController) -> Bool {
        if w.upload {
            guard phase == .review, round == nil, !busy, !moving else { Feel.refuse(); return false }
            readToken += 1
            job += 1
            kept = (finds, order, dropped, droppedTrips)
            keptRound = (roundAhead, regionsSoFar, samples)
            opened = []; datesIn = []
            if w.stop != .quarter { w.go(.quarter) }
            withAnimation(Motion.quick) { goIn = false; captionIn = false }
            phase = .choosing; step = 0; note = [:]; locating = false; photosBusy = nil
            shapes = [false, false]; words = false
            direct = true
            return true
        }
        closing = false
        readToken += 1
        moving = false; reading = false; pending = nil; lineShown = false; fileShare = 0
        water = w; map = m
        phase = .choosing; captionIn = false; markIn = false; xIn = false; goIn = false; count = 0; message = nil
        step = 0; note = [:]; locating = false; photosBusy = nil
        shapes = [false, false]; words = false
        direct = true
        w.openUpload()
        job += 1
        return true
    }
    /// a direct read: finding's row (World / 0 / found, the working mark, the ×) at once while the source is read
    private func readingNow() {
        reading = true
        startFinding()
    }
    /// the last read's samples and where they came from (finding, 9.4, starts from these)
    private(set) var samples: [HistoryReader.Sample] = []
    private(set) var source: MarkSource = .photos
    /// choosing (the pair), finding (the number rolling up), review (the go circle), words (A9.8)
    enum Phase { case choosing, finding, review, words }
    private(set) var phase: Phase = .choosing
    /// finding's row: the caption's words, the working mark, the × (or the go circle at the review)
    private(set) var captionIn = false
    private(set) var markIn = false
    private(set) var xIn = false
    private(set) var goIn = false
    /// places found so far (the number), and A9.8's words in its place
    private(set) var count = 0
    private(set) var message: String?
    private(set) var finds: [Finds.Find] = []
    /// the found places (map indices) in the order found, and the ones dropped at the review
    @ObservationIgnored private var order: [Int] = []
    private(set) var dropped: Set<Int> = []
    /// trips dropped alone from a kept find (Its dates), by place id and the trip's index in its visits
    private(set) var droppedTrips: [String: Set<Int>] = [:]
    /// rows opened by Its dates (one row per found trip under them)
    private(set) var opened: Set<String> = []
    /// of those, the ones whose trip rows have their words in (the space opens blank first, then the words roll in;
    /// closing, the words roll out first, then the space closes: List's own insert would fade a row with words in it)
    private(set) var datesIn: Set<String> = []
    @ObservationIgnored weak var map: MapController?
    /// what A9.8 says when a file gave nothing (not a history, unreadable); nil:
    @ObservationIgnored private var failed: String?
    @ObservationIgnored private var job = 0
    /// on its way out (the 0.42 s before the water lets it go): taps on the map are the map's again, and a second touch
    /// no longer starts the wait over
    @ObservationIgnored private(set) var closing = false
    /// which read a result belongs to: a read started on one sheet, step or session that has since gone (back, closed,
    /// reopened) is dropped when it lands
    @ObservationIgnored private var readToken = 0
    /// the go's write or the leaving is under way: taps, pulls and a second go wait for it
    @ObservationIgnored private var busy = false
    /// the review as it was when Add more left it: × on the next finding puts it back (only the new read is cancelled)
    @ObservationIgnored private var kept: (finds: [Finds.Find], order: [Int], dropped: Set<Int>, trips: [String: Set<Int>])?
    /// the second round's working-out and samples as they were before Add more (a × on the new read puts them back)
    @ObservationIgnored private var keptRound: (ahead: Task<[RegionFind], Never>?, soFar: [RegionFind], samples: [HistoryReader.Sample])?
    /// the source of the read being found (a review joined by Add more keeps its first source's words)
    @ObservationIgnored private var readSource: MarkSource = .photos
    /// Its dates' own counter, so opening dates never cancels the sheet's other steps
    @ObservationIgnored private var datesJob = 0
    @ObservationIgnored private var moving = false

    // THE SECOND ROUND (9.5,; Q9.1): once the countries are stamped, the regions found inside them that are not
    // stamped yet, asked about in the review's own form (Regions / n / found, Stamp all); a row tapped is dropped or
    // kept again. With Map settings' Found places at Stamp them there is no round: they are stamped at once.
    struct RegionFind: Identifiable, Equatable, Sendable {
        var id: String
        var name: String
        /// its country, as the files name it ("fr"), and the country's name
        var cc: String
        var country: String
        /// its level's row
        var row: Int
        var visits: [Finds.Visit]
    }
    private(set) var round: [RegionFind]?
    /// the second round being worked out (the working mark shows past 0.4 s)
    @ObservationIgnored private var workingOut = false
    /// the countries the import just stamped, when the round on screen is that import's (its go joins their undo step);
    /// 0 for a round opened again from waiting
    @ObservationIgnored private var roundJoins = 0
    /// the undo stack's top when the round came up (the countries' step): the round joins that step only if it is
    /// still the top (an undo meanwhile took the countries back; joining then merged the regions into an older step)
    @ObservationIgnored private var roundSerial = -1
    /// the second round worked out while the review is up (every found country's regions), so the go never waits on it;
    /// after Add more it holds every read's regions (each read's own worked out, joined to the reads before it)
    @ObservationIgnored private var roundAhead: Task<[RegionFind], Never>?
    /// the regions of the reads before the one on screen: read back with the waiting finds after a relaunch (whose
    /// samples are gone), and the latest worked out, kept in the waiting file with the finds
    @ObservationIgnored private var regionsSoFar: [RegionFind] = []
    /// which working-out is the current one (a newer read, a go or a × makes the one running stale)
    @ObservationIgnored private var aheadJob = 0
    private(set) var roundDropped: Set<String> = []

    var isOpen: Bool { water?.upload ?? false }
    @ObservationIgnored private weak var water: Water?

    static let names = [["Photos", "Location"], ["Pick", "All"], ["File", "Here"]]
    static let icons = [["photo", "locate"], ["photo", "photos"], ["file", "locate"]]
    static let spoken = [["Photos", "Location"], ["Pick photos", "All photos"], ["Location history file", "Where I am now"]]

    /// A9.1 and A9.2: the water to 25% (it stays if it is there), the caption's words out, then the pair in
    func open(water w: Water, map m: MapController) {
        guard !w.upload else { return }
        closing = false
        readToken += 1
        moving = false; reading = false; pending = nil; lineShown = false; fileShare = 0
        // finds waiting: the Upload tool opens straight on their review (9.2); then a round of regions left waiting
        if !order.isEmpty { openReview(water: w, map: m); return }
        if let wr = waitingRound() { openRound(water: w, map: m, wr); return }
        water = w; map = m
        phase = .choosing; captionIn = false; markIn = false; xIn = false; goIn = false; count = 0; message = nil
        step = 0; note = [:]; locating = false; photosBusy = nil
        shapes = [false, false]; words = false
        direct = false
        let at25 = w.stop == .quarter
        w.openUpload()
        job += 1
        let me = job
        // at 25% the caption is cut as the upload takes the water, so the pair comes at once; from elsewhere the
        // water arrives first
        grow(after: at25 ? 0.25 : 0.7, job: me)
    }

    /// the pair in: both icons and both words in one frame.
    private func grow(after d: Double, job me: Int) {
        let start: @MainActor @Sendable () -> Void = { [self] in
            guard me == job else { return }
            shapes = [true, true]
            withAnimation(Motion.quick) { words = true }
            moving = false
        }
        if d <= 0 { start() } else { DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: start) }
    }
    /// the pair out: both icons and both words in one frame
    private func shrink(lead: Int? = nil) {
        shapes = [false, false]
        withAnimation(.smooth(duration: 0.15)) { words = false }
    }

    /// A9.3: a tap on step 1's choices goes to its step 2
    func choose(_ side: Int) {
        guard phase == .choosing, !moving, words else { return }
        if photosBusy != nil || locating { Feel.refuse(); return }
        Feel.tap()
        switch step {
        case 0: go(to: side == 0 ? 1 : 2, lead: side)
        case 1: side == 0 ? pick() : all()
        default: side == 0 ? file() : here()
        }
    }
    /// A9.3 back: step 2 to step 1 (a swipe right on the water)
    func back() {
        guard phase == .choosing, step != 0, !moving else { return }
        Feel.tick()
        readToken += 1
        photosBusy = nil
        go(to: 0, lead: nil)
    }

    /// ADD MORE (9.5: a swipe right on the review): back to step 1 with the finds kept, darkened on the map, to read
    /// another source; its finds join the same review. The water comes to 25% first (the rows roll out as it passes
    /// 50%); the go circle shrinks and the caption rolls out, then the pair grows (A9.3 reversed)
    func addMore() {
        // (not in the second round: its countries are stamped already)
        guard phase == .review, round == nil, !busy, !moving, let w = water else { return }
        Feel.tick()
        readToken += 1
        moving = true
        job += 1
        let me = job
        kept = (finds, order, dropped, droppedTrips)
        keptRound = (roundAhead, regionsSoFar, samples)
        opened = []; datesIn = []
        if w.stop != .quarter { w.go(.quarter) }
        withAnimation(Motion.quick) { goIn = false; captionIn = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [self] in
            guard me == job else { return }
            phase = .choosing; step = 0; note = [:]; locating = false; photosBusy = nil
            shapes = [false, false]; words = false
            grow(after: 0, job: me)
        }
    }

    /// THE REVIEW AGAIN after words (a read that found nothing new, or a file that was not a history, while finds
    /// were kept by Add more): the caption's number rolls back to the kept finds, then the go circle grows
    private func reviewAgain(_ me: Int) {
        phase = .review
        count = order.count - dropped.count
        map?.bringIntoSight(order.filter { !dropped.contains($0) })
        withAnimation(Motion.quick) { captionIn = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in
            guard me == job else { return }
            withAnimation(Motion.quick) { goIn = true }
        }
    }
    private func go(to s: Int, lead: Int?) {
        moving = true
        job += 1
        let me = job
        // the next pair takes the old one's place in the same frame
        _ = lead
        withAnimation(Motion.quick) { step = s }
        locating = false; photosBusy = nil
        grow(after: 0, job: me)
    }

    /// pulled down or a tap on the map: the pair out, then the water back to where it was and the caption in (while
    /// finding, neither closes: finding holds the 25% and owns the map's presses; × cancels)
    func close() {
        // Apple's Photos picker or the Files picker up: the app's own close takes it down first (it could only be
        // closed by its own x before)
        if pickerUp || importerUp { pickerUp = false; importerUp = false; return }
        guard !busy else { return }
        // leaving the review (a pull down): the finds wait (9.6)
        if phase == .review { leave(); return }
        guard let w = water, w.upload, phase == .choosing || phase == .words, !closing else { return }
        readToken += 1
        // nothing half-done carries into the next session
        moving = false; reading = false; pending = nil; lineShown = false; fileShare = 0; kept = nil
        if phase == .words { endWords(close: true); return }
        job += 1
        let me = job
        closing = true
        shrink()
        picking = false; importing = false
        // finds kept by Add more wait, darkened, as when the review is left (9.6)
        if !order.isEmpty {
            if order.allSatisfy({ dropped.contains($0) }) { map?.found = []; forget() } else { save() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
            closing = false
            guard me == job else { return }
            w.closeUpload()
            step = 0; note = [:]; locating = false; photosBusy = nil
        }
    }

    // MARK: the four sources

    /// Pick: Apple's picker, no permission; when it closes with photos or videos, their own place and time are read
    private func pick() { picking = true }
    func picked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let t = readToken
        if direct { readingNow() } else { withAnimation(Motion.quick) { photosBusy = 2 } }
        Task {
            defer { if t == readToken { withAnimation(Motion.quick) { photosBusy = nil } } }
            var out: [HistoryReader.Sample] = []
            for it in items {
                // a video: a copy of its file read for its place and time, then the copy goes
                if it.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    guard let m = try? await it.loadTransferable(type: PickedMovie.self) else { continue }
                    let s = await PhotosReader.sample(movie: m.url)
                    try? FileManager.default.removeItem(at: m.url)
                    if let s { out.append(HistoryReader.Sample(lat: s.lat, lon: s.lon, at: s.at, offset: s.offset, end: nil, asset: it.itemIdentifier)) }
                    continue
                }
                guard let d = try? await it.loadTransferable(type: Data.self), let s = PhotosReader.sample(imageData: d) else { continue }
                out.append(HistoryReader.Sample(lat: s.lat, lon: s.lon, at: s.at, offset: s.offset, end: nil, asset: it.itemIdentifier))
            }
            found(out, from: .photos, read: items.count, token: t)
        }
    }
    /// All: Photos access asked at this press only; refused, the word says so and leads to Settings
    private func all() {
        if note[3] != nil { openSettings(); return }
        let t = readToken
        if direct { readingNow() } else { withAnimation(Motion.quick) { photosBusy = 3 } }
        Task {
            defer { if t == readToken { withAnimation(Motion.quick) { photosBusy = nil } } }
            guard await PhotosReader.ask() else {
                // (from the menu there is no pair to say it on: finding's row says it in the number's place)
                if t == readToken { if direct { Feel.refuse(); found([], from: .photos, read: 0, why: "Allow Photos in Settings", token: t) } else { refuse(3, "Allow Photos in Settings") } }
                return
            }
            let (s, skipped) = await PhotosReader.samples()
            found(s, from: .photos, read: s.count + skipped, token: t)
        }
    }
    /// File: the Files picker, JSON, several at once (Takeout's monthly files go in together)
    private func file() { importing = true }
    func imported(_ urls: [URL]) {
        guard !urls.isEmpty, phase == .choosing, !moving else { return }
        let t = readToken
        // finding starts at once; the line grows along the water's top as the files are read (A9.6)
        reading = true
        fileShare = 0
        lineShown = true
        startFinding()
        let sizes = urls.map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 1 }
        let total = Double(max(1, sizes.reduce(0, +)))
        Task.detached(priority: .userInitiated) {
            var out: [HistoryReader.Sample] = []
            var unreadable = 0, notHistory = 0
            var before = 0.0
            for (k, u) in urls.enumerated() {
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                let mine = Double(sizes[k])
                let base = before
                defer { before += mine }
                guard let d = try? Data(contentsOf: u, options: .alwaysMapped) else { unreadable += 1; continue }
                let r = HistoryReader.read(d) { share in
                    let all = (base + share * mine) / total
                    Task { @MainActor in UploadState.shared.readShare(all, token: t) }
                }
                if let r { out += r.samples } else { notHistory += 1 }
                let done = (base + mine) / total
                await MainActor.run { UploadState.shared.readShare(done, token: t) }
            }
            let got = out
            // nothing read from any file: A9.8 says why in the number's place
            let why: String? = !got.isEmpty || urls.isEmpty ? nil
                : unreadable == urls.count ? "Couldn’t read this file"
                : notHistory > 0 && unreadable == 0 ? "That file is not a location history" : nil
            await MainActor.run { UploadState.shared.found(got, from: .history, read: urls.count, why: why, token: t) }
        }
    }
    /// the file's share read, on the quick curve so the line never jumps
    func readShare(_ v: Double, token t: Int) {
        guard t == readToken, reading else { return }
        withAnimation(Motion.quick) { fileShare = max(fileShare, min(1, v)) }
    }
    /// Here: one fix, When In Use asked at this press only; the icon gives way to the working mark while it waits
    private func here() {
        if note[5] == "Allow Location in Settings" { openSettings(); return }
        guard !locating else { return }
        withAnimation(Motion.quick) { note[5] = nil; locating = true }
        let t = readToken
        if direct { readingNow() }
        Task {
            let r = await OneFix.shared.get()
            guard t == readToken else { return }
            withAnimation(Motion.quick) { locating = false }
            switch r {
            case .fix(let l):
                Feel.land(speed: 0)
                found([HistoryReader.Sample(lat: l.coordinate.latitude, lon: l.coordinate.longitude, at: l.timestamp,
                                            offset: nil, end: nil, asset: nil)], from: .history, read: 1, token: t)
            case .refused:
                if direct { Feel.refuse(); found([], from: .history, read: 0, why: "Allow Location in Settings", token: t) } else { refuse(5, "Allow Location in Settings") }
            case .none:
                if direct { Feel.refuse(); found([], from: .history, read: 0, why: "Can’t find you", token: t) } else { refuse(5, "Can’t find you") }
            }
        }
    }
    private func refuse(_ k: Int, _ say: String) {
        Feel.refuse()
        withAnimation(Motion.quick) { note[k] = say }
    }
    private func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }

    /// what was read: finding starts (A9.4): the pair out, then the caption (World / 0 / found), the mark and the ×
    private func found(_ s: [HistoryReader.Sample], from src: MarkSource, read n: Int, why: String? = nil, token: Int? = nil) {
        NSLog("wya upload read %d items: %d samples with a place (%@)", n, s.count, src == .photos ? "photos" : "history")
        // a read from a sheet or step that has gone since is dropped
        guard token == nil || token == readToken, let w = water, w.upload else { return }
        // a file's finding has already started (its line growing): the samples go to it.
        if reading {
            pending = (s, src, why)
            reading = false
            withAnimation(Motion.quick) { fileShare = 0 }
            if findingIn { deliver() }
            return
        }
        guard phase == .choosing, !moving else { return }
        pending = (s, src, why)
        startFinding()
    }

    /// A9.4: the pair out, then the caption (World / 0 / found), the mark and the ×; the samples are worked out once
    /// they are all in place (a file's are still being read: its line grows along the water's top meanwhile)
    private func startFinding() {
        job += 1
        let me = job
        moving = true
        findingIn = false
        shrink()
        DispatchQueue.main.async { [self] in
            guard me == job else { return }
            phase = .finding
            speakCount(me)
            // after Add more the number rolls on from the finds kept
            count = order.count - dropped.count
            // (after the map's caption has rolled out, its letters one after another: rolled in at once, "Places" and "World" stood over each
            // other in the same place for a tenth of a second, the two numbers too, 18 Dec film upmark)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [self] in
                guard me == job else { return }
                withAnimation(Motion.quick) { captionIn = true }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in
                guard me == job else { return }
                withAnimation(Motion.quick) { markIn = true; xIn = true }
                moving = false
                findingIn = true
                if !reading { deliver() }
            }
        }
    }
    /// VOICEOVER WHILE FINDING (9.4): every 5 s the count so far; the end says "Done" itself
    private func speakCount(_ me: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
            guard me == job, phase == .finding else { return }
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: "\(count) \(count == 1 ? "place" : "places") found")
            }
            speakCount(me)
        }
    }
    private func deliver() {
        guard let p = pending else { return }
        pending = nil
        samples = p.0; readSource = p.1; failed = p.2
        // a review joined by Add more keeps its first source (its stamps and its undo words)
        if order.isEmpty { source = p.1 }
        let me = job
        // the line draws back into its left end first (A9.6), then the finds come
        DispatchQueue.main.asyncAfter(deadline: .now() + (lineShown ? 0.28 : 0)) { [self] in
            guard me == job, phase == .finding else { return }
            lineShown = false
            find(me)
        }
    }
    /// a read waiting for finding's row to be in place
    @ObservationIgnored private var pending: ([HistoryReader.Sample], MarkSource, String?)?
    @ObservationIgnored private var findingIn = false
    /// a file is being read: the share read so far, drawn as the line along the water's top (A9.6)
    @ObservationIgnored private var reading = false
    private(set) var fileShare: Double = 0
    private(set) var lineShown = false

    #if DEBUG
    /// the test driver's read: a few dated points in eight countries, as if a history file had given them (none in
    /// a place you have stamped twice, one at sea), or none at all
    func testRead(empty: Bool = false, more: Bool = false) {
        // `more`: a second source for Add more (Japan again with a new trip, and Brazil)
        let second: [(Double, Double, String)] = [(35.68, 139.69, "2025-03-01T03:00:00Z"), (-22.91, -43.17, "2023-02-18T15:00:00Z")]
        let pts: [(Double, Double, String)] = more ? second : [(38.72, -9.14, "2024-08-03T10:00:00Z"), (38.72, -9.14, "2024-08-05T10:00:00Z"), (38.72, -9.14, "2023-01-10T10:00:00Z"), (38.72, -9.14, "2022-05-20T10:00:00Z"),
            (35.68, 139.69, "2024-04-01T03:00:00Z"), (48.86, 2.35, "2023-06-10T12:00:00Z"), (-33.87, 151.21, "2022-12-24T01:00:00Z"),
            (64.14, -21.94, "2021-07-01T12:00:00Z"), (-1.29, 36.82, "2020-02-02T09:00:00Z"), (19.43, -99.13, "2019-11-01T18:00:00Z"),
            (-13.16, -72.54, "2018-05-05T15:00:00Z"), (30.0, -40.0, "2018-05-06T15:00:00Z")]
        let s = empty ? [] : pts.compactMap { p in HistoryReader.date(p.2).map { HistoryReader.Sample(lat: p.0, lon: p.1, at: $0, offset: 0, end: nil, asset: nil) } }
        found(s, from: .history, read: s.count)
    }
    #endif

    /// the places, from the samples (in the borders view you chose: the map's own shapes), then each darkens as the
    /// number rolls up: at most 10 steps a second, all within about 2 s
    private func find(_ me: Int) {
        guard let m = map, let world = m.world else { return }
        let placeAt: (Double, Double) -> String? = { lat, lon in
            world.place(at: EqualEarth.project(lon: lon, lat: lat)).map { world.places[$0].id }
        }
        let rows = HistoryReader.presence(samples, placeAt: placeAt)
        // (YOUR HOME FROM PROFILE when you picked one: never passed, a four-month trip in the photos picked was guessed
        // as home and stamped with no trips, critic 17 Dec)
        let home = ProfileStore.shared.me.home.flatMap { h in
            (world.placeIndex[h.cc.lowercased()] ?? world.placeIndex[h.cc.uppercased()]).map { world.places[$0].id }
        }
        let all = Finds.finds(rows, source: readSource, home: home)
        let index = Dictionary(world.places.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        // finds kept by Add more stay; the new ones join them (a place found again gains the new trips)
        let had = self.order
        let keptCount = had.count - dropped.count
        joinFinds(all)
        self.order = had + all.compactMap { index[$0.place] }.filter { !had.contains($0) }
        opened = []; datesIn = []
        let order = Array(self.order.dropFirst(had.count))
        NSLog("wya upload found %d places (%d new) from %d rows", all.count, order.count, rows.count)
        // nothing new to darken (new trips joined to kept places, or a history read before): straight back to the
        // review, its places in sight (one whose places were all found already was said to hold none, 24 Dec)
        if order.isEmpty, !all.isEmpty, !had.isEmpty {
            m.bringIntoSight(self.order.filter { !dropped.contains($0) })
            ready(me)
            return
        }
        // (what was read says why nothing came: "No places found" alone gave no reason)
        if order.isEmpty { say(failed ?? (readSource == .photos ? "No locations in these photos" : "No places in this history")); return }
        let per = max(1, Int((Double(order.count) / 20).rounded(.up)))
        // (every new find in sight as it darkens: Japan and Peru found from a history with the map on Europe darkened
        // off the screen, 12 Dec)
        m.bringIntoSight(order, every: true)
        func step(_ k: Int) {
            guard me == job, phase == .finding else { return }
            let upto = min(order.count, k + per)
            m.found.formUnion(order[k ..< upto])
            withAnimation(Motion.quick) { count = keptCount + upto }
            if upto < order.count {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { step(upto) }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in ready(me) }
            }
        }
        step(0)
    }

    /// A9.7: the mark goes first; then the go circle grows from the ×'s centre behind it, the × giving way to the
    /// stamp's place (the review, 9.5, starts here)
    /// a new read's finds joined to the kept ones: a place found again gains the new trips (trips that overlap or
    /// touch become one); a trip dropped alone stays dropped where it is unchanged
    private func joinFinds(_ new: [Finds.Find]) {
        var out = finds
        for f in new {
            guard let k = out.firstIndex(where: { $0.place == f.place }) else { out.append(f); continue }
            let old = out[k]
            let off = Set((droppedTrips[f.place] ?? []).compactMap { old.visits.indices.contains($0) ? old.visits[$0] : nil }
                .map { "\($0.from)\($0.to)" })
            var v = (old.visits + f.visits).sorted { $0.from < $1.from }
            var joined: [Finds.Visit] = []
            for x in v {
                if var last = joined.last, x.from <= last.to.plus(1) {
                    if x.to > last.to { last.to = x.to }
                    last.count += x.count
                    joined[joined.count - 1] = last
                } else { joined.append(x) }
            }
            v = joined
            out[k].visits = v
            out[k].home = old.home || f.home
            let still = Set(v.indices.filter { off.contains("\(v[$0].from)\(v[$0].to)") })
            droppedTrips[f.place] = still.isEmpty ? nil : still
        }
        finds = out
    }

    private func ready(_ me: Int) {
        guard me == job, phase == .finding else { return }
        UIAccessibility.post(notification: .announcement, argument: "Done, \(count) \(count == 1 ? "place" : "places") found")
        withAnimation(Motion.quick) { markIn = false; if stampAtOnce { xIn = false } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [self] in
            guard me == job else { return }
            phase = .review
            // (kept on disk from the first moment, as a drop or a keep already is: the put-away save comes only once
            // the app is in the background, about 10 s after leaving, and an app ended before then lost the finds)
            save()
            // the regions inside every found country, worked out now, off the main thread, for the go's second round
            // (joined to the regions of the reads before this one: Add more, or a review kept over a relaunch)
            if let m = map, let w = m.world {
                let ids = order.map { w.places[$0].id.lowercased() }, read = samples, src = readSource
                let before = roundAhead, soFar = regionsSoFar
                aheadJob += 1
                let mine = aheadJob
                roundAhead = Task { [self] in
                    let old = await before?.value ?? soFar
                    let all = Self.joined(old, await Self.regionsFound(in: ids, samples: read, world: w, source: src))
                    // kept with the finds: the review left now (or already) still has them after a relaunch
                    if self.aheadJob == mine {
                        self.regionsSoFar = all
                        if !self.order.isEmpty, self.water?.upload != true || Self.waitingURL.map({ FileManager.default.fileExists(atPath: $0.path) }) == true {
                            self.save()
                        }
                    }
                    return all
                }
            }
            // Map settings' Found places = Stamp them: no review, the finds land as stamps at once (9.4)
            if stampAtOnce { go(); return }
            withAnimation(Motion.quick) { goIn = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { Feel.land(speed: 0) }
        }
    }

    private var stampAtOnce: Bool { MapSettingsStore.shared.value.foundPlaces == "stamp" }

    /// THE REVIEW'S ROWS (9.5 at 50%): newest trip first, the dropped ones at the end
    struct Row: Identifiable, Equatable {
        var id: String
        var place: Int
        var name: String
        var line: String
        var dropped: Bool
        /// each found trip's dates (Its dates), and the ones dropped alone
        var trips: [String]
        var tripsDropped: Set<Int>
        var open: Bool
        var datesIn: Bool
        /// the flag shown (the place's own when empty; a region's country's in the second round)
        var flag: String = ""
    }
    var rows: [Row] {
        // the second round: its regions, each under its country's flag, its country and dates under its name
        if let r = round {
            let all = r.map { f in
                Row(id: f.id, place: -1, name: f.name,
                    line: f.visits.isEmpty ? f.country : "\(f.country) · \(f.visits.count == 1 ? Self.range(f.visits[0]) : "\(f.visits.count) trips")",
                    dropped: roundDropped.contains(f.id), trips: [], tripsDropped: [], open: false, datesIn: false, flag: f.cc)
            }
            _ = orderSettle
            let held = heldOrder?.round ?? roundDropped
            return all.filter { !held.contains($0.id) } + all.filter { held.contains($0.id) }
        }
        guard let w = map?.world else { return [] }
        let byPlace = Dictionary(finds.map { ($0.place, $0) }, uniquingKeysWith: { a, _ in a })
        let all: [Row] = order.compactMap { i in
            let p = w.places[i]
            guard let f = byPlace[p.id] else { return nil }
            let stamped = MarkStore.shared.state(.country(p.id)).stamped
            let off = droppedTrips[p.id] ?? []
            var kept = f
            kept.visits = f.visits.enumerated().filter { !off.contains($0.offset) }.map(\.element)
            return Row(id: p.id, place: i, name: p.n, line: Self.line(off.count < f.visits.count ? kept : f, stamped: stamped),
                       dropped: dropped.contains(i), trips: f.visits.map(Self.range), tripsDropped: off, open: opened.contains(p.id),
                       datesIn: datesIn.contains(p.id))
        }
        func last(_ r: Row) -> LocalDay { byPlace[r.id]?.visits.last?.to ?? LocalDay(y: 0, m: 1, d: 1) }
        _ = orderSettle
        let held = heldOrder?.dropped ?? dropped
        return all.filter { !held.contains($0.place) }.sorted { last($0) > last($1) } + all.filter { held.contains($0.place) }.sorted { last($0) > last($1) }
    }
    /// a find's second line: its trip's dates,, for a place already stamped, "Home" for your home base
    static func line(_ f: Finds.Find, stamped: Bool) -> String {
        if f.home { return "Home" }
        let n = f.visits.count
        if stamped { return "+\(n) \(n == 1 ? "trip" : "trips")" }
        if n != 1 { return "\(n) trips" }
        return range(f.visits[0])
    }
    /// one trip's dates, arrived to left:,,
    /// (the app's one voice for a run of days, WhenWords.range; a past trip always with its year)
    static func range(_ v: Finds.Visit) -> String {
        WhenWords.range((v.from.y, v.from.m, v.from.d), (v.to.y, v.to.m, v.to.d))
    }

    // MARK: waiting finds (9.6)

    /// the kept finds' trips as calendar entries (Part 9.9: open finds are on the calendar until their review)
    var calendarFinds: [CalendarIndex.Entry] {
        guard let w = map?.world else { return [] }
        let keptIds = Set(order.filter { !dropped.contains($0) }.map { w.places[$0].id })
        return finds.filter { keptIds.contains($0.place) }.flatMap { f in
            let off = droppedTrips[f.place] ?? []
            return f.visits.indices.filter { !off.contains($0) }.map { i in
                CalendarIndex.Entry(kind: .find, key: .country(f.place), from: f.visits[i].from, to: f.visits[i].to, source: source.rawValue)
            }
        }
    }

    /// a waiting find (not stamped since) at this place
    func waits(_ i: Int) -> Bool { phase == .choosing && order.contains(i) && !dropped.contains(i) }
    /// QUICK STAMPING ON A WAITING FIND (9.6): that one find is kept, stamped with its found trips (the trips dropped
    /// alone left out) as any quick stamp, and waits no more; false when the place is not a waiting find
    func stampWaiting(_ i: Int) -> Bool {
        guard waits(i), let m = map, let w = m.world, i < w.places.count else { return false }
        let p = w.places[i]
        // stamped since: the quick tap is the plain toggle (it unstamps)
        guard !MarkStore.shared.state(.country(p.id)).stamped,
              let f = finds.first(where: { $0.place == p.id }) else { return false }
        let off = droppedTrips[p.id] ?? []
        let row = TravelStore.Found(key: .country(p.id), name: p.n, cc: p.id.uppercased(),
                                    trips: f.visits.enumerated().filter { !off.contains($0.offset) }
                                        .map { ($0.element.from.description, $0.element.to.description) })
        let src = source
        Feel.stamp()
        // it waits no more on the map at once; the waiting file follows once the write has landed (put back alone if the
        // store refuses it, whatever else changed meanwhile)
        finds.removeAll { $0.place == p.id }
        order.removeAll { $0 == i }
        droppedTrips[p.id] = nil
        m.found.remove(i)
        Task {
            let ok = await MarkStore.shared.importFinds([row], source: src, words: "\(p.n) from your \(src == .photos ? "photos" : "history")")
            if ok {
                if order.allSatisfy({ dropped.contains($0) }) { m.found = []; forget() } else { save() }
                UIAccessibility.post(notification: .announcement, argument: "\(p.n) stamped")
            } else {
                // (the store says it: "Not kept" in the drop, with its one buzz)
                if !finds.contains(where: { $0.place == p.id }) { finds.append(f) }
                if !order.contains(i) { order.append(i) }
                if !off.isEmpty { droppedTrips[p.id] = off }
                m.found = Set(order).subtracting(dropped)
            }
        }
        return true
    }
    /// a find of the review on screen (kept or dropped): its hold menu is the review's (11.7)
    func reviewing(_ i: Int) -> Bool { phase == .review && order.contains(i) }
    /// Show in the list (the found country's hold menu): the water to 50%, where the rows are, with its dates opened
    /// a find's row asked into view: its id, and a count that changes with each ask (the same row can be asked again)
    var scrollID: String?
    var scrollAsk = 0
    /// SHOW IN THE LIST (the map's menu on a found country, 11.5): the water at 50% or above, the row scrolled to
    func scrollToRow(_ id: String) {
        guard phase == .review, let w = water else { return }
        if w.stop == .quarter || w.stop == .closed { w.go(.half) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [self] in scrollID = id; scrollAsk += 1 }
    }
    func showInList(_ id: String) {
        guard phase == .review, let w = water else { return }
        if w.stop == .quarter || w.stop == .closed { w.go(.half) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [self] in scrollID = id; scrollAsk += 1 }
        if !opened.contains(id) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                if !opened.contains(id) { toggleDates(id) }
            }
        }
    }

    /// THE REVIEW AGAIN (a tap on a waiting find, or the Upload tool): the water to 25%, the caption's number rolls to
    /// the waiting finds and its tail to "found", then the go circle grows at its place (A9.7's last half)
    func openReview(water w: Water, map m: MapController) {
        guard !w.upload, !order.isEmpty else { return }
        Feel.tap()
        moving = false; reading = false; pending = nil; lineShown = false; fileShare = 0; kept = nil
        water = w; map = m
        let at25 = w.stop == .quarter
        w.openUpload()
        phase = .review
        captionIn = false; markIn = false; xIn = false; goIn = false; message = nil
        count = order.count - dropped.count
        // (the finds in sight as the water comes down: from the tools the map may be anywhere)
        m.bringIntoSight(order.filter { !dropped.contains($0) })
        job += 1
        let me = job
        DispatchQueue.main.asyncAfter(deadline: .now() + (at25 ? 0.36 : 0.45)) { [self] in
            guard me == job else { return }
            withAnimation(Motion.quick) { captionIn = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in
                guard me == job else { return }
                withAnimation(Motion.quick) { goIn = true }
            }
        }
    }

    /// the second round is the review up (its rows are regions)
    var inRound: Bool { round != nil }
    /// THE REVIEW LEFT FROM OUTSIDE THE WATER (9.5's table): a tap on the sea, the wheel, a tab; and in the second
    /// round a tap on the map too. Its finds (or regions) wait, as after a pull down
    func leaveReview() {
        guard phase == .review else { return }
        // a go being written: the round that comes of it is left as it would have been (it waits)
        if busy { leaveAsked = true; return }
        leave()
    }
    @ObservationIgnored private var leaveAsked = false

    /// LEAVING THE REVIEW (A9.13: a pull down): the go circle shrinks into its centre and the caption rolls back to
    /// your count; the finds stay darkened on the map, waiting, and are kept for the next launch
    private func leave() {
        if round != nil { leaveRound(); return }
        guard let w = water, phase == .review, !busy else { return }
        Feel.land(speed: 0)
        busy = true
        job += 1
        let me = job
        withAnimation(Motion.quick) { goIn = false; captionIn = false }
        opened = []; datesIn = []; kept = nil
        // every find dropped: nothing is left waiting (the way to let a whole upload go)
        if order.allSatisfy({ dropped.contains($0) }) { map?.found = []; forget() } else { save() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            busy = false
            guard me == job else { return }
            phase = .choosing; step = 0
            w.uploadFrom = nil
            w.closeUpload()
        }
    }

    /// the waiting finds' file, beside the store (in the app's own Application Support)
    private static var waitingURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("waiting-finds.json")
    }
    private struct Waiting: Codable {
        struct Find: Codable { var place: String; var visits: [[String]]; var home: Bool }
        var source: String
        var finds: [Find]
        var dropped: [String]
        /// trips dropped alone (older files have none)
        var droppedTrips: [String: [Int]]?
        /// the regions found inside these places, for the second round (older files have none)
        var regions: [WaitingRound.Region]?
    }
    /// the app put away with a review or a round up: kept as if left (the finds or regions wait), the sheet as it is
    func backgrounded() {
        NSLog("wya upload put away: phase %@, %d finds, round %d", "\(phase)", order.count, round?.count ?? -1)
        if round != nil { saveRound(); return }
        if phase == .review, !order.isEmpty { save() }
    }
    private func save() {
        guard let url = Self.waitingURL, let w = map?.world else { return }
        let ids = Set(order.map { w.places[$0].id })
        let out = Waiting(source: source.rawValue,
                          finds: finds.filter { ids.contains($0.place) }.map { f in
                              .init(place: f.place, visits: f.visits.map { [$0.from.description, $0.to.description] }, home: f.home) },
                          dropped: dropped.map { w.places[$0].id },
                          droppedTrips: droppedTrips.mapValues { Array($0).sorted() },
                          regions: regionsSoFar.isEmpty ? nil : Self.encode(regionsSoFar))
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(out) { try? d.write(to: url, options: .atomic) }
        calendarChanged()
    }
    /// the open finds are on the calendar (9.9): it is rebuilt when they change
    private func calendarChanged() { Task { await MarkStore.shared.refreshCalendar() } }
    /// SIGN OUT: another account must never see these finds
    func signedOut() {
        job += 1
        map?.found = []
        forget()
        // another account never sees these regions either
        round = nil; roundDropped = []
        forgetRound()
        if water?.upload == true { phase = .choosing; step = 0; count = 0; water?.closeUpload() }
    }
    /// nothing waits any more (go, ×): the file goes too
    private func forget() {
        order = []; dropped = []; finds = []; droppedTrips = [:]; opened = []; datesIn = []; kept = nil
        calendarKept = nil
        roundAhead = nil; regionsSoFar = []; aheadJob += 1
        if let url = Self.waitingURL { try? FileManager.default.removeItem(at: url) }
        calendarChanged()
    }
    /// at launch, once the map is loaded: the waiting finds back, darkened (a place stamped since is not drawn darkened;
/// at the review it reads)
    func restoreWaiting(map m: MapController) {
        guard let url = Self.waitingURL, let d = try? Data(contentsOf: url), let x = try? JSONDecoder().decode(Waiting.self, from: d),
              let w = m.world else { return }
        map = m
        source = MarkSource(rawValue: x.source) ?? .history
        let index = Dictionary(w.places.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        finds = x.finds.compactMap { f in
            let v = f.visits.compactMap { p -> Finds.Visit? in
                guard p.count == 2, let a = LocalDay(p[0]), let b = LocalDay(p[1]) else { return nil }
                return Finds.Visit(from: a, to: b, count: 1)
            }
            return Finds.Find(place: f.place, visits: v, home: f.home)
        }
        order = finds.compactMap { index[$0.place] }
        dropped = Set(x.dropped.compactMap { index[$0] })
        droppedTrips = (x.droppedTrips ?? [:]).mapValues(Set.init)
        regionsSoFar = Self.decode(x.regions ?? [])
        roundAhead = nil; aheadJob += 1
        opened = []; datesIn = []
        m.found = Set(order).subtracting(dropped)
        NSLog("wya upload: %d finds waiting", order.count)
    }

    /// THE ROWS STAY WHERE THEY ARE while you are tapping them (a dropped row went to the end at once, so a second
    /// tap meant to keep it again landed on the row that slid into its place and dropped that one): they keep the
    /// order they had at the first tap, and move once no row has been tapped for 1.2 s (as Reminders' done rows)
    @ObservationIgnored private var heldOrder: (dropped: Set<Int>, round: Set<String>)?
    private var orderSettle = 0
    private func holdOrder() {
        if heldOrder == nil { heldOrder = (dropped, roundDropped) }
        orderSettle += 1
        let me = orderSettle
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [self] in
            guard me == orderSettle else { return }
            heldOrder = nil
            withAnimation(Motion.chrome) { orderSettle += 1 }
        }
    }

    /// a review row tapped, swiped or chosen in its menu: a country of the first round, a region of the second
    func tapRow(_ r: Row) {
        guard round != nil else { _ = tap(r.place); return }
        guard phase == .review, !busy else { return }
        Feel.tap()
        holdOrder()
        if roundDropped.contains(r.id) { roundDropped.remove(r.id) } else { roundDropped.insert(r.id) }
        withAnimation(Motion.quick) { count = (round?.count ?? 0) - roundDropped.count }
    }

    /// THE REVIEW: a found country tapped is dropped (its darkening goes in one frame, the number rolls down) or kept
    /// again; true when the tap was the review's
    func tap(_ i: Int) -> Bool {
        guard phase == .review, !busy, let m = map, order.contains(i) else { return false }
        Feel.tap()
        holdOrder()
        if dropped.contains(i) {
            dropped.remove(i); m.found.insert(i)
            // kept again with every trip dropped alone: its trips come back with it (a find is never kept with none)
            if let w = m.world, let f = finds.first(where: { $0.place == w.places[i].id }),
               (droppedTrips[f.place]?.count ?? 0) >= f.visits.count { droppedTrips[f.place] = nil }
        } else { dropped.insert(i); m.found.remove(i) }
        withAnimation(Motion.quick) { count = order.count - dropped.count }
        calendarChanged()
        return true
    }

    /// ITS DATES (the row's hold menu): the row opens under itself to one row per found trip, or closes again
    func toggleDates(_ id: String) {
        guard phase == .review, !busy else { return }
        Feel.tap()
        datesJob += 1
        let me = datesJob
        if opened.contains(id) {
            withAnimation(Motion.quick) { _ = datesIn.remove(id) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [self] in
                guard me == datesJob else { return }
                withAnimation(Motion.chrome) { _ = opened.remove(id) }
            }
        } else {
            withAnimation(Motion.chrome) { _ = opened.insert(id) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [self] in
                guard me == datesJob, phase == .review, opened.contains(id) else { return }
                withAnimation(Motion.quick) { _ = datesIn.insert(id) }
            }
        }
    }

    /// A TRIP'S ×: that trip alone is dropped (an import can find a weekend you were not there), or kept again; with
    /// every trip dropped the place is dropped, and keeping one keeps the place again
    func tapTrip(_ id: String, _ k: Int) {
        guard phase == .review, !busy, let m = map, let i = m.world?.placeIndex[id],
              let f = finds.first(where: { $0.place == id }), f.visits.indices.contains(k) else { return }
        Feel.tap()
        var off = droppedTrips[id] ?? []
        // a trip kept again keeps its place; dropping a trip never brings a dropped place back
        let keeping = off.contains(k) || dropped.contains(i)
        if dropped.contains(i) {
            // the place was dropped whole: keeping this trip keeps the place with this trip alone
            off = Set(f.visits.indices).subtracting([k])
        } else if off.contains(k) { off.remove(k) } else { off.insert(k) }
        droppedTrips[id] = off.isEmpty ? nil : off
        let none = off.count >= f.visits.count
        if keeping && !none && dropped.contains(i) { dropped.remove(i); m.found.insert(i) }
        if !keeping && none && !dropped.contains(i) { dropped.insert(i); m.found.remove(i) }
        withAnimation(Motion.quick) { count = order.count - dropped.count }
        calendarChanged()
    }

    // THE CALENDAR: the same finds a day at a time, full screen
    var calendarOpen = false
    /// the finds as days: each found day its place (the first find listed on a day it shares), crossed out where its
    /// place or that trip was dropped at the review
    func calendarEdit() -> CalendarEdit? {
        guard phase == .review, round == nil, let w = map?.world else { return nil }
        let droppedIDs = Set(dropped.map { w.places[$0].id })
        var days: [LocalDay: String] = [:]
        var crossed: Set<LocalDay> = []
        for f in finds where !f.home {
            let off = droppedTrips[f.place] ?? []
            for (k, v) in f.visits.enumerated() {
                var d = v.from
                while d <= v.to {
                    if days[d] == nil {
                        days[d] = f.place
                        if droppedIDs.contains(f.place) || off.contains(k) { crossed.insert(d) }
                    }
                    d = d.plus(1)
                }
            }
        }
        return days.isEmpty ? nil : CalendarEdit(days: days, crossed: crossed)
    }
    /// the places kept that the calendar never shows (another's days, or home): Stamp N keeps them
    /// the places the review keeps, by id: the calendar counts those no day of it shows itself, in the same frame as
    /// its own days (counted here, a frame later, "Stamp 2" rolled to 1 and back on every fill, filmed 19 Dec)
    func calendarListed() -> Set<String> {
        guard let w = map?.world else { return [] }
        return Set(order.filter { !dropped.contains($0) }.map { w.places[$0].id })
    }
    /// THE CALENDAR AS YOU LEFT IT: its × put it away and every edit with it, unasked (critic 17 Dec). Now its edits
    /// wait while it is away; open again, it is as you left it. A change at the review (a place or trip dropped or
    /// kept) gives it new days, so it starts again from them; Stamp and the upload's end let it go.
    private(set) var calendarKept: CalendarEdit?
    func openCalendar() {
        guard phase == .review, !busy, round == nil, let fresh = calendarEdit() else { return }
        Feel.tap()
        if calendarKept?.startsAs(fresh) != true { calendarKept = fresh }
        calendarOpen = true
    }
    /// ADD N on the calendar: each place kept with the days left to it (runs of days its trips), the places with none
    /// dropped, then stamped as the review's go stamps
    /// (ONLY WHAT THE CALENDAR SHOWED: it shows one place a day, so a place whose days were all another's (a day trip to
    /// Monaco inside a France stay) and the home country were never on it, and Add dropped them, where the review's
    /// Stamp all kept both, critic 17 Dec. A place never shown keeps what it had; one shown keeps its days the calendar
    /// gave to another place)
    func addFromCalendar(_ kept: [String: [LocalDay]]) {
        guard phase == .review, !busy, let m = map, let w = m.world else { return }
        let shownDays = calendarEdit()?.days ?? [:]
        let shown = Set(shownDays.values)
        finds = finds.map { f in
            guard var ds = kept[f.place], !ds.isEmpty else { return f }
            for v in f.visits {
                var d = v.from
                while d <= v.to {
                    if let o = shownDays[d], o != f.place, !ds.contains(d) { ds.append(d) }
                    d = d.plus(1)
                }
            }
            ds.sort()
            var visits: [Finds.Visit] = []
            for d in ds {
                if var v = visits.last, v.to.plus(1) == d { v.to = d; v.count += 1; visits[visits.count - 1] = v }
                else { visits.append(Finds.Visit(from: d, to: d, count: 1)) }
            }
            var g = f; g.visits = visits
            return g
        }
        droppedTrips = [:]
        for i in order {
            let id = w.places[i].id
            if kept[id]?.isEmpty == false { dropped.remove(i); m.found.insert(i) }
            else if shown.contains(id) { dropped.insert(i); m.found.remove(i) }
        }
        count = order.count - dropped.count
        calendarOpen = false
        calendarKept = nil
        save()
        go()
    }

    /// SHOW ON THE MAP (the row's hold menu): the water comes down to 25% (the rows roll out as it passes 50%) and the
    /// camera frames the place, which darkens for a moment
    func show(_ i: Int) {
        guard phase == .review, !busy, let m = map, let w = water else { return }
        Feel.tap()
        if w.stop != .quarter { w.go(.quarter) }
        m.show(place: i, sheetTop: w.y(.quarter))
    }

    /// GO (A9.10): every kept find becomes a stamp with its found trips, in one write and one undo step; the go
    /// circle shrinks into its centre, the caption's tail rolls back to and the number to your count (the map's
    /// colours change in one frame as the write lands); then the sheet gives the water back
    func go() {
        if round != nil { goRound(); return }
        guard phase == .review, !busy, let m = map, let world = m.world, let w = water else { return }
        let kept = order.filter { !dropped.contains($0) }
        guard !kept.isEmpty else { Feel.refuse(); return }
        Feel.stamp()
        // from here until the write has landed, taps, pulls and a second go wait
        busy = true
        leaveAsked = false
        job += 1
        let me = job
        let byPlace = Dictionary(finds.map { ($0.place, $0) }, uniquingKeysWith: { a, _ in a })
        let rows: [TravelStore.Found] = kept.compactMap { i in
            let p = world.places[i]
            guard let f = byPlace[p.id] else { return nil }
            let off = droppedTrips[p.id] ?? []
            return TravelStore.Found(key: .country(p.id), name: p.n, cc: p.id.uppercased(),
                                     trips: f.visits.enumerated().filter { !off.contains($0.offset) }
                                        .map { ($0.element.from.description, $0.element.to.description) })
        }
        let src = source
        let n = rows.count
        withAnimation(Motion.quick) { goIn = false; captionIn = false }
        // above 25% the water comes down first (the rows roll out as it passes 50%)
        if w.stop != .quarter { w.go(.quarter) }
        Task {
            let ok = await MarkStore.shared.importFinds(rows, source: src, words: "\(n) \(n == 1 ? "place" : "places") from your \(src == .photos ? "photos" : "history")")
            guard ok else {
                // the store refused the write: nothing was stamped, the finds stay and the review comes back (the
                // store says "Not kept" in the drop, with its one buzz)
                busy = false
                withAnimation(Motion.quick) { captionIn = true; goIn = true }
                return
            }
            m.found = []
            let read = samples
            let ahead = roundAhead, soFar = regionsSoFar
            // the trips dropped alone in the first round: a region is not found on those days either
            var off: [String: [Finds.Visit]] = [:]
            for f in finds { if let d = droppedTrips[f.place] { off[f.place.lowercased()] = d.sorted().compactMap { $0 < f.visits.count ? f.visits[$0] : nil } } }
            forget()
            // what else was found inside the countries just stamped (9.5's second round); past 0.4 s the working mark
            // says it is being worked out (12.2)
            workingOut = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in if workingOut, me == job { withAnimation(Motion.quick) { markIn = true } } }
            let keptIDs = Set(rows.map { $0.key.id.lowercased() })
            let found: [RegionFind]
            if let ahead { found = await ahead.value }
            // a review read back after a relaunch: its samples are gone, its regions were kept with it
            else if read.isEmpty { found = soFar }
            else { found = Self.joined(soFar, await Self.regionsFound(in: Array(keptIDs), samples: read, world: world, source: src)) }
            let fresh = found.filter { keptIDs.contains($0.cc) }
                .filter { !MarkStore.shared.state(PlaceKey(.region, $0.id)).stamped }
                .compactMap { r -> RegionFind? in
                    guard let gone = off[r.cc], !gone.isEmpty, !r.visits.isEmpty else { return r }
                    var k = r
                    k.visits = r.visits.filter { v in !gone.contains { $0.from <= v.to && v.from <= $0.to } }
                    return k.visits.isEmpty ? nil : k
                }
            workingOut = false
            if markIn { withAnimation(Motion.quick) { markIn = false } }
            // regions left waiting by an earlier round join this one (so stamping it never loses them)
            let have = Set(fresh.map(\.id))
            let more = fresh + (waitingRound()?.1 ?? []).filter { !have.contains($0.id) }
            if !more.isEmpty, me == job {
                if stampAtOnce {
                    _ = await Self.importRegions(more, source: src, places: n)
                } else {
                    // the caption has rolled out with the go: it rolls back in as the round's (A9.14)
                    round = more; roundDropped = []; roundJoins = n; roundSerial = MarkStore.shared.undoSerial
                    count = more.count
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                        busy = false
                        guard me == job else { return }
                        // left (a tab, the wheel, the sea) while the go was written: the round waits for next time
                        if leaveAsked { leaveAsked = false; phase = .review; leaveRound(); return }
                        withAnimation(Motion.quick) { captionIn = true; goIn = true }
                    }
                    return
                }
            }
            finishGo(me, w)
        }
    }

    /// the sheet gives the water back once a go has landed
    private func finishGo(_ me: Int, _ w: Water) {
        leaveAsked = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            busy = false
            guard me == job else { return }
            Feel.land(speed: 0)
            if round != nil { forgetRound() }
            round = nil; roundDropped = []
            phase = .choosing; step = 0; count = 0
            w.uploadFrom = .quarter
            w.closeUpload()
        }
    }

    /// THE SECOND ROUND'S GO: every kept region becomes a stamp with its found trips, as one write and one undo step
    private func goRound() {
        guard phase == .review, !busy, let r = round, let w = water else { return }
        let keep = r.filter { !roundDropped.contains($0.id) }
        guard !keep.isEmpty else { Feel.refuse(); return }
        Feel.stamp()
        busy = true
        job += 1
        let me = job
        let src = source
        withAnimation(Motion.quick) { goIn = false; captionIn = false }
        if w.stop != .quarter { w.go(.quarter) }
        Task {
            guard await Self.importRegions(keep, source: src, places: MarkStore.shared.undoSerial == roundSerial ? roundJoins : 0) else {
                busy = false
                withAnimation(Motion.quick) { captionIn = true; goIn = true }
                return
            }
            finishGo(me, w)
        }
    }
    /// leaving the second round (a pull down, ×): nothing more is stamped; the regions wait (9.6: not drawn on the
    /// Countries map, their countries are stamped) and the next Upload opens on this round (9.2); the sheet gives the
    /// water back
    private func leaveRound() {
        guard let w = water, !busy else { return }
        Feel.land(speed: 0)
        busy = true
        job += 1
        withAnimation(Motion.quick) { goIn = false; captionIn = false }
        // every region dropped: the round is let go (as a review with every find dropped), else it waits
        if let r = round, Set(r.map(\.id)).isSubset(of: roundDropped) { forgetRound() } else { saveRound() }
        let me = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            busy = false
            guard me == job else { return }
            round = nil; roundDropped = []
            phase = .choosing; step = 0; count = 0
            w.uploadFrom = nil
            w.closeUpload()
        }
    }

    // MARK: the second round waiting (9.6 for regions)

    private static var roundURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("waiting-regions.json")
    }
    private struct WaitingRound: Codable {
        struct Region: Codable { var id, name, cc, country: String; var row: Int; var visits: [[String]] }
        var source: String
        var regions: [Region]
        var dropped: [String]
    }
    private func saveRound() {
        guard let url = Self.roundURL, let r = round else { return }
        let out = WaitingRound(source: source.rawValue,
                               regions: Self.encode(r),
                               dropped: Array(roundDropped).sorted())
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(out) { try? d.write(to: url, options: .atomic) }
        roundKept = .some(out)
    }
    /// the waiting round as last read or written, kept in memory: nil not read yet, .some(nil) none waiting (the head
    /// asks on every redraw whether a round waits, and it read and decoded the file each time, 26 Nov)
    @ObservationIgnored private var roundKept: WaitingRound?? = nil
    private static func encode(_ r: [RegionFind]) -> [WaitingRound.Region] {
        r.map { .init(id: $0.id, name: $0.name, cc: $0.cc, country: $0.country, row: $0.row,
                      visits: $0.visits.map { [$0.from.description, $0.to.description] }) }
    }
    private static func decode(_ r: [WaitingRound.Region]) -> [RegionFind] {
        r.map { x in
            let v = x.visits.compactMap { p -> Finds.Visit? in
                guard p.count == 2, let a = LocalDay(p[0]), let b = LocalDay(p[1]) else { return nil }
                return Finds.Visit(from: a, to: b, count: 1)
            }
            return RegionFind(id: x.id, name: x.name, cc: x.cc, country: x.country, row: x.row, visits: v)
        }
    }
    /// two reads' regions as one: a region found by both keeps each trip once, in date order
    static func joined(_ a: [RegionFind], _ b: [RegionFind]) -> [RegionFind] {
        guard !a.isEmpty else { return b }
        var out = a
        for r in b {
            guard let k = out.firstIndex(where: { $0.id == r.id }) else { out.append(r); continue }
            // trips that overlap or touch become one, as a country's do (joinFinds)
            var joinedTrips: [Finds.Visit] = []
            for x in (out[k].visits + r.visits).sorted(by: { $0.from < $1.from }) {
                if var last = joinedTrips.last, x.from <= last.to.plus(1) {
                    if x.to > last.to { last.to = x.to }
                    last.count += x.count
                    joinedTrips[joinedTrips.count - 1] = last
                } else { joinedTrips.append(x) }
            }
            out[k].visits = joinedTrips
        }
        return out.sorted {
            $0.country == $1.country ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                : $0.country.localizedStandardCompare($1.country) == .orderedAscending
        }
    }
    private func forgetRound() {
        if let url = Self.roundURL { try? FileManager.default.removeItem(at: url) }
        roundKept = .some(nil)
    }
    /// the regions left waiting by a round, or nil (a region stamped since is left out)
    private func waitingRound() -> (MarkSource, [RegionFind], Set<String>)? {
        if roundKept == nil {
            roundKept = .some(Self.roundURL.flatMap { try? Data(contentsOf: $0) }
                .flatMap { try? JSONDecoder().decode(WaitingRound.self, from: $0) })
        }
        guard let kept = roundKept, let x = kept else { return nil }
        let regions = Self.decode(x.regions).filter { !MarkStore.shared.state(PlaceKey(.region, $0.id)).stamped }
        if regions.isEmpty { forgetRound(); return nil }
        return (MarkSource(rawValue: x.source) ?? .history, regions, Set(x.dropped).intersection(regions.map(\.id)))
    }
    /// THE ROUND AGAIN (the Upload tool with regions waiting): straight onto it, as a waiting review opens (A9.7's last
    /// half): the water to 25%, Regions / n / found, then Stamp all
    private func openRound(water w: Water, map m: MapController, _ wr: (MarkSource, [RegionFind], Set<String>)) {
        Feel.tap()
        moving = false; reading = false; pending = nil; lineShown = false; fileShare = 0; kept = nil
        water = w; map = m
        source = wr.0; round = wr.1; roundDropped = wr.2; roundJoins = 0
        let at25 = w.stop == .quarter
        w.openUpload()
        phase = .review
        captionIn = false; markIn = false; xIn = false; goIn = false; message = nil
        count = wr.1.count - wr.2.count
        // (their countries in sight: the regions are not drawn on the Countries map, so where they are is shown by
        // the country they are in)
        if let w = m.world { m.bringIntoSight(Array(Set(wr.1.filter { !wr.2.contains($0.id) }.compactMap { w.placeIndex[$0.cc.lowercased()] }))) }
        job += 1
        let me = job
        DispatchQueue.main.asyncAfter(deadline: .now() + (at25 ? 0.36 : 0.45)) { [self] in
            guard me == job else { return }
            withAnimation(Motion.quick) { captionIn = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in
                guard me == job else { return }
                withAnimation(Motion.quick) { goIn = true }
            }
        }
    }

    /// the regions (the country's first level) the samples fall in, for each country stamped, with their found trips;
    /// worked out off the main thread from the bundled level files
    static func regionsFound(in ids: [String], samples: [HistoryReader.Sample], world: World, source: MarkSource) async -> [RegionFind] {
        var scenes: [Int: RegionScene] = [:]
        for cc in ids {
            guard let pi = world.placeIndex[cc], let first = RegionCatalog.shared.first(cc),
                  let f = await RegionCatalog.shared.fetch(cc, row: first.row) else { continue }
            if let sc = await Task.detached(priority: .userInitiated, operation: { RegionScene(place: pi, id: cc, row: first.row, file: f) }).value {
                scenes[pi] = sc
            }
        }
        guard !scenes.isEmpty, !samples.isEmpty else { return [] }
        let found = scenes
        // a find on the shore the regions' own coast leaves out goes to the nearest region within about 10 km
        let reach = world.width * 10 / 40_000
        return await Task.detached(priority: .userInitiated) {
            // which scene each region id belongs to
            var whose: [String: (RegionScene, Int)] = [:]
            let rows = HistoryReader.presence(samples) { lat, lon in
                let p = EqualEarth.project(lon: lon, lat: lat)
                guard let pi = world.place(at: p), let sc = found[pi],
                      let u = sc.unit(at: p) ?? sc.nearestUnit(p, reach: reach) else { return nil }
                whose[sc.unitIDs[u]] = (sc, u)
                return sc.unitIDs[u]
            }
            return Finds.finds(rows, source: source).compactMap { f in
                guard let (sc, u) = whose[f.place] else { return nil }
                return RegionFind(id: f.place, name: sc.unitNames[u], cc: sc.id, country: world.places[sc.place].n,
                                  row: sc.row, visits: f.visits)
            }
            .sorted {
                $0.country == $1.country ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    : $0.country.localizedStandardCompare($1.country) == .orderedAscending
            }
        }.value
    }
    /// regions found, stamped as one write (their level's row kept, so their counts read them); with `places` (the
    /// countries the same import just stamped) it joins their undo step, one undo for the whole import
    static func importRegions(_ keep: [RegionFind], source: MarkSource, places: Int = 0) async -> Bool {
        let rows = keep.map { f in
            TravelStore.Found(key: PlaceKey(.region, f.id), name: f.name, cc: f.cc,
                              trips: f.visits.map { ($0.from.description, $0.to.description) }, level: f.row)
        }
        let n = rows.count
        let regions = "\(n) \(n == 1 ? "region" : "regions")"
        let what = places > 0 ? "\(places) \(places == 1 ? "place" : "places") and \(regions)" : regions
        return await MarkStore.shared.importFinds(rows, source: source, words: "\(what) from your \(source == .photos ? "photos" : "history")",
                                                  join: places > 0)
    }

    /// × (A9.9): stops; nothing is stamped; the finds clear in one frame; the mark and × shrink; the number rolls
    /// back to your count and the tail to (the sheet closes into the caption); the water stays at 25%
    func cancel() {
        if round != nil { leaveRound(); return }
        guard let w = water, phase == .finding || phase == .review, !busy else { return }
        Feel.tap()
        job += 1
        readToken += 1
        reading = false; pending = nil
        withAnimation(Motion.quick) { fileShare = 0 }
        if let k = kept {
            // only the new read goes: the finds kept by Add more wait again, as before it
            finds = k.finds; order = k.order; dropped = k.dropped; droppedTrips = k.trips; opened = []; datesIn = []
            kept = nil
            // nor do its regions or its samples count towards the second round
            if let r = keptRound { roundAhead = r.ahead; regionsSoFar = r.soFar; samples = r.samples; aheadJob += 1 }
            keptRound = nil
            map?.found = Set(order).subtracting(dropped)
            if order.isEmpty { forget() } else { save() }
        } else {
            map?.found = []
            forget()
        }
        withAnimation(Motion.quick) { markIn = false; xIn = false; goIn = false; captionIn = false }
        let me = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            guard me == job else { return }
            phase = .choosing; step = 0; count = 0
            w.uploadFrom = .quarter
            w.closeUpload()
        }
    }

    /// A9.8: the mark goes, the number and tail roll out, the words roll in in the number's place; 1.5 s later step
    /// 2's pair comes back
    private func say(_ words: String) {
        Feel.refuse()
        UIAccessibility.post(notification: .announcement, argument: words)
        let me = job
        phase = .words
        // the number and its lines roll out (and the mark and its × go: a × with nothing to stop took no tap) before
        // the words come into their place
        withAnimation(.smooth(duration: 0.15)) { markIn = false; captionIn = false; xIn = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [self] in
            guard me == job else { return }
            message = words
            withAnimation(Motion.quick) { captionIn = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38 + 1.5) { [self] in
                guard me == job, phase == .words else { return }
                endWords(close: false)
            }
        }
    }
    private func endWords(close: Bool) {
        job += 1
        let me = job
        withAnimation(.smooth(duration: 0.15)) { captionIn = false; xIn = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [self] in
            guard me == job else { return }
            message = nil
            phase = .choosing
            if close {
                if !order.isEmpty { save() }
                water?.closeUpload(); step = 0
            } else if !order.isEmpty { reviewAgain(me) }
            // (from the tool's menu there is no pair to come back to: the water is given back)
            else if direct { water?.closeUpload(); step = 0 }
            else { grow(after: 0, job: me) }
        }
    }
}

/// THE SHEET: the pair at the water's top + 20, 96 pt tall, 16 pt inside the water's sides and 12 pt apart; each an
/// icon (22 pt) centred in its upper half and its word 12 pt under it, 15 pt semibold black; the whole box is the touch
struct UploadSheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    /// a row of the review at this type size, as Pins' rows (56 pt until its two lines need more)
    private var rowH: CGFloat { PinsList.pinStride(typeSize) }
    let water: Water
    let form: Water.Form
    @State private var u = UploadState.shared
    @State private var swipe: CGFloat = 0

    var body: some View {
        let L = water.layout
        // THE PAIR ON THE TABS' COLUMNS (25 Nov alignment pass): Photos over the first tab, Location over the third,
        // each as wide as the gap between them leaves (12 pt apart); they sat on the halves of the water, 12 pt off
        let tabStep = (L.capsule.width - 8) / 3
        let w = 2 * tabStep - 12
        // (never above the head's foot, as the finding's row: at full the choices stood under the status bar)
        let top = max(form.top + 20, L.headBottom + 12)
        ZStack(alignment: .topLeading) {
            if u.phase == .choosing {
                ForEach(0 ..< 2, id: \.self) { side in
                    choice(side, width: w)
                        .position(x: L.W / 2 + CGFloat(side * 2 - 1) * tabStep, y: top + 48)
                }
            } else {
                finding(L)
                if u.phase == .review { reviewRows(L) }
            }
        }
        .frame(width: L.W, height: L.H, alignment: .topLeading)
        // a swipe right (more than 60 pt, mostly sideways) goes back from step 2; a tick as it passes the point
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { g in
            guard u.phase == .choosing && u.step != 0, !onRows(g.startLocation, L),
                  abs(g.translation.width) > abs(g.translation.height) else { return }
            let past = g.translation.width > 60
            if past != (swipe > 60) { if past { Feel.tick() } }
            swipe = g.translation.width
        }.onEnded { g in
            defer { swipe = 0 }
            // a swipe on the review's rows is the rows' own (closing a revealed Drop is not Add more)
            guard !onRows(g.startLocation, L) else { return }
            guard g.translation.width > 60 || g.predictedEndTranslation.width > 300,
                  abs(g.translation.width) > abs(g.translation.height) else { return }
            // from step 2: back to step 1 (the review's Add more is the Upload menu now: a source picked there joins
            // the review, no pair in between)
            if u.phase == .choosing, u.step != 0 { u.back() }
        })
        .photosPicker(isPresented: $u.picking, selection: $u.picked, maxSelectionCount: 0, selectionBehavior: .ordered,
                      matching: .any(of: [.images, .livePhotos, .videos]), photoLibrary: .shared())
        .onChange(of: u.picked) { _, items in
            u.picked(items)
            if !items.isEmpty { u.picked = [] }
        }
        .fileImporter(isPresented: $u.importing, allowedContentTypes: [.json], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { u.imported(urls) }
        }
        .accessibilityAction(named: "Back") { u.back() }
        .fullScreenCover(isPresented: $u.calendarOpen) {
            if let e = u.calendarKept {
                UploadCalendar(edit: e, close: { u.calendarOpen = false }, add: { u.addFromCalendar($0) }, listed: u.calendarListed())
            }
        }
    }

    /// FINDING'S ROW (9.4): the caption in its own place reading World / n / found (or A9.8's words in the number's
    /// place); the working mark 36 pt in from the water's left on the number's line; the × 44 pt in from its right
    /// (at the review the lime go circle, 44 pt, grows from the ×'s centre behind it)
    @ViewBuilder
    private func finding(_ L: Layout) -> some View {
        let y = max(L.headBottom + 12 + 52, form.top + 72)
        // (what was found, as every caption names what it counts: "World 4 found" said where the map was, not what
        // came out of the photos)
        let name = u.round != nil ? "Regions" : "Places"
        if let words = u.message {
            Text(u.captionIn ? words : Caption.blank(words, "\u{2002}"))
                .font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center).lineLimit(2)
                .contentTransition(.identity)
                .frame(width: L.W - 2 * L.sheetInset - 2 * 72)
                .position(x: L.W / 2, y: y)
                .transition(.identity)
        } else {
            Caption(name: name, count: u.count, tail: "found", night: false, visible: u.captionIn)
                .position(x: L.W / 2, y: y)
                .transition(.identity)
        }
        // A9.6: a file's progress, a 2 pt line in black 50% along the water's top edge (2 pt under it, between the ends
        // of its rounded corners), growing from the left; it draws back into its left end when the reading ends
        if u.lineShown {
            let run = L.W - 2 * L.sheetInset - 2 * form.corner
            Rectangle().fill(Palette.ink.opacity(0.5))
                .frame(width: max(0, run * u.fileShare), height: 2)
                .frame(width: run, alignment: .leading)
                .position(x: L.W / 2, y: form.top + 3)
        }
        // (there in one frame and gone in one: it faded with the sheet's quick change, critic 17 Dec)
        WorkingMark(size: 20, running: u.markIn)
            .opacity(u.markIn ? 1 : 0)
            .animation(nil, value: u.markIn)
            .position(x: L.sheetInset + 36, y: y)
        // the review's other view: the same finds a day at a time, the capsule mirroring Stamp all's at the right
        if u.goIn, u.round == nil {
            Text("Calendar")
                .font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                // (never cut: its words stop growing at the size its place beside the number holds whole)
                .lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xLarge)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .glassEffect(Glass.see, in: .capsule)
                .contentShape(Capsule())
                .onTapGesture { u.openCalendar() }
                .frame(width: 120, height: 44, alignment: .leading)
                .position(x: L.sheetInset + 14 + 60, y: y)
                .transition(.identity)
                .accessibilityAddTraits(.isButton)
        }
        ZStack(alignment: .trailing) {
            if u.goIn {
                // (with every find dropped there is nothing to stamp: its words in black 50%, and a press refuses)
                Text(u.count == 1 ? "Stamp" : "Stamp all")
                    .font(.body.weight(.semibold))
                    .lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundStyle(Palette.ink.opacity(u.count == 0 ? 0.5 : 1))
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .glassEffect(Glass.see, in: .capsule)
                    .transition(.identity)
            } else {
                Icon5Still(key: "cross", progress: 0, ink: Palette.ink, size: 22)
                    .frame(width: 44, height: 44)
                    .opacity(u.xIn ? 1 : 0)
                    .animation(nil, value: u.xIn)
                    .transition(.identity)
            }
        }
        // (only what is drawn takes the tap: the capsule, or the ×'s 44 pt; its right edge mirrors the mark's left)
        .contentShape(Capsule())
        .onTapGesture {
            if u.phase == .review { u.go() } else if u.phase == .finding { u.cancel() }
        }
        .frame(width: 120, height: 44, alignment: .trailing)
        .position(x: L.W - L.sheetInset - 14 - 60, y: y)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(u.phase == .review ? "Stamp \(u.count) \(u.round != nil ? (u.count == 1 ? "region" : "regions") : (u.count == 1 ? "place" : "places"))" : "Stop")
        .accessibilityAddTraits(.isButton)
    }

    /// THE REVIEW'S ROWS: under the caption once the water is at 50% or above (their words roll in as the water passes
    /// 50% and out as it comes back down); 56 pt rows, the flag 28 pt at 16 pt from the water's side
    @ViewBuilder
    private func reviewRows(_ L: Layout) -> some View {
        let y0 = rowsTop(L)
        let h = max(0, L.capsule.minY - 24 - y0)
        let shown = rowsShown
        // Apple's swipe actions and hold menu (Part 4.6, 11.9) in the app's own scroll, as every other list: Apple's List
        // took neither the row stops nor the soft edge, and a row stood cut in half under the caption. Every row,
        // a find's or one of its trips', is 56 pt, the list shows whole rows only (its height ends between two rows,
        // the soft edge over their empty margins) and a scroll stops on a row boundary (0.7: nothing sits cut off)
        let n = max(1, Int((h - 8) / rowH))
        let vh = CGFloat(n) * rowH + 8
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                ForEach(u.rows) { r in
                    findRow(r, shown: shown)
                        .padding(.horizontal, 16)
                        // swipe left: Drop (the palette red), or Keep on a dropped row. Not the destructive role, which
                        // slides the row away; a dropped row stays, at the end, in black 50%
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button { u.tapRow(r) } label: { Text(r.dropped ? "Keep" : "Drop") }
                                .tint(r.dropped ? Palette.ink : Palette.red)
                        }
                        .contextMenu {
                            // (a region of the second round has no place of its own on the Countries map)
                            if r.place >= 0 {
                                Section(r.name) {
                                    Button("Show on the map") { u.show(r.place) }
                                    if !r.trips.isEmpty {
                                        Button(r.open ? "Hide its dates" : "Its dates") { u.toggleDates(r.id) }
                                    }
                                }
                            }
                            Section(r.place >= 0 ? "" : r.name) {
                                Button(r.dropped ? "Keep" : "Drop", role: r.dropped ? nil : .destructive) { u.tapRow(r) }
                            }
                        }
                    if r.open {
                        ForEach(Array(r.trips.enumerated()), id: \.offset) { k, t in
                            tripRow(r, k, t, shown: shown && r.datesIn)
                                .padding(.horizontal, 16)
                                // (its words roll; the row itself is simply there, the rows under it moving down)
                                .transition(.identity)
                        }
                    }
                }
                }
            }
            .swipeActionsContainer()
            .contentMargins(.bottom, 8, for: .scrollContent)
            .scrollTargetBehavior(RowSnap(row: rowH))
            .scrollBlur()
            .animation(Motion.chrome, value: u.rows.map(\.id))
            .scrollIndicators(.hidden)
            // SHOW IN THE LIST / ITS DATES from the map's menu: the list scrolls the find's row to its top
            .onChange(of: u.scrollAsk) { _, _ in
                guard let id = u.scrollID else { return }
                withAnimation(Motion.quick) { proxy.scrollTo(id, anchor: .top) }
            }
        }
        .frame(width: L.W - 2 * L.sheetInset, height: vh)
        .position(x: L.W / 2, y: y0 + vh / 2)
        .allowsHitTesting(shown)
        .onChange(of: form.top <= L.top(.half) + 12, initial: true) { _, v in
            withAnimation(v ? Motion.quick : .smooth(duration: 0.15)) { rowsShown = v }
        }
    }
    @State private var rowsShown = false
    /// the review's rows' top (the list under the caption), as reviewRows places it
    private func rowsTop(_ L: Layout) -> CGFloat { max(L.headBottom + 12 + 52, form.top + 72) + 56 + Caption.footGrowth(typeSize) }
    private func onRows(_ p: CGPoint, _ L: Layout) -> Bool { u.phase == .review && rowsShown && p.y >= rowsTop(L) }

    /// one find: its flag, its name, its dates
    private func findRow(_ r: UploadState.Row, shown: Bool) -> some View {
        HStack(spacing: 12) {
            FlagSquare(id: r.flag.isEmpty ? r.id : r.flag, side: 28)
            // a dropped find reads dropped whole, flag with its words (as a dropped trip's ×)
            .opacity(r.dropped ? 0.5 : 1)
            .opacity(shown ? 1 : 0).transaction { $0.disablesAnimations = true; $0.animation = nil }
            VStack(alignment: .leading, spacing: 1) {
                Text(shown ? r.name : Caption.blank(r.name, "\u{2002}")).font(.body)
                    .foregroundStyle(Palette.ink.opacity(r.dropped ? 0.5 : 1))
                    .lineLimit(1)
                    .contentTransition(.identity)
                Text(shown ? r.line : Caption.blank(r.line, "\u{2002}")).font(.subheadline)
                    .foregroundStyle(Palette.ink.opacity(0.5))
                    .lineLimit(1)
                    .contentTransition(.identity)
            }
            Spacer(minLength: 0)
        }
        .frame(height: rowH)
        .contentShape(Rectangle())
        .onTapGesture { u.tapRow(r) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(r.name), \(r.line)\(r.dropped ? ", dropped" : "")")
        .accessibilityAction(named: r.dropped ? "Keep" : "Drop") { u.tapRow(r) }
        // (a region of the second round has no place on the Countries map and no dates to open)
        .accessibilityActions {
            if r.place >= 0 {
                Button("Show on the map") { u.show(r.place) }
                Button(r.open ? "Hide its dates" : "Its dates") { u.toggleDates(r.id) }
            }
        }
    }

    /// one found trip under its find (Its dates): arrived to left, 15 pt, under the name; its own × (a dropped trip in
    /// black 50%)
    private func tripRow(_ r: UploadState.Row, _ k: Int, _ t: String, shown: Bool) -> some View {
        // a trip of a dropped place reads as dropped too
        let off = r.dropped || r.tripsDropped.contains(k)
        return HStack(spacing: 12) {
            Text(shown ? t : Caption.blank(t, "\u{2002}")).font(.subheadline)
                .foregroundStyle(Palette.ink.opacity(off ? 0.5 : 1))
                .contentTransition(.identity)
            Spacer(minLength: 0)
            Icon5Still(key: "cross", progress: 0, ink: Palette.ink, size: 13)
                .opacity(off ? 0.5 : 1)
                // there with the words, as the flags are
                .opacity(shown ? 1 : 0).transaction { $0.disablesAnimations = true; $0.animation = nil }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .onTapGesture { u.tapTrip(r.id, k) }
        }
        // 40 pt in: under the name, past the flag
        .padding(.leading, 40)
        .frame(height: rowH)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trip, \(t)\(off ? ", dropped" : "")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { u.tapTrip(r.id, k) }
    }

    private func choice(_ side: Int, width w: CGFloat) -> some View {
        let name = u.note[u.step * 2 + side] ?? UploadState.names[u.step][side]
        let grown = u.shapes[side]
        let busy = (u.locating && u.step == 2 && side == 1) || (u.photosBusy != nil && u.photosBusy == u.step * 2 + side)
        return VStack(spacing: 12) {
            ZStack {
                // EACH CHOICE ITS OWN ICON: Photos and Pick a photo, All four of them, Location and Here the locate
                // mark, File the file
                UploadChoiceIcon(key: UploadState.icons[u.step][side])
                    .frame(width: 24, height: 24)
                    .opacity(grown && !busy ? 1 : 0).transaction { $0.disablesAnimations = true; $0.animation = nil }
                // Here waiting, or Pick's or All's photos being read: the small working mark is there in the icon's
                // place
                if (u.step == 2 && side == 1) || u.step == 1 {
                    WorkingMark(size: 20, running: busy).opacity(busy ? 1 : 0).animation(nil, value: busy)
                }
            }
            .frame(width: 22, height: 22)
            Text(u.words ? name : Caption.blank(name, "\u{2002}"))
                // the subheadline style (15 pt at the default size), growing with larger text up to the size the
                // choice's 96 pt still holds in two lines (19.4)
                .font(.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .contentTransition(.numericText(value: u.words ? 1 : 0))
        }
        .frame(width: w, height: 96)
        .contentShape(Rectangle())
        .onTapGesture { u.choose(side) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(u.note[u.step * 2 + side] ?? UploadState.spoken[u.step][side])
        .accessibilityAddTraits(.isButton)
        .accessibilityHidden(!u.words)
    }
}

/// A PICKED VIDEO, copied out of Photos into the app's temporary folder for reading (the copy is removed after)
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { m in SentTransferredFile(m.url) } importing: { f in
            let to = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + f.file.pathExtension)
            try FileManager.default.copyItem(at: f.file, to: to)
            return PickedMovie(url: to)
        }
    }
}

/// ONE LOCATION FIX for Here (the old app's Here.swift rule): When In Use asked at the press; the last known fix if it
/// is under an hour old; otherwise up to 15 s for a new one
@MainActor
final class OneFix: NSObject, CLLocationManagerDelegate {
    static let shared = OneFix()
    enum Result { case fix(CLLocation), refused, none }
    private let m = CLLocationManager()
    /// every press waiting on the one fix being asked for (critic 18 Dec: a second press while the first was finding
    /// took its place, so the first never ended, its "Finding you" left up, its timer cutting the second short)
    private var waiting: [CheckedContinuation<Result, Never>] = []
    private var timer: DispatchWorkItem?

    var refused: Bool { m.authorizationStatus == .denied || m.authorizationStatus == .restricted }
    func get() async -> Result {
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
        switch m.authorizationStatus {
        case .denied, .restricted: return .refused
        default: break
        }
        if let l = m.location, -l.timestamp.timeIntervalSinceNow < 3600 { return .fix(l) }
        return await withCheckedContinuation { c in
            waiting.append(c)
            // (a fix already asked for: this press has the same answer)
            guard waiting.count == 1 else { return }
            // (the 15 s start as the phone starts looking, never while Apple's question is still being read, as in Verify)
            if m.authorizationStatus == .notDetermined { m.requestWhenInUseAuthorization() } else { look() }
        }
    }
    /// Apple's question asked where it has not been, and over as soon as it is answered (the first open's last page: it
    /// waited for the fix too, up to 15 s with nothing happening, 25 Dec); a fix is asked for meanwhile, to be there
    func ask() async {
        m.delegate = self
        if m.authorizationStatus == .notDetermined {
            await withCheckedContinuation { c in
                asked.append(c)
                m.requestWhenInUseAuthorization()
            }
        }
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways { m.requestLocation() }
    }
    private var asked: [CheckedContinuation<Void, Never>] = []
    private func look() {
        guard timer == nil else { return }
        m.requestLocation()
        let t = DispatchWorkItem { [weak self] in self?.finish(.none) }
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: t)
    }
    private func finish(_ r: Result) {
        timer?.cancel(); timer = nil
        let w = waiting; waiting = []
        for c in w { c.resume(returning: r) }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        Task { @MainActor in
            if s != .notDetermined {
                let a = self.asked; self.asked = []
                for c in a { c.resume() }
            }
            guard !self.waiting.isEmpty else { return }
            switch s {
            case .denied, .restricted: self.finish(.refused)
            case .authorizedWhenInUse, .authorizedAlways: self.look()
            default: break
            }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.finish(.fix(l)) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // a passing failure (no fix yet) keeps waiting until the 15 s are up; a refusal ends it
        if (error as? CLError)?.code == .denied { Task { @MainActor in self.finish(.refused) } }
    }
}

/// A SCROLL STOPS ON A ROW BOUNDARY (0.7: nothing sits cut off at rest): for lists whose rows are all one height
struct RowSnap: ScrollTargetBehavior {
    var row: CGFloat
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let top = max(0, context.contentSize.height - context.containerSize.height)
        let y = (target.rect.minY / row).rounded() * row
        // the end rounded up to a whole row (the list's own end clamps the rest)
        target.rect.origin.y = min(max(0, y), (top / row).rounded(.up) * row)
    }
}

/// an upload choice's icon: the set's own where it has one (locate, file), else the drawn set's (a photo: a print
/// with its wide lower edge, six wide like the file; all photos: four of them as full squares), 22 pt, ink only
struct UploadChoiceIcon: View {
    let key: String
    var body: some View { Icon5(key: key, ink: Palette.ink, size: 22) }
}
