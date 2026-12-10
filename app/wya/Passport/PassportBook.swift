import SwiftUI

/// "YOUR PASSPORT", LOOKED THROUGH: the tools' passport, a list's, a page's or the hold menu's "Show in passport", and
/// Siri all open the one passport (Rebuild/Stamping/Passport.swift, REBUILD/04-STAMPING-DESIGN: "one object"), with no
/// country chosen. This keeps the old book's names so every caller opens the new passport. (The old book drawn here
/// until 10 Dec is in git history: its stamp tap and hold menu, its page drag, its remembered page all live on in
/// Passport.)
@MainActor
final class BookState {
    static let shared = BookState()
    /// the passport is out to be looked through (not a country's: that one is Passport.isOpen with a place)
    var isOpen: Bool { Passport.shared.browsing && Passport.shared.isOpen }
    /// when it last went away: the touch that put it away opens nothing under it (one press, one job)
    var closedAt: CFTimeInterval { Passport.shared.closedAt }
    /// the page showing (the test driver sets it)
    var page: Int {
        get { Passport.shared.page }
        set { Passport.shared.go(to: newValue) }
    }
    /// out of the passport tool (or the circle), on the page it was left on, or on `id`'s stamp's page
    func open(showing id: String? = nil) { Passport.shared.open(showing: id) }
    /// back into its place; a country's passport is not this one's to close
    func close(instant: Bool = false) {
        guard Passport.shared.browsing else { return }
        Passport.shared.close(instant: instant)
    }
    func toggle() { isOpen ? close() : open() }
}

/// the e-passport chip mark on a cover: a rounded rectangle with a smaller one inside and a bar through its middle
struct PassportChipShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: r, cornerRadius: r.height * 0.18)
        let inner = r.insetBy(dx: r.width * 0.3, dy: r.height * 0.28)
        p.addRoundedRect(in: inner, cornerSize: CGSize(width: 3, height: 3))
        p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: inner.minX, y: r.midY))
        p.move(to: CGPoint(x: inner.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        return p
    }
}
