import MapKit
import SwiftUI

/// WHERE APPLE'S MAP STANDS ON THE SCREEN (23 Dec): its camera is new at once, but the map and the pins drawn from it come
/// one frame later, or more where the map is slow to draw, so a line of ours placed by the camera ran ahead of the land
/// all through a pan or a pinch. Apple moves its pins in the same instant as its map: two unseen ones stand on it, and
/// where they are is where the map is
final class MapAnchor: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    /// moved by Apple's map since it was last given a place
    var placed = false
    init(_ c: CLLocationCoordinate2D) { coordinate = c }
}

final class MapAnchorView: MKAnnotationView {
    final class Mark: CALayer {
        var moved: (() -> Void)?
        override var position: CGPoint { didSet { moved?() } }
    }
    override class var layerClass: AnyClass { Mark.self }
    init(_ a: MapAnchor, _ v: MKMapView) {
        super.init(annotation: a, reuseIdentifier: nil)
        isEnabled = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        canShowCallout = false
        displayPriority = .required
        collisionMode = .none
        (layer as? Mark)?.moved = { [weak self, weak a, weak v] in
            MainActor.assumeIsolated {
                guard let self, let a, let v, self.superview != nil else { return }
                a.placed = true
                MapLines.over(v)?.moved()
            }
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

enum MapPlane {
    /// the map as two of its points stand on the screen: moved, scaled and turned (Apple's map here is flat, never tilted)
    static func through(_ q: (MKMapPoint, MKMapPoint), _ p: (CGPoint, CGPoint)) -> CGAffineTransform? {
        let mx = q.1.x - q.0.x, my = q.1.y - q.0.y, sx = Double(p.1.x - p.0.x), sy = Double(p.1.y - p.0.y)
        let l = mx * mx + my * my
        guard l > 0, sx * sx + sy * sy > 1 else { return nil }
        let a = (sx * mx + sy * my) / l, b = (sy * mx - sx * my) / l
        return CGAffineTransform(a: a, b: b, c: -b, d: a, tx: Double(p.0.x) - a * q.0.x + b * q.0.y, ty: Double(p.0.y) - b * q.0.x - a * q.0.y)
    }

    /// the map's flat plane to the screen (Apple's map here is flat and never tilted, so three points give all of it)
    @MainActor static func camera(_ v: MKMapView, to view: UIView) -> CGAffineTransform? {
        let r = v.visibleMapRect, W = MKMapSize.world.width
        guard r.width > 0, r.height > 0, v.bounds.width > 0 else { return nil }
        let x0 = r.midX - (r.midX / W).rounded(.down) * W
        let y0 = min(max(r.midY, W * 0.01), W * 0.99)
        let dx = min(r.width / 4, W / 8) * (x0 < W / 2 ? 1 : -1), dy = min(r.height / 4, W / 8) * (y0 < W / 2 ? 1 : -1)
        func at(_ x: Double, _ y: Double) -> CGPoint { v.convert(MKMapPoint(x: x, y: y).coordinate, toPointTo: view) }
        let o = at(x0, y0), px = at(x0 + dx, y0), py = at(x0, y0 + dy)
        let a = (px.x - o.x) / dx, b = (px.y - o.y) / dx, c = (py.x - o.x) / dy, d = (py.y - o.y) / dy
        guard a.isFinite, b.isFinite, c.isFinite, d.isFinite, abs(a * d - b * c) > 0 else { return nil }
        return CGAffineTransform(a: a, b: b, c: c, d: d, tx: o.x - a * x0 - c * y0, ty: o.y - b * x0 - d * y0)
    }
}

/// THE LINES ON APPLE'S MAP, over its picture and under its pins, every one its own width on the screen all through a
/// pinch: your drawings (a set size at every zoom; Apple's own lines are drawn into its
/// tiles, and change width until they are drawn again), and at night the routes and the history line too. Those two stay
/// Apple's by day (under the town names, and taps find them), but the night is a sheet of black over Apple's picture
/// (AppleWorldView.nightShade), so a white route came out a grey, 1.5 to 1 over the land, and a colour given to one was
/// dimmed (23 Dec): at night Apple's are clear and these are drawn.
/// It draws while something moves, and for half a second after; then nothing runs.
@MainActor
final class MapLines: UIView {
    /// a drawing's width, and its dash and gap where it is dashed, in points
    static let width: CGFloat = 3
    static let dash: [CGFloat] = [8, 6]

    private static let mark = 0x6e6c696e65
    private weak var map: MKMapView?
    private(set) var dark = false
    private var link: CADisplayLink?
    /// what was drawn last, and when it last changed
    private var last: [Double] = []
    private var changed: CFTimeInterval = 0
    private var shapes: [CAShapeLayer] = []
    /// (full screen's turn draws the map smaller for a moment: the lines by as much wider, so they keep their width)
    var thin: CGFloat = 1 { didSet { if thin != oldValue { wake() } } }
    /// the camera at the last frames, how long it has stood, and the map as it stands on the screen
    private var camera: CGAffineTransform?, stood = 0
    private var seen: CGAffineTransform?
    private var anchors: [MapAnchor] = []
    /// your countries' colour under the night's black, moved with the lines
    private let fills = MapFills()
    /// the pictures over a far flight, right over Apple's own
    let cover = MapCover()

    static func over(_ v: MKMapView) -> MapLines? { v.viewWithTag(mark) as? MapLines }

    /// day or night on a map (its shade made): the layer there, and the routes its own or Apple's
    static func on(_ v: MKMapView, shade: UIView, dark: Bool) {
        let n: MapLines
        if let have = over(v) { n = have } else {
            guard let holder = shade.superview else { return }
            n = MapLines()
            n.tag = mark
            n.map = v
            n.isUserInteractionEnabled = false
            n.isAccessibilityElement = false
            // (held to its edges: made before the map had a size, a frame copied then stayed empty)
            n.translatesAutoresizingMaskIntoConstraints = false
            holder.insertSubview(n, aboveSubview: shade)
            // (the drawn map's own edges: the shade runs far past them)
            let edge = holder.subviews.first { String(describing: type(of: $0)).hasSuffix("BasicMapView") } ?? shade
            NSLayoutConstraint.activate([n.leadingAnchor.constraint(equalTo: edge.leadingAnchor), n.trailingAnchor.constraint(equalTo: edge.trailingAnchor),
                                         n.topAnchor.constraint(equalTo: edge.topAnchor), n.bottomAnchor.constraint(equalTo: edge.bottomAnchor)])
            for f in [n.fills.lift, n.fills, n.fills.dim, n.cover] {
                f.translatesAutoresizingMaskIntoConstraints = false
                if f === n.cover, let i = holder.subviews.firstIndex(where: { String(describing: type(of: $0)).hasSuffix("BasicMapView") }) {
                    holder.insertSubview(f, aboveSubview: holder.subviews[i])
                } else { holder.insertSubview(f, belowSubview: shade) }
                NSLayoutConstraint.activate([f.leadingAnchor.constraint(equalTo: edge.leadingAnchor), f.trailingAnchor.constraint(equalTo: edge.trailingAnchor),
                                             f.topAnchor.constraint(equalTo: edge.topAnchor), f.bottomAnchor.constraint(equalTo: edge.bottomAnchor)])
            }
        }
        if n.dark, !dark {
            for o in v.overlays { if let r = v.renderer(for: o), carries(o, r), r.alpha != 1 { r.alpha = 1; r.setNeedsDisplay() } }
        }
        n.dark = dark
        n.wake()
    }

    /// your countries' colour, given anew
    func fill(_ f: [FillOverlay], photo: Bool) { fills.show(f, photo: photo); wake() }

    /// the map as it is drawn while Apple moves it (its camera is at the move's end from the first frame); nil at rest, and
    /// where nothing here follows it
    var moving: CGAffineTransform? { stood <= 5 && !anchors.isEmpty && anchors.allSatisfy(\.placed) ? seen : nil }

    /// a far flight begins: its pictures over Apple's map, which stands where it is seen now
    func fly(widest: MKMapRect, end: MKMapRect) {
        guard let v = map else { return }
        let under = superview?.subviews.first { String(describing: type(of: $0)).hasSuffix("BasicMapView") }
        cover.up(v, picture: under, at: MapPlane.camera(v, to: self), widest: widest, end: end)
        wake()
    }

    /// a cut to another place: the pictures of it over Apple's map, for one that has not come yet
    func cut() {
        guard let v = map, bounds.width > 0, let t = MapPlane.camera(v, to: self) else { return }
        let r = bounds.applying(t.inverted()), end = MKMapRect(x: r.minX, y: r.minY, width: r.width, height: r.height)
        cover.up(v, picture: nil, at: t, widest: MapCover.round(end, 3), end: end)
        wake()
    }

    private var sized = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        wake()
        // A NEW SIZE (full screen's turn): drawn for it in this very frame. A frame later, and that first frame is a long one,
        // your countries' colours stood cut off straight along the old screen's edge (24 Dec)
        guard bounds.size != sized else { return }
        sized = bounds.size
        if let v = map { AppleTurn.sized(v) }
        guard let v = map, bounds.width > 0, let now = MapPlane.camera(v, to: self) else { return }
        camera = now; seen = now
        if !anchors.isEmpty { stand(v, now) }
        draw()
    }
    override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { wake() } }

    /// something may have moved: drawn at every frame until it has stood still for half a second
    static func wake(_ v: MKMapView?) { if let v { over(v)?.wake() } }
    /// and drawn in this very frame too, with what else changes in it (a route's words)
    static func now(_ v: MKMapView) { if let n = over(v) { n.wake(); n.draw() } }
    private func wake() {
        changed = CACurrentMediaTime()
        guard link == nil else { return }
        let l = CADisplayLink(target: Turn(self), selector: #selector(Turn.step))
        l.add(to: .main, forMode: .common)
        link = l
    }
    /// (the display link holds its target: this, never the view, so a map taken down lets it go)
    private final class Turn: NSObject {
        weak var lines: MapLines?
        init(_ l: MapLines) { lines = l }
        @objc func step(_ link: CADisplayLink) {
            guard let lines, lines.window != nil else { link.invalidate(); self.lines?.link = nil; return }
            lines.turn()
            if CACurrentMediaTime() - lines.changed > 0.5 { link.invalidate(); lines.link = nil; lines.settled() }
        }
    }

    private func turn() {
        guard let v = map, let now = MapPlane.camera(v, to: self) else { return }
        if now != camera { camera = now; stood = 0; landed = true; changed = CACurrentMediaTime() } else { stood += 1 }
        let any = holds
        if any, anchors.isEmpty {
            anchors = [MapAnchor(v.centerCoordinate), MapAnchor(v.centerCoordinate)]
            stand(v, now)
            v.addAnnotations(anchors)
        } else if !any, !anchors.isEmpty {
            v.removeAnnotations(anchors)
            anchors = []
        }
        // at rest the camera is what is seen, and the two stand where the next move will find them
        if stood > 5 || anchors.isEmpty || seen == nil {
            seen = now
            if stood == 6 { stand(v, now) }
        } else if let p = spots(v) {
            // (gone off the screen, or come too close together to measure by)
            let near = bounds.insetBy(dx: -bounds.width * 0.4, dy: -bounds.height * 0.4)
            if !near.contains(p.0) || !near.contains(p.1) || hypot(p.0.x - p.1.x, p.0.y - p.1.y) < bounds.width * 0.3 { stand(v, now) }
        } else if stood == 0, anchors.contains(where: { v.view(for: $0) == nil }) { seen = now; stand(v, now) }
        draw()
        light(v)
    }

    /// HOW LIGHT THE PHOTO IS under the words over it: a picture of the map ten points to the dot, taken once the map rests
    /// and again when something on it changes there. Never while it moves: it takes most of a frame, and the words would
    /// turn back and forth on the way
    private var lit: CFTimeInterval = 0, asked = false, landed = true
    /// STOOD STILL: looked at twice more. The first look comes a tenth of a second after the map lands, and what is on the
    /// screen then can still be the way there: after a flight the dot and the column stayed white over Algeria's lime, and
    /// the clock black on the sea, till the map was moved again (25 Dec)
    private var rests = 0
    private func settled() {
        rests += 1
        let me = rests
        for wait in [0.4, 2.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, me == self.rests, self.link == nil, self.window != nil, let v = self.map else { return }
                self.light(v, atOnce: true)
            }
        }
    }
    /// another look of the map: judged afresh
    static func afresh(_ v: MKMapView) { over(v)?.landed = true; ask(v) }
    static func ask(_ v: MKMapView) { if let n = over(v) { n.asked = true; n.wake() } }
    /// looked at now, for words about to come in: they come in the colour they keep
    static func look(_ v: MKMapView) { over(v)?.light(v, atOnce: true) }
    private func light(_ v: MKMapView, atOnce: Bool = false) {
        guard let m = PinsMapState.shared.map, PinsMapState.shared.view === v, m.onPhoto, let all = superview, m.view.width > 0 else { return }
        let now = CACurrentMediaTime()
        guard atOnce || (stood >= 6 && (asked || stood == 6 || now - lit > 0.33)) else { return }
        asked = false; lit = now
        let w = Int(m.view.width / 10), h = Int(m.view.height / 10)
        guard w > 0, h > 0 else { return }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1; f.opaque = true
        // (the screen's part of it: in full screen's turn the map is larger than the screen, about the same middle)
        let shot = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { _ in
            let s = all.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: self)
            all.drawHierarchy(in: CGRect(x: CGFloat(w) / 2 - s.x / 10, y: CGFloat(h) / 2 - s.y / 10,
                                         width: all.bounds.width / 10, height: all.bounds.height / 10), afterScreenUpdates: false)
        }
        guard let g = shot.cgImage, let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        c.draw(g, in: CGRect(x: 0, y: 0, width: w, height: h))
        func line(_ b: UInt8) -> CGFloat { let x = CGFloat(b) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let fresh = landed
        landed = false
        m.lookForLight(fresh: fresh) { s in
            // (the mark's own size about it, three dots by three, and the middle one of them: what most of it lies on. Their mean
            // turned full screen's mark black on the dark sea for the strip of ice under its foot, 24 Dec)
            let x0 = Int(s.x / 10), y0 = Int(s.y / 10)
            var all: [CGFloat] = []
            for y in y0 - 1 ... y0 + 1 where y >= 0 && y < h { for x in x0 - 1 ... x0 + 1 where x >= 0 && x < w {
                let i = (y * w + x) * 4
                all.append(0.2126 * line(px[i]) + 0.7152 * line(px[i + 1]) + 0.0722 * line(px[i + 2]))
            } }
            all.sort()
            return all.isEmpty ? 0 : all[all.count / 2]
        }
    }

    /// Apple has moved one of the two: the lines go with the map, in the same instant
    fileprivate func moved() {
        guard let v = map, let p = spots(v) else { return }
        // (put in their places at rest, the camera has not moved: nothing to follow. A move's first frame can come here
        // before its own turn)
        if stood > 5 {
            guard MapPlane.camera(v, to: self) != camera else { return }
            stood = 0
            wake()
        }
        let q = anchors.map { MKMapPoint($0.coordinate) }, W = MKMapSize.world.width
        // (the two stand less than half a world apart; across the date line the short way)
        var b = q[1]
        if b.x - q[0].x > W / 2 { b.x -= W } else if q[0].x - b.x > W / 2 { b.x += W }
        guard let t = MapPlane.through((q[0], b), p) else { return }
        seen = t
        draw()
    }
    /// where the two are on the screen, once Apple has placed both
    private func spots(_ v: MKMapView) -> (CGPoint, CGPoint)? {
        guard anchors.count == 2, anchors.allSatisfy(\.placed), let a = v.view(for: anchors[0]), let b = v.view(for: anchors[1]),
              let ha = a.superview, let hb = b.superview else { return nil }
        return (convert(a.layer.position, from: ha), convert(b.layer.position, from: hb))
    }
    /// the two put a third of the screen in from its corners
    private func stand(_ v: MKMapView, _ now: CGAffineTransform) {
        guard anchors.count == 2 else { return }
        let back = now.inverted(), W = MKMapSize.world.width
        for (a, f) in zip(anchors, [CGPoint(x: 0.25, y: 0.3), CGPoint(x: 0.75, y: 0.7)]) {
            let q = CGPoint(x: bounds.width * f.x, y: bounds.height * f.y).applying(back)
            var x = Double(q.x).truncatingRemainder(dividingBy: W)
            if x < 0 { x += W }
            a.placed = false
            a.coordinate = MKMapPoint(x: x, y: min(max(Double(q.y), W * 0.002), W * 0.998)).coordinate
        }
    }

    /// whether there is a line of ours to draw here
    private var holds: Bool {
        guard let v = map else { return false }
        return cover.isUp || !fills.isEmpty || !drawings.isEmpty || !growing.isEmpty || (dark && v.overlays.contains { $0 is PinRouteLine || ($0 is MKPolyline && v.renderer(for: $0) is JourneyRenderer) })
    }
    /// the routes being drawn in, on the Pins map
    private var growing: Set<UUID> { PinsMapState.shared.view === map ? Set(PinsMapState.shared.growing.keys) : [] }
    /// your drawings, on the Pins map
    private var drawings: [PinDrawing] { DrawingsShown.shared.view === map ? DrawingsShown.shared.list : [] }

    private static func carries(_ o: MKOverlay, _ r: MKOverlayRenderer) -> Bool { o is PinRouteLine || r is JourneyRenderer }

    private struct Line {
        let points: UnsafeBufferPointer<MKMapPoint>, box: MKMapRect, ink: UIColor, width: CGFloat
        var shown = 1.0, dots = false, dash: [CGFloat] = [], filled = false
    }

    private func draw() {
        guard let v = map, let t = seen else { return }
        let W = MKMapSize.world.width, drawings = drawings
        var now: [Double] = [t.a, t.b, t.c, t.d, t.tx, t.ty, bounds.width, bounds.height, Double(fills.turn), fills.bounds.width, Double(cover.turn), thin]
        func note(_ of: AnyHashable, _ l: Line) {
            now.append(Double(UInt(bitPattern: of.hashValue) % 1_000_003))
            now.append(Double(UInt(bitPattern: l.ink.hashValue) % 1_000_003))
            now.append(Double(l.width)); now.append(l.shown); now.append(Double(l.dash.count))
        }
        var lines: [Line] = [], turned: [MKPolyline] = []
        defer { withExtendedLifetime(turned) {} }
        for d in drawings where d.points.count > 1 {
            // (no colour picked: the map's ink, white on the night map)
            let kept = laid(d), ink = d.pick != nil ? d.ink : PinsMapView.plainInk(v)
            let l = Line(points: UnsafeBufferPointer(start: kept.points(), count: kept.pointCount), box: kept.boundingMapRect, ink: ink, width: Self.width,
                         dash: d.dash == true ? Self.dash : [], filled: d.isShape)
            lines.append(l)
            note(ObjectIdentifier(kept), l)
        }
        let growing = growing
        if dark || !growing.isEmpty {
            for o in v.overlays {
                guard let l = o as? MKPolyline, let r = v.renderer(for: l), Self.carries(l, r) else { continue }
                let id = (l as? PinRouteLine)?.routeID
                guard dark || id.map(growing.contains) == true else { continue }
                if dark, r.alpha != 0 { r.alpha = 0; r.setNeedsDisplay() }
                // (a route on its way from one way to another: as it is between the two)
                var drawn = l
                if let id, growing.contains(id), let t = PinsMapState.shared.turned(id), t.share < 1 {
                    drawn = MKPolyline(points: t.line, count: t.line.count)
                    turned.append(drawn)
                    now.append(t.share)
                }
                let pts = UnsafeBufferPointer(start: drawn.points(), count: drawn.pointCount)
                let line: Line
                if let p = l as? PinRouteLine {
                    line = Line(points: pts, box: drawn.boundingMapRect, ink: p.other ? PinsMapView.plainInk(v).withAlphaComponent(0.5) : PinsMapView.routeInk(p, v),
                                width: p.other ? 1.5 : 2, shown: id.flatMap { growing.contains($0) ? PinsMapState.shared.grown($0) : nil } ?? 1)
                } else if let j = r as? JourneyRenderer {
                    line = Line(points: pts, box: l.boundingMapRect, ink: PinsMapView.plainInk(v), width: 2.5, shown: j.progress, dots: true)
                } else { continue }
                lines.append(line)
                note(ObjectIdentifier(l), line)
            }
        }
        guard now != last else { return }
        last = now
        changed = CACurrentMediaTime()
        cover.draw(t)
        fills.draw(t)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var used = 0
        func shape() -> CAShapeLayer {
            if used == shapes.count { let s = CAShapeLayer(); layer.addSublayer(s); shapes.append(s) }
            defer { used += 1 }
            shapes[used].isHidden = false
            return shapes[used]
        }
        let room = bounds.insetBy(dx: -40, dy: -40)
        for l in lines where l.shown > 0 && l.points.count > 1 {
            // (every copy of the world on the screen has its line, as Apple draws them)
            for k in -1 ... 1 {
                let m = CGAffineTransform(translationX: Double(k) * W, y: 0).concatenating(t)
                guard CGRect(x: l.box.minX, y: l.box.minY, width: l.box.width, height: l.box.height).applying(m).insetBy(dx: -1, dy: -1).intersects(room) else { continue }
                let path = Self.path(l.points, m, seen: room, whole: l.shown >= 1 && l.dash.isEmpty)
                if l.filled { path.closeSubpath() }
                let s = shape()
                s.frame = bounds
                s.path = path
                s.fillColor = l.filled ? l.ink.withAlphaComponent(0.25).cgColor : nil
                s.strokeColor = l.ink.cgColor
                s.lineWidth = l.width * thin
                s.lineCap = .round
                s.lineJoin = .round
                s.lineDashPattern = l.dash.isEmpty ? nil : l.dash.map { NSNumber(value: Double($0 * thin)) }
                s.strokeEnd = CGFloat(min(1, l.shown))
                // the history line's dot at every stop the line has reached, 7 pt across
                guard l.dots else { continue }
                let d = shape()
                d.frame = bounds
                d.path = Self.dots(l.points, m, seen: room, shown: l.shown)
                d.fillColor = l.ink.cgColor
                d.strokeColor = nil
                d.lineDashPattern = nil
                d.strokeEnd = 1
            }
        }
        for s in shapes[used...] { s.isHidden = true; s.path = nil }
    }

    /// a drawing's points on the map's plane, across the date line the short way, worked out once
    private var laidOut: [UUID: (PinDrawing, MKPolyline)] = [:]
    private func laid(_ d: PinDrawing) -> MKPolyline {
        if let (was, l) = laidOut[d.id], was.points == d.points { return l }
        let m = DateLine.points(d.points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) })
        let l = MKPolyline(points: m, count: m.count)
        laidOut[d.id] = (d, l)
        return l
    }

    /// a line on the screen: steps under a point left out, and what runs on past one side of the screen drawn as one step
    static func path(_ pts: UnsafeBufferPointer<MKMapPoint>, _ m: CGAffineTransform, seen: CGRect, whole: Bool) -> CGMutablePath {
        var out: [CGPoint] = []
        out.reserveCapacity(min(pts.count, 2000))
        func side(_ p: CGPoint) -> Int {
            (p.x < seen.minX ? 1 : 0) | (p.x > seen.maxX ? 2 : 0) | (p.y < seen.minY ? 4 : 0) | (p.y > seen.maxY ? 8 : 0)
        }
        for (i, q) in pts.enumerated() {
            let p = CGPoint(x: q.x, y: q.y).applying(m)
            if let e = out.last, i < pts.count - 1, abs(p.x - e.x) + abs(p.y - e.y) < 1 { continue }
            // (while it grows its length counts, so nothing is left out of it then)
            if whole, out.count > 1, side(out[out.count - 1]) & side(out[out.count - 2]) & side(p) != 0 { out[out.count - 1] = p } else { out.append(p) }
        }
        let path = CGMutablePath()
        path.addLines(between: out)
        return path
    }

    private static func dots(_ pts: UnsafeBufferPointer<MKMapPoint>, _ m: CGAffineTransform, seen: CGRect, shown: Double) -> CGPath {
        var total = 0.0
        for k in 1 ..< pts.count { total += hypot(pts[k].x - pts[k - 1].x, pts[k].y - pts[k - 1].y) }
        let path = CGMutablePath()
        var run = 0.0
        for k in 0 ..< pts.count {
            if k > 0 { run += hypot(pts[k].x - pts[k - 1].x, pts[k].y - pts[k - 1].y) }
            guard run <= total * (min(1, shown) + 0.0005) else { break }
            let p = CGPoint(x: pts[k].x, y: pts[k].y).applying(m)
            if seen.contains(p) { path.addEllipse(in: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)) }
        }
        return path
    }
}
