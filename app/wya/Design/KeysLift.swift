import SwiftUI
import UIKit

/// A FIELD LOW ON A PAGE, TYPED IN, STAYS IN SIGHT: the app draws under the keyboard (the map and the water never move
/// for it), so a page whose field sits near its foot (a list's Add, a tier list's Add, a plan day's Add) makes room under
/// its foot as tall as the keys and brings the field up to just over them; when the keys go, the room goes. Fields
/// elsewhere on the page (a name at its top, a note) are left where they are.
enum KeysLift {
    /// which low field has the keys, if any (set by the field as it takes and loses them)
    nonisolated(unsafe) static var field: String?
    /// what is under the field changed while it has the keys (its suggestions came or went): brought up over them again
    static let again = Notification.Name("wyaKeysLiftAgain")
}

struct KeysLiftRoom: ViewModifier {
    /// the room the page already keeps under its foot (over the tab capsule), which the keys now cover
    let kept: CGFloat
    /// bring this field up over the keys
    let show: (String) -> Void
    @State private var keys: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, keys, for: .scrollContent)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
                guard let id = KeysLift.field, let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let h = max(0, UIScreen.main.bounds.height - f.minY - kept + 12)
                withAnimation(Motion.quick) { keys = h }
                if h > 0 { DispatchQueue.main.async { withAnimation(Motion.quick) { show(id) } } }
            }
            // (a list's Add typed in: Kyoto and the rest came under the field, behind the keys, the page lifted only for
            // the field itself when the keys rose)
            .onReceive(NotificationCenter.default.publisher(for: KeysLift.again)) { _ in
                guard keys > 0, let id = KeysLift.field else { return }
                DispatchQueue.main.async { withAnimation(Motion.quick) { show(id) } }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                if keys > 0 { withAnimation(Motion.quick) { keys = 0 } }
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

extension View {
    func keysLiftRoom(kept: CGFloat, show: @escaping (String) -> Void) -> some View { modifier(KeysLiftRoom(kept: kept, show: show)) }
    func keysLiftField(_ id: String, typing: Bool) -> some View { modifier(KeysLiftField(id: id, typing: typing)) }
}
