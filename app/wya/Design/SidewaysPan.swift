import SwiftUI
import UIKit

/// A SIDEWAYS DRAG THAT NEVER TAKES A SCROLL (11 Dec): a list's rows are swiped left to take out and right for their
/// note; as a SwiftUI drag on each row, a finger put down on the rows and moved up or down moved nothing, the page only
/// scrolled from its cover. This one starts only when the finger first goes more across than up or down, and is
/// otherwise never there for the scroll under it.
struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// off: it never starts (a row with nothing behind a swipe)
    var on = true
    /// how far across, as the finger moves
    var changed: (CGFloat) -> Void
    /// how far across when the finger lifts (0 when the system took the touch away)
    var ended: (CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.delegate = context.coordinator
        return g
    }
    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        context.coordinator.on = on
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let x = g.translation(in: g.view).x
        switch g.state {
        case .changed: changed(x)
        case .ended: ended(x)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var on = true
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard on, let p = g as? UIPanGestureRecognizer else { return false }
            let v = p.velocity(in: p.view)
            return abs(v.x) > abs(v.y) * 1.5
        }
    }
}
