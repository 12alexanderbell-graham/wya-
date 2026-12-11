import SwiftUI
import UIKit

/// AN ADD FIELD WHOSE KEYS STAY (11 Dec): Return adds what is typed and the keys stay up for the next one. A SwiftUI
/// field's Return always took the keys down, and giving them back at once made the keys and the page dip 40 pt and come
/// back on every add; this field never lets them go on Return. Return on nothing typed: the keys go, as Done.
struct KeptField: UIViewRepresentable {
    @Binding var text: String
    /// it has the keys (set by the field as it takes and loses them; set to give or take them)
    @Binding var typing: Bool
    let prompt: String
    var autocorrect = false
    let onReturn: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let f = UITextField()
        f.font = .preferredFont(forTextStyle: .body)
        f.adjustsFontForContentSizeCategory = true
        f.textColor = UIColor(Palette.ink)
        f.tintColor = UIColor(Palette.ink)
        f.attributedPlaceholder = NSAttributedString(string: prompt, attributes: [.foregroundColor: UIColor(Palette.ink.opacity(0.5))])
        f.returnKeyType = .done
        f.autocorrectionType = autocorrect ? .default : .no
        f.spellCheckingType = autocorrect ? .default : .no
        f.delegate = context.coordinator
        f.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        // (as wide as it is given, never wider for what is typed)
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }

    func updateUIView(_ f: UITextField, context: Context) {
        context.coordinator.parent = self
        if f.text != text { f.text = text }
        if typing, !f.isFirstResponder { DispatchQueue.main.async { if self.typing { f.becomeFirstResponder() } } }
        if !typing, f.isFirstResponder { DispatchQueue.main.async { if !self.typing { f.resignFirstResponder() } } }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: KeptField
        init(_ p: KeptField) { parent = p }
        @objc func changed(_ f: UITextField) { parent.text = f.text ?? "" }
        func textFieldDidBeginEditing(_ f: UITextField) { if !parent.typing { parent.typing = true } }
        func textFieldDidEndEditing(_ f: UITextField) { if parent.typing { parent.typing = false } }
        func textFieldShouldReturn(_ f: UITextField) -> Bool {
            if (f.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty { parent.typing = false; f.resignFirstResponder() }
            else { parent.onReturn() }
            return false
        }
    }
}
