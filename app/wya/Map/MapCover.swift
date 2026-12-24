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
        /// THE SAME PICTURE WITH NO NAMES IN IT, over it (24 Dec: Turkey to Agra, the far place late in coming, the flight came
        /// down through Delhi's and Jaipur's names as big as the screen): so small that its letters are only its ground's
        /// colour, it comes as the picture is drawn too large for them, and the place is soft until it is there
        let bare = CALayer()
        init(_ l: CALayer, _ p: CGAffineTransform, width: Double, base: Bool = false) { layer = l; plane = p; self.width = width; self.base = base }
    }
    private var pictures: [Picture] = []
    /// the finest picture in the middle of the screen is one with no names: how far (0 to 1)
    private var soft: Double = 0
    private var trip = 0
    private var stands = CGAffineTransform.identity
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
        MainActor.assumeIsolated { worlds = [:]; near = [] }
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

    // MARK: the zooms out round where the map rests

    /// THE WAY OUT IS THERE BEFORE IT IS ASKED FOR (24 Dec: Lyon to Grenoble, the town shrank like a card laid on a green
    /// blur, the world's picture a hundred times its size, black smears in it that were its own names): where Apple's map
    /// comes to rest close in, the same place 4, 16 and 64 times as wide is asked for and kept, about 7 MB each. Asked for
    /// they are also in Apple's own store, so minus pressed there never shrinks the map into an empty grid.
    private static var near: [(look: String, shot: Shot)] = []
    private static var rest = 0
    private static var restAsk: MKMapSnapshotter?
    private static func middle(_ s: Shot) -> CGPoint { CGPoint(x: s.size.width / 2, y: s.size.height / 2).applying(s.plane) }
    private static func same(_ s: Shot, _ r: MKMapRect) -> Bool {
        let W = MKMapSize.world.width, m = middle(s), dx = Double(m.x) - r.midX
        return abs(log2(s.width / r.width)) < 0.5 && abs(dx - (dx / W).rounded() * W) < r.width * 0.15 && abs(Double(m.y) - r.midY) < r.height * 0.15
    }
    static func rests(_ v: MKMapView) {
        rest += 1
        let mine = rest
        restAsk?.cancel()
        restAsk = nil
        // (a finger's next pan soon after asks for nothing)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak v] in
            guard mine == rest, let v, v.window != nil, v.bounds.width > 0, let t = MapPlane.camera(v, to: v) else { return }
            let b = v.bounds.applying(t.inverted()), all = MKMapRect(x: b.minX, y: b.minY, width: b.width, height: b.height)
            let k = look(v), want = [4.0, 16, 64].filter { all.width * $0 < MKMapSize.world.width / 3 }.map { round(all, $0) }
            near.removeAll { n in n.look != k || !want.contains { same(n.shot, $0) } }
            _ = letGo
            next(want.filter { w in !near.contains { same($0.shot, w) } }, v.bounds.size, k, v.preferredConfiguration, mine)
        }
    }
    /// one at a time, the nearest first
    private static func next(_ left: [MKMapRect], _ size: CGSize, _ k: String, _ config: MKMapConfiguration, _ mine: Int) {
        guard mine == rest, let r = left.first else { restAsk = nil; return }
        restAsk = ask(r, size, 2, config) { shot in
            guard mine == rest else { return }
            if let shot { near.append((k, shot)) }
            next(Array(left.dropFirst()), size, k, config, mine)
        }
    }

    // MARK: a flight

    /// a flight begins: `picture` is Apple's drawn map, `t` where it stands; `widest` the way at its widest, `end` the place
    func up(_ v: MKMapView, picture: UIView?, at t: CGAffineTransform?, widest: MKMapRect, end: MKMapRect) {
        down()
        guard let world = Self.worlds[Self.look(v)], !world.isEmpty, let t else { Self.ready(v); return }
        for w in world.values {
            let l = CALayer()
            l.contents = w.image
            let p = Picture(l, at: w, base: true)
            strip(p, w.image)
            add(p)
        }
        for n in Self.near where n.look == Self.look(v) {
            let l = CALayer()
            l.contents = n.shot.image
            soften(l, n.shot.size)
            let p = Picture(l, at: n.shot)
            strip(p, n.shot.image)
            add(p)
        }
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
        // (the first of them always: on a short way the widest's names stood over the place as big as the screen)
        while rects.count == 1 || end.width * f < widest.width * 0.6, rects.count < 5 { rects.append((Self.round(end, f), 2)); f *= 4 }
        rects.append((widest, 2))
        // (none as wide as the world's own pieces, near enough: such a one came when the flight had passed its height, and
        // the place waited for it, 24 Dec)
        rects = rects.enumerated().filter { $0.offset < 2 || $0.element.0.width < MKMapSize.world.width / 16 }.map(\.element)
        let look = Self.look(v)
        // (asked for as they are flown through, the widest first: Apple draws them one after the other)
        for (i, (r, s)) in rects.enumerated().reversed() {
            asked.append(Self.ask(r, size, s, v.preferredConfiguration) { [weak self, weak v] shot in
                guard let self, self.trip == mine, let shot else { return }
                // (the zooms out round the place it goes to are the ones wanted once it rests there)
                if i > 0, r.width != widest.width { Self.near.append((look, shot)); if Self.near.count > 6 { Self.near.removeFirst() } }
                let l = CALayer()
                l.contents = shot.image
                self.soften(l, shot.size)
                let p = Picture(l, at: shot)
                self.strip(p, shot.image)
                self.add(p)
                // (over a ground with no names it comes up in a quarter of a second, not all at once)
                if self.soft > 0.3 {
                    let a = CABasicAnimation(keyPath: "opacity")
                    a.fromValue = 0
                    a.duration = 0.25
                    l.add(a, forKey: "comes")
                }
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
    /// Apple's map is whole under it, or a finger has it (`landed`: it stands still there, and a ground with no names gives
    /// way to it in a quarter of a second)
    func down(landed: Bool = false) {
        trip += 1
        asked.forEach { $0.cancel() }
        asked = []
        guard isUp else { return }
        if landed, soft > 0.3, let last = snapshotView(afterScreenUpdates: false), let over = superview {
            last.frame = frame
            last.isUserInteractionEnabled = false
            over.insertSubview(last, aboveSubview: self)
            UIView.animate(withDuration: 0.25, animations: { last.alpha = 0 }) { _ in last.removeFromSuperview() }
        }
        soft = 0
        pictures = []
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
    /// its picture with no names, made aside
    private func strip(_ p: Picture, _ image: CGImage) {
        p.bare.anchorPoint = .zero
        p.bare.frame = p.layer.bounds
        p.bare.opacity = 0
        p.layer.addSublayer(p.bare)
        let bare = p.bare
        Task { @MainActor in
            guard let i = await Task.detached(priority: .userInitiated, operation: { Self.shrunk(image, to: 24) }).value else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bare.contents = i
            CATransaction.commit()
        }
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
        let centre = CGPoint(x: bounds.midX, y: bounds.midY).applying(t.inverted()), mid = Double(centre.x)
        soft = 0
        for p in pictures {
            // (its names three times their size, they begin to go; at five they are gone)
            let grown = Double(bounds.width) / seen * p.width / max(1, Double(p.layer.bounds.width))
            let bare = p.bare.superlayer == nil ? 0 : min(1, max(0, (grown - 3) / 2))
            p.bare.opacity = Float(bare)
            let own = Double(CGPoint(x: p.layer.bounds.width / 2, y: 0).applying(p.plane).x)
            // (the copy of the world the screen is in; the whole world's picture has one on each side of it too)
            let k = ((mid - own) / W).rounded()
            place(p.layer, p.plane, k, t)
            // (the last one over the middle is the finest there)
            // (the screen it left from has no such ground: twice its size it begins to go, at four times it is gone, and the
            // world's piece under it, finer than a view of half the world, is seen; Africa to Lagos ended on its blocks, 24 Dec)
            let going = p.base || p.bare.superlayer != nil ? 0 : min(1, max(0, (p.width / seen - 2) / 2))
            if p.layer.frame.contains(CGPoint(x: bounds.midX, y: bounds.midY)) { soft = p.base || p.bare.superlayer != nil ? bare : soft * going }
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
                p.layer.opacity = Float(min(1, max(0, (r - 0.25) / 0.35)) * (1 - going))
                // (with its edges off the screen it has no soft edge at all, and gets one as an edge comes in, on whichever
                // side: only its width was asked, and one passed at the side ended in a hard line from top to foot, 24 Dec)
                let f = p.layer.frame, into = max(f.minX - bounds.minX, bounds.maxX - f.maxX, f.minY - bounds.minY, bounds.maxY - f.maxY)
                p.layer.mask?.contentsScale = Self.rim / min(Self.rim, max(0.5, 2 * into * p.layer.bounds.width / max(1, f.width)))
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
