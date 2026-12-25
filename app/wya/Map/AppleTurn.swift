import MapKit
import SwiftUI

/// APPLE'S MAP THROUGH FULL SCREEN'S TURN (25 Dec). Apple draws the world no narrower than twice the map's width, so the
/// turn's square, wider than the screen, had it a tenth closer: at the tap, before anything turned, the world stood larger in
/// one frame, and stayed so once back. Now the square is drawn smaller by just that much, so its first picture is the one that
/// was there, and grows to its own size as it turns, never so small that a corner of the screen is bare. Every size is given
/// its middle and its scale outright: Apple keeps neither through a change of size or of margins.
@MainActor
final class AppleTurn {
    /// a view of the map: the point of it in the screen's middle, and how many points across the whole world is
    struct Stand { var c: MKMapPoint, a: Double }

    private weak var view: MKMapView?
    let upright: Stand, side: Stand
    /// the turning map's size, and the world's width in it
    let size: CGSize
    private let across: Double
    private let over: Bool
    private let screen: CGSize, up: UIEdgeInsets, heading: Double
    private static let W = MKMapSize.world.width

    /// (full screen's own room: the corners and the island)
    static let room = UIEdgeInsets(top: 16, left: 62, bottom: 16, right: 62)

    /// how far out Apple goes: the world twice as wide as the view, or as wide as its camera at its highest sees
    /// (its visibleMapRect leaves its margins out: read from that, the world is a little narrower than it is)
    static func least(_ s: CGSize) -> Double { max(2 * Double(s.width), Double(s.height) / (2 * tan(.pi / 12))) }

    enum Way { case enter, over, leave }
    init?(_ way: Way, _ v: MKMapView, _ map: MapController, _ water: Water, home: Bool) {
        guard v.bounds.width > 0, v.visibleMapRect.width > 0 else { return nil }
        let L = water.layout
        screen = CGSize(width: L.W, height: L.H)
        up = AppleWorldView.upright(L)
        heading = v.camera.heading
        view = v
        over = way == .over
        let now = Self.stands(v), world = AppleWorldView.world(map), W = Self.W
        let wide = CGSize(width: L.H, height: L.W)
        switch way {
        case .enter:
            upright = now
            side = Stand(c: home ? MKMapPoint(x: world.midX, y: world.midY) : now.c, a: max(now.a, Self.least(wide)))
        case .over:
            upright = now; side = now
        case .leave:
            side = now
            if home {
                // (the world's middle in the middle of the room between the head and the water)
                let a = Self.least(screen), per = W / a
                upright = Stand(c: MKMapPoint(x: world.midX - Double(up.left - up.right) / 2 * per, y: world.midY - Double(up.top - up.bottom) / 2 * per), a: a)
            } else { upright = now }
        }
        let D = (L.W * L.W + L.H * L.H).squareRoot().rounded(.up)
        across = max(2 * Double(D), min(upright.a, side.a))
        // (tall enough to fill the upright screen as small as it is drawn there)
        size = CGSize(width: D, height: max(D, (L.H * across / upright.a).rounded(.up)))
    }

    /// what the map shows now
    static func stands(_ v: MKMapView) -> Stand {
        let mid = MKMapPoint(v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), toCoordinateFrom: v))
        let t = MapPlane.camera(v, to: v)
        return Stand(c: mid, a: t.map { Double(hypot($0.a, $0.b)) * W } ?? Double(v.bounds.width) * W / v.visibleMapRect.width)
    }

    /// how much of the screen's height the map must cover at an angle (upright: all of it), and of its width
    private func tall(_ r: Double) -> Double { Double(screen.width) * sin(r) + Double(screen.height) * cos(r) }
    private func broad(_ r: Double) -> Double { Double(screen.width) * cos(r) + Double(screen.height) * sin(r) }

    /// the size it is drawn at, at an angle: between the two ends' own, and never less than fills the screen there (the most
    /// of it twice on the way, a quarter in from each end: held between the two, so it swells once, not twice; turned over it
    /// passes upright, and is held there too)
    func scale(_ deg: Double) -> CGFloat {
        let r = min(90, abs(deg)) * .pi / 180
        let first = atan2(Double(screen.width), Double(screen.height)), last = .pi / 2 - first
        let h = Double(size.height), w = Double(size.width), D = hypot(Double(screen.width), Double(screen.height))
        let full: Double
        if r >= last { full = broad(r) / w }
        else if over { full = D / w }
        else if r <= first { full = tall(r) / h }
        else { full = D / h + (D / w - D / h) * (r - first) / (last - first) }
        let a = upright.a / across, b = side.a / across
        return CGFloat(max(min(1, full), a + (b - a) * r / (.pi / 2)))
    }
    /// near the top or the foot of the world the turning map, taller than the screen, is held inside it: put back by as much
    /// where there is room to spare
    func shift(_ deg: Double) -> CGFloat {
        guard heading == 0 else { return 0 }
        let r = min(90, abs(deg)) * .pi / 180, s = Double(scale(deg)), h = Double(size.height), y = middle(deg).y / Self.W * across
        let off = max(0, h / 2 - y) - max(0, h / 2 - (across - y))
        guard abs(off) > 0.1 else { return 0 }
        let spare = max(0, (h * s - tall(r)) / 2)
        return CGFloat(max(-spare, min(spare, off * s)))
    }
    private func middle(_ deg: Double) -> MKMapPoint {
        let p = min(1, abs(deg) / 90)
        return MKMapPoint(x: upright.c.x + (side.c.x - upright.c.x) * p, y: upright.c.y + (side.c.y - upright.c.y) * p)
    }

    // MARK: each size as the map takes it

    /// what is to be done in the very layout that gives the map this size
    private static var waiting: (size: CGSize, then: () -> Void)?
    static func sized(_ v: MKMapView) {
        guard let w = waiting, abs(v.bounds.width - w.size.width) < 1, abs(v.bounds.height - w.size.height) < 1 else { return }
        waiting = nil
        w.then()
    }
    /// the turning size, the map as it stands at this angle
    func square(at deg: Double) {
        margins(.zero)
        Self.waiting = (size, { [weak self] in
            guard let self, let v = self.view else { return }
            self.stand(v, Stand(c: self.middle(deg), a: self.across))
            self.pins = v.annotations.compactMap { v.view(for: $0) }.filter { !($0 is MapAnchorView) }.map { Pin(v: $0, own: $0.transform, set: $0.transform) }
            self.steady(deg)
        })
    }
    /// one frame of the turn
    func step(_ deg: Double) {
        guard let v = view else { return }
        if upright.c.x != side.c.x || upright.c.y != side.c.y { stand(v, Stand(c: middle(deg), a: across)) }
        steady(deg)
    }
    /// the size it rests at, sideways or upright
    /// The turn's last picture stands over it for its first frames: Apple draws the first itself as it takes the size, before
    /// it can be told what to show, and the world stood a fifth too close there for one frame
    func rest(sideways: Bool) {
        let last = sideways ? 90.0 : 0, pic = view?.snapshotView(afterScreenUpdates: false), k = scale(last), dy = shift(last)
        margins(sideways ? Self.room : up)
        Self.waiting = (sideways ? CGSize(width: screen.height, height: screen.width) : screen, { [weak self] in
            guard let self, let v = self.view else { return }
            if let pic {
                pic.isUserInteractionEnabled = false
                pic.accessibilityElementsHidden = true
                pic.center = CGPoint(x: v.bounds.midX, y: v.bounds.midY + dy)
                pic.transform = CGAffineTransform(scaleX: k, y: k)
                v.addSubview(pic)
                Sideways.shared.afterFrames(4) { pic.removeFromSuperview() }
            }
            for p in self.pins where p.v.transform == p.set { p.v.transform = p.own }
            self.pins = []
            MapLines.over(v)?.thin = 1
            self.stand(v, sideways ? self.side : self.upright)
            #if DEBUG
            DispatchQueue.main.async {
                let n = Self.stands(v), w = sideways ? self.side : self.upright
                NSLog("wya turn rests %.1f %.1f wanted %.1f, off %.1f %.1f", n.a, v.bounds.width, w.a, (n.c.x - w.c.x) / Self.W * n.a, (n.c.y - w.c.y) / Self.W * n.a)
            }
            #endif
            PinsMapState.shared.limits()
        })
    }

    /// (before the new size: given in its layout, they count only from the next, and the world came home 3 points low)
    private func margins(_ e: UIEdgeInsets) {
        guard let v = view else { return }
        v.layoutMargins = e
        v.layoutIfNeeded()
    }

    /// the map put so (its camera's middle is its room's, not its own)
    private func stand(_ v: MKMapView, _ s: Stand) {
        let e = v.layoutMargins, per = Self.W / s.a, W = Self.W, h = heading * .pi / 180
        let ox = Double(e.left - e.right) / 2 * per, oy = Double(e.top - e.bottom) / 2 * per
        let x = s.c.x + ox * cos(h) - oy * sin(h), y = s.c.y + ox * sin(h) + oy * cos(h)
        let c = MKMapPoint(x: x - (x / W).rounded(.down) * W, y: min(max(y, W * 0.002), W * 0.998)).coordinate
        let d = Double(v.bounds.height) / (2 * tan(.pi / 12)) * MKMetersPerMapPointAtLatitude(c.latitude) * per
        v.setCamera(MKMapCamera(lookingAtCenter: c, fromDistance: d, pitch: 0, heading: heading), animated: false)
    }

    // MARK: the pins and the lines keep their size

    private struct Pin { let v: UIView; var own: CGAffineTransform, set: CGAffineTransform }
    private var pins: [Pin] = []
    private func steady(_ deg: Double) {
        guard let v = view else { return }
        let k = 1 / scale(deg)
        MapLines.over(v)?.thin = k
        for i in pins.indices {
            let p = pins[i].v
            if p.transform != pins[i].set { pins[i].own = p.transform }
            // (about its tip, where it stands on the map)
            let o = (p as? MKAnnotationView)?.centerOffset ?? .zero
            pins[i].set = pins[i].own.concatenating(CGAffineTransform(translationX: o.x, y: o.y)).concatenating(CGAffineTransform(scaleX: k, y: k))
                .concatenating(CGAffineTransform(translationX: -o.x, y: -o.y))
            p.transform = pins[i].set
        }
    }
}
