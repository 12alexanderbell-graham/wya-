import SwiftUI

/// THE MAP GREY UNDER A GLASS CONTROL (critic 11 Dec, the worst of ten: glass controls still lied about their state).
/// A control in clear glass bends the map under it into itself: France's Wishlist showed lime bands from Spain, Russia's
/// Stamp a lime third, Details' Times stepper went half lime, the head's circle solid blue over wished Russia. Lime and
/// blue are the map's two meanings (been, wished) and a tinted capsule is a control that is on, so an off control
/// looked on. Each such control reports where it stands; the map draws its colours grey there, so its glass bends grey
/// and only a control that is on carries a colour. The glass stays clear; nothing is frosted.
@MainActor final class GreyUnder {
    static let shared = GreyUnder()
    struct Spot: Equatable {
        var rect: CGRect; var radius: CGFloat
        /// its left corners' radius when they differ (the passport's page, square at the spine), else nil
        var left: CGFloat? = nil
        /// the map's diamonds go under it (a page with stamps on it, never a diamond on their ink)
        var hidesMarks = false
        /// already where it stands when it comes (the page, its book landed): no wait, only the fade
        var now = false
        /// how much of it, set by the control as it changes shape (the tab capsule opening into a sheet: its grey
        /// goes with the water's own growth, never a capsule of grey left inside the sheet for the 0.2 s fade, 11 Dec)
        var strength: Float = 1
        /// gone in the frame it is turned off, no fade (the region card's buttons: they sink into the water from the
        /// moment the card folds, and a fading grey stood as full-size capsules over them for 4 frames, 11 Dec)
        var quick = false
    }
    /// how far a mark at p (points) is under a page that hides marks, 0 to 1
    func hidden(_ p: CGPoint, now: CFTimeInterval) -> Float {
        var h: Float = 0
        for (id, s) in spots where s.hidesMarks && placed(id, s).rect.insetBy(dx: -6, dy: -6).contains(p) { h = max(h, amount(id, now: now)) }
        return h
    }
    private(set) var spots: [String: Spot] = [:]
    /// when each spot came: a control coming in reports where it will stand, not where it is in its animation, so its
    /// grey comes in 0.3 s later (0.2 s fade), never a grey patch on the map ahead of it
    private(set) var moved: [String: CFTimeInterval] = [:]
    static let wait = 0.3, fade = 0.2
    /// how much of spot id's grey is there now
    func amount(_ id: String, now: CFTimeInterval) -> Float {
        let come = min(1, max(0, (now - (moved[id] ?? 0) - (spots[id]?.now == true ? 0 : Self.wait)) / Self.fade))
        let k = (spots[id]?.strength ?? 1) * group(id)
        guard let l = leaving[id] else { return Float(come) * k }
        // (going: it fades out over the same 0.2 s, never the map's colour back in one frame under a page still there)
        let go = 1 - (now - l) / (sentAway.contains(id) ? Self.awayFade : Self.fade)
        if go <= 0 { spots[id] = nil; moved[id] = nil; leaving[id] = nil; steps[id] = nil; sentAway.remove(id); return 0 }
        return Float(min(come, go)) * k
    }
    /// A GROUP CARRIED (the country card on its arc): SwiftUI gives a view's frame where its animation ends, so the
    /// card's grey kept its place while the card flew off and stood there as grey pills, 11 Dec. What carries the
    /// group sets, frame by frame, where its centre stood (`from`), where it is (`at`), its scale and how much grey;
    /// a spot named card.page is in the group card and is drawn moved and scaled with it
    struct Carry: Equatable { var k: Float = 1; var from: CGPoint = .zero; var at: CGPoint = .zero; var scale: CGFloat = 1 }
    private var groups: [String: Carry] = [:]
    /// as the carrier set them (groups holds them a frame on)
    private var raw: [String: Carry] = [:]
    func setGroup(_ g: String, _ c: Carry) {
        guard raw[g] != c else { return }
        // (the map draws before the card's frame lands, one frame behind it: it is drawn where the card will be,
        // one more step on the way it is going)
        var n = c
        if let o = raw[g], o.k > 0 || c.k > 0 {
            n.at = CGPoint(x: 2 * c.at.x - o.at.x, y: 2 * c.at.y - o.at.y)
            n.scale = max(0.001, 2 * c.scale - o.scale)
            n.k = max(0, min(1, 2 * c.k - o.k))
        }
        groups[g] = n
        raw[g] = c
        map?.needsFrame = true
    }
    private func carry(_ id: String) -> Carry? {
        guard let dot = id.firstIndex(of: ".") else { return nil }
        return groups[String(id[..<dot])]
    }
    private func group(_ id: String) -> Float { carry(id)?.k ?? 1 }
    /// A SPOT ON THE MOVE IS DRAWN ONE STEP AHEAD (23 Dec), as a carried group is: the map draws before the control's
    /// frame lands, so the passport's grey trailed its page as Details came and went, and DR Congo's lime and the sea's
    /// blue showed through the page's foot. Only while it keeps moving in small steps, each no longer than the last (a
    /// single jump is no motion, and a long step guessed on stood as grey outside the page as it stopped); once it stands
    /// the grey is exactly under it
    private struct Step { var from: CGRect; var at: CFTimeInterval; var took: CFTimeInterval; var slowing: CGFloat = 1 }
    private static func far(_ a: CGRect, _ b: CGRect) -> CGFloat {
        max(abs(a.minX - b.minX), abs(a.maxX - b.maxX), abs(a.minY - b.minY), abs(a.maxY - b.maxY))
    }
    private var steps: [String: Step] = [:]
    private func step(_ id: String, from old: CGRect, to new: CGRect) {
        guard old != new else { return }
        let t = CACurrentMediaTime()
        guard let l = steps[id], t - l.at < 0.15 else { steps[id] = Step(from: new, at: t, took: 0); return }
        // (told twice in one frame: still the one step)
        if t - l.at < 0.004 { steps[id]?.at = t; return }
        let was = Self.far(l.from, old)
        steps[id] = Step(from: old, at: t, took: t - l.at, slowing: l.took > 0 && was > 0.01 ? min(1, Self.far(old, new) / was) : 1)
    }
    private func ahead(_ id: String, _ r: CGRect) -> CGRect {
        guard let l = steps[id], l.took > 0, CACurrentMediaTime() - l.at < 1.5 * l.took else { return r }
        // (and a frame more, to come to rest under it)
        map?.needsFrame = true
        guard Self.far(l.from, r) < 30 else { return r }
        func on(_ a: CGFloat, _ b: CGFloat) -> CGFloat { b + (b - a) * l.slowing }
        let x0 = on(l.from.minX, r.minX), x1 = on(l.from.maxX, r.maxX), y0 = on(l.from.minY, r.minY), y1 = on(l.from.maxY, r.maxY)
        guard x1 > x0, y1 > y0 else { return r }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
    /// where spot id is drawn now (its group's carry applied)
    func placed(_ id: String, _ s: Spot) -> Spot {
        guard let c = carry(id) else { var o = s; o.rect = ahead(id, s.rect); return o }
        guard c.scale != 1 || c.from != c.at else { return s }
        var o = s
        o.rect = CGRect(x: c.at.x + (s.rect.minX - c.from.x) * c.scale, y: c.at.y + (s.rect.minY - c.from.y) * c.scale,
                        width: s.rect.width * c.scale, height: s.rect.height * c.scale)
        o.radius *= c.scale
        o.left = s.left.map { $0 * c.scale }
        return o
    }
    /// when each going spot began to go
    private(set) var leaving: [String: CFTimeInterval] = [:]
    /// the map that draws them (set by it each frame), asked for a frame when they move
    weak var map: MapController?

    /// going because its group was sent off the screen (greyAway): gone in 0.08 s, before the map has begun to turn
    private var sentAway: Set<String> = []
    static let awayFade = 0.08

    func set(_ id: String, _ s: Spot?, away: Bool = false) {
        if s == nil, away { sentAway.insert(id) } else if s != nil { sentAway.remove(id) }
        // (only a control that has just come waits: one scrolled or carried by the water reports where it truly is)
        if let s {
            if spots[id] == nil { moved[id] = CACurrentMediaTime() }
            leaving[id] = nil
            guard spots[id] != s else { return }
            if let old = spots[id] { step(id, from: old.rect, to: s.rect) } else { steps[id] = nil }
            spots[id] = s
        } else {
            guard spots[id] != nil, leaving[id] == nil else { return }
            if spots[id]?.quick == true { spots[id] = nil; moved[id] = nil; steps[id] = nil; map?.needsFrame = true; return }
            leaving[id] = CACurrentMediaTime()
        }
        map?.needsFrame = true
    }
}

extension View {
    /// the map under this control is drawn without its colours (see GreyUnder); `radius` nil: a capsule
    func greysMap(_ id: String? = nil, radius: CGFloat? = nil, left: CGFloat? = nil, hidesMarks: Bool = false, now: Bool = false, on: Bool = true, strength: CGFloat = 1, quick: Bool = false) -> some View {
        modifier(GreysMap(given: id, radius: radius, left: left, hidesMarks: hidesMarks, now: now, on: on, strength: strength, quick: quick))
    }
}

/// THE GREY STAYS INSIDE ITS SCROLLING LIST (11 Dec): a row's grey followed it out of Details' scrolled view and stood
/// on the map above the sheet, grey pills over Spain where the first row had scrolled to. A list that scrolls says where
/// its rows can be seen (global); each row's grey is cut to it
private struct GreyClipKey: EnvironmentKey { static let defaultValue: CGRect? = nil }
extension EnvironmentValues {
    var greyClip: CGRect? {
        get { self[GreyClipKey.self] }
        set { self[GreyClipKey.self] = newValue }
    }
}
extension View {
    /// a scroll view's rows keep their grey inside the scroll view's own frame
    func greyClipped() -> some View { modifier(GreyClipped()) }
}
private struct GreyClipped: ViewModifier {
    @State private var frame: CGRect?
    func body(content: Content) -> some View {
        content
            .environment(\.greyClip, frame)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { _, r in frame = r }
    }
}

/// CONTROLS SENT OFF THE SCREEN AS A GROUP (23 Dec): a control reports where it will stand, not where it is while its
/// group slides, so in full screen's turns the tools' grey stayed behind and turned with the map (a brown bar across the
/// Indian Ocean), and coming back it lay on Germany ahead of the tips box. What slides a group away says so here, beside
/// its offset: the grey goes at once, and comes back as for a control that has just come
private struct GreyAwayKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var greyAway: Bool {
        get { self[GreyAwayKey.self] }
        set { self[GreyAwayKey.self] = newValue }
    }
}

private struct GreysMap: ViewModifier {
    let given: String?
    let radius: CGFloat?
    var left: CGFloat? = nil
    var hidesMarks = false
    var now = false
    let on: Bool
    var strength: CGFloat = 1
    var quick = false
    /// (a control drawn by a shared helper, several at once, has an id of its own)
    @State private var own = UUID().uuidString
    /// where it stands (kept for when it is turned on standing still)
    @State private var at: CGRect = .zero
    @Environment(\.greyClip) private var clip
    @Environment(\.greyAway) private var away
    private func spot(_ r: CGRect, _ o: Bool) -> GreyUnder.Spot? {
        let whole = radius ?? min(r.width, r.height) / 2
        var r = r
        if let clip { r = r.intersection(clip); if r.isNull || r.height < 1 { return nil } }
        return o && !away && r.width > 1 ? .init(rect: r, radius: min(whole, r.height / 2), left: left, hidesMarks: hidesMarks, now: now, strength: Float(strength), quick: quick) : nil
    }
    func body(content: Content) -> some View {
        let id = given ?? own
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { _, r in
                at = r
                GreyUnder.shared.set(id, spot(r, on))
            }
            .onChange(of: on) { _, o in GreyUnder.shared.set(id, spot(at, o)) }
            .onChange(of: away) { _, a in GreyUnder.shared.set(id, spot(at, on), away: a) }
            .onChange(of: clip) { _, _ in GreyUnder.shared.set(id, spot(at, on)) }
            .onChange(of: strength) { _, _ in GreyUnder.shared.set(id, spot(at, on)) }
            .onDisappear { GreyUnder.shared.set(id, nil) }
    }
}

