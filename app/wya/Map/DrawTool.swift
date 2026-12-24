import SwiftUI

/// THE DRAW TOOL: one tool for every map that draws (Places' own places now; Pins' lines and shapes on Apple's map
/// after), the same strokes, corners, undo and look wherever it is used.
/// - Drag one finger and the line follows it; lift and that stroke is kept. Tap and a corner is put there.
/// - Two fingers still move and zoom the map under it (the map passes only one finger's touches here).
/// - A shape closes when a stroke ends or a corner is tapped within 24 pt of its first corner; Done closes it too.
/// - Undo takes back the last stroke or corner; Cancel leaves with nothing made.
/// - Each stroke is cleaned (points closer than 1.5 pt to the line through their neighbours dropped) before it is kept,
///   and kept as latitude and longitude, so the map can move and zoom between strokes.
@MainActor @Observable
final class DrawTool {
    static let shared = DrawTool()

    /// a line, a shape, or either (Pins: a stroke back to its start closes a shape, Done keeps a line)
    enum Kind { case line, shape, any }
    nonisolated struct Geo: Hashable, Codable, Sendable { var lat: Double; var lon: Double }

    private(set) var on = false
    private(set) var kind: Kind = .shape
    /// the corners and traced points kept so far
    private(set) var points: [Geo] = []
    /// where each stroke or corner began in `points`: undo takes back from the last
    private(set) var marks: [Int] = []
    /// the finger's stroke now, on screen
    private(set) var live: [CGPoint] = []
    /// MEASURE: the last shape measured, still drawn (with its area in the row) until the next one is begun
    private(set) var held: [Geo] = []
    /// MEASURE: its lines drawn along the great circle, the path whose length is shown (critic 17 Dec: London to New
    /// York was drawn straight on the flat map and measured the short way round the globe; Google Earth draws the
    /// geodesic)
    private(set) var geodesic = false

    /// the map's conversions, given by whichever map is drawn on
    @ObservationIgnored private var toGeo: ((CGPoint) -> Geo?)?
    @ObservationIgnored private(set) var toScreen: ((Geo) -> CGPoint?)?
    @ObservationIgnored private var finish: ((Kind, [Geo]) -> Void)?
    @ObservationIgnored private var cancelled: (() -> Void)?
    /// one stroke and done: the finger lifting keeps it (Pins' quick route)
    @ObservationIgnored private var oneStroke = false
    /// FREEHAND (Pins' Draw): every stroke is its own line, kept the moment the finger lifts, in the pen's look at that
    /// moment; never joined to the stroke before it; a tap draws nothing. Undo takes back the last stroke kept.
    private(set) var eachStroke = false
    /// how many strokes were kept since the tool came out (Undo is there while there are any)
    private(set) var strokes = 0
    @ObservationIgnored private var unstroke: (() -> Void)?

    static let closeDistance: CGFloat = 24
    static let clean: CGFloat = 1.5

    /// drawing starts on a map: what it is to be, the map's two conversions, and what happens when it is done or given up
    func start(_ kind: Kind, toGeo: @escaping (CGPoint) -> Geo?, toScreen: @escaping (Geo) -> CGPoint?,
               finish: @escaping (Kind, [Geo]) -> Void, cancel: @escaping () -> Void = {}, oneStroke: Bool = false,
               eachStroke: Bool = false, unstroke: (() -> Void)? = nil, geodesic: Bool = false) {
        self.kind = kind
        self.geodesic = geodesic
        self.oneStroke = oneStroke
        self.eachStroke = eachStroke
        self.unstroke = unstroke
        strokes = 0
        self.toGeo = toGeo; self.toScreen = toScreen
        self.finish = finish; self.cancelled = cancel
        // (the shape last measured goes too: switched from Area to Distance it stayed drawn with a blank number beside
        // it, critic 18 Dec; Area's next shape holds its own again after this)
        points = []; marks = []; live = []; held = []
        on = true
    }

    func cancel() {
        guard on else { return }
        let c = cancelled
        end()
        c?()
    }

    /// Done: a shape with three corners or more, or a line with two, is made; with fewer, nothing to make
    func done() {
        guard on else { return }
        if eachStroke { let c = cancelled; end(); Feel.tap(); c?(); return }
        guard canFinish else { Feel.refuse(); return }
        let k: Kind = kind == .any ? .line : kind, p = points, f = finish
        end()
        Feel.tap()
        f?(k, p)
    }

    var canFinish: Bool { points.count >= (kind == .shape ? 3 : 2) }

    /// there is something for Undo to take back
    var canUndo: Bool { eachStroke ? strokes > 0 : !marks.isEmpty }

    func undo() {
        if on, eachStroke {
            guard strokes > 0 else { Feel.refuse(); return }
            strokes -= 1
            unstroke?()
            Feel.tick()
            return
        }
        guard on, let m = marks.popLast() else { Feel.refuse(); return }
        points.removeSubrange(m...)
        Feel.tick()
    }

    /// MEASURE: the shape just measured stays drawn while the tool waits for the next
    func hold(_ pts: [Geo]) { held = pts }

    private func end() {
        on = false
        points = []; marks = []; live = []; held = []; geodesic = false
        toGeo = nil; toScreen = nil; finish = nil; cancelled = nil
        eachStroke = false; strokes = 0; unstroke = nil
    }

    // MARK: one finger, from the map

    @ObservationIgnored private var downAt: CGPoint?
    @ObservationIgnored private var moved = false

    func touchBegan(_ p: CGPoint) {
        guard on else { return }
        downAt = p; moved = false
        live = [p]
        held = []
    }

    func touchMoved(_ p: CGPoint) {
        guard on, let d = downAt else { return }
        if !moved, hypot(p.x - d.x, p.y - d.y) < 6 { return }
        moved = true
        live.append(p)
    }

    func touchEnded(_ p: CGPoint) {
        guard on, downAt != nil else { return }
        defer { downAt = nil; live = [] }
        // FREEHAND: the stroke alone, kept now (finely cleaned, so a curve stays a curve); a tap is nothing
        if eachStroke {
            guard moved else { return }
            let geo = Self.simplify(live + [p], 0.6).compactMap { toGeo?($0) }
            guard geo.count > 1 else { return }
            strokes += 1
            finish?(.line, geo)
            return
        }
        // a tap: one corner; a drag: the stroke, cleaned
        var stroke = moved ? Self.simplify(live + [p], Self.clean) : [p]
        // (a stroke begun on the last corner does not repeat it)
        if stroke.count > 1, let l = points.last, let ls = toScreen?(l), hypot(stroke[0].x - ls.x, stroke[0].y - ls.y) < 6 { stroke.removeFirst() }
        // (a stroke or corner that ends on the first corner closes the shape, once there are three corners without that
        // last point: a loop drawn in one stroke closes too)
        var closes = false
        var kept = stroke
        let first = points.first.flatMap { toScreen?($0) } ?? stroke.first
        if kind != .line, let f = first, let last = kept.last, points.count + kept.count - 1 >= 3,
           hypot(last.x - f.x, last.y - f.y) <= Self.closeDistance {
            kept.removeLast(); closes = true
        }
        let geo = kept.compactMap { toGeo?($0) }
        if !geo.isEmpty {
            marks.append(points.count)
            points += geo
            if !closes { Feel.tick() }
        }
        if closes { if kind == .any { kind = .shape }; done() }
        else if oneStroke, moved, canFinish { done() }
    }

    /// a second finger came down, or the system took the touch: the stroke so far is dropped, nothing is kept
    func touchCancelled() {
        downAt = nil; live = []
    }

    // MARK: measures

    /// a line's length, or a shape's outline's, in km
    var lengthKm: Double {
        guard points.count > 1 else { return 0 }
        var t = 0.0
        for i in 1 ..< points.count { t += Self.km(points[i - 1], points[i]) }
        if kind == .shape, points.count > 2 { t += Self.km(points[points.count - 1], points[0]) }
        return t
    }

    /// a track thinned to the points its shape needs, within `metres` (Douglas-Peucker on the ground, near enough flat
    /// over a track's steps): a 10,000-point GPX hike kept every point and every one was worked out again each frame
    /// while the map moved (critic 17 Dec)
    nonisolated static func thin(_ g: [Geo], metres: Double) -> [Geo] {
        guard g.count > 2 else { return g }
        let r = Double.pi / 180 * 6_371_008.8
        let lat0 = cos(g[g.count / 2].lat * Double.pi / 180)
        // (each point east and north in metres, longitude steps kept within half a world so the date line is no jump)
        var xs: [Double] = [], ys: [Double] = [], lon = g[0].lon
        for p in g {
            var l = p.lon
            while l - lon > 180 { l -= 360 }
            while lon - l > 180 { l += 360 }
            lon = l
            xs.append(l * r * lat0); ys.append(p.lat * r)
        }
        var keep = [Bool](repeating: false, count: g.count)
        keep[0] = true; keep[g.count - 1] = true
        var stack = [(0, g.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let dx = xs[b] - xs[a], dy = ys[b] - ys[a], l2 = dx * dx + dy * dy
            var far = a, fd = 0.0
            for i in a + 1 ..< b {
                // (to the segment between the two ends, not the line through them: a straight walk out along a pier and
                // back ends near its start, every point lay near that line and it thinned to a 4 m stub, critic 18 Dec)
                let t = l2 > 0 ? min(1, max(0, ((xs[i] - xs[a]) * dx + (ys[i] - ys[a]) * dy) / l2)) : 0
                let d = hypot(xs[i] - xs[a] - t * dx, ys[i] - ys[a] - t * dy)
                if d > fd { fd = d; far = i }
            }
            if fd > metres { keep[far] = true; stack.append((a, far)); stack.append((far, b)) }
        }
        return zip(g, keep).compactMap { $1 ? $0 : nil }
    }

    /// the corners with points put in along the great circle between each two, one a degree apart (as near as the
    /// corners are, nothing put in)
    nonisolated static func greatCircle(_ g: [Geo]) -> [Geo] {
        guard g.count > 1 else { return g }
        let r = Double.pi / 180
        func v(_ a: Geo) -> (Double, Double, Double) {
            (cos(a.lat * r) * cos(a.lon * r), cos(a.lat * r) * sin(a.lon * r), sin(a.lat * r))
        }
        var out = [g[0]]
        for (a, b) in zip(g, g.dropFirst()) {
            let p = v(a), q = v(b)
            let d = acos(max(-1, min(1, p.0 * q.0 + p.1 * q.1 + p.2 * q.2)))
            let n = min(180, Int(d / r))
            if n > 1, sin(d) > 1e-9 {
                for i in 1 ..< n {
                    let t = Double(i) / Double(n)
                    let s = sin((1 - t) * d) / sin(d), u = sin(t * d) / sin(d)
                    let x = s * p.0 + u * q.0, y = s * p.1 + u * q.1, z = s * p.2 + u * q.2
                    out.append(Geo(lat: atan2(z, hypot(x, y)) / r, lon: atan2(y, x) / r))
                }
            }
            out.append(b)
        }
        return out
    }

    /// a shape's area in km², on the sphere
    var areaKm2: Double { Self.area(points) }

    static func km(_ a: Geo, _ b: Geo) -> Double {
        let p = Double.pi / 180
        let dlat = (b.lat - a.lat) * p, dlon = (b.lon - a.lon) * p
        let h = sin(dlat / 2) * sin(dlat / 2) + cos(a.lat * p) * cos(b.lat * p) * sin(dlon / 2) * sin(dlon / 2)
        return 2 * 6371.0088 * asin(min(1, h.squareRoot()))
    }

    /// the area a ring closes on the sphere (the sum over its edges of the longitude step times the sines' sum)
    static func area(_ ring: [Geo]) -> Double {
        guard ring.count > 2 else { return 0 }
        let p = Double.pi / 180, r = 6371.0088
        var s = 0.0
        for i in 0 ..< ring.count {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            var dl = (b.lon - a.lon) * p
            if dl > .pi { dl -= 2 * .pi } else if dl < -.pi { dl += 2 * .pi }
            s += dl * (2 + sin(a.lat * p) + sin(b.lat * p))
        }
        return abs(s * r * r / 2)
    }

    /// the words for a measure ("850 m",,,)
    static func words(km d: Double) -> String { Units.distance(km: d) }
    static func words(km2 a: Double) -> String {
        Units.area(km2: a)
    }

    /// Douglas-Peucker: the points of a stroke the line needs, at `tol` points
    static func simplify(_ s: [CGPoint], _ tol: CGFloat) -> [CGPoint] {
        guard s.count > 2 else { return s }
        var keep = [Bool](repeating: false, count: s.count)
        keep[0] = true; keep[s.count - 1] = true
        var stack = [(0, s.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let p = s[a], q = s[b]
            let dx = q.x - p.x, dy = q.y - p.y, len = max(0.0001, hypot(dx, dy))
            var far = a, fd: CGFloat = 0
            for i in a + 1 ..< b {
                let d = abs(dy * s[i].x - dx * s[i].y + q.x * p.y - q.y * p.x) / len
                if d > fd { fd = d; far = i }
            }
            if fd > tol { keep[far] = true; stack.append((a, far)); stack.append((far, b)) }
        }
        return s.indices.filter { keep[$0] }.map { s[$0] }
    }
}

/// THE DRAWING ON THE MAP: what is kept, as a line in ink 2.5 pt, its corners where they were tapped; the finger's stroke
/// now; a shape's first corner a ring the size of the closing distance once it can close. Worked out from latitude and
/// longitude every frame while drawing, so it stays on its places as the map moves. Takes no touches.
struct DrawLayer: View {
    var tool = DrawTool.shared

    var body: some View {
        if tool.on {
            TimelineView(.animation) { t in
                Canvas { ctx, _ in
                    _ = t.date
                    guard let to = tool.toScreen else { return }
                    let v = PinsMapState.shared.view
                    // (Measure: along the great circle between its corners, kept whole across the date line)
                    let round = tool.geodesic
                    let screen: ([DrawTool.Geo]) -> [CGPoint] = { g in
                        guard round, let v else { return g.compactMap(to) }
                        var out: [CGPoint] = []
                        for p in DrawTool.greatCircle(g).compactMap(to) { out.append(DateLine.near(p, to: out.last, in: v)) }
                        return out
                    }
                    var line = Path()
                    let held = screen(tool.held.isEmpty ? [] : tool.held + [tool.held[0]])
                    if let f = held.first {
                        line.move(to: f)
                        for p in held.dropFirst() { line.addLine(to: p) }
                    }
                    let pts = screen(tool.points)
                    if let f = pts.first {
                        line.move(to: f)
                        for p in pts.dropFirst() { line.addLine(to: p) }
                    }
                    if let l = tool.live.first {
                        if pts.isEmpty { line.move(to: l) } else { line.addLine(to: l) }
                        for p in tool.live.dropFirst() { line.addLine(to: p) }
                    }
                    // drawn exactly as it will be kept: the same width, colour and dashes, no white edge, no corner
                    // marks, no ring (a route being drawn as a route is kept: 2 pt, solid; Draw's own thickness and
                    // dashes are Draw's)
                    // (Draw's own pen: the one width every drawing has, its dashes and colour as picked now)
                    let pen = PinsDockState.shared.chosen == 2
                    let w = pen ? MapLines.width : 2
                    let dash: [CGFloat] = pen && PinsDockState.shared.penDash ? MapLines.dash : []
                    // (with no colour picked, the map's ink, as it will be kept: white on Apple's night map)
                    let plain = PinsMapState.shared.view.map { Color(PinsMapView.plainInk($0)) } ?? Palette.ink
                    let ink = pen ? (PinsDockState.shared.penPick?.color ?? plain) : plain
                    // (a first corner alone has no line yet, and a tap that shows nothing looks like a tap that was lost: its
                    // dot, as a journey's stop has it, until there is a line; 24 Dec)
                    if pts.count == 1, tool.live.count < 2, let f = pts.first {
                        ctx.fill(Path(ellipseIn: CGRect(x: f.x - 3.5, y: f.y - 3.5, width: 7, height: 7)), with: .color(ink))
                    }
                    ctx.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round, dash: dash))
                }
            }
            .allowsHitTesting(false)
            .ignoresSafeArea()
        }
    }
}

/// THE DRAW TOOL'S CONTROLS, in the water where a map's caption sits: Undo, Cancel, Done, and under them its measure
/// (the line's length, or the shape's area once it has three corners); Undo and Done at 50% until there is something
/// to take back or enough to make
struct DrawBar: View {
    let water: Water
    var tool = DrawTool.shared

    var body: some View {
        let L = water.layout
        // (where Pins' tools and every map's caption sit: the tools step aside for these three)
        let top = max(L.headBottom + 8, water.level)
        WaterTools(tools: Self.tools(tool), words: Self.caption(tool))
        .position(x: L.W / 2, y: PinsDock.rowY(top))
    }

    static func tools(_ tool: DrawTool) -> [WaterTools.Tool] {
        [.init(icon: "undo", label: "Undo", dim: tool.marks.isEmpty) { tool.undo() },
         .init(icon: "cross", label: "Cancel") { tool.cancel() },
         .init(icon: "done", label: "Done", dim: !tool.canFinish) { tool.done() }]
    }

    static func caption(_ tool: DrawTool) -> String {
        if tool.points.count < 2 { return "" }
        if tool.kind == .shape, tool.points.count >= 3 { return DrawTool.words(km2: tool.areaKm2) }
        return DrawTool.words(km: tool.lengthKm)
    }
}
