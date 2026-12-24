import SwiftUI
import UIKit

/// A FIELD LOW ON A PAGE, TYPED IN, STAYS IN SIGHT: the app draws under the keyboard (the map and the water never move
/// for it), so a page whose field sits near its foot (a list's Add, a tier list's Add, a plan day's Add) makes room under
/// its foot as tall as the keys and brings the field up to just over them; when the keys go, the room goes. Fields
/// elsewhere on the page (a name at its top, a note) are left where they are.
enum KeysLift {
    /// the keys' top edge while they are up, on the screen
    static var top: CGFloat = .infinity
    /// the page up just as far as the line typed in needs, `under` it in sight; nothing moves when it is clear already
    static func line(under: CGFloat = 40) {
        guard let (rows, r) = KeysClear.line() else { return }
        let need = rows.convert(r, to: nil).maxY + under - top
        guard need > 0 else { return }
        rows.setContentOffset(CGPoint(x: 0, y: rows.contentOffset.y + need), animated: !Motion.reduce)
    }
    /// which low field has the keys, if any (set by the field as it takes and loses them)
    nonisolated(unsafe) static var field: String?
    /// what is under the field changed while it has the keys (its suggestions came or went): brought up over them again
    static let again = Notification.Name("wyaKeysLiftAgain")
}

/// the rows the keys lifted, on their way down again: back to where they end without the keys' room, then the room taken
/// away (taken at once, they were back in one frame, 24 Dec). A finger still on them is waited for
@MainActor final class LiftedRows {
    weak var view: UIScrollView?
    func down(room: CGFloat, still: @escaping () -> Bool, done: @escaping () -> Void) {
        guard still() else { return }
        guard let rows = view else { return done() }
        guard !rows.isTracking, !rows.isDecelerating else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.down(room: room, still: still, done: done) }
            return
        }
        let end = max(-rows.adjustedContentInset.top, rows.contentSize.height + rows.adjustedContentInset.bottom - room - rows.bounds.height)
        let glide = rows.contentOffset.y > end + 1 && !Motion.reduce
        if rows.contentOffset.y > end + 1 { rows.setContentOffset(CGPoint(x: 0, y: end), animated: glide) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (glide ? 0.4 : 0)) { if still() { done() } }
    }
}

struct KeysLiftRoom: ViewModifier {
    /// the room the page already keeps under its foot (over the tab capsule), which the keys now cover
    let kept: CGFloat
    /// bring this field up over the keys
    let show: (String) -> Void
    @State private var keys: CGFloat = 0
    @State private var up = false
    /// the rows lifted, to be let down again
    @State private var lifted = LiftedRows()

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, keys, for: .scrollContent)
            // (with a keyboard of its own no keys come: the clear part ends over the tabs)
            .onAppear { KeysLift.top = Screen.height - kept }
            // (a drag puts the keys away, as on every sheet with a field: the page went up and down under them and took the
            // field behind them, 24 Dec)
            .scrollDismissesKeyboard(.immediately)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
                guard let id = KeysLift.field, let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let h = max(0, Screen.height - f.minY - kept + 12)
                guard h > 0 else { return }   // (going: below)
                up = true
                KeysLift.top = f.minY
                lifted.view = KeysClear.line()?.0 ?? lifted.view
                withAnimation(Motion.quick) { keys = h }
                if h > 0 { DispatchQueue.main.async { withAnimation(Motion.quick) { show(id) } } }
            }
            // (a list's Add typed in: Kyoto and the rest came under the field, behind the keys, the page lifted only for
            // the field itself when the keys rose)
            .onReceive(NotificationCenter.default.publisher(for: KeysLift.again)) { _ in
                // (typed on a keyboard of its own there are no keys, and the page still goes up for the field: each thing
                // added pushed a list's Add down behind the tabs, 24 Dec)
                guard let id = KeysLift.field else { return }
                if keys == 0 { KeysLift.top = Screen.height - kept }
                DispatchQueue.main.async { withAnimation(Motion.quick) { show(id) } }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                up = false
                KeysLift.top = Screen.height - kept
                if keys > 0 { lifted.down(room: keys, still: { !up }) { keys = 0 } }
            }
    }
}

/// the field's side: it says when it has the keys
struct KeysLiftField: ViewModifier {
    let id: String
    let typing: Bool
    func body(content: Content) -> some View {
        content
            .onChange(of: typing, initial: true) { _, v in
                if v { KeysLift.field = id } else if KeysLift.field == id { KeysLift.field = nil }
            }
            .onDisappear { if KeysLift.field == id { KeysLift.field = nil } }
    }
}

/// A SHEET'S ROWS, WHICHEVER OF THEIR FIELDS IS TYPED IN: the line being typed is never behind the keys (24 Dec: the end of
/// a pin's long note was, or all of a short one under a photo). Room under the rows as tall as the keys, and the rows go up
/// just as far as the line needs, again as the words run onto a new line; when the keys go, the room goes.
struct KeysClear: ViewModifier {
    /// the room the rows already keep under them, which the keys now cover
    let kept: CGFloat
    /// where the rows' top will be, when they are still on their way (nil: where it is)
    let top: CGFloat?
    /// what must be in sight under the line typed in
    let under: CGFloat
    @State private var keys: CGFloat = 0
    /// the keys' top edge on the screen, while they are up
    @State private var edge: CGFloat?
    /// the rows lifted, to be let down again
    @State private var lifted = LiftedRows()

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, keys, for: .scrollContent)
            // (a drag on the rows puts the keys away, on every sheet with a field)
            .scrollDismissesKeyboard(.immediately)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
                guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let up = f.minY < Screen.height - 1 && Self.line() != nil
                guard up else { return }   // (going: below)
                edge = f.minY
                withAnimation(Motion.quick) { keys = max(0, Screen.height - f.minY - kept + 12) }
                clear()
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)) { _ in clear() }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                edge = nil
                if keys > 0 { lifted.down(room: keys, still: { edge == nil }) { keys = 0 } }
            }
    }

    /// the rows up as far as the line typed in needs (once they have their new room)
    /// (a sheet still rising, as Verify's when In words opens, is waited for: measured on its way, its rows went up for
    /// nothing and left its head cut in half, 24 Dec)
    private func clear(was: CGFloat? = nil) {
        guard edge != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (was == nil ? 0 : 0.05)) {
            guard let edge, let (rows, line) = Self.line() else { return }
            lifted.view = rows
            let now = rows.convert(rows.bounds, to: nil).minY
            if top == nil, was.map({ abs($0 - now) > 0.5 }) ?? true { return clear(was: now) }
            let from = top ?? now
            // (40 pt under it: the count of a note too long, and air)
            let y = line.maxY + under - (edge - from)
            if y > rows.contentOffset.y + 1 { rows.setContentOffset(CGPoint(x: 0, y: y), animated: !Motion.reduce) }
        }
    }

    /// the line being typed in, in the rows that hold its field
    static func line() -> (UIScrollView, CGRect)? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let field = first(in: window), let words = field as? UITextInput else { return nil }
        var v = field.superview
        while let w = v, !(w is UIScrollView) { v = w.superview }
        guard let rows = v as? UIScrollView else { return nil }
        let at = words.selectedTextRange.map { words.caretRect(for: $0.end) } ?? field.bounds
        let r = at.isNull || at.isInfinite ? field.bounds : at
        return (rows, field.convert(r, to: rows))
    }
    private static func first(in v: UIView) -> UIView? {
        if v.isFirstResponder { return v }
        for s in v.subviews { if let f = first(in: s) { return f } }
        return nil
    }
}

extension View {
    func keysClear(kept: CGFloat, top: CGFloat? = nil, under: CGFloat = 40) -> some View { modifier(KeysClear(kept: kept, top: top, under: under)) }
    func keysLiftRoom(kept: CGFloat, show: @escaping (String) -> Void) -> some View { modifier(KeysLiftRoom(kept: kept, show: show)) }
    func keysLiftField(_ id: String, typing: Bool) -> some View { modifier(KeysLiftField(id: id, typing: typing)) }
}
