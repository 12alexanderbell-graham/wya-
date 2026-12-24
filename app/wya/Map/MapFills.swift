import MapKit
import UIKit

/// YOUR COUNTRIES' COLOUR ON APPLE'S MAP (24 Dec): lime and blue in a layer of our own over its picture, moved in the
/// same instant as it (MapLines says where it stands). In Apple's tiles the colour came after them, square by square, and
/// so did the step deeper and the night's grey that had to lie under it: a pan or a flight ran over blocks of another
/// brightness. The layer gives the colour alone and the land keeps its own light and dark (blended by colour), so Apple's
/// names and relief read through it. The photos of the earth are dark, and such a colour is lost there: under it all their
/// land is lightened first (white names and their black outlines come through that as they are; a colour laid on plainly
/// took UKRAINE away in its own lime).
@MainActor
final class MapFills: UIView {
    /// one place in one colour, its rings simplified once for each doubling of the zoom
    private final class Place {
        let rings: [[MKMapPoint]], box: MKMapRect, colour: CGColor, rule: CAShapeLayerFillRule
        /// a light colour lightens the land under it first (lime over the Congo's forest was the dark green of an olive)
        let light: Bool
        /// chosen: darkened over its colour; grey: its land's own light with no colour in it; bare: no colour laid on it
        /// find: one of Upload's finds, a shade deeper
        let dark: Bool, grey: Bool, bare: Bool, find: Bool
        private var kept: [Int: [[CGPoint]]] = [:]
        init(_ rings: [[MKMapPoint]], colour: CGColor, evenOdd: Bool, dark: Bool = false, find: Bool = false) {
            self.find = find
            self.rings = rings
            self.colour = colour
            rule = evenOdd ? .evenOdd : .nonZero
            let c = colour.components ?? []
            self.dark = dark
            grey = c.count < 3
            bare = colour.alpha == 0
            light = c.count > 2 && 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2] > 0.75
            box = rings.reduce(MKMapRect.null) { b, r in r.reduce(b) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) } }
        }
        /// the rings at a scale of up to 2^(level + 1) points on the screen to a map point: a step under 0.4 pt left out
        func rings(at level: Int) -> [[CGPoint]] {
            if let k = kept[level] { return k }
            let least = 0.4 / pow(2, Double(level + 1))
            let k: [[CGPoint]] = rings.compactMap { r in
                var out: [CGPoint] = []
                var last: MKMapPoint?
                for q in r {
                    if let l = last, abs(q.x - l.x) + abs(q.y - l.y) < least { continue }
                    last = q
                    out.append(CGPoint(x: q.x, y: q.y))
                }
                return out.count > 2 ? out : nil
            }
            if kept.count > 3 { kept.removeAll() }
            kept[level] = k
            return k
        }
    }

    private var places: [Place] = []
    private var lakes: [Place] = []
    /// the light under the light colours, and the colours over it
    /// (a view of its own beside this one: a blend inside a view takes nothing of what is under it)
    let lift = UIView()
    /// and the shade over the place chosen
    let dim = UIView()
    private var shapes: [CAShapeLayer] = [], lifts: [CAShapeLayer] = [], dims: [CAShapeLayer] = []
    private let holes = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    /// (our map's own darkening of a chosen place)
    private static let shade = UIColor(red: 0.80, green: 0.79, blue: 0.77, alpha: 1).cgColor
    /// (and of a find, MapRenderer.foundShade)
    private static let findShade = UIColor(red: 0.70, green: 0.69, blue: 0.67, alpha: 1).cgColor
    private static let lightening = UIColor(white: 0.92, alpha: 1).cgColor
    /// how many times the fills were given, so the same map with other fills is drawn again
    private(set) var turn = 0
    var isEmpty: Bool { places.isEmpty }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        lift.isUserInteractionEnabled = false
        lift.layer.compositingFilter = "softLightBlendMode"
        layer.compositingFilter = "colorBlendMode"
        dim.isUserInteractionEnabled = false
        dim.layer.compositingFilter = "multiplyBlendMode"
        for h in holes { h.fillRule = .evenOdd }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private var photo = false
    func show(_ fills: [FillOverlay], photo: Bool) {
        turn += 1
        self.photo = photo
        places = fills.flatMap { f in f.places.map { Place($0, colour: f.colour.cgColor, evenOdd: f.evenOdd, dark: f.dark, find: f.find) } }
        lakes = fills.flatMap(\.lakes).map { Place([$0], colour: UIColor.black.cgColor, evenOdd: true) }
    }

    /// drawn where the map stands (`t`: the map's plane to the screen)
    func draw(_ t: CGAffineTransform) {
        let W = MKMapSize.world.width, scale = Double(hypot(t.a, t.b))
        guard scale > 0, bounds.width > 0 else { return }
        let level = Int(log2(scale).rounded(.down)), room = bounds.insetBy(dx: -40, dy: -40)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        /// (every copy of the world on the screen)
        func paths(_ p: Place, _ each: (CGPath) -> Void) {
            for k in -1 ... 1 {
                let m = CGAffineTransform(translationX: Double(k) * W, y: 0).concatenating(t)
                guard CGRect(x: p.box.minX, y: p.box.minY, width: p.box.width, height: p.box.height).applying(m).intersects(room) else { continue }
                each(Self.path(p.rings(at: level), m, room))
            }
        }
        func put(_ path: CGPath, _ p: Place, _ colour: CGColor, in host: CALayer, _ all: inout [CAShapeLayer], _ used: inout Int) {
            if used == all.count { let s = CAShapeLayer(); host.addSublayer(s); all.append(s) }
            let s = all[used]
            used += 1
            s.isHidden = false
            s.frame = bounds
            s.fillRule = p.rule
            s.fillColor = colour
            s.path = path
        }
        var used = 0, lifted = 0, dimmed = 0
        for p in places {
            paths(p) { path in
                if !p.bare { put(path, p, p.colour, in: layer, &shapes, &used) }
                // (a find on a photo of the earth stands out light, not dark: Japan darkened by night was dark on dark, 24 Dec)
                let pale = photo && p.find && p.grey
                if p.dark, !pale { put(path, p, p.find ? Self.findShade : Self.shade, in: dim.layer, &dims, &dimmed) }
                if (photo && !p.grey) || p.light || pale { put(path, p, Self.lightening, in: lift.layer, &lifts, &lifted) }
            }
        }
        for s in shapes[used...] where !s.isHidden { s.isHidden = true; s.path = nil }
        for s in lifts[lifted...] where !s.isHidden { s.isHidden = true; s.path = nil }
        for s in dims[dimmed...] where !s.isHidden { s.isHidden = true; s.path = nil }
        // (a lake is cut out of all of it: one two countries share is part of neither)
        var cut: CGMutablePath?
        if used > 0 {
            for l in lakes { paths(l) { p in
                if cut == nil { cut = CGMutablePath(); cut?.addRect(room) }
                cut?.addPath(p)
            } }
        }
        for (l, h) in zip([lift.layer, layer, dim.layer], holes) {
            if let cut { h.frame = bounds; h.path = cut; if l.mask == nil { l.mask = h } } else if l.mask != nil { l.mask = nil }
        }
    }

    /// rings on the screen, what runs on past one side of it drawn as one step
    private static func path(_ rings: [[CGPoint]], _ m: CGAffineTransform, _ seen: CGRect) -> CGPath {
        let path = CGMutablePath()
        func side(_ p: CGPoint) -> Int {
            (p.x < seen.minX ? 1 : 0) | (p.x > seen.maxX ? 2 : 0) | (p.y < seen.minY ? 4 : 0) | (p.y > seen.maxY ? 8 : 0)
        }
        var out: [CGPoint] = [], sides: [Int] = []
        for r in rings {
            out.removeAll(keepingCapacity: true); sides.removeAll(keepingCapacity: true)
            var all = 15
            for q in r {
                let p = q.applying(m), s = side(p), n = out.count
                all &= s
                if n > 1, s & sides[n - 1] & sides[n - 2] != 0 { out[n - 1] = p; sides[n - 1] = s } else { out.append(p); sides.append(s) }
            }
            // (all of it past one side: nothing of it is seen)
            guard all == 0, out.count > 2 else { continue }
            path.addLines(between: out)
            path.closeSubpath()
        }
        return path
    }
}
