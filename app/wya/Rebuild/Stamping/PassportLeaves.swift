import SwiftUI
import UIKit

/// THE PAGES (04-STAMPING-DESIGN §2, §3.2, §3.5). Six stamps a page, in the passport's order (oldest first), each in its
/// slot, scattered and turned by its place's hash (a hand stamped it). The page number at the top outer corner, where
/// real passports print it. A turn is one leaf turning about the spine; the page under it shows where the leaf has
/// lifted off it. The page's glass is the book's; the leaves are the ink on it.
struct PassportLeaves: View {
    let size: CGSize
    let corner: CGFloat
    /// Apple's photo of the earth is under the page: its number white; and in the night, its stamps' inks light
    var photo = false, dark = false
    @State private var pp = Passport.shared

    /// the order the six slots fill in: across and down in a zig-zag, so a page part-full still looks stamped by hand,
    /// not filled like a table
    static let fill: [(col: Int, row: Int)] = [(0, 0), (1, 1), (0, 2), (1, 0), (0, 1), (1, 2)]

    /// the page's margin, a real visa page's printed margin (6% of its width)
    static func inset(_ size: CGSize) -> CGFloat { (size.width * 0.06).rounded() }
    /// the band the page number takes at the top
    static let numberBand: CGFloat = 22

    /// WHERE A STAMP SITS on its page (in the page's points): its centre, its size and its turn
    static func placement(_ id: String, slot n: Int, size: CGSize, image: CGSize) -> (center: CGPoint, size: CGSize, turn: Double) {
        let m = inset(size)
        let grid = CGRect(x: m, y: m + numberBand, width: size.width - 2 * m, height: size.height - 2 * m - numberBand)
        let slot = CGSize(width: grid.width / 2, height: grid.height / 3)
        let f = fill[max(0, min(5, n))]
        let h = hash(id)
        let turn = (Double((h >> 16) & 0xff) / 255 - 0.5) * 18
        // its size: 80% of the slot, and turned it still keeps 5% clear of the slot's edges (never over its neighbours)
        let a = abs(turn) * .pi / 180
        let iw = max(1, image.width), ih = max(1, image.height)
        let flat = min(slot.width * 0.8 / iw, slot.height * 0.8 / ih)
        let turned = min(slot.width * 0.9 / (iw * cos(a) + ih * sin(a)), slot.height * 0.9 / (iw * sin(a) + ih * cos(a)))
        let k = min(flat, turned)
        let sw = iw * k, sh = ih * k
        let bw = sw * cos(a) + sh * sin(a), bh = sw * sin(a) + sh * cos(a)
        let room = CGSize(width: max(0, (slot.width * 0.95 - bw) / 2), height: max(0, (slot.height * 0.95 - bh) / 2))
        let dx = (CGFloat(h & 0xff) / 255 - 0.5) * 2 * room.width * 0.6
        let dy = (CGFloat((h >> 8) & 0xff) / 255 - 0.5) * 2 * room.height * 0.6
        let c = CGPoint(x: grid.minX + slot.width * (CGFloat(f.col) + 0.5) + dx,
                        y: grid.minY + slot.height * (CGFloat(f.row) + 0.5) + dy)
        return (c, CGSize(width: sw, height: sh), turn)
    }

    /// FNV-1a over the code: the same place always lands the same way
    static func hash(_ s: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for b in s.lowercased().utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return h
    }

    var body: some View {
        // (a turn the passport makes by itself is drawn from its clock, every frame while it lasts; a finger's turn and
        // its release from the turn the finger left)
        TimelineView(.animation(paused: pp.turnBegan == nil)) { ctx in
            leaves(turn: pp.turnAt(ctx.date) ?? pp.turn)
        }
    }

    private func leaves(turn: CGFloat) -> some View {
        let book = pp.book
        let from = pp.page
        let turning = pp.turnTo
        let d = Self.eye(size.width)
        return ZStack(alignment: .topLeading) {
            if let to = turning {
                let forward = to > from
                // forward: the page showing turns away and the next lies under it; back: the earlier one comes over
                let under = forward ? to : from
                let leaf = forward ? from : to
                let angle = forward ? 90 * Double(turn) : 90 * Double(1 - turn)
                // only where the leaf has lifted off it (the leaf's free edge, in perspective)
                page(under, book: book)
                    .modifier(Uncovered(angle: angle, d: d))
                // (its back once it stands past the angle the eye stops seeing its face: blank, as a visa page's back
                // reads from in front of the book; one frame, as a real leaf's face goes from view)
                // (the face is chosen from the angle the leaf is drawn at, frame by frame: chosen from the turn's end,
                // a released leaf faded to white over five frames while still half up, film 168 frames 245-251)
                page(leaf, book: book)
                    .modifier(Faces(angle: angle, w: size.width))
                    .modifier(Sheen(angle: angle))
                    .modifier(LeafTurn(angle: angle, d: d))
            } else {
                page(from, book: book)
                    .modifier(Sheen(angle: pp.lean))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        // (the last page lifting a little under a finger that wants another, and lying back down)
        .modifier(LeafTurn(angle: pp.lean, d: d))
    }

    /// one page: its number and its stamps (the one in flight drawn by the flight, not here)
    private func page(_ n: Int, book: [String]) -> some View {
        let m = Self.inset(size)
        let ids = Array(book.dropFirst(n * 6).prefix(6))
        return ZStack(alignment: .topLeading) {
            Color.clear
            Text("\(n + 1)")
                // VoiceOver: the page is a thing you swipe up or down on to turn
                .accessibilityLabel("Your passport, page \(n + 1) of \(pp.pages)")
                .accessibilityAdjustableAction { d in
                    switch d {
                    case .increment: pp.go(to: n + 1)
                    case .decrement: pp.go(to: n - 1)
                    @unknown default: break
                    }
                }
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle((photo ? Palette.white : Palette.ink).opacity(0.5))
                .frame(height: Self.numberBand)
                .position(x: size.width - m - 6, y: m + Self.numberBand / 2 - 4)
            ForEach(Array(ids.enumerated()), id: \.element) { k, id in
                if id != pp.flying, !pp.held.contains(id), let ui = StampArt.image(id) {
                    let at = Self.placement(id, slot: k, size: size, image: ui.size)
                    let still = pp.turnTo == nil && pp.flying == nil
                    // (inked again with a new day: the new ink rolls on across the stamp from its left, the old going
                    // behind the same straight edge, so every line is the one ink or the other and the lines both
                    // share keep their ink all the way; its hold and tap stay. It dissolved, old x (1 - t) + new x t,
                    // a fade, 19 Dec; a plain cross-fade before that thinned the shared lines, 10 Dec 06:05)
                    ZStack {
                        Image(uiImage: ui)
                            .resizable()
                            // (added, in the stamp's one layer: the two inks' soft edge pixels along the seam make one
                            // whole pixel, never a pale hairline)
                            .blendMode(.plusLighter)
                            .id(pp.inked[id] ?? 0)
                            .transition(.asymmetric(
                                insertion: .modifier(active: InkWipe(cut: 0, keepLeading: true), identity: InkWipe(cut: 1, keepLeading: true)),
                                removal: .modifier(active: InkWipe(cut: 1, keepLeading: false), identity: InkWipe(cut: 0, keepLeading: false))))
                    }
                    .compositingGroup()
                        .modifier(PhotoInk(on: dark))
                        .frame(width: at.size.width, height: at.size.height)
                        .rotationEffect(.degrees(at.turn))
                        // (named for VoiceOver: a stamp was read as "image", 9 Dec)
                        .accessibilityLabel(pp.placeName(id) + " stamp")
                        // its hold, Apple's menu; its tap, its place on the map (the old book's, kept)
                        .modifier(StampHold(items: still ? pp.menu(for: id) : nil, title: pp.placeName(id)))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { PassportPage.frames[id] = $0 }
                        .modifier(StampTap(act: still ? { pp.showOnMap(id) } : nil))
                        .position(at.center)
                        // (a stamp that comes with another's write is pressed on from above, the flight's own 1.18;
                        // one taken off without a flight, its menu's Unstamp or with a lifted stamp, is drawn in to its
                        // middle: it grew and faded, critic 17 Dec). Scaled about the stamp's own middle: placed, the view
                        // is the whole page, and it went into the page's middle (film pp-unst, 18 Dec)
                        // (pressed on whole, its ink there from the first frame: it faded in too, critic 18 Dec, against
                        // the rule that nothing fades)
                        .transition(.asymmetric(insertion: .scale(scale: 1.18, anchor: Self.anchor(at.center, size)),
                                                removal: .modifier(active: PageWipe(cut: 1, center: at.center, size: at.size, turn: at.turn),
                                                                   identity: PageWipe(cut: 0, center: at.center, size: at.size, turn: at.turn))))
                }
            }
            ghost(on: n)
        }
        .frame(width: size.width, height: size.height)
    }

    /// a point on the page as a unit point of it
    static func anchor(_ p: CGPoint, _ size: CGSize) -> UnitPoint {
        UnitPoint(x: p.x / max(1, size.width), y: p.y / max(1, size.height))
    }

    /// A WISH: the stamp itself, faint and blue, in the slot it would take. Drawn on its own page, so it turns with the
    /// leaf (drawn over the leaves and hidden while one turned, it came back in one frame as the leaf landed)
    @ViewBuilder
    private func ghost(on page: Int) -> some View {
        // (drawn whenever there is a wish to show, at 0 under the Wishlist capsule past the page's top edge: made only
        // while it was above 0, it was made at its end value and never travelled, film 208)
        if !pp.ghostID.isEmpty, let ui = StampArt.image(pp.ghostID, dated: false) {
            let n = pp.book.firstIndex(of: pp.ghostID) ?? pp.book.count
            if n / 6 == page {
                let at = Self.placement(pp.ghostID, slot: n % 6, size: size, image: ui.size)
                // THE STAMP YOU WILL GET, NOT WORDS (words telling you a stamp is missing read as sad): the stamp
                // itself in its slot, faint and in the wishlist's blue, the one this place will put here: a promise you can
                // see. (Its outline traced along its length followed every notch, round its little circle and its plane's
                // box, a scribble over it, 10 Dec 09:00; its own lines already draw its shape)
                // Without its date: the day is the one you will stamp it, so a day printed here was one never had there
                // OUT OF THE WISHLIST BUTTON, AS A STAMP OUT OF STAMP (films 206: it faded in where it lay, from nowhere):
                // from under the Wishlist capsule, cut at the page's top edge, over the same arc as the ink, small to its
                // size and turning to its slot; taken back, the same way in. (Reduce Motion: in and out where it lies)
                let w = size.width
                let half = max((w - 12) / 2, 104)
                let small = min(1, (44 - 16) / max(1, at.size.height), (half - 24) / max(1, at.size.width))
                let from = CGPoint(x: w / 2 + (half + 12) / 2, y: -0.5 * small * at.size.height - 2)
                ZStack(alignment: .topLeading) {
                    Color.clear
                    Image(uiImage: ui)
                        .renderingMode(.template)
                        .resizable()
                        .foregroundStyle(Palette.blue)
                        .opacity(Motion.reduce ? 0.5 * Double(pp.ghost) : 0.5)
                        .frame(width: at.size.width, height: at.size.height)
                        .modifier(StampFlight(travel: Motion.reduce ? 1 : pp.ghost, height: 0, from: from,
                                              to: at.center, turn: at.turn, small: small))
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .allowsHitTesting(false)
            }
        }
    }

    /// the leaf itself, a sheet of glass catching the light as it stands up (none at rest); its free edge lit
    static func sheen(_ angle: Double) -> some View {
        let s = sin(angle * .pi / 180)
        // (lit at least a little from the first degree: a leaf just lifting was invisible, 10 Dec 00:38)
        let edge = angle > 0.5 ? max(0.35, 0.7 * s) : 0
        return Rectangle().fill(Color.white.opacity(0.16 * s))
            .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(edge)).frame(width: 1) }
    }

    /// THE EYE: over the page's middle, nine page widths away (10 Dec: a page turned halfway vanished, and the open
    /// cover was an odd red line; it should feel like a real object): seen from
    /// the spine, as it was, a leaf standing up flattened to a line and was gone, and the open cover was a 1.5 pt red
    /// line drawn for it. Seen from over the middle, as you hold a book, a leaf standing at the spine is a thin wedge
    /// leaning out to the left (its free edge w/16 past the spine, 12% taller; at six widths, w/10 and 20%, it stood
    /// over the capsules above and below as a white slab, 16:44): the cover stands there open, every
    /// turned leaf lands on it, and nothing goes into nothing
    static func eye(_ w: CGFloat) -> CGFloat { w * 9 }
    /// the angle past which the eye sees a standing leaf's back, not its face (tan a = 2d / w)
    static func backFrom(_ w: CGFloat) -> Double { atan(2 * Double(eye(w)) / Double(max(1, w))) * 180 / .pi }
    /// where the leaf's free edge is on the screen at `angle` (0 flat, 90 standing), seen from `d` over the middle
    static func edgeX(width w: CGFloat, angle: Double, d: CGFloat) -> CGFloat {
        let a = angle * .pi / 180
        let z = w * CGFloat(sin(a))
        let x = w * CGFloat(cos(a)) - w / 2
        return max(0, min(w, w / 2 + x / max(0.2, 1 - z / d)))
    }
}

/// THE PAGE UNDER A TURNING LEAF, shown only where the leaf has lifted off it. Animatable, so the edge moves with the
/// leaf frame by frame (worked out in the view's body it took the turn's end at once: the page under showed through the
/// clear leaf from the first frame, page 2's number over page 1's stamps, filmed 10 Dec 00:45)
struct Uncovered: ViewModifier, Animatable {
    var angle: Double
    let d: CGFloat
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }
    func body(content: Content) -> some View {
        content.mask(alignment: .topLeading) {
            GeometryReader { g in
                let x = PassportLeaves.edgeX(width: g.size.width, angle: angle, d: d)
                Rectangle().frame(width: max(0, g.size.width - x)).offset(x: x)
            }
        }
    }
}

/// the leaf's glass catching the light as it stands up, frame by frame with it
struct Sheen: ViewModifier, Animatable {
    var angle: Double
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }
    func body(content: Content) -> some View {
        content.background { PassportLeaves.sheen(angle) }
    }
}

/// A LEAF TURNING about the spine (the page's left edge), its free edge coming toward you as it stands up, in real
/// perspective from `d` away: the same projection edgeX uses, so the page under shows exactly where the leaf has left
struct LeafTurn: GeometryEffect {
    var angle: Double
    let d: CGFloat
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let a = CGFloat(angle * .pi / 180)
        // (x, y) -> rotated about the spine (x = 0): x' = x cos a, z' = x sin a (toward you), then seen from d:
        // the point's distance from the page's middle row scales by d / (d - z')
        var m = CATransform3DIdentity
        m.m11 = cos(a)
        m.m13 = sin(a)
        m.m31 = -sin(a)
        m.m33 = cos(a)
        m.m34 = 0
        var p = CATransform3DIdentity
        p.m34 = -1 / d
        // (turned about the spine first, then seen from over the page's middle: PassportLeaves.eye)
        let toMiddle = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0)
        let back = CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0)
        let t = CATransform3DConcat(CATransform3DConcat(CATransform3DConcat(m, toMiddle), p), back)
        return ProjectionTransform(t)
    }
}

/// A LEAF'S FACE OR ITS BACK, whichever the eye sees at the angle it is drawn at (animatable: one frame, as a real face
/// goes from view)
struct Faces: ViewModifier, Animatable {
    var angle: Double
    let w: CGFloat
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }
    func body(content: Content) -> some View {
        let front = angle < PassportLeaves.backFrom(w)
        ZStack {
            content.opacity(front ? 1 : 0)
            LeafBack().opacity(front ? 0 : 1)
        }
        .transaction { $0.animation = nil }
    }
}

/// A LEAF'S BACK, as the eye sees a leaf standing at the spine: the page's paper, its edges a hairline
struct LeafBack: View {
    // THE SAME PAPER AS THE PAGE, in its shade: standing at the spine it is turned from the light, a touch darker
    // toward the fold (60% white over the night ocean, the open cover stood as a bluish-grey bar beside a neutral
    // page, critic 11 Dec)
    var body: some View {
        Rectangle().fill(LinearGradient(colors: [Color(white: 0.80), Color(white: 0.88)], startPoint: .leading, endPoint: .trailing))
            .opacity(0.94)
            .overlay { Rectangle().strokeBorder(Palette.ink.opacity(0.14), lineWidth: 0.75) }
    }
}

/// THE OUTLINE OF A STAMP'S OWN SHAPE (only the outline: the circle or triangle or square
/// whatever the stamp would be): traced once from its art's ink, the outside edge only, as one closed line
enum StampOutline {
    @MainActor private static var cache: [String: Path] = [:]

    /// the outline in a 1 x 1 box (the art's own proportions are the frame's), scaled to the frame it is drawn in
    @MainActor static func shape(_ id: String, image: UIImage) -> some Shape {
        if cache[id] == nil { cache[id] = trace(image) ?? Path(ellipseIn: CGRect(x: 0, y: 0, width: 1, height: 1)) }
        return UnitPath(path: cache[id]!)
    }

    struct UnitPath: Shape {
        let path: Path
        func path(in r: CGRect) -> Path {
            path.applying(CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: r.width, y: r.height))
        }
    }

    /// the art's alpha at up to 128 px, ink above 10%; the outside flooded in from the border so holes inside the
    /// stamp count as the stamp; the boundary walked once round (Moore neighbour tracing), then thinned to every
    /// second point and smoothed by midpoints
    static func trace(_ ui: UIImage) -> Path? {
        guard let cg = ui.cgImage else { return nil }
        let k = min(1, 128 / CGFloat(max(cg.width, cg.height)))
        let w = max(8, Int(CGFloat(cg.width) * k)), h = max(8, Int(CGFloat(cg.height) * k))
        // one pixel of clear round the edge so the walk can go round anything touching the border
        let W = w + 2, H = h + 2
        var rgba = [UInt8](repeating: 0, count: W * H * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 1, y: 1, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // (the bitmap's first row is the picture's top)
        var ink = [Bool](repeating: false, count: W * H)
        for i in 0 ..< W * H { ink[i] = rgba[i * 4 + 3] > 25 }
        // close small gaps in the ink (a dotted or broken border) by one pixel each way
        var grown = ink
        for y in 1 ..< H - 1 { for x in 1 ..< W - 1 where !ink[y * W + x] {
            if ink[y * W + x - 1] || ink[y * W + x + 1] || ink[(y - 1) * W + x] || ink[(y + 1) * W + x] { grown[y * W + x] = true }
        } }
        // the outside: flooded from the corner
        var outside = [Bool](repeating: false, count: W * H)
        var stack = [0]
        outside[0] = true
        while let i = stack.popLast() {
            let x = i % W, y = i / W
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < W && ny < H {
                let j = ny * W + nx
                if !outside[j] && !grown[j] { outside[j] = true; stack.append(j) }
            }
        }
        func solid(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < W && y < H && !outside[y * W + x] }
        // the first solid pixel, scanning rows
        var start: (Int, Int)?
        outer: for y in 0 ..< H { for x in 0 ..< W where solid(x, y) { start = (x, y); break outer } }
        guard let s = start else { return nil }
        // Moore tracing, clockwise
        let dirs = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
        var pts: [(Int, Int)] = [s]
        var cur = s
        var back = 4 // came from the left
        var guardN = 0
        repeat {
            var found = false
            for k in 1 ... 8 {
                let di = (back + k) % 8
                let n = (cur.0 + dirs[di].0, cur.1 + dirs[di].1)
                if solid(n.0, n.1) {
                    cur = n
                    back = (di + 4) % 8
                    pts.append(n)
                    found = true
                    break
                }
            }
            guardN += 1
            if !found || guardN > 20000 { break }
        } while !(cur.0 == s.0 && cur.1 == s.1) || pts.count < 3
        guard pts.count > 8 else { return nil }
        let thin = stride(from: 0, to: pts.count, by: 2).map { pts[$0] }
        func unit(_ p: (Int, Int)) -> CGPoint {
            CGPoint(x: (CGFloat(p.0) - 1 + 0.5) / CGFloat(w), y: (CGFloat(p.1) - 1 + 0.5) / CGFloat(h))
        }
        let u = thin.map(unit)
        var path = Path()
        let n = u.count
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        path.move(to: mid(u[n - 1], u[0]))
        for i in 0 ..< n { path.addQuadCurve(to: mid(u[i], u[(i + 1) % n]), control: u[i]) }
        path.closeSubpath()
        return path
    }
}

/// A STAMP'S INK GOING ON OR OFF ALONG ONE STRAIGHT EDGE, from its left: `keepLeading` shows the part left of the edge
/// (the ink coming), else the part right of it (the ink going); `cut` is the edge's place, 0 at the left, 1 at the right
struct InkWipe: ViewModifier, Animatable {
    var cut: CGFloat
    let keepLeading: Bool
    var animatableData: CGFloat {
        get { cut }
        set { cut = newValue }
    }
    func body(content: Content) -> some View {
        content.mask {
            GeometryReader { g in
                let w = g.size.width
                let x0 = keepLeading ? 0 : w * cut, x1 = keepLeading ? w * cut : w
                Rectangle().frame(width: max(0, x1 - x0), height: g.size.height * 2).position(x: (x0 + x1) / 2, y: g.size.height / 2)
            }
        }
    }
}

/// A STAMP WIPED FROM ITS PAGE: the page-sized view of one stamp, shown only right of an edge that crosses the stamp
/// from its left along its own turn
struct PageWipe: ViewModifier, Animatable {
    var cut: CGFloat
    let center: CGPoint
    let size: CGSize
    let turn: Double
    var animatableData: CGFloat {
        get { cut }
        set { cut = newValue }
    }
    func body(content: Content) -> some View {
        // (a little past the stamp all round: its ink and its turn's corners stay inside the kept part)
        let w = size.width * 1.2, h = size.height * 1.6
        let x0 = -w / 2 + w * cut
        content.mask {
            Rectangle()
                .frame(width: max(0, w / 2 - x0), height: h)
                .offset(x: (x0 + w / 2) / 2)
                .frame(width: w, height: h)
                .rotationEffect(.degrees(turn))
                .position(center)
        }
    }
}

/// A STAMP'S INK OVER APPLE'S PHOTO OF THE EARTH AT NIGHT (24 Dec: black Istanbul on the glass there was not to be seen):
/// dark turned to light with each ink keeping its hue, black to white and a red to a paler red. By day the photo has
/// pale sand and lime in it, where the pale inks went under and the real ones read
struct PhotoInk: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.colorInvert().hueRotation(.degrees(180)) } else { content }
    }
}
