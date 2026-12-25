import MapKit
import UIKit

/// FROM ONE OF APPLE'S MAPS TO ANOTHER THE MAP STAYS (24 Dec). Pins has its own map, and the other sections theirs: going
/// between them the old one eased off into our own map's shapes and the new one came in at another zoom, or our own white
/// map stood there for a fifth of a second. Now the new one takes the old one's very place, unseen, while the old one's
/// last picture stands, and is there at once when it is drawn: only the marks on it change.
@MainActor
enum AppleHandover {
    private static weak var shot: UIView?
    private static var turn = 0
    /// one map is standing in for the next
    static var on: Bool { shot != nil }
    /// another of Apple's maps is taking this one's place (not only its own next look being drawn)
    static var toNext: Bool { shot != nil && lookOf == nil }

    struct From { let frame: CGRect, margins: UIEdgeInsets, camera: MKMapCamera }

    /// the map on the screen now, if it is one of Apple's: its picture is put over ours, and its place given
    static func take() -> From? {
        guard let old = PinsMapState.shared.view, old.alpha > 0.99, let w = old.window, old.bounds.width > 0,
              let ours = AppleWorldView.Coordinator.find(MapMTKView.self, in: w),
              let camera = old.camera.copy() as? MKMapCamera, let pic = old.snapshotView(afterScreenUpdates: false) else { return nil }
        shot?.removeFromSuperview()
        pic.frame = old.convert(old.bounds, to: ours)
        pic.isUserInteractionEnabled = false
        pic.accessibilityElementsHidden = true
        ours.addSubview(pic)
        shot = pic
        turn += 1
        let mine = turn
        // (never held longer than the new map may stay unseen)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { if turn == mine { done() } }
        return From(frame: old.bounds, margins: old.layoutMargins, camera: camera)
    }
    /// the new map stands over it
    static func done() {
        guard let s = shot else { return }
        shot = nil; lookOf = nil
        // (a frame later: the new one is on the screen by then)
        DispatchQueue.main.async { s.removeFromSuperview(); if let v = PinsMapState.shared.view { MapLines.afresh(v) }; if !on, let p = photo { photo = nil; words(p) } }
    }

    /// THE WORDS OVER THE MAP TURN WITH THE PICTURE UNDER THEM: white over a photo of the earth. Between Pins and a section with
    /// another look they turned at once, white over the bright map still standing there, black over the photo (24 Dec)
    private static var photo: Bool?
    static func words(_ dark: Bool) {
        if on { photo = dark; return }
        if let m = PinsMapState.shared.map, m.appleDark != dark { m.appleDark = dark }
    }

    /// ANOTHER LOOK FOR THE SAME MAP: the old one stands till the new one is drawn (close in it was Apple's bare grey grid for a
    /// second and a half), or till the map is moved
    private static weak var lookOf: MKMapView?
    private static var since: CFTimeInterval = 0
    static func look(_ v: MKMapView) {
        guard v.alpha > 0.99, v.window != nil, v.bounds.width > 0, let pic = v.snapshotView(afterScreenUpdates: false) else { return }
        shot?.removeFromSuperview()
        pic.frame = v.bounds
        pic.isUserInteractionEnabled = false
        pic.accessibilityElementsHidden = true
        v.addSubview(pic)
        shot = pic; lookOf = v; since = CACurrentMediaTime()
        turn += 1
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { if turn == mine { done() } }
    }
    /// (a picture finished in the first moment is still the old look's)
    static func drawn(_ v: MKMapView) { if v === lookOf, CACurrentMediaTime() - since > 0.1 { done() } }
    static func moved(_ v: MKMapView) { if v === lookOf { done() } }
    /// a new map put where the old one is
    static func place(_ v: MKMapView, _ f: From) {
        v.insetsLayoutMarginsFromSafeArea = false
        v.frame = f.frame
        v.layoutMargins = f.margins
        v.setCamera(f.camera, animated: false)
    }
}
