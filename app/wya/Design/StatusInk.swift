import UIKit
import ObjectiveC

/// THE CLOCK'S INK (3 Dec: Vietnam's page opened on a temple under dark trees, and the clock, the signal and the
/// battery stood black on black, all but gone). Over a page's top photo whose top band is dark the status bar turns
/// white, as Apple Music's artist pages and the App Store's stories do, and goes back to black once the page's own
/// light ground is under it. Black everywhere else (the app is light only).
@MainActor
enum StatusInk {
    /// the pages asking for white, by id (only the top page, at full size, over a dark photo still under the bar)
    private static var asking = Set<String>()
    /// read by the root's status bar question (main thread)
    nonisolated(unsafe) private static var white = false
    private static var installed: AnyClass?

    static func set(_ light: Bool, for id: String) {
        if light { asking.insert(id) } else { asking.remove(id) }
        let w = !asking.isEmpty
        guard w != white else { return }
        white = w
        guard let root = rootController() else { return }
        install(on: root)
        UIView.animate(withDuration: 0.25) { root.setNeedsStatusBarAppearanceUpdate() }
    }

    private static func rootController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        return window?.rootViewController
    }

    /// the root (SwiftUI's hosting controller) answers the bar's style from `white`: SwiftUI gives no way to set it
    /// for one view, so its class's answer is replaced once
    private static func install(on root: UIViewController) {
        guard let cls = object_getClass(root), installed !== cls else { return }
        let sel = #selector(getter: UIViewController.preferredStatusBarStyle)
        guard let m = class_getInstanceMethod(cls, sel) else { return }
        let block: @convention(block) (AnyObject) -> Int = { _ in
            (StatusInk.white ? UIStatusBarStyle.lightContent : UIStatusBarStyle.darkContent).rawValue
        }
        class_replaceMethod(cls, sel, imp_implementationWithBlock(block), method_getTypeEncoding(m))
        installed = cls
    }

    /// whether the band of a photo under the status bar is dark: the photo filled into a `width` × `height` frame
    /// (centred, as it is drawn), its top `band` points
    nonisolated static func darkTop(_ cg: CGImage, width: CGFloat, height: CGFloat, band: CGFloat) -> Bool {
        let iw = CGFloat(cg.width), ih = CGFloat(cg.height)
        guard iw > 0, ih > 0, width > 0, height > 0 else { return false }
        // the part of the photo that is shown: all its height if it is wider than the frame, else its middle
        let scale = max(width / iw, height / ih)
        let shownH = height / scale
        let top = (ih - shownH) / 2
        let rows = max(1, band / scale)
        guard let crop = cg.cropping(to: CGRect(x: 0, y: top, width: iw, height: rows).integral) else { return false }
        // averaged down to 16 × 2
        let w = 16, h = 2
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .medium
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        // the clock's side and the battery's side each: white if either is dark (a light sky on one side and dark
        // leaves on the other still loses the black clock in the leaves)
        func lum(_ xs: Range<Int>) -> Double {
            var s = 0.0, n = 0.0
            for y in 0 ..< h { for x in xs {
                let i = (y * w + x) * 4
                s += 0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2]); n += 1
            } }
            return s / n / 255
        }
        let left = lum(1 ..< 6), right = lum(10 ..< 15)
        return min(left, right) < 0.36 && (left + right) / 2 < 0.5
    }
}
