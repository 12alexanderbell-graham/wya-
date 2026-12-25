import SwiftUI
import UIKit
import simd

/// FLAT RELIEF BADGES: a region's badge is its real terrain, shaded as a printed relief map lit from the north-west
/// and cut to its own shape, in its level's colour; a number's badge is a flat disc with the number printed on it. No
/// metal, no depth, no bevel, no studio light.
nonisolated enum BadgeFlat {
    /// the world's heights, the map's own picture (5400 by 2700, four minutes of arc a point), read once
    static let relief: Relief? = try? Relief.load()

    /// what a picture is cut from, worked out on the main actor and handed over whole
    struct Plan: Sendable {
        enum Plane: Sendable {
            /// the map's own Equal Earth units (x right, y down), inside `box` (x0, y0, x1, y1)
            case equalEarth(box: SIMD4<Double>)
            /// seen from straight above the North Pole down to `edge` degrees of latitude, 0° at the bottom
            case pole(edge: Double)
            /// the whole Earth seen from far off, over this latitude and longitude (a count badge's coin)
            case globe(lat: Double, lon: Double)
        }
        var plane: Plane
        /// the outline in the plane's 0...1 box (y down); none for the pole's disc
        var rings: [[CGPoint]] = []
        var aspect: CGFloat = 1
        /// the sea shaded too (a sea's own badge, the Arctic); otherwise only the land shows
        var sea = false
        /// a map tile with rounded corners round the box (a range, a sea: their outlines are too rough to cut to; the map
        /// of the place reads), not cut to the rings
        var tile = false
        var above: Double?
        /// A COIN (2 Dec): the sea the level's flat middle colour, the land's relief raised in it at half strength, so a
        /// number printed on it still reads
        var coin = false
    }

    // MARK: the level's inks

    /// light, middle and deep of the level, the relief's shade running between them (the diamond as ice: white
    /// alone showed no relief at all)
    static func ramp(_ level: BadgeLevel) -> (light: SIMD3<Double>, body: SIMD3<Double>, deep: SIMD3<Double>) {
        func c(_ hex: UInt32) -> SIMD3<Double> {
            SIMD3(Double((hex >> 16) & 0xff), Double((hex >> 8) & 0xff), Double(hex & 0xff)) / 255
        }
        switch level {
        case .lime: return (c(0xf6ffb8), c(0xc9df2a), c(0x5d6e06))
        case .blue: return (c(0xd2f2ff), c(0x5b9cf5), c(0x1c3d96))
        case .silver: return (c(0xfafbfc), c(0xaeb3bb), c(0x474d57))
        case .gold: return (c(0xfdf1c9), c(0xd2a83c), c(0x6e4c08))
        case .diamond: return (c(0xffffff), c(0xcfdcea), c(0x5f7590))
        }
    }

    // MARK: heights

    /// metres at a longitude and latitude (the sea's depth below nought), read between the picture's points
    /// each kept byte as metres, up and down (worked out once, not four times for every dot of a picture)
    nonisolated static let rise = (0 ..< 256).map { 150 * expm1(Double($0) / 255 * log1p(5000.0 / 150)) }
    nonisolated static let fall = (0 ..< 256).map { $0 == 0 ? 0 : -25 * expm1(Double($0) / 255 * log1p(6000.0 / 25)) }
    static func height(_ r: Relief, _ b: UnsafeRawBufferPointer, lon: Double, lat: Double) -> Double {
        let w = r.width, h = r.height
        var x = (lon + 180) / 360 * Double(w) - 0.5
        let y = min(Double(h) - 1.001, max(0, (90 - lat) / 180 * Double(h) - 0.5))
        x = x.truncatingRemainder(dividingBy: Double(w)); if x < 0 { x += Double(w) }
        let x0 = Int(x), y0 = Int(y), fx = x - Double(x0), fy = y - Double(y0)
        let x1 = (x0 + 1) % w, y1 = min(h - 1, y0 + 1)
        func at(_ px: Int, _ py: Int) -> Double {
            let i = (py * w + px) * 2
            return b[i + 1] > 0 ? rise[Int(b[i + 1])] : fall[Int(b[i])]
        }
        let a = at(x0, y0) * (1 - fx) + at(x1, y0) * fx
        let c = at(x0, y1) * (1 - fx) + at(x1, y1) * fx
        return a * (1 - fy) + c * fy
    }

    // MARK: the picture

    /// the badge drawn at `px` square (its content within the middle, a little room round it)
    /// the lines of the earth a count badge is about: a parallel (lat) or a meridian (lon)
    static func lines(_ id: String) -> [(lat: Double?, lon: Double?)] {
        switch id {
        case "equator": [(0, nil)]
        case "the-tropics": [(23.44, nil), (-23.44, nil)]
        case "four-hemispheres": [(0, nil), (nil, 0), (nil, 180)]
        default: []
        }
    }
    static func render(_ plan: Plan?, number: String?, face: (id: String, turn: Double)? = nil, swirl: Bool, level: BadgeLevel, px: Int, scale: CGFloat) -> UIImage? {
        guard px > 8, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let inks = ramp(level)
        func cg(_ v: SIMD3<Double>, _ a: Double = 1) -> CGColor { CGColor(srgbRed: v.x, green: v.y, blue: v.z, alpha: a) }
        let side = CGFloat(px), pad = side * 0.06
        // (CoreGraphics' y is up: the plans' y is down, turned once here)
        ctx.translateBy(x: 0, y: side); ctx.scaleBy(x: 1, y: -1)

        if let plan, let picture = shaded(plan, inks: inks, px: px) {
            // the content's rectangle, its own width to height kept
            let room = side - 2 * pad
            let w = plan.aspect >= 1 ? room : room * plan.aspect, h = plan.aspect >= 1 ? room / plan.aspect : room
            let frame = CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h)
            ctx.saveGState()
            let path = CGMutablePath()
            if case .pole = plan.plane {
                path.addEllipse(in: frame)
            } else if plan.tile {
                // (a sea's window has the app's capsule ends, 25 Nov: a hard rounded rectangle, the Mediterranean,
                // stood among the circles and the land's own shapes as the one box on the page)
                let r = min(frame.width, frame.height) / 2
                path.addRoundedRect(in: frame, cornerWidth: r, cornerHeight: r)
            } else {
                for r in plan.rings where r.count > 2 {
                    path.addLines(between: r.map { CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height) })
                    path.closeSubpath()
                }
            }
            ctx.addPath(path); ctx.clip()
            // (drawn with y down, as it was shaded)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: frame.maxY + frame.minY); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(picture, in: frame)
            ctx.restoreGState()
            ctx.restoreGState()
        } else if swirl {
            // the streak's sun, flat in the level's middle colour
            let p = BadgeOutline.swirl.applying(CGAffineTransform(translationX: 0.5, y: 0.5)
                .concatenating(CGAffineTransform(scaleX: side - 2 * pad, y: -(side - 2 * pad)))
                .concatenating(CGAffineTransform(translationX: pad, y: side - pad)))
            ctx.addPath(p.cgPath); ctx.setFillColor(cg(inks.body)); ctx.fillPath()
        } else {
            // a disc, flat, its number printed in black (the app's ink)
            let disc = CGRect(x: pad, y: pad, width: side - 2 * pad, height: side - 2 * pad)
            if level == .diamond { cut(ctx, disc, inks: inks) } else {
                ctx.setFillColor(cg(inks.body)); ctx.fillEllipse(in: disc)
                // THE EARTH STRUCK ON IT (2 Dec: the count badges were plain discs beside the regions' relief, two
                // families on one page): the whole globe's relief in the level's colours, each badge turned to its own
                // side of the world
                let lines = face.map { Self.lines($0.id) } ?? []
                // (a count badge: the side of the world its place on the page gives it, BadgeForm.turn)
                let turn = face?.turn ?? [-100.0, -60, 15, 40, 80, 115, 140][abs((number ?? "").unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }) % 7]
                if let globe = shaded(Plan(plane: .globe(lat: 18, lon: turn), aspect: 1, sea: true, coin: true), inks: inks, px: px) {
                    ctx.saveGState(); ctx.addEllipse(in: disc); ctx.clip()
                    ctx.translateBy(x: 0, y: disc.maxY + disc.minY); ctx.scaleBy(x: 1, y: -1)
                    ctx.draw(globe, in: disc)
                    ctx.restoreGState()
                }
                // ITS LINES OF THE EARTH, in the app's ink, on the globe's near side only
                if !lines.isEmpty {
                    let p0 = 18.0 * .pi / 180, l0 = turn * .pi / 180, r = disc.width / 2
                    // (a point and how squarely it faces us: a line painted on the ball thins as it turns away, so it
                    // meets the rim as a hair, not a hook of full width)
                    func at(_ lat: Double, _ lon: Double) -> (CGPoint, Double)? {
                        let la = lat * .pi / 180, lo = lon * .pi / 180 - l0
                        let facing = sin(p0) * sin(la) + cos(p0) * cos(la) * cos(lo)
                        guard facing >= 0 else { return nil }
                        let x = cos(la) * sin(lo), y = cos(p0) * sin(la) - sin(p0) * cos(la) * cos(lo)
                        return (CGPoint(x: disc.midX + x * r, y: disc.midY - y * r), facing)
                    }
                    let width = max(1, disc.width * 0.018)
                    ctx.saveGState(); ctx.addEllipse(in: disc); ctx.clip()
                    ctx.setStrokeColor(UIColor.black.cgColor); ctx.setLineCap(.round)
                    for l in lines {
                        var last: (CGPoint, Double)?
                        for k in 0 ... 720 {
                            let t = Double(k) / 2
                            let now = l.lat != nil ? at(l.lat!, t - 180) : at(t / 2 - 90, l.lon ?? 0)
                            if let a = last, let b = now {
                                ctx.setLineWidth(width * min(1, ((a.1 + b.1) / 2).squareRoot() * 1.15))
                                ctx.move(to: a.0); ctx.addLine(to: b.0); ctx.strokePath()
                            }
                            last = now
                        }
                    }
                    ctx.restoreGState()
                }
            }
            // (the text upright: the context is turned for the plans' y down)
            ctx.saveGState(); ctx.translateBy(x: 0, y: side); ctx.scaleBy(x: 1, y: -1)
            defer { ctx.restoreGState() }
            if let all = number, !all.isEmpty {
                // (a unit, after a line break, printed under the number a third its size in the 50% ink)
                let parts = all.split(separator: "\n", maxSplits: 1).map(String.init)
                let number = parts[0], unit = parts.count > 1 ? parts[1] : nil
                // ONE SIZE AND ONE SMALLER: a number is never shrunk by its length as far as it needs. Up to three
                // characters at one size; longer, one smaller size, which holds a five-digit number across the face
                let size = side * (number.count <= 3 ? 0.34 : 0.22) * (level == .diamond ? 0.84 : 1)
                func font(_ size: CGFloat) -> UIFont {
                    let base = UIFont.systemFont(ofSize: size, weight: .semibold)
                    return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
                }
                let text = NSAttributedString(string: number, attributes: [.font: font(size), .foregroundColor: UIColor.black])
                let line = CTLineCreateWithAttributedString(text)
                let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                if let unit {
                    let us = max(side * 0.1, size * 0.45)
                    let u = CTLineCreateWithAttributedString(NSAttributedString(string: unit, attributes: [
                        .font: font(us), .foregroundColor: UIColor.black.withAlphaComponent(0.5)]))
                    let ub = CTLineGetBoundsWithOptions(u, .useGlyphPathBounds)
                    // the pair centred as one block: the number over the unit, a fifth of the number's size between
                    let gap = size * 0.2
                    let total = bounds.height + gap + ub.height
                    let top = side / 2 + total / 2
                    ctx.textPosition = CGPoint(x: side / 2 - bounds.midX, y: top - bounds.maxY)
                    CTLineDraw(line, ctx)
                    ctx.textPosition = CGPoint(x: side / 2 - ub.midX, y: top - bounds.height - gap - ub.maxY)
                    CTLineDraw(u, ctx)
                } else {
                    ctx.textPosition = CGPoint(x: side / 2 - bounds.midX, y: side / 2 - bounds.midY)
                    CTLineDraw(line, ctx)
                }
            }
        }
        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out, scale: scale, orientation: .up)
    }

    /// THE DIAMOND'S DISC, CUT (the level read as a pale grey disc): a brilliant seen from above, still flat. An octagon table in the middle for the number,
    /// eight star facets round it, eight kites out to the girdle and sixteen girdle facets, each one flat tone of the
    /// level's ice, lighter where it faces the north-west light, with fine white seams between them. No gradient, no shine.
    static func cut(_ ctx: CGContext, _ disc: CGRect, inks: (light: SIMD3<Double>, body: SIMD3<Double>, deep: SIMD3<Double>)) {
        let c = CGPoint(x: disc.midX, y: disc.midY), R = disc.width / 2
        let tableR = R * 0.64, starR = R * 0.84
        func at(_ deg: Double, _ r: CGFloat) -> CGPoint {
            CGPoint(x: c.x + CGFloat(cos(deg * .pi / 180)) * r, y: c.y + CGFloat(sin(deg * .pi / 180)) * r)
        }
        // (y runs down here: the light from the top left is the direction (-1, -1))
        func tone(_ deg: Double, _ lift: Double = 0) -> CGColor {
            let face = cos((deg - 225) * .pi / 180)           // 1 facing the light, -1 away
            let t = min(1, max(0, 0.42 - 0.34 * face - lift))  // 0 light ... 1 deep
            let v = t < 0.5 ? inks.light + (inks.body - inks.light) * (t * 2) : inks.body + (inks.deep - inks.body) * ((t - 0.5) * 2)
            return CGColor(srgbRed: v.x, green: v.y, blue: v.z, alpha: 1)
        }
        func fill(_ pts: [CGPoint], _ col: CGColor) {
            ctx.beginPath(); ctx.addLines(between: pts); ctx.closePath(); ctx.setFillColor(col); ctx.fillPath()
        }
        ctx.saveGState()
        ctx.addEllipse(in: disc); ctx.clip()
        ctx.setFillColor(tone(45)); ctx.fill(disc)
        let seams = CGMutablePath()
        for k in 0 ..< 8 {
            let a = Double(k) * 45                // a star's point
            let tPrev = at(a - 22.5, tableR), tNext = at(a + 22.5, tableR)
            let s = at(a, starR), sNext = at(a + 45, starR)
            // two girdle facets under the star, split at the star's own direction; each half its own tone
            let left = [s] + (0 ... 6).map { at(a - 22.5 + Double($0) * 22.5 / 6, R * 1.02) }
            let right = [s] + (0 ... 6).map { at(a + Double($0) * 22.5 / 6, R * 1.02) }
            fill(left, tone(a - 11, 0.06)); fill(right, tone(a + 11, -0.06))
            // the kite from the table's corner out to the girdle
            let g = at(a + 22.5, R * 1.02)
            fill([tNext, s, g, sNext], tone(a + 22.5, 0.04))
            // the star facet on the table's edge
            fill([tPrev, tNext, s], tone(a, -0.12))
            seams.addLines(between: [tPrev, s, tNext]); seams.addLines(between: [s, g, sNext])
            seams.move(to: s); seams.addLine(to: at(a, R * 1.02))
            seams.move(to: tNext); seams.addLine(to: g)
        }
        // the table: the lightest, so the number reads on it
        let table = (0 ..< 8).map { at(Double($0) * 45 + 22.5, tableR) }
        fill(table, CGColor(srgbRed: inks.light.x * 0.97, green: inks.light.y * 0.985, blue: inks.light.z, alpha: 1))
        seams.addLines(between: table + [table[0]])
        ctx.addPath(seams)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.75)); ctx.setLineWidth(max(1, disc.width * 0.006))
        ctx.setLineJoin(.round); ctx.strokePath()
        ctx.restoreGState()
    }

    /// the relief of a plan's box as a picture (y down): every point's height read through the plane, shaded from the
    /// north-west, in the level's ramp; the sea flat and pale where it is shown, nothing where it is not
    static func shaded(_ plan: Plan, inks: (light: SIMD3<Double>, body: SIMD3<Double>, deep: SIMD3<Double>), px: Int) -> CGImage? {
        guard let r = relief else { return nil }
        let room = Double(px) * 0.88
        let w = max(8, Int(plan.aspect >= 1 ? room : room * Double(plan.aspect)))
        let h = max(8, Int(plan.aspect >= 1 ? room / Double(plan.aspect) : room))
        // each point's longitude and latitude, and the metres one point spans
        var lonlat = [SIMD2<Double>](repeating: SIMD2(.nan, .nan), count: w * h)
        let metres: Double
        switch plan.plane {
        case .equalEarth(let box):
            for j in 0 ..< h {
                for i in 0 ..< w {
                    let x = box.x + (box.z - box.x) * (Double(i) + 0.5) / Double(w)
                    let y = box.y + (box.w - box.y) * (Double(j) + 0.5) / Double(h)
                    let g = EqualEarth.unproject(SIMD2(x, y))
                    lonlat[j * w + i] = SIMD2(g.lon, g.lat)
                }
            }
            // (1,000 map units are the equator's 40,075 km)
            metres = (box.z - box.x) / Double(w) * 40_075_000 / 1000
        case .pole(let edge):
            let reach = 90 - edge
            for j in 0 ..< h {
                for i in 0 ..< w {
                    let u = (Double(i) + 0.5) / Double(w) * 2 - 1, v = (Double(j) + 0.5) / Double(h) * 2 - 1
                    let d = (u * u + v * v).squareRoot()
                    guard d <= 1.02 else { continue }
                    lonlat[j * w + i] = SIMD2(atan2(u, v) * 180 / .pi, 90 - d * reach)
                }
            }
            metres = reach * 111_320 * 2 / Double(w)
        case .globe(let lat0, let lon0):
            // (the orthographic view turned back: each point of the disc to the place under it)
            let p0 = lat0 * .pi / 180
            for j in 0 ..< h {
                for i in 0 ..< w {
                    let u = (Double(i) + 0.5) / Double(w) * 2 - 1, v = 1 - (Double(j) + 0.5) / Double(h) * 2
                    let rho = (u * u + v * v).squareRoot()
                    guard rho <= 1 else { continue }
                    if rho < 1e-9 { lonlat[j * w + i] = SIMD2(lon0, lat0); continue }
                    let c = asin(rho)
                    let lat = asin(cos(c) * sin(p0) + v * sin(c) * cos(p0) / rho)
                    let lon = lon0 * .pi / 180 + atan2(u * sin(c), rho * cos(c) * cos(p0) - v * sin(c) * sin(p0))
                    lonlat[j * w + i] = SIMD2(lon * 180 / .pi, lat * 180 / .pi)
                }
            }
            metres = 12_742_000 / Double(w)
        }
        var z = [Double](repeating: .nan, count: w * h)
        r.bytes.withUnsafeBytes { b in
            for k in 0 ..< w * h where !lonlat[k].x.isNaN { z[k] = height(r, b, lon: lonlat[k].x, lat: lonlat[k].y) }
        }
        // NO FACETS WHEN ZOOMED PAST THE DATA: a range's badge spans a few of the world picture's points per cell,
        // and the heights between them are flat planes, so the light drew the cells as blocks (the Alps at 300 pt a
        // pile of square lumps). Smoothed over about one cell first, the folds stay and the blocks go
        let cell = 40_075_000 / Double(r.width)
        let reach = Int((cell / metres / 2).rounded())
        if reach >= 1 {
            for pass in 0 ..< 2 {
                var out = z
                for j in 0 ..< h {
                    for i in 0 ..< w {
                        let k = j * w + i
                        guard !z[k].isNaN else { continue }
                        var sum = 0.0, n = 0.0
                        for d in -reach ... reach {
                            let ii = pass == 0 ? i + d : i, jj = pass == 0 ? j : j + d
                            guard ii >= 0, ii < w, jj >= 0, jj < h else { continue }
                            let v = z[jj * w + ii]
                            if !v.isNaN { sum += v; n += 1 }
                        }
                        out[k] = sum / n
                    }
                }
                z = out
            }
        }
        // (the relief drawn steeper the wider the badge's land: a range shows its folds, a continent its mountains)
        let lift = min(30, max(4, metres / 420))
        let light = simd_normalize(SIMD3<Double>(-1, -1, 1.35))
        var px8 = [UInt8](repeating: 0, count: w * h * 4)
        for j in 0 ..< h {
            for i in 0 ..< w {
                let k = j * w + i
                let e = z[k]
                guard !e.isNaN else { continue }
                func at(_ a: Int, _ b: Int) -> Double {
                    let ii = min(w - 1, max(0, a)), jj = min(h - 1, max(0, b))
                    let v = z[jj * w + ii]; return v.isNaN ? e : v
                }
                let land = e > 0 || !plan.sea
                // the sea's floor in a whisper of the land's relief
                let gain = land ? lift : lift * 0.12
                let dx = (at(i + 1, j) - at(i - 1, j)) / (2 * metres) * gain
                let dy = (at(i, j + 1) - at(i, j - 1)) / (2 * metres) * gain
                let n = simd_normalize(SIMD3<Double>(-dx, -dy, 1))
                let lit = max(0, simd_dot(n, light)) / simd_dot(SIMD3(0, 0, 1), light)
                var c: SIMD3<Double>
                if plan.coin {
                    // (the coin: flat sea in the level's middle colour; the land a step lighter, its relief half strength)
                    if land {
                        let r = lit >= 1 ? simd_mix(inks.body, inks.light, SIMD3(repeating: min(1, (lit - 1) * 2.2)))
                                         : simd_mix(inks.deep, inks.body, SIMD3(repeating: max(0, lit)))
                        c = simd_mix(simd_mix(inks.body, inks.light, SIMD3(repeating: 0.35)), r, SIMD3(repeating: 0.5))
                    } else { c = inks.body }
                } else if land {
                    // flat land the middle colour; slopes to the light toward light, away toward deep
                    c = lit >= 1 ? simd_mix(inks.body, inks.light, SIMD3(repeating: min(1, (lit - 1) * 2.2)))
                                 : simd_mix(inks.deep, inks.body, SIMD3(repeating: max(0, lit)))
                } else {
                    // the sea: near white, a breath of the level's colour where it is deep (the land stands on it)
                    let deep = min(1, -e / 5000)
                    c = simd_mix(SIMD3(repeating: 0.985), inks.light, SIMD3(repeating: 0.35 + 0.45 * deep))
                }
                // (premultiplied: a range's foot thins out to nothing)
                let a = plan.above.map { min(1, max(0, (e - $0 * 0.8) / ($0 * 0.2))) } ?? 1
                guard a > 0 else { continue }
                px8[k * 4] = UInt8(max(0, min(255, c.x * a * 255)))
                px8[k * 4 + 1] = UInt8(max(0, min(255, c.y * a * 255)))
                px8[k * 4 + 2] = UInt8(max(0, min(255, c.z * a * 255)))
                px8[k * 4 + 3] = UInt8(a * 255)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(px8) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// the outlines of the natural regions some badges are about (a range's, a sea's), from the Places sets' own shapes
/// files, read once each
@MainActor
enum BadgeNatural {
    private static var files: [String: [String: [[SIMD2<Double>]]]] = [:]
    /// each range's foot, metres: the height its badge is cut at (the Alps' valleys under 1,000, the Himalayas' foothills
    /// and plains under 3,000)
    static let heights: [String: Double] = ["Q1286": 1000, "Q5477": 1200, "Q5456": 2000, "Q5451": 3000]

    /// the region's outline (longitude, latitude), or nil while it can't be had
    static func rings(file: String, key: String) async -> [[SIMD2<Double>]]? {
        if let f = files[file] { return f[key] }
        guard case .ok(let d) = await Servers.data.file(file) else { return nil }
        let shapes = await Task.detached { UrbanFile.parse(d) }.value
        guard let shapes else { return nil }
        var f: [String: [[SIMD2<Double>]]] = [:]
        for s in shapes { f[s.key] = s.rings }
        files[file] = f
        return f[key]
    }

    /// a plan for a region's outline: its rings in the map's units, its box round them
    static func plan(file: String, key: String, sea: Bool) async -> BadgeFlat.Plan? {
        guard let rings = await rings(file: file, key: key), !rings.isEmpty else { return nil }
        // (in the map's own Equal Earth, as the map draws it)
        let pts = rings.map { $0.map { p -> SIMD2<Double> in let q = EqualEarth.project(lon: p.x, lat: p.y); return SIMD2(Double(q.x), Double(q.y)) } }
        let all = pts.flatMap { $0 }
        guard let x0 = all.map(\.x).min(), let x1 = all.map(\.x).max(), let y0 = all.map(\.y).min(), let y1 = all.map(\.y).max(),
              x1 > x0, y1 > y0 else { return nil }
        // (a tile round it with room on every side, never wider than twice its height: the Himalayas in their plains and
        // plateau, the Mediterranean in its lands)
        // a range: cut to its outline and its high ground, in a box with a little room
        if !sea, let high = heights[key] {
            let mx = (x1 - x0) * 0.03, my = (y1 - y0) * 0.03
            let a = x0 - mx, b = y0 - my, c = x1 + mx, d = y1 + my
            let unit = pts.map { $0.map { CGPoint(x: ($0.x - a) / (c - a), y: ($0.y - b) / (d - b)) } }
            return BadgeFlat.Plan(plane: .equalEarth(box: SIMD4(a, b, c, d)), rings: unit, aspect: CGFloat((c - a) / (d - b)),
                                  above: high)
        }
        var mx = (x1 - x0) * 0.12, my = (y1 - y0) * 0.12
        let wide = (x1 - x0 + 2 * mx) / (y1 - y0 + 2 * my)
        if wide > 2 { my += ((x1 - x0 + 2 * mx) / 2 - (y1 - y0 + 2 * my)) / 2 }
        if wide < 0.8 { mx += ((y1 - y0 + 2 * my) * 0.8 - (x1 - x0 + 2 * mx)) / 2 }
        let a = x0 - mx, b = y0 - my, c = x1 + mx, d = y1 + my
        return BadgeFlat.Plan(plane: .equalEarth(box: SIMD4(a, b, c, d)), aspect: CGFloat((c - a) / (d - b)), sea: true, tile: true)
    }
}
