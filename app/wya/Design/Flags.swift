import SwiftUI
import UIKit

@MainActor
enum Flags {
    private static let pack = load("flags-round")
    /// THE SQUARE AND 4:3 FLAGS AS VECTORS (Part 17.4 D14: no flag ships as a raster): one PDF each in
    /// flags-vector.wyaf (head {: {id: [offset, length]}, "wide": {...}}; tools/flags-vector-*.py), drawn by iOS
    /// itself at the size a row asks for and kept; never rounded, never in a box. The old 132-pixel square pack
    /// answers only if the vector pack is missing.
    private static let vectorPack: (square: [String: [Int]], wide: [String: [Int]], data: Data, base: Int)? = {
        guard let url = Bundle.main.url(forResource: "flags-vector", withExtension: "wyaf"),
              let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 12,
              d.prefix(4) == Data("WYAF".utf8) else { return nil }
        let hl = Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) })
        guard 12 + hl <= d.count,
              let head = try? JSONSerialization.jsonObject(with: d.subdata(in: 12 ..< 12 + hl)) as? [String: Any],
              let sq = head["square"] as? [String: [Int]], let wide = head["wide"] as? [String: [Int]] else { return nil }
        #if DEBUG
        NSLog("wya flags: vector pack, %d square, %d 4:3", sq.count, wide.count)
        #endif
        return (sq, wide, d, 12 + hl)
    }()
    private static let squarePack = load("flags-square")
    private static var squareCache: [String: Image] = [:]
    private static var wideCache: [String: Image] = [:]

    /// the place's square flag, or nil if there is none
    static func square(_ id: String) -> Image? {
        if let i = squareCache[id] { return i }
        if let v = vectorPack, let e = v.square[id], let ui = draw(v.data, v.base, e, side) {
            let img = Image(uiImage: ui)
            squareCache[id] = img
            return img
        }
        guard let p = squarePack, let e = p.index[id], e.count == 2 else { return nil }
        let s = p.base + e[0]
        guard s + e[1] <= p.data.count, let ui = UIImage(data: p.data.subdata(in: s ..< s + e[1]), scale: 3) else { return nil }
        let img = Image(uiImage: ui)
        squareCache[id] = img
        return img
    }

    /// A ROW'S FLAG: the flag at 4:3, its real shape as near as one size can be (the square pack cut the Union Jack's
    /// and the stars' layouts and could not hold Nepal); the square only where there is no 4:3 one. Circles and
    /// covers keep the square, which they fill.
    static func row(_ id: String) -> Image? { wide(id) ?? square(id) }
    /// a flag that fills its rectangle, so a hairline at its edge follows its own shape; Nepal's pennants do not, and a
    /// rectangle drawn round them is a box of nothing (14 Sep: a grey outline of a normal flag with Nepal inside it)
    static func edged(_ id: String) -> Bool { id.lowercased() != "np" }

    /// the place's 4:3 flag (pages, Part 16; cards, Part 7), or nil if there is none
    static func wide(_ id: String) -> Image? {
        if let i = wideCache[id] { return i }
        guard let v = vectorPack, let e = v.wide[id], let ui = draw(v.data, v.base, e, CGSize(width: 64, height: 48)) else { return nil }
        let img = Image(uiImage: ui)
        wideCache[id] = img
        return img
    }

    /// the place's 4:3 flag as a picture (a page's ground reads its colours from it)
    static func wideImage(_ id: String) -> UIImage? {
        guard let v = vectorPack, let e = v.wide[id] else { return nil }
        return draw(v.data, v.base, e, CGSize(width: 64, height: 48))
    }

    /// A FLAG AS A LIST'S COVER, drawn at the cover's own size: on a square the square flag (made to be filled); on a
    /// wide cover the whole 4:3 flag at the cover's height, its own edges carried out to the sides (as the circles'
    /// margins), so nothing of it is cut: filled and cropped, Japan's disc lost its top and bottom (2 Dec)
    static func cover(_ id: String, size: CGSize, wide: Bool) -> UIImage? {
        guard let v = vectorPack, size.width > 1, size.height > 1 else { return nil }
        let key = "\(id) \(wide) \(Int(size.width)) \(Int(size.height))"
        if let i = coverCache[key] { return i }
        var ui: UIImage?
        if wide, let e = v.wide[id] {
            ui = drawExtended(v.data, v.base, e, size)
        } else if let e = v.square[id] ?? v.wide[id] {
            let s = max(size.width, size.height)
            ui = draw(v.data, v.base, e, CGSize(width: s, height: s))
        }
        if let ui { coverCache[key] = ui }
        return ui
    }
    /// the 4:3 page at the size's height in the middle, its left and right edge strips (0.5% of it) stretched out to
    /// the sides (a cover narrower than 4:3: the flag at the full width, cut evenly top and bottom)
    nonisolated private static func drawExtended(_ d: Data, _ base: Int, _ e: [Int], _ size: CGSize) -> UIImage? {
        guard e.count == 2, base + e[0] + e[1] <= d.count,
              let provider = CGDataProvider(data: d.subdata(in: base + e[0] ..< base + e[0] + e[1]) as CFData),
              let doc = CGPDFDocument(provider), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        var fh = size.height, fw = fh * box.width / box.height
        if fw > size.width { fw = size.width; fh = fw * box.height / box.width }
        let x0 = (size.width - fw) / 2, y0 = (size.height - fh) / 2
        let eps: CGFloat = 0.005, o: CGFloat = 1
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let c = ctx.cgContext
            c.interpolationQuality = .high
            func piece(_ u0: CGFloat, _ u1: CGFloat, into r: CGRect) {
                guard r.width > 0.01, r.height > 0.01 else { return }
                c.saveGState()
                c.clip(to: r)
                let sx = r.width / ((u1 - u0) * box.width), sy = r.height / box.height
                c.translateBy(x: r.minX - u0 * box.width * sx, y: r.minY)
                c.translateBy(x: 0, y: box.height * sy)
                c.scaleBy(x: sx, y: -sy)
                c.translateBy(x: -box.minX, y: -box.minY)
                c.drawPDFPage(page)
                c.restoreGState()
            }
            if x0 > 0 {
                piece(0, eps, into: CGRect(x: 0, y: y0, width: x0 + o, height: fh))
                piece(1 - eps, 1, into: CGRect(x: x0 + fw - o, y: y0, width: x0 + o, height: fh))
            }
            piece(0, 1, into: CGRect(x: x0, y: y0, width: fw, height: fh))
        }
    }
    private static var coverCache: [String: UIImage] = [:]

    /// rows draw flags at 28 pt; drawn at 32 so they stay sharp a little above that
    nonisolated private static let side = CGSize(width: 32, height: 32)

    /// THE ROWS' FLAGS DRAWN AHEAD, in the background (the Stamped list's rows then never wait on a PDF; drawing 34 on
    /// the main thread as the list opened cost a 220 ms hitch)
    /// the rows' 4:3 flags drawn ahead, in the background (as `prewarm` for the squares)
    static func prewarmRows(_ ids: [String]) {
        guard let v = vectorPack else { return }
        let data = v.data, base = v.base
        let jobs = ids.compactMap { id in v.wide[id].map { (id, $0) } }.filter { wideCache[$0.0] == nil }
        guard !jobs.isEmpty else { return }
        Task.detached(priority: .utility) {
            var done: [(String, UIImage)] = []
            for (id, e) in jobs { autoreleasepool { if let ui = Flags.draw(data, base, e, CGSize(width: 64, height: 48)) { done.append((id, ui)) } } }
            let drawn = done
            await MainActor.run { for (id, ui) in drawn where wideCache[id] == nil { wideCache[id] = Image(uiImage: ui) } }
        }
    }

    static func prewarm(_ ids: [String]) {
        guard let v = vectorPack else { return }
        let data = v.data, base = v.base
        let jobs = ids.compactMap { id in v.square[id].map { (id, $0) } }.filter { squareCache[$0.0] == nil }
        guard !jobs.isEmpty else { return }
        Task.detached(priority: .utility) {
            var done: [(String, UIImage)] = []
            for (id, e) in jobs { autoreleasepool { if let ui = Flags.draw(data, base, e, Flags.side) { done.append((id, ui)) } } }
            let drawn = done
            await MainActor.run { for (id, ui) in drawn where squareCache[id] == nil { squareCache[id] = Image(uiImage: ui) } }
        }
    }

    /// an emblem flag for the circle: the square at s, its middle moved by 0.3 of the emblem's offset from the middle
    /// (as the round pack), and the margins filled by the page's own edge strips (0.5% of it) stretched across them
    nonisolated private static func drawShifted(_ d: Data, _ base: Int, _ e: [Int], _ n: CGFloat, _ m: (x: CGFloat, y: CGFloat, s: CGFloat)) -> UIImage? {
        guard e.count == 2, base + e[0] + e[1] <= d.count,
              let provider = CGDataProvider(data: d.subdata(in: base + e[0] ..< base + e[0] + e[1]) as CFData),
              let doc = CGPDFDocument(provider), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let w = m.s * n
        let x0 = (0.5 - 0.3 * (m.x - 0.5) - 0.5 * m.s) * n, y0 = (0.5 - 0.3 * (m.y - 0.5) - 0.5 * m.s) * n
        let eps: CGFloat = 0.005
        return UIGraphicsImageRenderer(size: CGSize(width: n, height: n)).image { ctx in
            let c = ctx.cgContext
            /// the page's part u0...u1 (0...1 across, v from the top) drawn into the rectangle r
            func piece(_ u0: CGFloat, _ u1: CGFloat, _ v0: CGFloat, _ v1: CGFloat, into r: CGRect) {
                guard r.width > 0.01, r.height > 0.01 else { return }
                c.saveGState()
                c.clip(to: r)
                let sx = r.width / ((u1 - u0) * box.width), sy = r.height / ((v1 - v0) * box.height)
                // page y is up: v (from the top) = 1 - (y - minY) / height
                c.translateBy(x: r.minX - u0 * box.width * sx, y: r.minY - v0 * box.height * sy)
                c.translateBy(x: 0, y: box.height * sy)
                c.scaleBy(x: sx, y: -sy)
                c.translateBy(x: -box.minX, y: -box.minY)
                c.drawPDFPage(page)
                c.restoreGState()
            }
            let x1 = x0 + w, y1 = y0 + w
            // each margin reaches 1 pt under the flag (drawn last, over them), so no seam shows where they meet
            let o: CGFloat = 1
            let L = CGRect(x: 0, y: y0, width: max(0, x0 + o), height: w), R = CGRect(x: x1 - o, y: y0, width: max(0, n - x1 + o), height: w)
            let T = CGRect(x: x0, y: 0, width: w, height: max(0, y0 + o)), B = CGRect(x: x0, y: y1 - o, width: w, height: max(0, n - y1 + o))
            piece(0, eps, 0, 1, into: L); piece(1 - eps, 1, 0, 1, into: R)
            piece(0, 1, 0, eps, into: T); piece(0, 1, 1 - eps, 1, into: B)
            piece(0, eps, 0, eps, into: CGRect(x: 0, y: 0, width: max(0, x0 + o), height: max(0, y0 + o)))
            piece(1 - eps, 1, 0, eps, into: CGRect(x: x1 - o, y: 0, width: max(0, n - x1 + o), height: max(0, y0 + o)))
            piece(0, eps, 1 - eps, 1, into: CGRect(x: 0, y: y1 - o, width: max(0, x0 + o), height: max(0, n - y1 + o)))
            piece(1 - eps, 1, 1 - eps, 1, into: CGRect(x: x1 - o, y: y1 - o, width: max(0, n - x1 + o), height: max(0, n - y1 + o)))
            piece(0, 1, 0, 1, into: CGRect(x: x0, y: y0, width: w, height: w))
        }
    }

    /// one PDF of the pack drawn at a size (points, at the screen's scale), its page filling it
    nonisolated private static func draw(_ d: Data, _ base: Int, _ e: [Int], _ size: CGSize) -> UIImage? {
        guard e.count == 2, base + e[0] + e[1] <= d.count,
              let provider = CGDataProvider(data: d.subdata(in: base + e[0] ..< base + e[0] + e[1]) as CFData),
              let doc = CGPDFDocument(provider), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let r = UIGraphicsImageRenderer(size: size)
        return r.image { ctx in
            let c = ctx.cgContext
            // PDF space is y-up: flip, then scale the page's box onto the size
            c.translateBy(x: 0, y: size.height)
            c.scaleBy(x: size.width / box.width, y: -size.height / box.height)
            c.translateBy(x: -box.minX, y: -box.minY)
            c.interpolationQuality = .high
            c.drawPDFPage(page)
        }
    }

    private static func load(_ name: String) -> (index: [String: [Int]], data: Data, base: Int)? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wyaf"),
              let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 12,
              d.prefix(4) == Data("WYAF".utf8) else { return nil }
        let hl = Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) })
        guard 12 + hl <= d.count,
              let head = try? JSONSerialization.jsonObject(with: d.subdata(in: 12 ..< 12 + hl)) as? [String: Any],
              let flags = head["flags"] as? [String: [Int]] else { return nil }
        return (flags, d, 12 + hl)
    }
    private static var cache: [String: Image] = [:]
    /// every flag in the pack (for the review sheet)
    static var ids: [String] { pack.map { Array($0.index.keys) } ?? [] }

    /// THE EMBLEMS A CIRCLE WOULD CUT (the same 12 as the round pack, tools/flags-render.py E): these square designs
    /// carry their emblem near a corner, so the flag is drawn smaller (s) and pulled toward its emblem (x, y on the
    /// square), and its edges are carried outward to fill the circle: each edge's own thin strip of the vector drawn
    /// stretched across the margin, so nothing is a picture
    private static let emblem: [String: (x: CGFloat, y: CGFloat, s: CGFloat)] = [
        "om": (0.17, 0.17, 0.74), "mt": (0.14, 0.14, 0.78), "uy": (0.22, 0.22, 0.82), "fj": (0.74, 0.6, 0.8),
        "bm": (0.74, 0.55, 0.82), "fk": (0.72, 0.55, 0.84), "gs": (0.72, 0.55, 0.84), "ms": (0.74, 0.5, 0.84),
        "tc": (0.74, 0.55, 0.84), "ky": (0.74, 0.55, 0.84), "ai": (0.74, 0.5, 0.84), "vg": (0.74, 0.55, 0.84)]

    /// the place's round flag (square; the caller cuts the circle), or nil if there is none: the square vector, or for
    /// the 12 emblem flags the shifted one; the old PNG pack only if the vector pack is missing
    static func round(_ id: String) -> Image? {
        if let i = cache[id] { return i }
        if let v = vectorPack, let e = v.square[id] {
            let ui: UIImage?
            if let m = emblem[id] { ui = drawShifted(v.data, v.base, e, side.width, m) } else { ui = draw(v.data, v.base, e, side) }
            if let ui { let img = Image(uiImage: ui); cache[id] = img; return img }
        }
        guard let p = pack, let e = p.index[id], e.count == 2 else { return nil }
        let s = p.base + e[0]
        guard s + e[1] <= p.data.count, let ui = UIImage(data: p.data.subdata(in: s ..< s + e[1]), scale: 3) else { return nil }
        let img = Image(uiImage: ui)
        cache[id] = img
        return img
    }
}

/// THE APP'S ONE FLAG: the square flag in a rounded square, its corner the Stamped list's (10 at 44), at every size,
/// with a hairline at its edge so a flag with white in it keeps its shape on white glass. One shape across
/// the app: the search, Regions, Upload, map settings and onboarding rows had 4:3 rectangles beside the lists' rounded
/// squares (four flag looks).
struct FlagSquare: View {
    let id: String?
    var side: CGFloat = 28
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 10 / 44, style: .continuous)
        Group {
            if let id, let f = Flags.square(id.lowercased()) { f.resizable().interpolation(.high).scaledToFill() } else { Color.clear }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay { if let id, Flags.square(id.lowercased()) != nil { shape.strokeBorder(Palette.ink.opacity(0.12), lineWidth: 0.5) } }
        .accessibilityHidden(true)
    }
}

/// two countries' flags in one flag's place (a sight on a border): each one's hoist half, the first's on the left, a
/// hairline of white between, in the one rounded square
struct FlagPair: View {
    let ids: [String]
    var side: CGFloat = 22
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 10 / 44, style: .continuous)
        let a = ids.first.flatMap { Flags.square($0.lowercased()) }, b = ids.count > 1 ? Flags.square(ids[1].lowercased()) : nil
        ZStack {
            if let a { a.resizable().interpolation(.high).frame(width: side, height: side).mask(alignment: .leading) { Rectangle().frame(width: side / 2) } }
            if let b { b.resizable().interpolation(.high).frame(width: side, height: side).offset(x: side / 2).mask(alignment: .trailing) { Rectangle().frame(width: side / 2) } }
            Rectangle().fill(Palette.white).frame(width: 1)
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Palette.ink.opacity(0.12), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}
