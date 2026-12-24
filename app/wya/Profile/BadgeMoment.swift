import SwiftUI

/// THE MOMENT A BADGE IS EARNED (P07 §6, Apple's Fitness way): when a count after your marks change takes a badge to a
/// new level, its solid turns in once from the side and comes to rest facing you, its name and level under it; Done
/// shows the next one earned at the same time, then closes. Nothing spins on its own and nothing is played.
/// The levels already shown are kept, so a level is shown once, and the first full count only notes what you have
/// (badges you earned before this moment existed are not shown again).
@MainActor @Observable
final class BadgeMoment {
    static let shared = BadgeMoment()
    /// the badges earned and not yet shown, the highest level first
    private(set) var queue: [Badge] = []
    var current: Badge? { queue.first }
    /// the badge showing now: none while your passport is out (a badge never comes over the stamping; it waits until
    /// the passport is back in its circle, REBUILD/03 walk fault 15), nor while search is open (a pin dropped from a
    /// search brought one up over the results, whose list, taken up with the head, hung half over it, 11 Dec)
    var showing: Badge? {
        guard !Passport.shared.shown, !searchOpen, !busy, !raised, !over, let b = queue.first, drawn.contains(Self.key(b)) else { return nil }
        return b
    }
    /// a card, Details or Verify is up: the moment waits for it to close (it rose over an open Verify, its name across
    /// the Location and History tiles and its solid over the sheet's top, filmed 19 Dec), as it waits for the passport.
    /// (the card itself is asked, not its country: a sea has none, so its badge rose straight over its card, and a closed
    /// card's country was still there, so a region's or a town's badge waited till the app was next opened, 24 Dec)
    /// A place's page too (23 Dec: stamped from its page, its badge would rise over the page's words)
    private var over: Bool {
        VerifyState.shared.isOpen || DetailsState.shared.isOpen || CardState.shared.place != nil || RegionCardState.shared.isOpen
            || PlacePageState.shared.standing
    }
    /// the badges whose picture is drawn: a moment rises only with its picture (its name stood alone for a second
    /// where the picture would be, then dropped 190 pt as the picture came in one frame, filmed 11 Dec)
    var drawn: Set<String> = []
    static func key(_ b: Badge) -> String { "\(b.id)|\(b.level)" }
    /// search is open (set by the screen, which holds the head's state)
    var searchOpen = false
    /// the map is being worked: quick stamping on, or a Pins tool out (critic 17 Dec: a moment rose over the map in
    /// the middle of quick stamping and took the next tap meant for a country). It waits, as the passport's does, and
    /// rises when the work is put down
    var busy = false
    /// on the Map tab with the water up at half or full: the moment waits until it is down (its name stood straight over
    /// "34 of 263" and the rows, seen 23 Dec). Lists and the Profile, whole pages of their own, keep it as it was
    var raised = false
    private static let key = "wya.badges.seen"
    private static let whenKey = "wya.badges.when"
    /// the home base the last count measured from, and the badges measured from it
    private static let baseKey = "wya.badges.base"
    private static let fromHome = ["far", "neighbours"]

    /// the day a badge reached a level, where the app saw it happen
    static func day(_ id: String, _ level: Int) -> Date? {
        (UserDefaults.standard.dictionary(forKey: whenKey)?["\(id)|\(level)"] as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    /// after a full count (the badges' pack in): the queue is what is above the levels already shown. The first count
    /// notes every badge the app has (0 where none is held), so a badge the app adds later is noted, not shown; a
    /// level is noted as seen when its moment is closed, so one lost to an undo or to quitting is not lost for good.
    /// At most three at once: the rest (an import of a year's photos) are noted without a moment.
    func counted(_ earned: [Badge], catalog: [String]) {
        let d = UserDefaults.standard
        let now = Badges.seen(earned)
        guard var seen = d.dictionary(forKey: Self.key) as? [String: Int] else {
            var s = now
            for id in catalog where s[id] == nil { s[id] = 0 }
            d.set(s, forKey: Self.key)
            return
        }
        // the day each level was first counted (from the first count on: before it, the day is not known)
        var days = d.dictionary(forKey: Self.whenKey) as? [String: Double] ?? [:]
        let today = Date().timeIntervalSince1970
        var dated = false
        for b in earned where b.level > 0 && days["\(b.id)|\(b.level)"] == nil && b.level > (seen[b.id] ?? b.level) {
            days["\(b.id)|\(b.level)"] = today
            dated = true
        }
        if dated { d.set(days, forKey: Self.whenKey) }
        var noted = false
        for id in catalog where seen[id] == nil { seen[id] = now[id] ?? 0; noted = true }
        // (badges measured from your home base, rising because the base moved, a new home or the passport shown, not
        // because you went anywhere: noted, never a moment; 2 Dec, a Falkland Islands passport set gave "Far from home")
        let base = (ProfileStore.shared.me.home?.id ?? "") + "|" + (ProfileEdit.shared.nationalities.first ?? "")
        if d.string(forKey: Self.baseKey) != base {
            for id in Self.fromHome { if let l = now[id] { seen[id] = max(seen[id] ?? 0, l) } }
            d.set(base, forKey: Self.baseKey)
            noted = true
        }
        var fresh = earned.filter { b in seen[b.id].map { b.level > $0 } ?? false }
            .sorted { $0.level != $1.level ? $0.level > $1.level : $0.name < $1.name }
        // (the one up now stays first while it is still earned)
        if let up = queue.first, let i = fresh.firstIndex(where: { $0.id == up.id }) { fresh.insert(fresh.remove(at: i), at: 0) }
        if fresh.count > 3 {
            for b in fresh.dropFirst(3) { seen[b.id] = b.level }
            fresh = Array(fresh.prefix(3))
            noted = true
        }
        if noted { d.set(seen, forKey: Self.key) }
        if fresh.map(\.id) != queue.map(\.id) || fresh.map(\.level) != queue.map(\.level) { queue = fresh }
    }

    #if DEBUG
    /// the test driver's `action review.badgemoment`: the two highest badges you have, as if just earned
    func show(_ bs: [Badge]) { queue = bs; shownOnly = Set(bs.map(\.id)) }
    /// shown by the driver: closed without being noted as seen (a level shown for a test never hides the real one)
    @ObservationIgnored private var shownOnly: Set<String> = []
    #endif

    func next() {
        guard let b = queue.first else { return }
        #if DEBUG
        if shownOnly.remove(b.id) != nil { queue.removeFirst(); return }
        #endif
        let d = UserDefaults.standard
        var seen = d.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
        seen[b.id] = max(seen[b.id] ?? 0, b.level)
        d.set(seen, forKey: Self.key)
        queue.removeFirst()
    }

    /// counted again a moment after your marks change (an undo and signing out too), and when the lists the count reads
    /// come in, wherever you are, so a badge earned shows then
    static func watch(map: MapController) async {
        final class Dirty { var on = true }
        let dirty = Dirty()
        let token = MarkStore.shared.listen { _ in dirty.on = true }
        defer { MarkStore.shared.stopListening(token) }
        var asked = ""
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(1500))
            let ask = ProfileNumbers.shared.asks
            guard dirty.on || ask != asked, BadgeStore.shared.ready else { continue }
            dirty.on = false
            asked = ask
            await ProfileNumbers.shared.count(map: map)
        }
    }
}

struct BadgeMomentView: View {
    let L: Layout
    /// its name's ink at a point of the screen: words straight on the map, white where it is in night (black on the
    /// night sea barely read)
    var nameInk: (CGPoint) -> Color = { _ in Palette.ink }
    @State private var moment = BadgeMoment.shared
    @Environment(\.dynamicTypeSize) private var type
    /// a tap sends it away into the Profile tab's triangle
    @State private var leaving = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            if let b = moment.showing {
                // a sheet of clear Liquid Glass over everything, rising as a sheet does and going down when the last
                // one is sent away
                // (no sheet behind it now: its glass bent and smeared the whole screen, 9 Dec: the background need not
                // blur; the badge and its name rise over the app as it is)
                page(b)
                    .id(b.id)
                    // (sent away, it has gone into the triangle and nothing is left to move; put off, a page or the water
                    // coming up, it goes down the way it came: it was whole in one frame and gone in the next, 23 Dec)
                    // (in from the side at its own height, as its solid turns, and out the same way: risen from the bottom its name
                    // crossed the water's number and the undo drop's words, letters through letters, 24 Dec)
                    .transition(Motion.reduce ? .asymmetric(insertion: .opacity, removal: leaving ? .identity : .opacity)
                        : .asymmetric(insertion: .move(edge: .leading), removal: leaving ? .identity : .move(edge: .leading)))
            }
        }
        .animation(Motion.chrome, value: moment.showing?.id)
        // the next one's picture drawn first, at the size its moment shows it (while search is open or the passport
        // out too, so it is ready when they close)
        .task(id: moment.queue.first.map(BadgeMoment.key)) {
            guard let b = moment.queue.first else { return }
            if !Self.whole(b) {
                let px = Int((Self.size(L, type) * scale).rounded())
                _ = await BadgeArt.shared.image(BadgeArt.shared.form(b), BadgeLevel.of(b), px: px, scale: scale)
            }
            moment.drawn.insert(BadgeMoment.key(b))
        }
    }

    /// the badge's size in its moment: as wide as the page lets it be, in its own shape
    static func size(_ L: Layout, _ type: DynamicTypeSize) -> CGFloat {
        min(type.isAccessibilitySize ? 200 : 320, L.W - 2 * L.side)
    }

    /// PR05: the badge big in the middle, turning in once, its name and level under it, on the frost; a tap anywhere
    /// sends it into the Profile tab's mark, then the next one comes
    private func page(_ b: Badge) -> some View {
        let w = L.W - 2 * L.side
        // (as wide as the page lets it be, in its own shape: a range's tile was a small strip in a square of nothing)
        let size = Self.size(L, type)
        // the triangle's middle in the tab capsule (the third of three across it)
        let tri = CGPoint(x: L.capsule.minX + 4 + (L.capsule.width - 8) / 3 * 2.5, y: L.capsule.midY)
        let mid = CGPoint(x: L.W / 2, y: L.H * 0.46)
        return ZStack {
            // (every touch is the moment's while it is up)
            Color.clear.contentShape(Rectangle())
            VStack(spacing: 0) {
                // A COUNTRY MADE WHOLE (every region of it marked, Part B): the app's own mark stands for it, the logo,
                // its light going once round the planet as it rises, then at rest; every other badge is its own solid
                if Self.whole(b) {
                    // (the planet as big as a badge's solid, less its route's reach: the mark's square is 1024 to the
                    // planet's 700, and its line runs past the planet)
                    LogoMarkOpening(still: Motion.reduce, delay: 0.45)
                        .frame(width: size * 0.85 * 1024 / 700, height: size * 0.85 * 1024 / 700)
                        .frame(width: w, height: size)
                        .accessibilityLabel(b.name + ", every one marked")
                } else {
                    BadgeLiveView(badge: b, size: size, intro: true, hug: true)
                }
                Text(PlacePageState.curled(b.name)).font(.title.weight(.semibold))
                    .foregroundStyle(nameInk(CGPoint(x: mid.x, y: mid.y + size / 2 + 16 + 18)))
                    .multilineTextAlignment(.center)
                    // (clear of the map's tools at the side, on both sides alike: at the largest text size "Switzerland’s"
                    // ran over the full screen button, 23 Dec; it stops growing where a long word still fits between)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .frame(maxWidth: L.W - 2 * (L.side + 52))
                    .padding(.top, 16)
                // (no level word under it: the badge's own look says its level, 10 Oct)
            }
            .frame(width: w)
            .scaleEffect(leaving ? 0.06 : 1)
            .position(leaving ? tri : mid)
        }
        .frame(width: L.W, height: L.H)
        .contentShape(Rectangle())
        .onTapGesture { leave() }
        .onAppear {
            // (the knock only: a badge is not a stamp landing)
            Feel.stamp(sound: false)
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityHint("Double-tap to close")
        .accessibilityAction(.escape) { leave() }
        .accessibilityAction(named: "Close") { leave() }
    }

    /// a country's regions badge at its last step: every region of it marked
    static func whole(_ b: Badge) -> Bool { b.id.hasPrefix("regions-") && b.have >= (b.steps.last ?? .max) }

    private func leave() {
        guard !leaving, let id = moment.current?.id else { return }
        Feel.tap()
        withAnimation(Motion.reduce ? .linear(duration: 0.01) : .easeIn(duration: 0.4)) { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + (Motion.reduce ? 0.02 : 0.4)) {
            // (the one sent away goes at once, already small in the triangle; the next comes in from the side)
            // (only the one sent away is noted as seen: a recount in the meantime may have changed the queue)
            withAnimation(Motion.chrome) {
                leaving = false
                if moment.current?.id == id { moment.next() }
            }
        }
    }
}
