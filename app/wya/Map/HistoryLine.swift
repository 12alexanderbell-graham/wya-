import UIKit
import SwiftUI
import simd

// HISTORY LINES (Part 13): one journey you can read from where it started to where it ended, never a web. Your stops
// in date order, each a dot, each leg straight (the same two places again bow a little, one side then the other), 2.5
// pt all along in screen points, plain ink, no edge. No name tags on the line's ends; a leg tapped names its two ends
// in a small glass capsule beside it, never on it, and a leg over the date line names its far end at the map's edge.

/// THE JOURNEY: the stops of one mode in range, and the legs between them in map units (worked out once per range)
struct HistoryTrack {
    struct Stop { let key: PlaceKey; let place: Int; let at: SIMD2<Double>; let from: LocalDay; let name: String; let ll: SIMD2<Double> }
    let stops: [Stop]
    /// every leg as points in map units, the whole journey's segments in order
    let points: [SIMD2<Double>]
    /// the segment index each leg starts at (a leg's capsule and its tap)
    let legStart: [Int]
    /// the segments that are not drawn: a leg over the date line jumps there from one edge of the map to the other
    let breaks: Set<Int>

    /// Countries (13.3): every dated visit and lived span of your stamped countries and territories, by arrival day,
    /// one stop per visit; on a continent, its stops only. All time (the range picks from these).
    @MainActor static func countryStops(world w: World, continent: String?) -> [Stop] {
        let cal = MarkStore.shared.calendar
        let all = cal.spans.filter { ($0.kind == .visit || $0.kind == .lived) && $0.key.kind == .country && MarkStore.shared.state($0.key).stamped }
        var stops: [Stop] = []
        for e in all {
            guard let i = w.placeIndex[e.key.id] ?? w.placeIndex[e.key.id.uppercased()] ?? w.placeIndex[e.key.id.lowercased()] else { continue }
            if let c = continent, !w.inCont(i, c) { continue }
            let p = w.places[i]
            stops.append(Stop(key: e.key, place: i, at: SIMD2(p.c[0], p.c[1]), from: e.from, name: p.n,
                              ll: SIMD2(p.ll.first ?? 0, p.ll.count > 1 ? p.ll[1] : 0)))
        }
        return stops
    }
    /// Regions (13.3): with a country's region map open, the dated visits of its regions at the level shown, each at
    /// its region's middle. (A visit to a smaller unit standing for the unit that holds it is not built yet: only the
    /// level's own units' visits count.)
    @MainActor static func regionStops(scene sc: RegionScene) -> [Stop] {
        let cal = MarkStore.shared.calendar
        var index: [String: Int] = [:]
        for (i, id) in sc.unitIDs.enumerated() { index[id] = i }
        var stops: [Stop] = []
        for e in cal.spans where (e.kind == .visit || e.kind == .lived) && e.key.kind == .region && MarkStore.shared.state(e.key).stamped {
            guard let u = index[e.key.id], let b = sc.box(of: u) else { continue }
            let at = SIMD2(Double(b.x + b.z) / 2, Double(b.y + b.w) / 2)
            let g = EqualEarth.unproject(at)
            stops.append(Stop(key: e.key, place: sc.place, at: at, from: e.from, name: RegionNames.english(sc.id, sc.unitNames[u]), ll: SIMD2(g.lon, g.lat)))
        }
        return stops
    }
    /// Places (13.3): the towns, things and your own places you stamped, by their dated visits; only the current map's
    /// places when a map is current (its countries). (The day you added an undated one is not in the calendar index
    /// yet, so undated ones are left out, as Countries' are.)
    @MainActor static func placeStops(world w: World, countries: Set<String>?) -> [Stop] {
        let cal = MarkStore.shared.calendar
        var stops: [Stop] = []
        for e in cal.spans where (e.kind == .visit || e.kind == .lived) && MarkStore.shared.state(e.key).stamped {
            var found: (cc: String, name: String, lon: Double, lat: Double)?
            switch e.key.kind {
            case .town:
                if let h = TownIndex.shared.hit(e.key.id) { found = (h.file, h.name, h.lon, h.lat) }
            case .thing:
                if let h = ThingIndex.shared.hit(e.key.id) { found = (h.file, h.name, h.lon, h.lat) }
                else if let it = CollectionStore.shared.item(e.key) {
                    // a collection's stop: its point is already in map units
                    if let i = w.placeIndex[it.cc] ?? w.placeIndex[it.cc.uppercased()], countries?.contains(it.cc.lowercased()) ?? true {
                        let at = SIMD2(Double(it.at.x), Double(it.at.y)), g = EqualEarth.unproject(at)
                        stops.append(Stop(key: e.key, place: i, at: at, from: e.from, name: it.name, ll: SIMD2(g.lon, g.lat)))
                    }
                    continue
                }
            case .yours:
                if let o = OwnPlaces.shared.place(e.key.id) { found = (o.cc, o.name, o.lon, o.lat) }
            default: break
            }
            guard let f = found, countries?.contains(f.cc.lowercased()) ?? true,
                  let i = w.placeIndex[f.cc] ?? w.placeIndex[f.cc.uppercased()] ?? w.placeIndex[f.cc.lowercased()] else { continue }
            let q = EqualEarth.project(lon: f.lon, lat: f.lat)
            stops.append(Stop(key: e.key, place: i, at: SIMD2(Double(q.x), Double(q.y)), from: e.from, name: f.name, ll: SIMD2(f.lon, f.lat)))
        }
        return stops
    }

    /// the stops in a range of days, two in the same place one after the other made one (the line carries on from there)
    static func within(_ all: [Stop], _ lo: LocalDay, _ hi: LocalDay) -> [Stop] {
        var out: [Stop] = []
        for s in all where lo <= s.from && s.from <= hi {
            if out.last?.key == s.key || (s.key.kind == .country && out.last?.place == s.place) { continue }
            out.append(s)
        }
        return out
    }
    /// the default range (13.4): the latest trip needs a home (Profile, not built), so the last 12 months; all time when
    /// those hold no line (nothing, or one place alone: it opened on a lone dot with the journey before it hidden, 25 Dec)
    static func defaultRange(_ all: [Stop], today: LocalDay) -> (LocalDay, LocalDay)? {
        guard let first = all.first?.from, let last = all.last?.from else { return nil }
        let yearAgo = LocalDay(y: today.y - 1, m: today.m, d: min(today.d, 28))
        if Set(all.filter { $0.from >= yearAgo }.map(\.key)).count > 1 { return (max(first, yearAgo), max(last, today)) }
        return (first, max(last, today))
    }
    /// the journey's length, along the great circles between the stops (km)
    var km: Int {
        var d = 0.0
        for j in 0 ..< max(0, stops.count - 1) {
            let a = stops[j].ll * .pi / 180, b = stops[j + 1].ll * .pi / 180
            let h = pow(sin((b.y - a.y) / 2), 2) + cos(a.y) * cos(b.y) * pow(sin((b.x - a.x) / 2), 2)
            d += 2 * 6371 * asin(min(1, sqrt(h)))
        }
        return Int(d.rounded())
    }

    @MainActor init(stops: [Stop]) {
        self.stops = stops
        var pts: [SIMD2<Double>] = []
        var starts: [Int] = []
        var seen: [String: Int] = [:]
        var jumps: Set<Int> = []
        let n = 24
        for j in 0 ..< max(0, stops.count - 1) {
            let a = stops[j].at
            var b = stops[j + 1].at
            // OVER THE DATE LINE (13.3, Tokyo to Honolulu): the short way round. The far end is moved by the world's
            // width at its latitude, the leg made there, and split where it leaves the map: each half runs to the edge
            // and a little into the sea past it, where its round end is
            let dLon = stops[j + 1].ll.x - stops[j].ll.x
            let over: Double = dLon > 180 ? -1 : dLon < -180 ? 1 : 0
            if over != 0 { b.x += over * EqualEarth.wrapStep(y: b.y) }
            let d = b - a, len = simd_length(d)
            starts.append(max(0, pts.count - 1))
            guard len > 1e-6 else { continue }
            // the same two places again: the other side (so two trips never draw on one another)
            let pair = [stops[j].place, stops[j + 1].place].sorted().map(String.init).joined(separator: "-")
            let again = seen[pair, default: 0]
            seen[pair] = again + 1
            // a leg is straight; only the same two places again bow, a little, to one side and then the other, so two
            // trips never draw on one another
            let side: Double = again % 2 == 1 ? 1 : -1
            let bow: Double = again == 0 ? 0 : 0.12 * Double((again + 1) / 2)
            // right of travel on the map (y runs down): (-dy, dx)
            let normal = SIMD2(-d.y, d.x) / len * side
            let ctrl = (a + b) / 2 + normal * (len * bow)
            var leg: [SIMD2<Double>] = []
            for s in 0 ... n {
                let t = Double(s) / Double(n)
                let u = 1 - t
                leg.append(u * u * a + 2 * u * t * ctrl + t * t * b)
            }
            if over != 0, let k = leg.firstIndex(where: { abs(EqualEarth.unproject($0).lon) > 180 }), k > 0 {
                // where it crosses 180°, between the last point on the map and the first past it
                let l0 = EqualEarth.unproject(leg[k - 1]).lon, l1 = EqualEarth.unproject(leg[k]).lon
                let edge = over > 0 ? 180.0 : -180.0
                let f = max(0, min(1, (edge - l0) / max(1e-9, l1 - l0)))
                let cross = leg[k - 1] + (leg[k] - leg[k - 1]) * f
                let way = simd_normalize(leg[k] - leg[k - 1])
                // into the sea past the edge: 8 map units (a few points at the world's size)
                let past = 8.0
                let back = { (q: SIMD2<Double>) in SIMD2(q.x - over * EqualEarth.wrapStep(y: q.y), q.y) }
                let first = Array(leg[..<k]) + [cross, cross + way * past]
                let second = [back(cross) - way * past, back(cross)] + leg[k...].map(back)
                for q in first where !(q == first[0] && !pts.isEmpty) { pts.append(q) }
                jumps.insert(pts.count - 1)
                pts.append(contentsOf: second)
            } else {
                for (i, q) in leg.enumerated() where !(i == 0 && !pts.isEmpty) { pts.append(q) }
            }
        }
        if pts.isEmpty, let only = stops.first { pts = [only.at] }
        points = pts
        legStart = starts
        breaks = jumps
    }

    /// the line's colour at a share of its length: black to our blue
    static func colour(_ t: Double) -> UIColor { UIColor(Palette.ink) }
}

/// THE LINE ON THE MAP: its paths made once in map units, in 40 pieces along its length (each its own colour on the
/// way from black to blue), and only moved with the camera each frame (one transform, the width divided by the zoom
/// so it stays 2.5 screen points); drawn along by each piece's stroke end. Over the map, under the
/// names; it takes no touch.
final class HistoryLineView: UIView {
    private let startCap = HistoryCapsule()
    private let endCap = HistoryCapsule()
    /// a leg's capsule (A13.5) and the leg it names
    private let legCap = HistoryCapsule()
    private var legShown: Int?
    /// the stop whose dot was tapped: its place and day, in the same capsule
    private var stopShown: Int?
    /// what a tap on the journey found (13.4's table): a start or end capsule, a stop's dot within 14 pt, or a leg
    /// within 12 pt
    enum Hit { case start, end, stop(Int), leg(Int), edge(Int) }
    /// THE EDGE CAPSULES (13.3, a leg over the date line): where each half meets the map's edge, a capsule names the
    /// other end ( on the half leaving, on the half arriving); a tap flies to that end
    private var edgeCaps: [HistoryCapsule] = []
    /// for each edge capsule shown, the stop it names
    private var edgeStop: [Int] = []
    private var track: HistoryTrack?
    private var builtCount = -1
    private let holder = CALayer()
    private var pieces: [(line: CAShapeLayer, t: CGFloat, from: CGFloat, to: CGFloat)] = []
    /// A DOT AT EVERY STOP: each stop a black dot on the line, there once the line has reached it; with its share of
    /// the line (0 to 1) and its place in map units
    private let dots = CAShapeLayer()
    private var stopAt: [(share: CGFloat, at: SIMD2<Double>)] = []

    /// the one on screen (the test driver's `history tap`)
    nonisolated(unsafe) static weak var current: HistoryLineView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        Self.current = self
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        layer.addSublayer(holder)
        dots.fillColor = UIColor(Palette.ink).cgColor
        dots.strokeColor = nil
        addSubview(startCap); addSubview(endCap); addSubview(legCap)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build(_ t: HistoryTrack) {
        holder.sublayers?.forEach { $0.removeFromSuperlayer() }
        pieces = []
        stopAt = []
        let pts = t.points
        let segs = pts.count - 1
        // (one place in the range: no line, its dot alone; one place was counted over a map with nothing on it, 25 Dec)
        guard segs > 0 else {
            stopAt = t.stops.map { (0, pts.first ?? $0.at) }
            holder.addSublayer(dots)
            return
        }
        for j in t.stops.indices {
            let i = j < t.legStart.count ? t.legStart[j] : segs
            stopAt.append((CGFloat(min(i, segs)) / CGFloat(segs), pts[min(i, segs)]))
        }
        let n = min(40, segs)
        for j in 0 ..< n {
            let a = j * segs / n, b = (j + 1) * segs / n
            let line = CGMutablePath()
            line.move(to: CGPoint(x: pts[a].x, y: pts[a].y))
            for i in a ..< b {
                let q = CGPoint(x: pts[i + 1].x, y: pts[i + 1].y)
                if t.breaks.contains(i) { line.move(to: q) } else { line.addLine(to: q) }
            }
            let share = CGFloat(a) / CGFloat(segs)
            let l = CAShapeLayer()
            l.path = line; l.fillColor = nil; l.lineCap = .round; l.lineJoin = .round
            l.strokeColor = HistoryTrack.colour(Double(share)).cgColor
            holder.addSublayer(l)
            pieces.append((l, share, CGFloat(a) / CGFloat(segs), CGFloat(b) / CGFloat(segs)))
        }
        holder.addSublayer(dots)
    }

    func update(_ m: MapController) {
        let t = m.historyTrack
        if t == nil && track == nil { if !isHidden { isHidden = true }; return }
        isHidden = false
        // (a new range with as many points and stops, starting at the same place, is still a new line: its ends and
        // days are looked at too; a leg's capsule shown belongs to the old range and goes)
        if let t, t.points.count != builtCount || track == nil || t.stops.count != track!.stops.count || t.points.first != track!.points.first
            || t.points.last != track!.points.last || t.stops.first?.from != track!.stops.first?.from || t.stops.last?.from != track!.stops.last?.from {
            if track != nil { legShown = nil; stopShown = nil }
            track = t; builtCount = t.points.count; build(t)
        }
        let shown = m.historyShown
        guard let track else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // map units to screen: (m - c) * k + the view's middle
        let k = CGFloat(m.k)
        var tr = CATransform3DMakeTranslation(bounds.width / 2, bounds.height / 2, 0)
        tr = CATransform3DScale(tr, k, k, 1)
        tr = CATransform3DTranslate(tr, -CGFloat(m.c.x), -CGFloat(m.c.y), 0)
        holder.frame = bounds
        holder.bounds = bounds
        holder.anchorPoint = .zero
        holder.position = .zero
        holder.sublayerTransform = tr
        for p in pieces {
            // one width all along, 2.5 pt on the screen at every zoom
            p.line.lineWidth = 2.5 / k
            // drawn along: each piece from 0 to 1 as the shown share passes over it
            let end = max(0, min(1, (shown - p.from) / max(0.0001, p.to - p.from)))
            p.line.strokeEnd = end
            p.line.isHidden = end <= 0
        }
        // the dots, 7 pt across on the screen at every zoom, each once the drawn line has reached its stop
        let r = 3.5 / k
        let dp = CGMutablePath()
        for s in stopAt where s.share <= shown + 0.0005 {
            dp.addEllipse(in: CGRect(x: CGFloat(s.at.x) - r, y: CGFloat(s.at.y) - r, width: 2 * r, height: 2 * r))
        }
        dots.path = dp
        CATransaction.commit()
        // the capsules ride the ends: the start one is up from the beginning, the end one once the head arrives
        // (A13.2); kept in the room between the head and the water, and away while their stop is off the screen
        let rr = m.layout.room(sheetTop: m.sheetTop > 0 ? m.sheetTop : m.layout.top(.quarter))
        let room = CGRect(x: 0, y: rr.lowerBound, width: bounds.width - m.layout.side - 44, height: rr.upperBound - rr.lowerBound)
        let seen = room.insetBy(dx: -24, dy: -24)
        // the leg's capsule beside its middle, on the side its bow goes (the chord's middle is inside the bow)
        let cardUp = CardState.shared.isOpen || RegionCardState.shared.isOpen
        var legRect: CGRect?
        if let j = stopShown, !cardUp, m.historyTrack != nil, shown > 0.999, j < track.stops.count, j < stopAt.count {
            legShown = nil
            // a stop's own, on the side its two lines leave free (over it where they run straight through)
            let p = m.screenPoint(stopAt[j].at)
            let i = j < track.legStart.count ? track.legStart[j] : track.points.count - 1
            var way = CGPoint.zero
            for n in [i - 1, i + 1] where track.points.indices.contains(n) {
                let q = m.screenPoint(track.points[n]), d = max(0.001, hypot(q.x - p.x, q.y - p.y))
                way.x += (q.x - p.x) / d; way.y += (q.y - p.y) / d
            }
            if hypot(way.x, way.y) < 0.3 { way = CGPoint(x: 0, y: 1) }
            legCap.set(Self.stopWords(track.stops[j]), near: p, awayFrom: CGPoint(x: p.x + way.x, y: p.y + way.y), in: room, visible: seen.contains(p))
            legRect = legCap.isShown ? legCap.planned : nil
        } else if let j = legShown, !cardUp, m.historyTrack != nil, shown > 0.999, j + 1 < track.stops.count, let r = Self.legRange(track, j) {
            let pm = m.screenPoint(track.points[(r.lowerBound + r.upperBound) / 2])
            var q = m.screenPoint((track.stops[j].at + track.stops[j + 1].at) / 2)
            if hypot(pm.x - q.x, pm.y - q.y) < 1 {
                let n = m.screenPoint(track.points[min(r.upperBound, (r.lowerBound + r.upperBound) / 2 + 1)])
                q = CGPoint(x: pm.x + (n.y - pm.y), y: pm.y - (n.x - pm.x))
            }
            legCap.set(Self.legWords(track.stops[j], track.stops[j + 1]), near: pm, awayFrom: q, in: room, visible: seen.contains(pm))
            legRect = legCap.isShown ? legCap.planned : nil
        } else {
            legShown = nil; stopShown = nil
            legCap.hide()
        }
        if let first = track.stops.first {
            let p0 = m.screenPoint(track.points.first ?? first.at)
            let dir = track.points.count > 1 ? m.screenPoint(track.points[1]) : CGPoint(x: p0.x + 1, y: p0.y)
            startCap.set(Self.words(first), near: p0, awayFrom: dir, in: room, avoid: legRect, visible: false)
        }
        if let last = track.stops.last, track.stops.count > 1 {
            let pn = m.screenPoint(track.points.last ?? last.at)
            let prev = track.points.count > 1 ? m.screenPoint(track.points[track.points.count - 2]) : CGPoint(x: pn.x - 1, y: pn.y)
            endCap.set(Self.words(last), near: pn, awayFrom: prev, in: room, avoid: legRect, visible: false)
        } else { endCap.hide() }
        edges(track, m, room: room, on: !cardUp && shown > 0.999 && m.historyTrack != nil)
        if m.historyTrack == nil && shown <= 0.001 { self.track = nil; builtCount = -1; isHidden = true }
    }

    /// the edge capsules for this frame: two per leg over the date line, each just over the line where its half meets
    /// the edge (over it, so never on the line), named for the leg's other end
    private func edges(_ t: HistoryTrack, _ m: MapController, room: CGRect, on: Bool) {
        var want: [(words: String, at: CGPoint, stop: Int)] = []
        for i in t.breaks.sorted() where i >= 1 && i + 2 < t.points.count {
            // the leg the jump is in
            guard let j = t.legStart.lastIndex(where: { $0 <= i }), j + 1 < t.stops.count else { continue }
            want.append((t.stops[j + 1].name + " \u{203A}", m.screenPoint(t.points[i - 1]), j + 1))
            want.append(("\u{2039} " + t.stops[j].name, m.screenPoint(t.points[i + 2]), j))
        }
        while edgeCaps.count < want.count { let c = HistoryCapsule(); addSubview(c); edgeCaps.append(c) }
        edgeStop = want.map(\.stop)
        // seen anywhere across the screen (the edge can be under the zoom column), placed in the room left of it
        let wide = CGRect(x: 0, y: room.minY, width: bounds.width, height: room.height).insetBy(dx: -24, dy: -24)
        for (n, c) in edgeCaps.enumerated() {
            guard n < want.count else { c.hide(); continue }
            let w = want[n]
            c.set(w.words, near: w.at, awayFrom: CGPoint(x: w.at.x, y: w.at.y + 1), in: room, visible: on && wide.contains(w.at))
        }
    }

    /// THE JOURNEY'S HOLD MENU (13.4): Share this journey · Open the start · Open the end (the line, a leg or a capsule)
    func menu(_ m: MapController) -> UIMenu? {
        guard let track, let first = track.stops.first, let last = track.stops.last else { return nil }
        let after = { (f: @escaping @MainActor () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f) }
        let share = UIAction(title: "Share this journey") { [weak self] _ in after { self?.shareJourney(m) } }
        // (each page grows out of its stop's capsule when it is up: from a square in the map's middle, 2 Dec)
        let cap = { (c: HistoryCapsule) -> CGRect? in c.isShown ? c.convert(c.bounds, to: nil) : nil }
        let startFrom = cap(startCap), endFrom = cap(endCap)
        let start = UIAction(title: "Open the start") { _ in after { Self.openPage(first, m, from: startFrom) } }
        let end = UIAction(title: "Open the end", attributes: track.stops.count > 1 ? [] : .disabled) { _ in
            after { Self.openPage(last, m, from: endFrom) }
        }
        return UIMenu(children: [share, start, end])
    }
    /// a stop's place page, through the page link (as Share's links open)
    private static func openPage(_ s: HistoryTrack.Stop, _ m: MapController, from: CGRect? = nil) {
        guard let u = URL(string: "wya://page/\(s.key.description)") else { return }
        Task { @MainActor in
            if !(await DeepLink.open(u, map: m, from: from, close: {})) { Water.refuse("No page for it yet") }
        }
    }
    /// SHARE THIS JOURNEY: a square picture (no rounded corners) of the map as it is now, the line and its capsules on it,
    /// the room between the head and the water, our logo small in its corner, through the system share sheet
    func shareJourney(_ m: MapController, present: Bool = true) {
        guard let map = superview, let track else { return }
        let rr = m.layout.room(sheetTop: m.sheetTop > 0 ? m.sheetTop : m.layout.top(.quarter))
        let side = min(map.bounds.width, rr.upperBound - rr.lowerBound)
        // centred on the journey as it is on screen, kept inside the map
        let pts = track.points.map { m.screenPoint($0) }
        let lo = CGPoint(x: pts.map(\.x).min() ?? map.bounds.midX, y: pts.map(\.y).min() ?? map.bounds.midY)
        let hi = CGPoint(x: pts.map(\.x).max() ?? map.bounds.midX, y: pts.map(\.y).max() ?? map.bounds.midY)
        let cx: CGFloat = Swift.min(map.bounds.maxX - side / 2, Swift.max(map.bounds.minX + side / 2, (lo.x + hi.x) / 2))
        let cy: CGFloat = Swift.min(map.bounds.maxY - side / 2, Swift.max(map.bounds.minY + side / 2, (lo.y + hi.y) / 2))
        let crop = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
        let logo = ImageRenderer(content: LogoMark().frame(width: 40, height: 40))
        logo.scale = 3
        let mark = logo.uiImage
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let img = UIGraphicsImageRenderer(size: crop.size, format: format).image { _ in
            map.drawHierarchy(in: CGRect(origin: CGPoint(x: -crop.minX, y: -crop.minY), size: map.bounds.size), afterScreenUpdates: false)
            mark?.draw(in: CGRect(x: side - 40 - 14, y: side - 40 - 14, width: 40, height: 40))
        }
        #if DEBUG
        if let d = img.pngData() { try? d.write(to: URL(fileURLWithPath: Snap.dir + "/journey.png")) }
        #endif
        guard present else { return }
        let vc = UIActivityViewController(activityItems: [img], applicationActivities: nil)
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        var top = root
        while let next = top?.presentedViewController { top = next }
        top?.present(vc, animated: true)
    }

    /// TEST ONLY (the test driver's `history …`): on|off; tap <x> <y> (a tap on the journey there, as the map's
    /// confirmed tap hands it over); share; open start|end (the menu's rows); pull <dy> (the water grabbed at its top,
    /// moved dy pt, let go still). Kept out of the driver's one long switch, which compiles slowly.
    static func drive(_ p: [String], map: MapController?, water: Water?, head: HeadState?) async {
        let a = p.count > 1 ? p[1] : ""
        switch a {
        // history on|off: the History tool turned on or off, as its tap in the tools capsule
        case "on", "off":
            head?.history = a == "on"
        case "tap":
            guard p.count > 3, let m = map, let v = current else { return }
            let pt = CGPoint(x: Double(p[2]) ?? 0, y: Double(p[3]) ?? 0)
            if let h = v.hit(pt, m) {
                NSLog("wya history tap %@", String(describing: h))
                v.tapped(h, m)
            } else {
                NSLog("wya history tap: nothing")
                v.dismissLeg(m)
            }
        case "units":
            if let sc = map?.regionScene { NSLog("wya region units %@", sc.unitIDs.prefix(6).joined(separator: " ")) }
        case "share":
            // (the picture only, into the test folder; also opens the system sheet)
            if let m = map, let v = current { v.shareJourney(m, present: p.count > 2 && p[2] == "sheet") }
        case "open":
            guard p.count > 2, let m = map, let t = m.historyTrack, let first = t.stops.first, let last = t.stops.last else { return }
            let s: HistoryTrack.Stop = p[2] == "end" ? last : first
            guard let u = URL(string: "wya://page/" + s.key.description) else { return }
            let ok: Bool = await DeepLink.open(u, map: m, close: {})
            let said: String = ok ? "opened" : "not opened"
            NSLog("wya history open %@: %@", s.key.description, said)
        case "pull":
            guard p.count > 2, let w = water else { return }
            let dy = CGFloat(Double(p[2]) ?? 0)
            let y0: CGFloat = w.level
            w.begin(at: CGPoint(x: 220, y: y0))
            for i in 1 ... 10 { w.move(to: CGPoint(x: 220, y: y0 + dy * CGFloat(i) / 10)) }
            try? await Task.sleep(for: .milliseconds(300))
            w.end(velocity: 0)
            let state: String = head?.history == true ? "on" : "off"
            NSLog("wya history pull %.0f: history %@", Double(dy), state)
        default:
            head?.history = a == "on"
        }
    }

    /// the capsules up, for VoiceOver (the map's own elements are its places; these ride on them)
    func spokenCapsules(_ m: MapController) -> [HistoryCapsule] {
        guard !isHidden, track != nil else { return [] }
        startCap.onActivate = { [weak self, weak m] in if let self, let m { self.tapped(.start, m) } }
        endCap.onActivate = { [weak self, weak m] in if let self, let m { self.tapped(.end, m) } }
        legCap.onActivate = { [weak self, weak m] in 
            guard let self, let m else { return }
            if let j = self.stopShown { self.tapped(.edge(j), m) } else if let j = self.legShown { self.tapped(.leg(j), m) }
        }
        for (n, c) in edgeCaps.enumerated() where n < edgeStop.count {
            let stop = edgeStop[n]
            c.onActivate = { [weak self, weak m] in if let self, let m { self.tapped(.edge(stop), m) } }
        }
        return ([startCap, endCap, legCap] + edgeCaps).filter(\.isShown)
    }

    /// the capsules up, in this view's points (the map's names and marks keep clear of them)
    var capsuleFrames: [CGRect] {
        guard !isHidden else { return [] }
        return ([startCap, endCap, legCap] + edgeCaps).filter(\.isShown).map(\.planned)
    }

    /// the points of leg `j` (none for two stops in one place)
    static func legRange(_ t: HistoryTrack, _ j: Int) -> ClosedRange<Int>? {
        guard j < t.legStart.count else { return nil }
        let a = t.legStart[j], b = j + 1 < t.legStart.count ? t.legStart[j + 1] : t.points.count - 1
        return b > a ? a ... b : nil
    }

    /// a tap at `p` (screen points): the capsules first, then the nearest leg within 12 pt; only with the whole line
    /// drawn
    func hit(_ p: CGPoint, _ m: MapController) -> Hit? {
        guard let track, m.historyTrack != nil, m.historyShown > 0.999 else { return nil }
        // (each capsule takes a touch over 44 pt: drawn 28 high, 8 pt more above and below)
        if startCap.isShown, startCap.frame.insetBy(dx: -4, dy: -8).contains(p) { return .start }
        if endCap.isShown, endCap.frame.insetBy(dx: -4, dy: -8).contains(p) { return .end }
        if legCap.isShown, legCap.frame.insetBy(dx: -4, dy: -8).contains(p) { return stopShown.map { .edge($0) } ?? legShown.map { .leg($0) } }
        for (n, c) in edgeCaps.enumerated() where n < edgeStop.count && c.isShown && c.frame.insetBy(dx: -4, dy: -8).contains(p) {
            return .edge(edgeStop[n])
        }
        // (a stop's dot before the legs that end in it: a tap on it named one of them, 25 Dec)
        let near = stopAt.indices.map { j -> (j: Int, d: CGFloat) in
            let q = m.screenPoint(stopAt[j].at)
            return (j, hypot(p.x - q.x, p.y - q.y))
        }.min { $0.d < $1.d }
        if let near, near.d < 14 { return .stop(near.j) }
        var best: (j: Int, d: CGFloat)?
        for j in 0 ..< track.legStart.count {
            guard let r = Self.legRange(track, j) else { continue }
            var a = m.screenPoint(track.points[r.lowerBound])
            for i in r.lowerBound ..< r.upperBound {
                let b = m.screenPoint(track.points[i + 1])
                let d = track.breaks.contains(i) ? .infinity : Self.distance(p, a, b)
                if d < 12, d < (best?.d ?? .infinity) { best = (j, d) }
                a = b
            }
        }
        return best.map { .leg($0.j) }
    }
    /// a confirmed tap on what `hit` found: a capsule frames its stop; a leg shows its capsule, or takes it away
    func tapped(_ h: Hit, _ m: MapController) {
        guard let track, !track.stops.isEmpty else { return }
        Feel.tap()
        switch h {
        case .start: legShown = nil; stopShown = nil; m.frameHistoryStop(track.stops[0])
        case .end: legShown = nil; stopShown = nil; m.frameHistoryStop(track.stops[track.stops.count - 1])
        case .leg(let j): stopShown = nil; legShown = legShown == j ? nil : j
        // (a place come back to has its days on one dot: each tap the next of them, then none)
        case .stop(let j):
            legShown = nil
            let same = stopAt.indices.filter { simd_length(stopAt[$0].at - stopAt[j].at) < 1e-6 }
            if let s = stopShown, let i = same.firstIndex(of: s) { stopShown = i + 1 < same.count ? same[i + 1] : nil } else { stopShown = same.first }
        case .edge(let i): legShown = nil; stopShown = nil; if i < track.stops.count { m.frameHistoryStop(track.stops[i]) }
        }
        m.needsFrame = true
    }
    /// any other tap on the map takes a leg's capsule away (13.4)
    func dismissLeg(_ m: MapController) {
        guard legShown != nil || stopShown != nil else { return }
        legShown = nil; stopShown = nil
        m.needsFrame = true
    }
    private static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        let along: CGFloat = l2 > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2 : 0
        let t: CGFloat = Swift.max(0, Swift.min(1, along))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
    /// (13.4): the two stops' arrival days, the month and year said once where shared
    static func legWords(_ a: HistoryTrack.Stop, _ b: HistoryTrack.Stop) -> String {
        // (as the phone's region says a run of days, Dates)
        let span = Dates.range(a.from.date, b.from.date)
        return "\(a.name) → \(b.name) · \(span)"
    }

    /// a tapped dot's: the place and its day
    static func stopWords(_ s: HistoryTrack.Stop) -> String { "\(s.name) · \(Dates.day(s.from.date))" }
    static func words(_ s: HistoryTrack.Stop) -> String {
        let d = Dates.month(s.from.date)
        return "\(s.name) · \(d)"
    }
}

/// A START OR END CAPSULE: 13 pt words in a 28 pt clear glass capsule, 8 pt beside the line's end on the side away from
/// the line; it grows from the stop's point and goes back into it (A13.2, simplified to one grow about the point)
final class HistoryCapsule: UIView {
    private let glass: UIVisualEffectView
    private let label = UILabel()
    private var showing = false

    init() {
        // a word on the map: clear glass, as every map label (frost only where words sit over a busy surface in a
        // list, 25 Nov)
        glass = UIVisualEffectView(effect: UIGlassEffect(style: .clear))
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        glass.layer.cornerRadius = 14
        glass.clipsToBounds = true
        addSubview(glass)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .black
        glass.contentView.addSubview(label)
        // VoiceOver reads it, and a double tap does what a tap does (the map's own hit test owns the finger's)
        isAccessibilityElement = true
        accessibilityTraits = .button
        alpha = 1
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    var isShown: Bool { showing }
    /// what a tap on it does (set by the journey's view), for VoiceOver's double tap
    var onActivate: (() -> Void)?
    override func accessibilityActivate() -> Bool { onActivate?(); return onActivate != nil }
    /// away, words kept as they were
    func hide() {
        guard showing else { return }
        showing = false
        isHidden = true
    }

    /// where it stands at rest (its frame without the grow)
    private(set) var planned: CGRect = .zero
    func set(_ words: String, near p: CGPoint, awayFrom q: CGPoint, in room: CGRect, avoid: CGRect? = nil, visible: Bool) {
        if label.text != words { label.text = words; label.sizeToFit(); accessibilityLabel = words }
        // never wider than the screen less 16 pt each side (a long leg's words end in "…")
        let most = room.width - 32 - 20
        if label.bounds.width > most { label.bounds.size.width = most }
        label.lineBreakMode = .byTruncatingMiddle
        let w = label.bounds.width + 20, h: CGFloat = 28
        // the side away from the line: from the line's next point back through the end, 8 pt past the capsule's half
        var dx = p.x - q.x, dy = p.y - q.y
        let len = max(0.001, hypot(dx, dy)); dx /= len; dy /= len
        // its nearest edge 8 pt from the point along that way
        let ax = abs(dx), ay = abs(dy)
        let byWidth: CGFloat = ax > 0.001 ? w / 2 / ax : CGFloat.infinity
        let byHeight: CGFloat = ay > 0.001 ? h / 2 / ay : CGFloat.infinity
        let reach: CGFloat = 8 + Swift.min(byWidth, byHeight)
        var centre = CGPoint(x: p.x + dx * reach, y: p.y + dy * reach)
        // never off the screen (a start on the map's edge, Portugal): kept 8 pt inside it; when that would put it over
        // its own point, under the point, else over it (the capsule covered Silverstone's dot at the screen's edge)
        if case let sv = room, sv.width > w + 16, sv.height > h + 16 {
            func kept(_ c: CGPoint) -> CGPoint {
                CGPoint(x: min(sv.maxX - w / 2 - 8, max(sv.minX + w / 2 + 8, c.x)),
                        y: min(sv.maxY - h / 2 - 8, max(sv.minY + h / 2 + 8, c.y)))
            }
            func covers(_ c: CGPoint) -> Bool {
                CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h).insetBy(dx: -6, dy: -6).contains(p)
            }
            centre = kept(centre)
            if covers(centre) {
                // over the point when the line leaves it downwards, under it when upwards (never across the line)
                let below = kept(CGPoint(x: p.x, y: p.y + 8 + h / 2)), above = kept(CGPoint(x: p.x, y: p.y - 8 - h / 2))
                let first = dy < 0 ? above : below, second = dy < 0 ? below : above
                centre = !covers(first) ? first : second
            }
        }
        bounds = CGRect(x: 0, y: 0, width: w, height: h)
        planned = CGRect(x: centre.x - w / 2, y: centre.y - h / 2, width: w, height: h)
        let visible = visible && !(avoid?.intersects(planned.insetBy(dx: -4, dy: -4)) ?? false)
        glass.frame = bounds
        label.frame = CGRect(x: 10, y: (h - label.bounds.height) / 2, width: label.bounds.width, height: label.bounds.height)
        if visible != showing {
            showing = visible
            isHidden = !visible
        }
        center = centre
    }
}

/// THE RANGE BAR: an iOS slider with two thumbs, drawn on the water (no glass of its own), the water's width - 32.
/// The track a 6 pt capsule of black 12% from your first dated stop to today; the range a 6 pt black capsule between
/// the thumbs; the thumbs white 28 pt circles with Apple's soft shadow (44 pt to touch), as a UISlider's; the years
/// under the track only when the track spans more than one, each centred under its own stretch (black inside the
/// range, black 50% outside), every 2nd, 5th or 10th when crowded. The caption above says the range's dates, so
/// nothing under the thumbs repeats it.
struct HistoryBar: View {
    let map: MapController
    let width: CGFloat
    @State private var lastEnd = 0
    @GestureState private var thumbLive = false
    /// the track's ends (the thumbs' centres can reach them)
    private var inset: CGFloat { 14 }

    var body: some View {
        if let info = map.historyInfo {
            let span = max(1, Double(info.last - info.first))
            let x = { (d: Int) -> CGFloat in inset + CGFloat(Double(d - info.first) / span) * (width - 2 * inset) }
            let lo = x(info.lo), hi = x(info.hi)
            let trackY: CGFloat = 16
            ZStack(alignment: .topLeading) {
                // THE BAR'S MENU on the bar behind the thumbs only
                Color.clear
                    .frame(width: width, height: 32)
                    .contentShape(Rectangle())
                    .contextMenu {
                        // LATEST TRIP (13.4): the latest run of days away from home; with no home yet (Profile), the
                        // last 12 months, as the book's fallback
                        Button("Last 12 months") { map.setHistoryRange(lo: max(info.first, info.last - 365), hi: info.last) }
                        Button("This year") { map.setHistoryRange(lo: max(info.first, info.dayNumber(LocalDay(y: info.lastYear, m: 1, d: 1))), hi: info.last) }
                        Button("All time") { map.setHistoryRange(lo: info.first, hi: info.last) }
                    }
                Capsule().fill(Palette.ink.opacity(0.12))
                    .frame(width: width - 2 * inset + 6, height: 6).position(x: width / 2, y: trackY)
                Capsule().fill(Palette.ink)
                    .frame(width: max(6, hi - lo + 6), height: 6).position(x: (lo + hi) / 2, y: trackY)
                thumb(lo, y: trackY)
                thumb(hi, y: trackY)
                // ONE TOUCH BAND FOR BOTH THUMBS: the nearer thumb is taken; when they meet, the first move says
                // which (left the start, right the end), so the range can always be widened again (round each thumb
                // only, 60 x 32: a hold anywhere else on the bar is still its menu) (fixed identities: a thumb's band
                // is the same view all through its drag)
                ForEach(0 ..< 2, id: \.self) { k in
                    let at = k == 0 ? lo : hi
                    Color.clear
                        .frame(width: 60, height: 32)
                        .contentShape(Rectangle())
                        .position(x: at, y: trackY)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("historybar"))
                            .updating($thumbLive) { _, live, _ in live = true }
                            .onChanged { v in drag(v, info: info, lo: lo, hi: hi) }
                            .onEnded { _ in grabbed = nil; lastEnd = 0; map.setHistoryRange(lo: info.lo, hi: info.hi) })
                        .accessibilityHidden(true)
                }
                .onChange(of: thumbLive) { _, live in
                    if !live, grabbed != nil, let i = map.historyInfo { grabbed = nil; lastEnd = 0; map.setHistoryRange(lo: i.lo, hi: i.hi) }
                }
                // VOICEOVER: the start and the end, each adjustable by a month
                end(info, isLow: true, at: lo, y: trackY)
                end(info, isLow: false, at: hi, y: trackY)
            }
            .frame(width: width, height: 32)
            .coordinateSpace(.named("historybar"))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Range")
        }
    }

    /// a thumb, drawn only (the band above takes the finger)
    private func thumb(_ at: CGFloat, y: CGFloat) -> some View {
        Circle().fill(Palette.white)
            .shadow(color: Palette.ink.opacity(0.18), radius: 4, y: 1)
            .overlay(Circle().stroke(Palette.ink.opacity(0.06), lineWidth: 0.5))
            .frame(width: 28, height: 28)
            .position(x: at, y: y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// which thumb the finger has: 0 the start, 1 the end, -1 both under it (decided by the first move)
    @State private var grabbed: Int?
    @State private var grabX: CGFloat = 0

    private func drag(_ v: DragGesture.Value, info: HistoryInfo, lo: CGFloat, hi: CGFloat) {
        if grabbed == nil {
            let dl = abs(v.startLocation.x - lo), dh = abs(v.startLocation.x - hi)
            // a touch well away from both thumbs moves neither
            guard min(dl, dh) <= 30 else { return }
            grabbed = abs(hi - lo) < 12 ? -1 : (dl <= dh ? 0 : 1)
            grabX = v.startLocation.x
        }
        if grabbed == -1 {
            let dx = v.location.x - grabX
            guard abs(dx) >= 3 else { return }
            grabbed = dx < 0 ? 0 : 1
        }
        guard let g = grabbed, g >= 0 else { return }
        let share = Double((v.location.x - inset) / (width - 2 * inset))
        var d = info.first + Int((share * Double(info.last - info.first)).rounded())
        let end = d <= info.first ? -1 : d >= info.last ? 1 : 0
        if end != 0, end != lastEnd { Feel.tick() }
        lastEnd = end
        d = min(info.last, max(info.first, d))
        if g == 0 { map.setHistoryRange(lo: min(d, info.hi), hi: info.hi, live: true) }
        else { map.setHistoryRange(lo: info.lo, hi: max(d, info.lo), live: true) }
    }

    /// VoiceOver's handle on one end: its date, a swipe up or down moves it by a month
    private func end(_ info: HistoryInfo, isLow: Bool, at: CGFloat, y: CGFloat) -> some View {
        Color.clear
            .frame(width: 44, height: 44)
            .position(x: at, y: y)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(isLow ? "Start" : "End")
            .accessibilityValue(info.text(isLow ? info.lo : info.hi))
            .accessibilityAdjustableAction { dir in
                let step = dir == .increment ? 30 : dir == .decrement ? -30 : 0
                if isLow { map.setHistoryRange(lo: min(info.hi, max(info.first, info.lo + step)), hi: info.hi) }
                else { map.setHistoryRange(lo: info.lo, hi: min(info.last, max(info.lo, info.hi + step))) }
            }
    }
}

/// what the caption and the bar show while history is up: the range (as day numbers from the first stop), the stops in
/// it and the length
struct HistoryInfo: Equatable {
    var first: Int, last: Int, lo: Int, hi: Int
    var count: Int
    var km: Int
    var firstYear: Int { Self.day(first).y }
    var lastYear: Int { Self.day(last).y }
    func dayNumber(_ d: LocalDay) -> Int { Self.number(d) }
    static func number(_ d: LocalDay) -> Int {
        var c = DateComponents(); c.year = d.y; c.month = d.m; c.day = d.d; c.timeZone = TimeZone(identifier: "UTC")
        let cal = Calendar(identifier: .gregorian)
        return Int(((cal.date(from: c) ?? Date()).timeIntervalSince1970 / 86400).rounded(.down))
    }
    static func day(_ n: Int) -> LocalDay { LocalDay(Date(timeIntervalSince1970: Double(n) * 86400 + 3600), in: TimeZone(identifier: "UTC")!) }
    func text(_ n: Int) -> String {
        let d = Self.day(n)
        return Dates.month(d.date)
    }
    /// the caption's three lines (13.4):, 14,
    var caption: (name: String, count: Int, tail: String) {
        let a = text(lo), b = text(hi)
        return (a == b ? a : "\(a) – \(b)", count, (count == 1 ? "place" : "places") + (count > 1 ? ", " + Units.distance(wholeKm: km) : ""))
    }
}
