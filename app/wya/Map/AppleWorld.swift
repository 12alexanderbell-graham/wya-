import SwiftUI
import MapKit
import simd

// THE MAP: APPLE. Apple's map lies under the map instead of ours; your countries' colour is laid into it with no
// outline of ours (the old app's green outline): the colour at 75% (60% on the photos) under Apple's names, so its
// names and its coasts show and every edge is Apple's. A tap on a country is a tap on ours. Pins keeps its own Apple
// map (Map/PinsMap.swift); the zoom column, Reset and full screen move whichever Apple map is up, through
// PinsMapState.

/// your countries in one colour: every piece of every one of them, as rings in Apple's map points
final class FillOverlay: NSObject, MKOverlay {
    let colour: UIColor
    /// each place's rings (its pieces, their holes, the enclaves in it), filled by the even-odd rule
    let places: [[[MKMapPoint]]]
    let boundingMapRect: MKMapRect
    /// even-odd (a country's enclaves are holes), or every ring filled (a set's shapes: a sea's parts can overlap, and
    /// even-odd would leave the overlap empty)
    let evenOdd: Bool
    /// the lakes inside its places, left out of the colour so Apple's water shows through
    let lakes: [[MKMapPoint]]
    /// the place chosen (its card up): a step darker, in its colour, in grey, or (no colour) as it is
    let dark: Bool
    /// Upload's finds: as the place chosen, a shade deeper
    let find: Bool
    var coordinate: CLLocationCoordinate2D { MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate }
    init(colour: UIColor, places: [[[MKMapPoint]]], evenOdd: Bool = true, lakes: [[MKMapPoint]] = [], dark: Bool = false, find: Bool = false) {
        self.find = find
        self.colour = colour
        self.dark = dark
        self.places = places
        self.evenOdd = evenOdd
        self.lakes = lakes
        var r = MKMapRect.null
        for p in places { for ring in p { for q in ring { r = r.union(MKMapRect(origin: q, size: MKMapSize(width: 0, height: 0))) } } }
        boundingMapRect = r.isNull ? MKMapRect(x: 0, y: 0, width: 1, height: 1) : r
    }
}

final class FillRenderer: MKOverlayRenderer {
    private let fill: FillOverlay
    /// each place's path in this renderer's points, and its box in map points (made once)
    private let paths: [(path: CGPath, box: MKMapRect)]
    /// the lakes left out, each with its box
    private let lakes: [(path: CGPath, box: MKMapRect)]
    /// satellite or hybrid: screened onto the photos (multiplied there, a colour all but vanished)
    let photo: Bool
    init(_ o: FillOverlay, photo: Bool) {
        fill = o
        self.photo = photo
        let origin = o.boundingMapRect.origin
        paths = o.places.map { rings in
            let p = CGMutablePath()
            var box = MKMapRect.null
            for ring in rings where ring.count > 2 {
                p.addLines(between: ring.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) })
                p.closeSubpath()
                for q in ring { box = box.union(MKMapRect(origin: q, size: MKMapSize(width: 0, height: 0))) }
            }
            return (p, box)
        }
        lakes = o.lakes.filter { $0.count > 2 }.map { ring in
            let p = CGMutablePath()
            p.addLines(between: ring.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) })
            p.closeSubpath()
            return (p, ring.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) })
        }
        super.init(overlay: o)
    }
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in ctx: CGContext) {
        ctx.setBlendMode(.normal)
        // (never over a lake: Lake Victoria's Kenyan and Tanzanian water went under the colour and only Uganda's showed;
        // the lakes in this tile are cut out of what is filled)
        let here = lakes.filter { $0.box.intersects(mapRect) }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if !here.isEmpty {
            ctx.addRect(rect(for: mapRect).insetBy(dx: -1, dy: -1))
            for l in here { ctx.addPath(l.path) }
            ctx.clip(using: .evenOdd)
        }
        ctx.setFillColor(fill.colour.withAlphaComponent(photo ? 0.6 : 0.75).cgColor)
        for (path, box) in paths where box.intersects(mapRect) {
            ctx.addPath(path)
            ctx.fillPath(using: fill.evenOdd ? .evenOdd : .winding)
        }
    }
}

/// THE JOURNEY'S START AND END CAPSULES ON APPLE'S MAP: the start's from the first moment, the end's once the line
/// has arrived; kept in the room between the head and the water, left of the zoom column, and away while their stop
/// is off the screen
@MainActor
final class JourneyCaps {
    private let start = HistoryCapsule(), end = HistoryCapsule()
    private weak var host: MKMapView?
    /// `line`: the journey's points in order (Apple's map points); `words`: the start's and the end's
    func update(_ v: MKMapView, line: [MKMapPoint], words: (String, String), progress: Double, L: Layout, sheetTop: CGFloat) {
        if host !== v { host = v; v.addSubview(start); v.addSubview(end) }
        guard line.count > 1 else { hide(); return }
        let pt = { (m: MKMapPoint) in v.convert(m.coordinate, toPointTo: v) }
        let rr = L.room(sheetTop: sheetTop)
        let room = CGRect(x: 0, y: rr.lowerBound, width: v.bounds.width - L.side - 44, height: rr.upperBound - rr.lowerBound)
        let seen = room.insetBy(dx: -24, dy: -24)
        let p0 = pt(line[0]), p1 = pt(line[1]), pn = pt(line[line.count - 1]), pm = pt(line[line.count - 2])
        _ = seen
        start.set(words.0, near: p0, awayFrom: p1, in: room, visible: false)
        end.set(words.1, near: pn, awayFrom: pm, in: room, visible: false)
    }
    func hide() { start.hide(); end.hide() }
}

/// the lines between a country's regions (its region map on Apple's map): Apple draws a country's own edge, not these
final class BorderOverlay: NSObject, MKOverlay {
    /// each line's two ends, in Apple's map points
    let lines: [(MKMapPoint, MKMapPoint)]
    let boundingMapRect: MKMapRect
    var coordinate: CLLocationCoordinate2D { MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate }
    init(lines: [(MKMapPoint, MKMapPoint)]) {
        self.lines = lines
        var r = MKMapRect.null
        for (a, b) in lines { r = r.union(MKMapRect(origin: a, size: MKMapSize(width: 0, height: 0))).union(MKMapRect(origin: b, size: MKMapSize(width: 0, height: 0))) }
        boundingMapRect = r.isNull ? MKMapRect(x: 0, y: 0, width: 1, height: 1) : r
    }
}

final class BorderRenderer: MKOverlayRenderer {
    private let path: CGPath
    /// over a photo of the earth the lines are white: at 50% black Brittany's were not to be found at night (24 Dec)
    private let photo: Bool
    init(_ o: BorderOverlay, photo: Bool) {
        self.photo = photo
        let origin = o.boundingMapRect.origin
        let p = CGMutablePath()
        for (a, b) in o.lines {
            p.move(to: CGPoint(x: a.x - origin.x, y: a.y - origin.y))
            p.addLine(to: CGPoint(x: b.x - origin.x, y: b.y - origin.y))
        }
        path = p
        super.init(overlay: o)
    }
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in ctx: CGContext) {
        // one point wide on the screen at every zoom, 50% black as our region lines
        // (over a photo solid: at half they were lost among Apple's roads)
        ctx.setLineWidth(1 / zoomScale)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(UIColor(photo ? Palette.white : Palette.ink).withAlphaComponent(photo ? 1 : 0.5).cgColor)
        ctx.addPath(path)
        ctx.strokePath()
    }
}

struct AppleWorldView: UIViewRepresentable {
    let map: MapController
    let water: Water

    func makeCoordinator() -> Coordinator { Coordinator(map: map) }

    /// OUR VIEW ON APPLE'S MAP, AT OUR SCALE: the same middle and the same width across the middle
    static func rect(_ r: MKCoordinateRegion) -> MKMapRect {
        let a = MKMapPoint(CLLocationCoordinate2D(latitude: min(85, r.center.latitude + r.span.latitudeDelta / 2),
                                                  longitude: r.center.longitude - r.span.longitudeDelta / 2))
        let b = MKMapPoint(CLLocationCoordinate2D(latitude: max(-85, r.center.latitude - r.span.latitudeDelta / 2),
                                                  longitude: r.center.longitude + r.span.longitudeDelta / 2))
        return MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
    /// (the part of it inside `margins`: Apple fits a rect into the room its layout margins leave, the head's and the
    /// water's, so the same part of our screen is given, and the scale holds)
    static func rect(from m: MapController, margins e: UIEdgeInsets = .zero) -> MKMapRect {
        // (ours standing at its home: Apple's own home, below)
        if m.atRest { return world(m) }
        let W = Double(m.view.width), H = Double(m.view.height)
        guard W > 0, H > 0 else { return Self.rect(PinsMapState.region(from: m)) }
        func point(_ x: Double, _ y: Double) -> MKMapPoint {
            let ll = EqualEarth.unproject(m.mapPoint(CGPoint(x: x, y: y)))
            return MKMapPoint(CLLocationCoordinate2D(latitude: max(-85, min(85, ll.lat)), longitude: ll.lon))
        }
        let mid = point(W / 2, H / 2), l = point(W / 2 - 50, H / 2), r = point(W / 2 + 50, H / 2)
        let across = abs(r.x - l.x) * W / 100
        guard across > 0, across < MKMapSize.world.width else { return Self.rect(PinsMapState.region(from: m)) }
        let tall = across * H / W, per = across / W
        return MKMapRect(x: mid.x - across / 2 + Double(e.left) * per, y: mid.y - tall / 2 + Double(e.top) * per,
                         width: across - Double(e.left + e.right) * per, height: tall - Double(e.top + e.bottom) * per)
    }

    /// THE WORLD ON APPLE'S MAP: the lands people live in (72 N to 56 S) from the head to the water, about our home's own
    /// line of longitude. The whole world given, Apple put the equator in the middle: Scandinavia ran off the top, and
    /// Antarctica lay under the tabs, whose white marks were lost on its ice over the photo (24 Dec). Its height alone
    /// decides (the width is what the screen makes of it)
    static func world(_ m: MapController?) -> MKMapRect {
        let x = Coordinator.apple(SIMD2(Float(m?.homeX ?? 500), 244)).x
        let top = MKMapPoint(CLLocationCoordinate2D(latitude: 72, longitude: 0)).y, foot = MKMapPoint(CLLocationCoordinate2D(latitude: -56, longitude: 0)).y
        // (a little over that height, so it is as far out as Apple's map goes, and minus is dimmed at home as on ours)
        let h = (foot - top) * 1.15, w = h / 4
        return MKMapRect(x: x - w / 2, y: (top + foot - h) / 2, width: w, height: h)
    }

    /// the same for a camera of ours that is asked for, not where it stands: its middle and zoom on a screen of `size`
    static func rect(centre: SIMD2<Double>, k: Double, size: CGSize, margins e: UIEdgeInsets) -> MKMapRect {
        let W = Double(size.width), H = Double(size.height)
        func point(_ dx: Double) -> MKMapPoint { Coordinator.apple(SIMD2(Float(centre.x + dx / k), Float(centre.y))) }
        let mid = point(0), across = min(abs(point(50).x - point(-50).x) * W / 100, MKMapSize.world.width * 0.98)
        let tall = across * H / W, per = across / W
        return MKMapRect(x: mid.x - across / 2 + Double(e.left) * per, y: mid.y - tall / 2 + Double(e.top) * per,
                         width: across - Double(e.left + e.right) * per, height: tall - Double(e.top + e.bottom) * per)
    }

    func makeUIView(context: Context) -> MKMapView {
        let v = MKMapView()
        let from = AppleHandover.take()
        // where our map was looking, through our own camera (before Apple's projection is hooked in below)
        map.apple = nil
        let margins = Self.margins(water)
        v.layoutMargins = margins
        let start = Self.rect(from: map, margins: margins)
        if let from { AppleHandover.place(v, from) } else { v.setVisibleMapRect(start, animated: false) }
        // (its night look set before its first picture: changed after, it drew again from blank grey)
        Self.night(v)
        // (again once it has its size: set while it had none, Apple kept the spans and fitted them to the screen it
        // got, a step further out)
        if map.ready {
            DispatchQueue.main.async { [weak v] in
                guard let v, v.bounds.width > 0 else { return }
                if let from { AppleHandover.place(v, from) } else { v.setVisibleMapRect(start, animated: false) }
            }
        }
        context.coordinator.placed = map.ready
        // (let go: its last picture is taken now. Taken only as the view was torn down, it came after whatever was animating
        // then, and Vladivostok stood whole over Europe for a tenth of a second, half a second after the map had left it: a
        // history file opened from Upload close in, 24 Dec)
        map.appleGoes = { [weak v, weak c = context.coordinator] in
            guard let v, let c, v.window != nil, !AppleHandover.toNext else { return }
            c.leave(v)
            v.alpha = 0
        }
        map.appleOwner = ObjectIdentifier(context.coordinator)
        // the journey (history on) drawn along on Apple's map, frame by frame with ours; the Places names and marks too
        map.onFrame = { [weak v, weak c = context.coordinator] in if let v, let c { c.journey(v); c.names(v) } }
        // our map's points on Apple's screen and back, through Apple's projection
        map.apple = (toScreen: { [weak v] m in
            guard let v else { return .zero }
            let ll = EqualEarth.unproject(m)
            return v.convert(CLLocationCoordinate2D(latitude: max(-85, min(85, ll.lat)), longitude: ll.lon), toPointTo: v)
        }, toMap: { [weak v] s in
            guard let v else { return .zero }
            let c = v.convert(s, toCoordinateFrom: v)
            let q = EqualEarth.project(lon: c.longitude, lat: c.latitude)
            return SIMD2(Double(q.x), Double(q.y))
        })
        // the Places names and marks, over Apple's map (they take no touch)
        let names = TownNamesView(frame: v.bounds)
        names.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        names.marksHere = true
        v.addSubview(names)
        context.coordinator.namesView = names
        v.delegate = context.coordinator
        v.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
        v.showsCompass = false
        v.showsScale = false
        v.showsUserLocation = false
        v.isPitchEnabled = false
        v.isRotateEnabled = true
        // (the margins set below are the whole inset, never the home bar's safe area added under them)
        v.insetsLayoutMarginsFromSafeArea = false
        // the finger's first contact: the app's map touch (search, settings, the book put away), as on ours
        let down = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.down(_:)))
        down.minimumPressDuration = 0
        down.cancelsTouchesInView = false
        down.delaysTouchesBegan = false
        down.delaysTouchesEnded = false
        down.delegate = context.coordinator
        v.addGestureRecognizer(down)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        v.addGestureRecognizer(tap)
        // a double tap is Apple's zoom, never a tap on a country first
        DispatchQueue.main.async {
            for d in PinsMapView.taps(in: v) where d !== tap && d.numberOfTapsRequired == 2 { tap.require(toFail: d) }
        }
        PinsMapState.shared.view = v
        PinsMapState.shared.water = water
        PinsMapState.shared.map = map
        // unseen until its first picture is whole (never empty squares while its tiles come in); past three seconds a
        // picture with tiles still missing will do, but never none: forced up at three seconds on a slow load it was a
        // blank cream sheet with only the diamonds on it for the rest of the flight to Paris (11 Dec), where ours,
        // still drawn under it with its names, says more
        v.alpha = 0
        let co = context.coordinator
        func wait(_ n: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (n == 0 ? 3 : 0.25)) { [weak v, weak map] in
                guard let v, let map, v.alpha < 1, !co.arriving else { return }
                if co.drewOnce { co.arrive(v); map.appleDrawn = true } else { wait(n + 1) }
            }
        }
        wait(0)
        DispatchQueue.main.async { PinsMapState.shared.limits() }
        return v
    }

    /// NIGHT ON APPLE'S MAP TOO (10 Dec): ours darkens where the sun is down, so Apple's, taking over close up, is its
    /// own dark look where the middle of the screen is past dusk (the sun 4° under the horizon), never a daylit map
    /// over a night one
    /// (true when the map changed between day and night)
    /// the night's sheet over Apple's drawn map (just above it in its content view, under the pins' container); nil
    /// where that view isn't found, then the darkening is a tiled overlay instead
    /// Style's Apple look (standard, satellite, hybrid), or Places' own when its row picks one of Apple's
    static func look(places: Bool) -> String {
        let s = MapSettingsStore.shared.value
        // (Places set to Native still comes here close up, where ours has nothing to show: then Apple's plain look)
        return !places || s.placesMap == "same" ? s.style
            : s.placesMap.hasPrefix("apple-") ? String(s.placesMap.dropFirst(6)) : "standard"
    }
    /// WHAT THE NIGHT'S OWN SHEET LEAVES OF THE LIGHT: 58% in all, as ours keeps, the step deeper under it counted in (a photo
    /// has none). 58% on top of that step left the black words on the sheet over the night sea at 3.3 to 1 (24 Dec). The
    /// step itself stays: your countries' colour goes by the light of the map under it, and on Apple's near white desert
    /// it washed out without it
    static func nightLight(photo: Bool) -> CGFloat { photo ? 0.58 : 0.58 / PinsDeepen.white }
    static func nightShade(_ v: MKMapView) -> UIView? {
        let tag = 0x6e69676874
        for c in v.subviews {
            if let s = c.viewWithTag(tag) { return s }
            guard let i = c.subviews.firstIndex(where: { String(describing: type(of: $0)).hasSuffix("BasicMapView") }) else { continue }
            let m = c.subviews[i]
            let s = UIView()
            s.tag = tag
            s.backgroundColor = UIColor(white: 0, alpha: 1 - nightLight(photo: false))
            s.isUserInteractionEnabled = false
            s.isHidden = true
            s.translatesAutoresizingMaskIntoConstraints = false
            c.insertSubview(s, aboveSubview: m)
            // (held to the drawn map's edges: made before the map had a size, a frame copied then stayed empty. And far past
            // them: as full screen's turn made the map larger the sheet was eased to the new size, and for four frames
            // daylight stood beside it, 24 Dec)
            let past = 1000.0
            NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: m.leadingAnchor, constant: -past), s.trailingAnchor.constraint(equalTo: m.trailingAnchor, constant: past),
                                         s.topAnchor.constraint(equalTo: m.topAnchor, constant: -past), s.bottomAnchor.constraint(equalTo: m.bottomAnchor, constant: past)])
            return s
        }
        return nil
    }
    /// the two sheets right over the drawn map, under your countries' colour: `grey` takes the night's colour out (45% of
    /// it, by saturation alone: how light a thing is stays, so the names on it read as they did), `deep` is Apple's map a
    /// step deeper (PinsDeepen.white of its light)
    private static func ground(under shade: UIView) -> (grey: UIView, deep: UIView)? {
        guard let c = shade.superview else { return nil }
        let grey = c.viewWithTag(0x67726579) ?? sheet(c, under: shade, tag: 0x67726579) {
            $0.backgroundColor = UIColor(white: 0.5, alpha: 0.45)
            $0.layer.compositingFilter = "saturationBlendMode"
        }
        let deep = c.viewWithTag(0x64656570) ?? sheet(c, under: shade, tag: 0x64656570) {
            $0.backgroundColor = UIColor(white: 0, alpha: 1 - PinsDeepen.white)
        }
        return (grey, deep)
    }
    private static func sheet(_ c: UIView, under shade: UIView, tag: Int, _ look: (UIView) -> Void) -> UIView {
        let s = UIView()
        s.tag = tag
        look(s)
        s.isUserInteractionEnabled = false
        s.isHidden = true
        s.translatesAutoresizingMaskIntoConstraints = false
        c.insertSubview(s, belowSubview: shade)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: shade.leadingAnchor), s.trailingAnchor.constraint(equalTo: shade.trailingAnchor),
                                     s.topAnchor.constraint(equalTo: shade.topAnchor), s.bottomAnchor.constraint(equalTo: shade.bottomAnchor)])
        return s
    }
    /// a map taken into the night, by its sheets or its tiles
    static func isNight(_ v: MKMapView) -> Bool {
        v.overlays.contains { $0 === PinsDeepen.night } || MapLines.over(v)?.dark == true
    }
    /// how much of the night is on a map now, 0 to 1, on its way to what the sun gives
    @MainActor private final class NightTurn: NSObject {
        static let shared = NightTurn()
        private weak var map: MKMapView?
        private var now: CGFloat = 0, from: CGFloat = 0, to: CGFloat = 0, start = 0.0
        private var link: CADisplayLink?

        func deep(_ v: MKMapView) -> CGFloat {
            let state = PinsMapState.shared, sun: CGFloat = AppleWorldView.sunDown(v.centerCoordinate) ? 1 : 0
            // (a map just come, one hidden, one under its still and one in flight have theirs at once)
            guard map === v, v.window != nil, !state.cutting, state.flightNight == nil else {
                stop()
                map = v
                now = state.flightNight ?? sun
                to = now
                return now
            }
            if sun != to {
                from = now
                to = sun
                start = CACurrentMediaTime()
                if link == nil {
                    let l = CADisplayLink(target: self, selector: #selector(step))
                    l.add(to: .main, forMode: .common)
                    link = l
                }
            } else if link == nil { now = to }
            return now
        }
        func has(_ v: MKMapView) -> CGFloat? { map === v ? now : nil }
        private func stop() { link?.invalidate(); link = nil }
        @objc private func step() {
            guard let v = map, v.window != nil else { stop(); now = to; return }
            let t = min(1, (CACurrentMediaTime() - start) / 0.35)
            now = from + (to - from) * CGFloat(t * t * (3 - 2 * t))
            if t >= 1 { stop(); now = to }
            if AppleWorldView.night(v), v.delegate is PinsMapView.Coordinator { PinsMapView.recolourPlain(v) }
        }
    }
    /// what a map has of it at this moment
    static func nightNow(_ v: MKMapView) -> CGFloat { NightTurn.shared.has(v) ?? (sunDown(v.centerCoordinate) ? 1 : 0) }
    /// the sun is down there
    static func sunDown(_ c: CLLocationCoordinate2D) -> Bool {
        var dark = false
        if UserDefaults.standard.object(forKey: "wya.sunLight") as? Bool ?? true {
            let s = SunPosition.subsolar(at: Date().addingTimeInterval(UserDefaults.standard.double(forKey: "wya.sunShift")))
            let r = Double.pi / 180
            // (the sun's point comes in radians)
            let h = sin(c.latitude * r) * sin(s.lat) + cos(c.latitude * r) * cos(s.lat) * cos(c.longitude * r - s.lon)
            dark = h < sin(-4 * r)
        }
        return dark
    }
    @discardableResult static func night(_ v: MKMapView) -> Bool {
        // (on a flight the night comes or goes evenly along the way: at the place where the sun set it was one flash)
        // (and off a flight it comes or goes in a third of a second: a finger that stopped a flight half way, or dragged the
        // map over the line between day and night, had it all at once, 24 Dec)
        let deep = NightTurn.shared.deep(v), dark = deep > 0.5
        // NIGHT AS OURS IS (11 Dec): its own light look taken toward grey and darkened as ours is at night (a 45% grey,
        // 58% of the light), never Apple's navy dark look, where every black word over the map (the glass controls,
        // a card's name) stood dark on dark. The words on the glass stay black; what lies straight on the map is white, as
        // on ours at night (23 Dec: black there was 2.2 to 1 over its sea; `appleNight`, `PinsMapView.darkGround`).
        // A photo of the earth (satellite, hybrid) is a dark picture: its view is dark, so the words over it are white
        let photo = v.preferredConfiguration is MKImageryMapConfiguration || v.preferredConfiguration is MKHybridMapConfiguration
        let style: UIUserInterfaceStyle = photo ? .dark : .light
        let changed = v.overrideUserInterfaceStyle != style || isNight(v) != dark
        if v.overrideUserInterfaceStyle != style { v.overrideUserInterfaceStyle = style }
        AppleHandover.words(photo)
        if let m = PinsMapState.shared.map, m.appleNight != dark { m.appleNight = dark }
        // (the grey under your own colours, as ours keeps them)
        // THE GREY AND THE STEP DEEPER ARE SHEETS TOO (23 and 24 Dec): in Apple's tiles they came after them, and a pan or a
        // flight to another place went over blocks of bright blue sea and green land. Your countries' colour is over
        // them in a layer of its own (MapFills)
        let shade = nightShade(v), sheets = shade.flatMap { ground(under: $0) }
        sheets?.grey.isHidden = deep <= 0
        sheets?.grey.alpha = deep
        sheets?.deep.isHidden = photo
        let deepOn = v.overlays.contains { $0 === PinsDeepen.world }, deepTiled = sheets == nil && !photo
        if deepTiled, !deepOn { v.insertOverlay(PinsDeepen.world, at: 0, level: .aboveRoads) }
        if !deepTiled, deepOn { v.removeOverlay(PinsDeepen.world) }
        let on = v.overlays.contains { $0 === PinsDeepen.night }, tiled = dark && sheets == nil
        if tiled, !on { v.insertOverlay(PinsDeepen.night, at: 0, level: .aboveRoads) }
        if !tiled, on { v.removeOverlay(PinsDeepen.night) }
        // (the darkening over its own names too, as ours takes everything into the night: under them, their white
        // haloes stood out bright on the grey. Not a tiled overlay: Apple draws those a few frames behind a zoom, and a
        // zoom out showed a bright strip at the edge for a sixth of a second, 11 Dec. A plain black sheet over its
        // drawn map, under the pins, moves with it in the same frame)
        if let shade {
            let ink = UIColor(white: 0, alpha: 1 - nightLight(photo: photo))
            if shade.backgroundColor != ink { shade.backgroundColor = ink }
            shade.isHidden = deep <= 0
            shade.alpha = deep
            MapLines.on(v, shade: shade, dark: dark)
            if v.overlays.contains(where: { $0 === PinsDeepen.nightDim }) { v.removeOverlay(PinsDeepen.nightDim) }
        }
        else {
            let on = v.overlays.contains { $0 === PinsDeepen.nightDim }
            if dark, !on { v.insertOverlay(PinsDeepen.nightDim, at: 0, level: .aboveLabels) }
            if !dark, on { v.removeOverlay(PinsDeepen.nightDim) }
        }
        return changed
    }

    func updateUIView(_ v: MKMapView, context: Context) {
        Self.night(v)
        let c = context.coordinator
        // (made before our map's camera was there, at a launch: it takes our map's view once it is)
        if !c.placed, map.ready {
            c.placed = true
            let a = map.apple
            map.apple = nil
            v.setVisibleMapRect(Self.rect(from: map, margins: v.layoutMargins), animated: false)
            map.apple = a
        }
        // Style's Apple looks (Standard, Satellite, Hybrid), or Places' own look when its row picks one of Apple's
        let look = Self.look(places: map.placesMode)
        // (a Places set picked: Apple's own points of interest left out, 3 Dec: its green Yellowstone and its peaks'
        // brown marks stood under ours, each place marked twice; on the cities too, where its parks' and airports' icons
        // stood among our towns' marks)
        let bare = map.placesMode
        if c.look != look || c.bare != bare {
            if c.look != look { AppleHandover.look(v) }
            c.look = look
            c.bare = bare
            let poi: MKPointOfInterestFilter? = bare ? .excludingAll : nil
            switch look {
            case "satellite": v.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
            case "hybrid":
                let h = MKHybridMapConfiguration(elevationStyle: .flat)
                h.pointOfInterestFilter = poi
                v.preferredConfiguration = h
            default:
                let st = MKStandardMapConfiguration(elevationStyle: .flat)
                st.pointOfInterestFilter = poi
                v.preferredConfiguration = st
            }
            c.fillsKey = ""
            // (a photo of the earth is dark: its words white, as the look changes)
            Self.night(v)
            c.relook(v)
        }
        // (APPLE'S MAP A STEP DEEPER here too, as in Pins; a photo of the earth keeps its own colours: `night` lays it)
        // (Places: no stamps on its map, borders only, as on ours; the country opened framed on Apple's map)
        if map.placesMode {
            c.leaveRegions(v)
            c.setShapes(v)
            c.placeOpened(map.placeOpen)
        } else if let sc = map.regionScene {
            // (the towns level: the level's borders only, no fills, as on ours; the towns and their names over them)
            let towns = map.regionTowns
            c.regions(v, sc, stamped: map.showsStamped && !towns ? map.regionStamped : [],
                      wished: map.showsWished && !towns ? map.regionWished.subtracting(map.regionStamped) : [])
        } else if map.regionComing == nil {
            // (from one country's region map to another's nothing changes until the next one is read: the whole world's
            // colours came up between the two for half a second, 24 Dec)
            c.leaveRegions(v)
            c.fills(v, stamped: map.showsStamped ? map.stamped : [], wished: map.showsWished ? map.wished.subtracting(map.stamped) : [])
        }
        // Apple's credit (Legal) just above the water, as in Pins
        Self.setRoom(v, Self.margins(water))
    }

    /// Apple's credit (Legal) just above the water, as in Pins: the room left between the head and the water
    static func margins(_ water: Water) -> UIEdgeInsets {
        // FULL SCREEN: no head and no water, only the corners and the island (24 Dec: the upright screen's room was kept there,
        // so Maps' name stood in the middle of the map and Reset framed the world too far south)
        if Sideways.shared.room { return AppleTurn.room }
        return upright(water.layout)
    }
    static func upright(_ L: Layout) -> UIEdgeInsets {
        // the credit at Apple's own place: just above the water's lowest resting stop (25%), fixed there; a higher
        // water covers it, as Maps' card does
        return UIEdgeInsets(top: L.headBottom, left: L.sheetInset + 8, bottom: max(0, L.H - L.top(.quarter)), right: L.sheetInset)
    }

    /// THE SOFT EDGE UNDER THE CLOCK, the system's own over Apple's map: gone with the head for full screen, back with it. It is as
    /// tall as the clock's room and 40 more, and for the turning map, larger than the screen, that room was worked out so
    /// large that a third of the screen went blurred as it landed, for a third of a second, and then snapped sharp (25 Dec)
    static func softEdge(_ v: UIView?, shown: Bool) {
        func find(_ u: UIView) -> UIView? {
            if String(describing: type(of: u)).contains("EdgeEffect") { return u }
            for s in u.subviews { if let f = find(s) { return f } }
            return nil
        }
        // (the layer it stands on, kept: the effect itself is made anew as its room changes, its own alpha with it)
        if !shown { edgeLayer = v.flatMap(find)?.superview }
        #if DEBUG
        NSLog("wya soft edge %d: %@", shown ? 1 : 0, edgeLayer.map { "\(type(of: $0)) \($0.subviews.count)" } ?? "none")
        #endif
        guard let l = edgeLayer else { return }
        if shown { edgeLayer = nil }
        UIView.animate(withDuration: 0.2) { l.alpha = shown ? 1 : 0 }
    }
    private static weak var edgeLayer: UIView?

    /// the room changed with the picture held where it is (Apple's map calls the middle of its room its middle)
    static func setRoom(_ v: MKMapView, _ e: UIEdgeInsets) {
        // (while it turns for full screen the turn gives them)
        guard v.layoutMargins != e, Sideways.shared.apple == nil else { return }
        let mid = CGPoint(x: v.bounds.midX, y: v.bounds.midY), was = v.convert(mid, toCoordinateFrom: v)
        v.layoutMargins = e
        guard v.bounds.width > 0, CLLocationCoordinate2DIsValid(was) else { return }
        v.layoutIfNeeded()
        let now = v.convert(was, toPointTo: v)
        #if DEBUG
        NSLog("wya room moved %.1f %.1f", now.x - mid.x, now.y - mid.y)
        #endif
        guard hypot(now.x - mid.x, now.y - mid.y) > 0.5 else { return }
        let room = CGPoint(x: (e.left + v.bounds.width - e.right) / 2, y: (e.top + v.bounds.height - e.bottom) / 2)
        v.setCenter(v.convert(CGPoint(x: room.x + now.x - mid.x, y: room.y + now.y - mid.y), toCoordinateFrom: v), animated: false)
    }

    static func dismantleUIView(_ v: MKMapView, coordinator: Coordinator) {
        coordinator.leave(v)
        // (only this view's own: a view taken down after its replacement was made leaves the new one's alone)
        if coordinator.map.appleOwner == ObjectIdentifier(coordinator) {
            coordinator.map.onFrame = nil
            coordinator.map.apple = nil
            coordinator.map.appleOwner = nil
            coordinator.map.backInside()
        }
        // (Pins' own map may already have taken its place)
        if PinsMapState.shared.view === v { PinsMapState.shared.view = nil }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        let map: MapController
        var look = ""
        var bare = false
        var fillsKey = ""
        private var overlays: [FillOverlay] = []
        /// each place's rings in Apple's map points, worked out once
        private var rings: [Int: [[MKMapPoint]]] = [:]
        /// the world's lakes in Apple's map points with their boxes, worked out once
        private var allLakes: [(ring: [MKMapPoint], box: MKMapRect)]?
        /// the lakes that lie in these places' boxes (a lake shared by two countries is cut out of each: only the colour
        /// is cut, so the neighbour's half stays Apple's water as it was)
        func lakes(in places: [[[MKMapPoint]]], _ w: World) -> [[MKMapPoint]] {
            if allLakes == nil {
                // (only a big lake with a plain shore: the world's outline of a lake district, Finland's Saimaa, is a blob of
                // land and water, and cut out it showed Apple's land in patches through the colour; Victoria, Tanganyika,
                // Ladoga and the Great Lakes are drawn close enough to Apple's shores to meet them)
                allLakes = w.lakeRings.filter { ri in
                    let r = w.rings[ri]
                    var area = 0.0, round = 0.0
                    for k in 0 ..< r.count {
                        let a = w.points[r.start + k], b = w.points[r.start + (k + 1) % r.count]
                        area += Double(a.x * b.y - b.x * a.y); round += Double(simd_distance(a, b))
                    }
                    area = abs(area) / 2
                    // (over about 1,300 km², a map unit squared; a shore no more than 25 times as winding as a circle's)
                    return area >= 1 && round > 0 && 4 * .pi * area / (round * round) >= 0.04
                }.map { ri in
                    let r = w.rings[ri]
                    let ring = (r.start ..< r.start + r.count).map { Self.apple(w.points[$0]) }
                    return (ring, ring.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) })
                }
            }
            let boxes = places.map { rings in rings.reduce(MKMapRect.null) { b, ring in ring.reduce(b) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) } } }
            return (allLakes ?? []).filter { l in boxes.contains { $0.intersects(l.box) } }.map(\.ring)
        }
        init(map: MapController) {
            self.map = map
            // (a country already open when Apple's map comes is where the camera already is: framing it again flew
            // back out to the whole country, and ours came back)
            opened = map.placeOpen
            super.init()
            Self.current = self
        }
        /// Apple's map has taken our map's view
        var placed = false
        /// the Places names and marks laid over Apple's map (Map/TownNames.swift)
        weak var namesView: TownNamesView?
        func names(_ v: MKMapView) {
            // (a set's shapes come in off the main thread and are no state SwiftUI watches: looked at each frame)
            if map.placesMode { setShapes(v) }
            guard let n = namesView else { return }
            // (Apple's map adds its own layers as its tiles come: the names stay on top of them)
            if v.subviews.last !== n { v.bringSubviewToFront(n) }
            n.update(map, moving: moving)
        }
        /// Places: a country opened is framed on Apple's map (ours flies to it, under)
        private var opened: Int?
        func placeOpened(_ i: Int?) {
            guard i != opened else { return }
            opened = i
            if let i, map.boxShown != i, map.appleFramed != i { PinsMapState.shared.show(place: i, world: map.world) }
        }
        /// our camera kept where Apple's is
        /// APPLE'S MAP ARRIVES IN OUR SHAPES (10 Dec): ours is Equal Earth, Apple's Mercator, so at Paris its land stood
        /// a quarter taller than ours the frame it came, a jump. It comes warped to our shapes (the two projections'
        /// slopes at the middle of the screen, matched), fades in over ours, then eases into its own
        private(set) var arriving = false
        /// it has finished a picture, whole or not (its arrival past three seconds waits for one)
        var drewOnce = false
        func arrive(_ v: MKMapView) {
            MapCover.ready(v)
            MapCover.rests(v)
            arriving = true
            // (from another of Apple's maps, in its very place: there at once)
            if AppleHandover.on {
                v.alpha = 1
                map.appleSeen = true
                AppleHandover.done()
                return
            }
            // (the words over it turn with its fade, 0.2 s)
            if !map.appleSeen { MapController.fadeWords(0.21) { map.appleSeen = true } }
            v.transform = warp(v)
            UIView.animateKeyframes(withDuration: 0.6, delay: 0, options: [.calculationModeCubic, .allowUserInteraction]) {
                UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.35) { v.alpha = 1 }
                UIView.addKeyframe(withRelativeStartTime: 0.2, relativeDuration: 0.8) { v.transform = .identity }
            } completion: { _ in v.transform = .identity }
        }
        /// AND LEAVES INTO THEM: its last picture is kept over ours, eased into our shapes and faded away
        func leave(_ v: MKMapView) {
            #if DEBUG
            NSLog("wya apple leaves: handover %d alpha %.2f width %.0f window %d", AppleHandover.on ? 1 : 0, v.alpha, v.bounds.width, v.window == nil ? 0 : 1)
            #endif
            guard !AppleHandover.toNext, v.alpha > 0.99, v.bounds.width > 0, let w = v.window,
                  let ours = Self.find(MapMTKView.self, in: w), let shot = v.snapshotView(afterScreenUpdates: false) else { return }
            let t = warp(v)
            shot.frame = v.convert(v.bounds, to: ours)
            shot.isUserInteractionEnabled = false
            ours.addSubview(shot)
            // (ours already somewhere else, its camera flown off at a mode's change, or no believable warp: Apple's last
            // picture only goes, quickly; eased for half a second it stood as Paris over Africa, filmed 11 Dec)
            let mid = v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), toCoordinateFrom: v)
            let o = EqualEarth.project(lon: mid.longitude, lat: mid.latitude)
            let off = hypot(Double(o.x) - map.c.x, Double(o.y) - map.c.y) * map.k
            #if DEBUG
            NSLog("wya apple leaves: off %.0f, warp %d", off, t.isIdentity ? 0 : 1)
            #endif
            if t.isIdentity || off > 40 {
                map.photoGoes(after: 0, over: 0.15)
                UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut]) { shot.alpha = 0 } completion: { _ in shot.removeFromSuperview() }
                return
            }
            map.photoGoes(after: 0.25, over: 0.25)
            UIView.animateKeyframes(withDuration: 0.55, delay: 0, options: [.calculationModeCubic]) {
                UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.8) { shot.transform = t }
                UIView.addKeyframe(withRelativeStartTime: 0.45, relativeDuration: 0.55) { shot.alpha = 0 }
            } completion: { _ in shot.removeFromSuperview() }
        }
        static func find<T: UIView>(_ type: T.Type, in v: UIView) -> T? {
            if let t = v as? T { return t }
            for s in v.subviews { if let t = find(type, in: s) { return t } }
            return nil
        }
        /// Apple's screen to ours about the middle of the screen: [ours east, ours north] · [Apple's east, Apple's north]⁻¹
        func warp(_ v: MKMapView) -> CGAffineTransform {
            let mid = CGPoint(x: v.bounds.midX, y: v.bounds.midY)
            let g0 = v.convert(mid, toCoordinateFrom: v)
            let d = max(1e-4, v.region.span.latitudeDelta * 0.05)
            let o0 = EqualEarth.project(lon: g0.longitude, lat: g0.latitude)
            let k = map.k
            func ours(_ lon: Double, _ lat: Double) -> SIMD2<Double> {
                let q = EqualEarth.project(lon: lon, lat: lat)
                return SIMD2(Double(q.x - o0.x), Double(q.y - o0.y)) * k
            }
            func theirs(_ lon: Double, _ lat: Double) -> SIMD2<Double> {
                let p = v.convert(CLLocationCoordinate2D(latitude: lat, longitude: lon), toPointTo: v)
                return SIMD2(Double(p.x - mid.x), Double(p.y - mid.y))
            }
            let oE = ours(g0.longitude + d, g0.latitude), oN = ours(g0.longitude, g0.latitude + d)
            let aE = theirs(g0.longitude + d, g0.latitude), aN = theirs(g0.longitude, g0.latitude + d)
            // M takes Apple's screen to ours: [oE oN] · [aE aN]⁻¹
            let det = aE.x * aN.y - aN.x * aE.y
            var t = CGAffineTransform.identity
            if abs(det) > 1e-9 {
                let i11 = aN.y / det, i12 = -aN.x / det, i21 = -aE.y / det, i22 = aE.x / det
                let m11 = oE.x * i11 + oN.x * i21, m12 = oE.x * i12 + oN.x * i22
                let m21 = oE.y * i11 + oN.y * i21, m22 = oE.y * i12 + oN.y * i22
                // (only a believable warp: a far one, at a pole or past the date line, just fades)
                if [m11, m12, m21, m22].allSatisfy({ $0.isFinite }), abs(m11 - 1) < 0.6, abs(m22 - 1) < 0.6, abs(m12) < 0.6, abs(m21) < 0.6 {
                    t = CGAffineTransform(a: m11, b: m21, c: m12, d: m22, tx: 0, ty: 0)
                }
            }
            // (it always covers the screen: sheared, away from the middle meridian, its edge came in across a corner and
            // stood as a hard slanted seam over ours for half a second, New York, 11 Dec, where ours leans by a third.
            // The warp is grown just enough to cover, never past an eighth; where more would be needed, only as much of
            // the warp is kept as that allows, and the rest of the difference is a plain fade)
            guard !t.isIdentity, v.bounds.width > 0, v.bounds.height > 0 else { return t }
            let hw = v.bounds.width / 2, hh = v.bounds.height / 2
            func part(_ f: CGFloat) -> CGAffineTransform {
                CGAffineTransform(a: 1 + (t.a - 1) * f, b: t.b * f, c: t.c * f, d: 1 + (t.d - 1) * f, tx: 0, ty: 0)
            }
            func cover(_ m: CGAffineTransform) -> CGFloat {
                let inv = m.inverted()
                var s: CGFloat = 1
                for c in [CGPoint(x: -hw, y: -hh), CGPoint(x: hw, y: -hh), CGPoint(x: -hw, y: hh), CGPoint(x: hw, y: hh)] {
                    let u = c.applying(inv)
                    s = max(s, abs(u.x) / hw, abs(u.y) / hh)
                }
                return s.isFinite ? s : .infinity
            }
            var f: CGFloat = 1
            if cover(t) > 1.12 {
                var lo: CGFloat = 0, hi: CGFloat = 1
                for _ in 0 ..< 12 { let m = (lo + hi) / 2; if cover(part(m)) > 1.12 { hi = m } else { lo = m } }
                f = lo
            }
            let m = part(f), s = cover(m)
            return s.isFinite ? m.scaledBy(x: s, y: s) : .identity
        }
        func follow(_ v: MKMapView) {
            guard v.bounds.width > 0 else { return }
            let mid = CGPoint(x: v.bounds.midX, y: v.bounds.midY)
            let a = map.mapPoint(CGPoint(x: mid.x - 50, y: mid.y)), b = map.mapPoint(CGPoint(x: mid.x + 50, y: mid.y))
            let d = simd_length(b - a)
            guard d > 0 else { return }
            map.followApple(centre: map.mapPoint(mid), k: 100 / d)
        }
        /// the one on screen (the test driver's `appletap`)
        static weak var current: Coordinator?

        // A REGION MAP ON APPLE'S MAP: the country framed, its regions' lines over Apple's map, yours laid in as countries are
        private weak var scene: RegionScene?
        private var borders: BorderOverlay?
        /// the look changed: the lines drawn again in its own ink
        func relook(_ v: MKMapView) {
            guard let b = borders, v.overlays.contains(where: { $0 === b }) else { return }
            v.removeOverlay(b)
            v.addOverlay(b, level: .aboveLabels)
        }
        /// the country this region map has framed (a level chip keeps the frame where it is)
        private var framedPlace: Int?
        func regions(_ v: MKMapView, _ sc: RegionScene, stamped: Set<Int>, wished: Set<Int>) {
            // (from one country's region map to another's: the one left keeps its colours until the map is out of it)
            let leaving = framedPlace.map { $0 != sc.place } ?? false
            if scene !== sc {
                scene = sc
                if let b = borders { v.removeOverlay(b) }
                var lines: [(MKMapPoint, MKMapPoint)] = []
                lines.reserveCapacity(sc.segs.count / 10)
                var k = 0
                while k + 3 < sc.segs.count {
                    lines.append((Self.apple(SIMD2(sc.segs[k], sc.segs[k + 1])), Self.apple(SIMD2(sc.segs[k + 2], sc.segs[k + 3]))))
                    k += 10
                }
                let b = BorderOverlay(lines: lines)
                borders = b
                fillsKey = ""
                // the country framed between the head and the water (its main land), once as its region map opens: not
                // again for another level of it, nor over a region search has just framed (18 Dec critic: zoomed into
                // Paris, "Communes" flew out to all of France; "Bavaria" was framed, then replaced by Germany)
                // (nor when the pick itself has sent Apple's map there: asked twice, whichever ended last was where it stayed,
                // France half as small again every second time, 24 Dec)
                if framedPlace != sc.place, map.regionFound != sc.place, map.appleFramed != sc.place {
                    PinsMapState.shared.show(place: sc.place, world: map.world)
                }
                framedPlace = sc.place
                map.regionFound = nil
                // (drawn once the map has landed: on the way in Apple drew them thick, at the far zoom's scale, 24 Dec)
                PinsMapState.shared.onceLanded { [weak self, weak v] in
                    guard let self, let v, self.borders === b else { return }
                    v.addOverlay(b, level: .aboveLabels)
                }
            } else if map.regionFound == sc.place {
                // (a region found on the level already shown brings no new map, so the mark was never let go and the
                // next time this country's region map opened it skipped its frame, critic 18 Dec; another level of the
                // same country is held by framedPlace)
                map.regionFound = nil
            }
            // (the region whose card is up: darker, its colour kept, as on ours)
            let held = map.kept == sc.place && !map.regionTowns ? map.regionPressed.flatMap { $0 < sc.unitIDs.count ? $0 : nil } : nil
            let key = "r\(sc.id)|\(sc.row)|h\(held ?? -1)|" + stamped.sorted().map(String.init).joined(separator: ",") + "|"
                + wished.sorted().map(String.init).joined(separator: ",") + "|" + look
            guard key != fillsKey else { return }
            fillsKey = key
            let old = overlays
            overlays = [(stamped, Palette.lime), (wished, Palette.blue)].compactMap { set, colour in
                let ps = set.sorted().filter { $0 != held }.map { u in sc.unitRings(u).map { $0.map(Self.apple) } }.filter { !$0.isEmpty }
                return ps.isEmpty ? nil : FillOverlay(colour: UIColor(colour), places: ps, lakes: map.world.map { lakes(in: ps, $0) } ?? [])
            }
            if let held {
                chosen([sc.unitRings(held).map { $0.map(Self.apple) }], stamped.contains(held) ? Palette.lime : wished.contains(held) ? Palette.blue : nil)
            }
            lay(v, old, keep: leaving)
        }
        /// THE PLACE CHOSEN, ITS CARD UP, as on ours: it is seen which one the card is of (Apple's map showed nothing at all:
        /// a region's card stood over a France with no region picked out)
        private func chosen(_ ps: [[[MKMapPoint]]], _ colour: Color?, water: Bool = false, evenOdd: Bool = true) {
            let ps = ps.filter { !$0.isEmpty }
            guard !ps.isEmpty else { return }
            overlays.append(FillOverlay(colour: colour.map { UIColor($0) } ?? (water ? .clear : UIColor(white: 0.5, alpha: 1)), places: ps, evenOdd: evenOdd,
                                        lakes: water ? [] : map.world.map { lakes(in: ps, $0) } ?? [], dark: true))
        }
        /// your countries' colour, over Apple's map in our own layer; where that layer has no place, in Apple's tiles
        private func lay(_ v: MKMapView, _ old: [FillOverlay], keep: Bool = false) {
            let own = MapLines.over(v), photo = look == "satellite" || look == "hybrid"
            if keep, let own, PinsMapState.shared.flying {
                own.fill(overlays + old, photo: photo)
                PinsMapState.shared.onceLanded { [weak self, weak own] in if let self { own?.fill(self.overlays, photo: photo) } }
            } else { own?.fill(overlays, photo: photo) }
            if own == nil { v.addOverlays(overlays, level: .aboveRoads) }
            v.removeOverlays(old)
        }
        /// back on the world: the region map's lines go
        func leaveRegions(_ v: MKMapView) {
            guard scene != nil || borders != nil else { return }
            scene = nil
            framedPlace = nil
            if let b = borders { v.removeOverlay(b) }
            borders = nil
            fillsKey = ""
        }
        // HISTORY ON APPLE'S MAP (Part 13): the journey of the map it was asked on (our map's track), one black line
        // through its stops in order, 2.5 pt, drawn along as ours is; the whole journey framed when it comes
        private var journeyLine: MKPolyline?
        private var journeyKey = ""
        private var journeyPoints: [MKMapPoint] = []
        /// how far along the line each stop is (0 to 1)
        private var journeyAt: [Double] = []
        /// the journey being played: the camera's middle and width followed (Apple's map points)
        private var follow: (centre: MKMapPoint, width: Double)?
        private var journeyRect = MKMapRect.null
        private let caps = JourneyCaps()
        func journey(_ v: MKMapView) {
            let t = map.historyTrack
            let key = t.map { t in "\(t.stops.count)|" + t.stops.map { "\($0.at.x),\($0.at.y)" }.joined(separator: ";") } ?? ""
            if key != journeyKey {
                journeyKey = key
                if let old = journeyLine { v.removeOverlay(old) }
                journeyLine = nil
                if let t, t.stops.count > 1 {
                    // (a leg over 180 degrees goes the short way, across the date line, as in Pins)
                    let W = MKMapSize.world.width
                    var pts: [MKMapPoint] = []
                    for s in t.stops {
                        var m = Self.apple(SIMD2(Float(s.at.x), Float(s.at.y)))
                        if let last = pts.last {
                            while m.x - last.x > W / 2 { m.x -= W }
                            while last.x - m.x > W / 2 { m.x += W }
                        }
                        pts.append(m)
                    }
                    let l = MKPolyline(points: pts, count: pts.count)
                    journeyLine = l
                    journeyPoints = pts
                    v.addOverlay(l, level: .aboveLabels)
                    // (wider than Apple's flat map goes out, about a third of the world across: framed where most of the
                    // stops are, their middle one across, never the empty middle of the span, as on ours)
                    var r = l.boundingMapRect
                    let most = MKMapSize.world.width / 3
                    if r.width > most {
                        let mid = pts.map(\.x).sorted()[pts.count / 2]
                        r = MKMapRect(x: mid - most / 2, y: r.minY, width: most, height: r.height)
                    }
                    journeyRect = r
                    var at: [Double] = [0], total = 0.0
                    for k in 1 ..< pts.count { total += hypot(pts[k].x - pts[k - 1].x, pts[k].y - pts[k - 1].y); at.append(total) }
                    journeyAt = total > 0 ? at.map { $0 / total } : at
                    // played (as ours): followed from where the map is; else framed whole at once
                    if map.historyLeg != nil {
                        let seen = v.visibleMapRect
                        follow = (MKMapPoint(x: seen.midX, y: seen.midY), seen.width)
                    } else { frameJourney(v) }
                } else { journeyPoints = []; follow = nil }
            }
            // THE PLAY FOLLOWED: the line's end, the camera easing after it, wide enough for the leg it is on
            if let (j, e) = map.historyLeg, var f = follow, j + 1 < journeyPoints.count, let l = journeyLine {
                let a = journeyPoints[j], b = journeyPoints[j + 1]
                let tip = MKMapPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e)
                let leg = max(abs(b.x - a.x), abs(b.y - a.y) * Double(v.bounds.width / max(1, v.bounds.height)))
                let want = max(leg * 1.8, MKMapPointsPerMeterAtLatitude(tip.coordinate.latitude) * 60_000)
                f.centre = MKMapPoint(x: f.centre.x + (tip.x - f.centre.x) * 0.12, y: f.centre.y + (tip.y - f.centre.y) * 0.12)
                f.width += (want - f.width) * 0.08
                follow = f
                let h = f.width * Double(v.bounds.height / max(1, v.bounds.width))
                v.setVisibleMapRect(MKMapRect(x: f.centre.x - f.width / 2, y: f.centre.y - h / 2, width: f.width, height: h),
                                    edgePadding: UIEdgeInsets(top: 46, left: 32, bottom: 32, right: 60), animated: false)
                if let r = v.renderer(for: l) as? JourneyRenderer {
                    r.progress = journeyAt[j] + (journeyAt[j + 1] - journeyAt[j]) * e
                    r.setNeedsDisplay()
                }
                caps.update(v, line: journeyPoints, words: words(), progress: drawn(v, l), L: layoutNow(), sheetTop: sheetNow())
                return
            }
            // the play over: the whole journey framed
            if follow != nil, map.historyLeg == nil { follow = nil; frameJourney(v) }
            if let t, journeyLine != nil, let a = t.stops.first, let b = t.stops.last, let water = PinsMapState.shared.water {
                caps.update(v, line: journeyPoints, words: (HistoryLineView.words(a), HistoryLineView.words(b)),
                            progress: Double(map.historyShown), L: water.layout, sheetTop: water.form().top)
            } else { caps.hide() }
            if let l = journeyLine, let r = v.renderer(for: l) as? JourneyRenderer, abs(r.progress - Double(map.historyShown)) > 0.001 {
                r.progress = Double(map.historyShown)
                r.setNeedsDisplay()
            }
        }

        private func frameJourney(_ v: MKMapView) {
            guard !journeyRect.isNull else { return }
            v.setVisibleMapRect(journeyRect, edgePadding: PinsMapState.shared.raised(UIEdgeInsets(top: 46, left: 32, bottom: 32, right: 60)), animated: true)
        }
        private func words() -> (String, String) {
            guard let t = map.historyTrack, let a = t.stops.first, let b = t.stops.last else { return ("", "") }
            return (HistoryLineView.words(a), HistoryLineView.words(b))
        }
        private func drawn(_ v: MKMapView, _ l: MKPolyline) -> Double { (v.renderer(for: l) as? JourneyRenderer)?.progress ?? 1 }
        private func layoutNow() -> Layout { PinsMapState.shared.water?.layout ?? map.layout }
        private func sheetNow() -> CGFloat { PinsMapState.shared.water?.form().top ?? map.layout.top(.quarter) }

        /// a point of our map in Apple's map points
        static func apple(_ q: SIMD2<Float>) -> MKMapPoint {
            let ll = EqualEarth.unproject(SIMD2(Double(q.x), Double(q.y)))
            // (a hair past the date line is no place at all to Apple's map: it came out at the map's top left corner)
            return MKMapPoint(CLLocationCoordinate2D(latitude: max(-85, min(85, ll.lat)), longitude: max(-180, min(180, ll.lon))))
        }

        /// PLACES: a set's places that are yours as their shapes (a sea, a range, a park, an island), lime or blue, as on
        /// ours; the others are Apple's own map with their names over it (a park is already Apple's green)
        func setShapes(_ v: MKMapView) {
            guard let sc = map.setScene else { townShapes(v); return }
            let mk = map.setMarks(sc)
            let st = map.showsStamped ? mk.stamped.sorted() : [], wi = map.showsWished ? mk.wished.sorted() : []
            let held = map.thingPressed.flatMap { sc.runs[$0] != nil ? $0 : nil }
            let key = "s\(sc.id)|h\(held ?? "")|" + st.joined(separator: ",") + "|" + wi.joined(separator: ",") + "|" + look
            guard key != fillsKey else { return }
            fillsKey = key
            let old = overlays
            overlays = [(st, Palette.lime), (wi, Palette.blue)].compactMap { ids, colour in
                let ps = ids.filter { $0 != held }.map { sc.shapeRings($0).map { $0.map(Self.apple) } }.filter { !$0.isEmpty }
                return ps.isEmpty ? nil : FillOverlay(colour: UIColor(colour), places: ps, evenOdd: false)
            }
            if let held {
                chosen([sc.shapeRings(held).map { $0.map(Self.apple) }], st.contains(held) ? Palette.lime : wi.contains(held) ? Palette.blue : nil,
                       water: sc.water, evenOdd: false)
            }
            lay(v, old)
        }

        /// PLACES' TOWNS: the towns of the countries in play that are yours, their built-up shapes lime or blue, as on
        /// ours (Apple's map draws and names every town itself)
        private func townShapes(_ v: MKMapView) {
            let ccs = map.townCountries.filter { map.townScenes[$0] != nil }
            let pick = { (sets: [String: Set<Int>]) in ccs.flatMap { cc in (sets[cc] ?? []).sorted().map { (cc, $0) } } }
            let st = map.showsStamped ? pick(map.townStamped) : [], wi = map.showsWished ? pick(map.townWished) : []
            let held = map.townPressed.flatMap { t in map.kept != nil && map.kept == map.world?.placeIndex[t.cc] && ccs.contains(t.cc) ? t : nil }
            let key = "t|h\(held.map { "\($0.cc)\($0.i)" } ?? "")|" + st.map { "\($0.0)\($0.1)" }.joined(separator: ",") + "|" + wi.map { "\($0.0)\($0.1)" }.joined(separator: ",") + "|" + look
            guard key != fillsKey else { return }
            fillsKey = key
            let old = overlays
            overlays = [(st, Palette.lime), (wi, Palette.blue)].compactMap { towns, colour in
                let ps = towns.filter { !($0.0 == held?.cc && $0.1 == held?.i) }.compactMap { cc, i in map.townScenes[cc]?.townRings(i).map { $0.map(Self.apple) } }.filter { !$0.isEmpty }
                return ps.isEmpty ? nil : FillOverlay(colour: UIColor(colour), places: ps)
            }
            if let held, let r = map.townScenes[held.cc]?.townRings(held.i) {
                chosen([r.map { $0.map(Self.apple) }], st.contains { $0 == (held.cc, held.i) } ? Palette.lime : wi.contains { $0 == (held.cc, held.i) } ? Palette.blue : nil)
            }
            lay(v, old)
        }

        func fills(_ v: MKMapView, stamped: Set<Int>, wished: Set<Int>) {
            let held = map.kept
            // (UPLOAD'S FINDS, as on ours: grey, a wished one in its blue, darkened; the review counted its finds over a map
            // with nothing to show which two, 24 Dec)
            let finds = map.found.subtracting(map.stamped)
            let key = "h\(held ?? -1)|f" + finds.sorted().map(String.init).joined(separator: ",") + "|" + stamped.sorted().map(String.init).joined(separator: ",") + "|" + wished.sorted().map(String.init).joined(separator: ",") + "|" + look
            guard key != fillsKey, let w = map.world else { return }
            fillsKey = key
            let old = overlays
            overlays = [(stamped, Palette.lime), (wished, Palette.blue)].compactMap { set, colour in
                let ps = set.sorted().filter { $0 != held && !finds.contains($0) }.map { shape(of: $0, in: w) }.filter { !$0.isEmpty }
                return ps.isEmpty ? nil : FillOverlay(colour: UIColor(colour), places: ps, lakes: lakes(in: ps, w))
            }
            overlays += [(finds.subtracting(wished), UIColor(white: 0.5, alpha: 1)), (finds.intersection(wished), UIColor(Palette.blue))].compactMap { set, colour in
                let ps = set.sorted().filter { $0 != held }.map { shape(of: $0, in: w) }.filter { !$0.isEmpty }
                return ps.isEmpty ? nil : FillOverlay(colour: colour, places: ps, lakes: lakes(in: ps, w), dark: true, find: true)
            }
            // (grey whatever its mark, as on ours)
            if let held { chosen([shape(of: held, in: w)], nil) }
            lay(v, old)
        }

        /// a place's rings from our map's outlines (its units in the borders view the world was loaded in), back to
        /// longitude and latitude
        private func shape(of i: Int, in w: World) -> [[MKMapPoint]] {
            if let r = rings[i] { return r }
            var out: [[MKMapPoint]] = []
            for u in w.unitOwner.indices where w.unitOwner[u] == i && u < w.unitRings.count {
                for ri in w.unitRings[u] {
                    let r = w.rings[ri]
                    var ring: [MKMapPoint] = []
                    ring.reserveCapacity(r.count)
                    for k in r.start ..< r.start + r.count {
                        let q = w.points[k]
                        ring.append(Self.apple(q))
                    }
                    out.append(ring)
                }
            }
            rings[i] = out
            return out
        }

        private var closedThisTouch = false
        private var moving = false
        @objc func down(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began else { return }
            // (a touch ends the journey's play there, the whole journey framed)
            if map.historyLeg != nil { map.endHistoryPlay() }
            let before = map.touchClosedAt
            map.onTouch?()
            closedThisTouch = map.touchClosedAt != before
        }
        /// a tap on a country: the country under it, pressed as on ours (its card); at sea, a tap off every country
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let v = g.view as? MKMapView else { return }
            if WhatsHere.shared.isOpen { WhatsHere.shared.close(); return }
            if closedThisTouch || moving { return }
            tap(at: g.location(in: v), in: v)
        }
        /// (the test driver's `appletap x y` comes here too)
        /// a tap as on ours (MapMTKView's touch): what our map's own press finds there (a country, a region, a town, a
        /// thing, one of your places; its points through Apple's projection), a name's page first
        func tap(at p: CGPoint, in v: MKMapView) {
            if map.locked { Feel.refuse(); map.lockedPress(); map.dropSetPress(); return }
            let hit = map.hit(at: p)
            map.pressed = hit
            defer { map.pressed = nil }
            if let name = namesView?.nameHit(p) {
                guard map.namePageAllowed?() ?? true else { return }
                if namesView?.openPage(name, map) == true { return }
            }
            if let hit { map.onPlaceTap?(hit, p) } else { map.onSeaTap?() }
        }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
        func mapView(_ v: MKMapView, regionWillChangeAnimated animated: Bool) { if PinsMapState.shared.asking { return }; AppleHandover.moved(v); moving = true; MapLines.wake(v); PinsMapState.shared.moveBegins(v, animated: animated) }
        func mapView(_ v: MKMapView, regionDidChangeAnimated animated: Bool) {
            if PinsMapState.shared.asking { return }
            AppleWorldView.night(v); follow(v); PinsMapState.shared.limits()
            // (a frame of a flight, not a rest: 23 Dec)
            if PinsMapState.shared.flying { return }
            moving = false; map.appleSettled(); PinsMapState.shared.moveEnds(v)
            // (wherever it comes to rest, the zooms out round it are asked for: minus pressed there never shrinks it into
            // an empty grid)
            if v.alpha > 0.99 { MapCover.rests(v) }
        }
        func mapViewDidChangeVisibleRegion(_ v: MKMapView) { if PinsMapState.shared.asking { return }; MapLines.wake(v); follow(v) }
        func mapView(_ v: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? { (a as? MapAnchor).map { MapAnchorView($0, v) } }
        func mapViewDidFinishRenderingMap(_ v: MKMapView, fullyRendered: Bool) {
            drewOnce = true
            if fullyRendered, v.alpha < 1, !arriving { arrive(v) }
            if fullyRendered { AppleHandover.drawn(v); map.appleDrawn = true; if v.alpha > 0.99 { MapCover.ready(v) } }
            PinsMapState.shared.rendered(v, whole: fullyRendered)
            if fullyRendered { MapLines.ask(v) }
        }
        func mapView(_ v: MKMapView, rendererFor o: MKOverlay) -> MKOverlayRenderer {
            if o === PinsDeepen.night {
                let r = MKPolygonRenderer(polygon: PinsDeepen.night)
                r.fillColor = UIColor(white: 0.5, alpha: 0.45)
                r.blendMode = .saturation
                return r
            }
            if o === PinsDeepen.nightDim {
                let r = MKPolygonRenderer(polygon: PinsDeepen.nightDim)
                r.fillColor = UIColor(white: AppleWorldView.nightLight(photo: v.overrideUserInterfaceStyle == .dark), alpha: 1)
                r.blendMode = .multiply
                return r
            }
            if o === PinsDeepen.world {
                let r = MKPolygonRenderer(polygon: PinsDeepen.world)
                r.fillColor = UIColor(white: PinsDeepen.white, alpha: 1)
                r.blendMode = .multiply
                return r
            }
            if let f = o as? FillOverlay { return FillRenderer(f, photo: look == "satellite" || look == "hybrid") }
            if let b = o as? BorderOverlay { return BorderRenderer(b, photo: v.overrideUserInterfaceStyle == .dark) }
            if let l = o as? MKPolyline {
                let r = JourneyRenderer(l)
                r.map = v
                r.progress = Double(map.historyShown)
                return r
            }
            return MKOverlayRenderer(overlay: o)
        }
    }
}
