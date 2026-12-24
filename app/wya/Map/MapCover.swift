import MapKit
import UIKit

/// A FLIGHT OVER APPLE'S MAP HAS NO HOLES (24 Dec): on a far flight Apple's map draws its empty grey grid wherever it has
/// not loaded the way, a half second of nothing but grid from Mexico to Japan. Pictures of the way lie over its map for as
/// long as the flight lasts, moved in the same instant as it (MapLines says where it stands): the whole world, always
/// ready; the place left, as it was; and, as they come, the way at its widest and the place it goes to, nearer and nearer.
/// Under the night, your countries' colour and the lines, which stay as they are. Once Apple's map has drawn the place
/// whole, they are gone from over it: it is the same picture.
@MainActor
final class MapCover: UIView {
    /// one picture: its own points to the map's plane, and how much of the map it is across
    fileprivate final class Picture {
        let layer: CALayer, plane: CGAffineTransform, width: Double, base: Bool
        var copies: [CALayer] = []
        /// its own night grey (`MapCover.grey`), where it needs one
        var grey: CALayer?
        init(_ l: CALayer, _ p: CGAffineTransform, width: Double, base: Bool = false) { layer = l; plane = p; self.width = width; self.base = base }
    }
    private var pictures: [Picture] = []
    private var trip = 0
    private var stands = CGAffineTransform.identity
    /// the night's grey on a photo of the earth: there it is in Apple's own tiles (under your colours), so the place left
    /// has it already and the pictures of the way do not (France stood as a grey patch on a green Europe)
    var grey: CGFloat = 0 { didSet { if grey != oldValue { greys() } } }
    private var worldGrey: CALayer?
    private static func greyed() -> CALayer {
        let g = CALayer()
        g.backgroundColor = UIColor(white: 0.5, alpha: 0.45).cgColor
        g.compositingFilter = "saturationBlendMode"
        return g
    }
    private func greys() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        worldGrey?.opacity = Float(grey)
        for p in pictures { p.grey?.opacity = Float(grey) }
        CATransaction.commit()
    }
    private var asked: [MKMapSnapshotter] = []
    /// how many times it changed, so the same map is drawn again with it
    private(set) var turn = 0
    var isUp: Bool { !pictures.isEmpty }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        isHidden = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: the world, once for each look

    fileprivate struct Shot { let image: CGImage, plane: CGAffineTransform, size: CGSize, width: Double }
    /// in sixteen pieces: asked for whole, Apple's picture stops at 200 degrees across, and its names, grown with it
    /// close up, were bigger than the countries. Kept small (38 MB in all), and let go when the phone is short of memory
    private static var worlds: [String: [Int: Shot]] = [:]
    private static var asking: Set<String> = []
    private static let side = 4
    private static func look(_ v: MKMapView) -> String { String(describing: type(of: v.preferredConfiguration)) }
    /// asked for as Apple's map comes up or changes its look, four pieces at a time; one that did not come is asked for
    /// again the next time (one after another they took half a minute, and Greenland was cut off straight, 24 Dec)
    static func ready(_ v: MKMapView) {
        let k = look(v), config = v.preferredConfiguration
        guard (worlds[k]?.count ?? 0) < side * side, !asking.contains(k) else { return }
        asking.insert(k)
        _ = letGo
        // (where people live first, the two ice rows last)
        let left = [1, 2, 0, 3].flatMap { y in (0 ..< side).map { y * side + $0 } }.filter { worlds[k]?[$0] == nil }
        Task { @MainActor in
            defer { asking.remove(k) }
            await withTaskGroup(of: Void.self) { g in
                for (i, n) in left.enumerated() {
                    if i >= 4 { await g.next() }
                    g.addTask { @MainActor in await piece(n, k, config) }
                }
            }
        }
    }
    private static func piece(_ n: Int, _ k: String, _ config: MKMapConfiguration) async {
        let w = MKMapSize.world.width / Double(side)
        let r = MKMapRect(x: Double(n % side) * w, y: Double(n / side) * w, width: w, height: w)
        var hold: MKMapSnapshotter?
        let shot = await withCheckedContinuation { c in hold = ask(r, CGSize(width: 1024, height: 1024), 2, config) { c.resume(returning: $0) } }
        _ = hold
        guard let shot else { return }
        let image = shot.image
        guard let small = await Task.detached(priority: .utility, operation: { shrunk(image, to: 768) }).value else { return }
        worlds[k, default: [:]][n] = Shot(image: small, plane: shot.plane, size: shot.size, width: shot.width)
    }
    private static let letGo: NSObjectProtocol = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { worlds = [:] }
    }
    nonisolated private static func shrunk(_ i: CGImage, to n: Int) -> CGImage? {
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: i.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
        return c.makeImage()
    }
    /// a picture of `r`, `size` points. It is asked for a strip longer at its foot, cut off again: Apple's mark stands
    /// there, and a second one slid about under the water
    private static func ask(_ r: MKMapRect, _ size: CGSize, _ scale: CGFloat, _ look: MKMapConfiguration, _ then: @escaping @MainActor (Shot?) -> Void) -> MKMapSnapshotter {
        let W = MKMapSize.world.width, strip = 40.0, more = r.height * strip / Double(size.height)
        let cut = r.maxY + more <= W * 1.0001
        let o = MKMapSnapshotter.Options()
        o.mapRect = cut ? MKMapRect(x: r.minX, y: r.minY, width: r.width, height: r.height + more) : r
        o.size = cut ? CGSize(width: size.width, height: size.height + strip) : size
        o.preferredConfiguration = look
        o.traitCollection = UITraitCollection { $0.displayScale = scale; $0.userInterfaceStyle = .light }
        let s = MKMapSnapshotter(options: o)
        s.start { shot, _ in
            MainActor.assumeIsolated {
                guard let shot, let full = shot.image.cgImage, shot.image.size.width > 0 else { then(nil); return }
                // (in its own pixels, however many it came with to a point)
                let px = CGFloat(full.width) / shot.image.size.width
                guard let image = cut ? full.cropping(to: CGRect(x: 0, y: 0, width: size.width * px, height: size.height * px)) : full else { then(nil); return }
                // (where it really stands, from two of its points: a picture is seldom exactly the piece asked for)
                let w = min(r.width, W) / 4, h = min(r.height, W) / 4
                var x = r.midX.truncatingRemainder(dividingBy: W)
                if x < 0 { x += W }
                let y = min(max(r.midY, W * 0.01), W * 0.99)
                let a = MKMapPoint(x: x, y: y), b = MKMapPoint(x: x < W / 2 ? x + w : x - w, y: y < W / 2 ? y + h : y - h)
                guard let t = MapPlane.through((a, b), (shot.point(for: a.coordinate), shot.point(for: b.coordinate))) else { then(nil); return }
                let plane = t.inverted()
                then(Shot(image: image, plane: plane, size: size, width: Double(size.width) * Double(hypot(plane.a, plane.b))))
            }
        }
        return s
    }

    // MARK: a flight

    /// a flight begins: `picture` is Apple's drawn map, `t` where it stands; `widest` the way at its widest, `end` the place
    func up(_ v: MKMapView, picture: UIView?, at t: CGAffineTransform?, widest: MKMapRect, end: MKMapRect) {
        down()
        guard let world = Self.worlds[Self.look(v)], !world.isEmpty, let t else { Self.ready(v); return }
        for w in world.values {
            let l = CALayer()
            l.contents = w.image
            add(Picture(l, at: w, base: true))
        }
        let g = Self.greyed()
        g.frame = bounds
        g.opacity = Float(grey)
        layer.addSublayer(g)
        worldGrey = g
        if let left = picture?.snapshotView(afterScreenUpdates: false) {
            left.frame = bounds
            addSubview(left)
            soften(left.layer, bounds.size)
            pictures.append(Picture(left.layer, t.inverted(), width: Double(bounds.width) / Double(hypot(t.a, t.b))))
        }
        isHidden = false
        turn += 1
        trip += 1
        draw(t)
        let mine = trip, scale = traitCollection.displayScale, size = v.bounds.size
        var rects = [(end, scale)]
        var f = 4.0
        while end.width * f < widest.width * 0.6, rects.count < 5 { rects.append((Self.round(end, f), 2)); f *= 4 }
        rects.append((widest, 2))
        for (r, s) in rects {
            asked.append(Self.ask(r, size, s, v.preferredConfiguration) { [weak self, weak v] shot in
                guard let self, self.trip == mine, let shot else { return }
                let l = CALayer()
                l.contents = shot.image
                self.soften(l, shot.size)
                let p = Picture(l, at: shot), g = Self.greyed()
                g.frame = CGRect(origin: .zero, size: shot.size)
                g.opacity = Float(self.grey)
                l.addSublayer(g)
                p.grey = g
                self.add(p)
                // (put where it belongs at once: shown first and placed a frame later, Mexico filled the screen over the Atlantic)
                self.draw(self.stands)
                self.turn += 1
                MapLines.wake(v)
            })
        }
    }
    /// a rect about the same middle, `f` times as wide, inside the world top to bottom
    static func round(_ r: MKMapRect, _ f: Double) -> MKMapRect {
        let W = MKMapSize.world.width, w = min(W, r.width * f), h = min(W, r.height * f)
        return MKMapRect(x: r.midX - w / 2, y: min(max(0, r.midY - h / 2), W - h), width: w, height: h)
    }
    /// Apple's map is whole under it, or a finger has it
    func down() {
        trip += 1
        asked.forEach { $0.cancel() }
        asked = []
        guard isUp else { return }
        pictures = []
        worldGrey = nil
        turn += 1
        isHidden = true
        // (the view first: its layer taken from under it, letting it go was a crash)
        subviews.forEach { $0.removeFromSuperview() }
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    private func add(_ p: Picture) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // (the finer over the wider)
        let above = pictures.first { !$0.base && $0.width < p.width }
        if let above { layer.insertSublayer(p.layer, below: above.layer) } else { layer.addSublayer(p.layer) }
        pictures.append(p)
        pictures.sort { $0.base != $1.base ? $0.base : $0.width > $1.width }
        CATransaction.commit()
    }
    /// its edges run out softly into the wider picture round it
    private func soften(_ l: CALayer, _ size: CGSize) {
        let m = CALayer()
        m.contents = Self.soft
        m.contentsCenter = CGRect(x: 0.5, y: 0.5, width: 0, height: 0)
        m.frame = CGRect(origin: .zero, size: size)
        l.mask = m
    }
    /// the soft edge's widest, in points: half the little picture it is stretched from
    private static let rim: CGFloat = 48
    private static let soft: CGImage? = {
        let n = 96
        var px = [UInt8](repeating: 0, count: n * n * 4)
        for y in 0 ..< n { for x in 0 ..< n {
            let d = Double(min(min(x, n - 1 - x), min(y, n - 1 - y))) / Double(n / 2 - 4), e = min(1, d)
            let a = UInt8(255 * e * e * (3 - 2 * e))
            for c in 0 ..< 4 { px[(y * n + x) * 4 + c] = a }
        } }
        return px.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }()

    /// drawn where the map stands (`t`: the map's plane to the screen)
    func draw(_ t: CGAffineTransform) {
        guard isUp, bounds.width > 0 else { return }
        stands = t
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let W = MKMapSize.world.width, seen = Double(bounds.width) / Double(hypot(t.a, t.b))
        let mid = Double(CGPoint(x: bounds.midX, y: bounds.midY).applying(t.inverted()).x)
        for p in pictures {
            let own = Double(CGPoint(x: p.layer.bounds.width / 2, y: 0).applying(p.plane).x)
            // (the copy of the world the screen is in; the whole world's picture has one on each side of it too)
            let k = ((mid - own) / W).rounded()
            place(p.layer, p.plane, k, t)
            if p.base {
                while p.copies.count < 2 {
                    let c = CALayer()
                    c.contents = p.layer.contents
                    c.anchorPoint = .zero
                    c.bounds = p.layer.bounds
                    layer.insertSublayer(c, at: 0)
                    p.copies.append(c)
                }
                place(p.copies[0], p.plane, k - 1, t)
                place(p.copies[1], p.plane, k + 1, t)
            } else {
                // (small on the screen, it gives way to the wider picture)
                let r = p.width / seen
                p.layer.opacity = Float(min(1, max(0, (r - 0.25) / 0.35)))
                // (as wide as the screen it has no soft edge at all, and gets one as its edges come in)
                p.layer.mask?.contentsScale = Self.rim / CGFloat(min(Double(Self.rim), max(0.5, 440 * (1 - r))))
            }
        }
    }
    private func place(_ l: CALayer, _ plane: CGAffineTransform, _ k: Double, _ t: CGAffineTransform) {
        if l.anchorPoint != .zero { l.anchorPoint = .zero }
        l.position = .zero
        l.setAffineTransform(plane.concatenating(CGAffineTransform(translationX: k * MKMapSize.world.width, y: 0)).concatenating(t))
    }
}

private extension MapCover.Picture {
    convenience init(_ l: CALayer, at s: MapCover.Shot, base: Bool = false) {
        l.anchorPoint = .zero
        l.bounds = CGRect(origin: .zero, size: s.size)
        self.init(l, s.plane, width: s.width, base: base)
    }
}
