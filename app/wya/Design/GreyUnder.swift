import SwiftUI

/// THE MAP GREY UNDER A GLASS CONTROL (critic 11 Dec, the worst of ten: glass controls still lied about their state).
/// A control in clear glass bends the map under it into itself: France's Wishlist showed lime bands from Spain, Russia's
/// Stamp a lime third, Details' Times stepper went half lime, the head's circle solid blue over wished Russia. Lime and
/// blue are the map's two meanings (been, wished) and a tinted capsule is a control that is on, so an off control
/// looked on. Each such control reports where it stands; the map draws its colours grey there, so its glass bends grey
/// and only a control that is on carries a colour. The glass stays clear; nothing is frosted.
@MainActor final class GreyUnder {
    static let shared = GreyUnder()
    struct Spot: Equatable { var rect: CGRect; var radius: CGFloat }
    private(set) var spots: [String: Spot] = [:]
    /// when each spot came: a control coming in reports where it will stand, not where it is in its animation, so its
    /// grey comes in 0.3 s later (0.2 s fade), never a grey patch on the map ahead of it
    private(set) var moved: [String: CFTimeInterval] = [:]
    static let wait = 0.3, fade = 0.2
    /// how much of spot id's grey is there now
    func amount(_ id: String, now: CFTimeInterval) -> Float {
        Float(min(1, max(0, (now - (moved[id] ?? 0) - Self.wait) / Self.fade)))
    }
    /// the map that draws them (set by it each frame), asked for a frame when they move
    weak var map: MapController?

    func set(_ id: String, _ s: Spot?) {
        guard spots[id] != s else { return }
        // (only a control that has just come waits: one scrolled or carried by the water reports where it truly is)
        if s == nil { moved[id] = nil } else if spots[id] == nil { moved[id] = CACurrentMediaTime() }
        spots[id] = s
        map?.needsFrame = true
    }
}

extension View {
    /// the map under this control is drawn without its colours (see GreyUnder); `radius` nil: a capsule
    func greysMap(_ id: String? = nil, radius: CGFloat? = nil, on: Bool = true) -> some View {
        modifier(GreysMap(given: id, radius: radius, on: on))
    }
}

private struct GreysMap: ViewModifier {
    let given: String?
    let radius: CGFloat?
    let on: Bool
    /// (a control drawn by a shared helper, several at once, has an id of its own)
    @State private var own = UUID().uuidString
    func body(content: Content) -> some View {
        let id = given ?? own
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { _, r in
                GreyUnder.shared.set(id, on && r.width > 1 ? .init(rect: r, radius: radius ?? min(r.width, r.height) / 2) : nil)
            }
            .onChange(of: on) { _, o in if !o { GreyUnder.shared.set(id, nil) } }
            .onDisappear { GreyUnder.shared.set(id, nil) }
    }
}
