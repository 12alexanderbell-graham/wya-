import UIKit

/// A PICTURE MADE OF PICTURES: the montages of five or six small photos often used as a city's lead image, under file
/// names that say nothing of it. Told by its gutters: thin straight lines of one colour crossing it with picture on
/// both sides, one across and one down (or two down). A sea's horizon, a cornice or a barrier draws a line across,
/// never one down as well; a montage of strips stacked full width only is not found.
enum Montage {
    /// each photo's answer, by its file
    @MainActor private static var known: [String: Bool] = [:]

    /// whether a Commons photo is a montage, from the small copy the rows show (fetched and kept as they keep it)
    @MainActor static func isMontage(_ file: String) async -> Bool {
        if let k = known[file] { return k }
        guard let url = SetPlaceThumb.commons(file) else { return false }
        await PagePhoto.prefetch(url, focus: false)
        guard let cg = PagePhoto.cached(url)?.cgImage else { return false }
        let m = await Task.detached(priority: .userInitiated) { Self.looks(cg) }.value
        known[file] = m
        return m
    }

    nonisolated static func looks(_ cg: CGImage) -> Bool {
        // (drawn at most 250 wide, the size it was tried at)
        let s = min(1, 250 / Double(max(cg.width, cg.height)))
        let w = max(1, Int(Double(cg.width) * s)), h = max(1, Int(Double(cg.height) * s))
        guard w >= 60, h >= 60 else { return false }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var lum = [Int16](repeating: 0, count: w * h)
        for i in 0 ..< w * h { lum[i] = Int16((Int(px[i * 4]) * 54 + Int(px[i * 4 + 1]) * 183 + Int(px[i * 4 + 2]) * 19) >> 8) }
        // a line's share of pixels within 14 of its middle value, and that value
        func flat(_ v: [Int16]) -> (Double, Int16) {
            let m = v.sorted()[v.count / 2]
            return (Double(v.filter { abs($0 - m) <= 14 }.count) / Double(v.count), m)
        }
        // one flat line, and neither line 3 px either side the same flat line
        func gutter(_ a: [Int16], _ g: [Int16], _ b: [Int16]) -> Bool {
            let (fg, mg) = flat(g)
            guard fg >= 0.9 else { return false }
            let (fa, ma) = flat(a), (fb, mb) = flat(b)
            return (fa < 0.75 || abs(ma - mg) > 30) && (fb < 0.75 || abs(mb - mg) > 30)
        }
        func row(_ y: Int) -> [Int16] { Array(lum[(y * w) ..< (y * w + w)]) }
        func col(_ x: Int, _ y0: Int, _ y1: Int) -> [Int16] { (y0 ..< y1).map { lum[$0 * w + x] } }
        // across: the whole width
        var across: [Int] = []
        let my = max(4, h / 12)
        for y in my ..< (h - my) where gutter(row(y - 3), row(y), row(y + 3)) {
            if let l = across.last, y - l <= 3 { continue }
            across.append(y)
        }
        // down: within each band between the lines across
        var down = 0
        let edges = [0] + across + [h]
        let mx = max(4, w / 12)
        for i in 0 ..< (edges.count - 1) {
            let y0 = edges[i] + 2, y1 = edges[i + 1] - 2
            guard y1 - y0 >= h / 5 else { continue }
            var last = -10
            for x in mx ..< (w - mx) where gutter(col(x - 3, y0, y1), col(x, y0, y1), col(x + 3, y0, y1)) {
                if x - last > 3 { down += 1 }
                last = x
            }
        }
        return (!across.isEmpty && down >= 1) || down >= 2
    }
}
