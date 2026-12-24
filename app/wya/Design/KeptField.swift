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
    /// counted up by the page when what was typed has gone in by a tap (a place under it): the field empties
    var clears = 0
    var autocorrect = false
    /// Return on words: true when they went in, and the field empties itself at once
    let onReturn: () -> Bool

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
        let c = context.coordinator
        c.parent = self
        // WHAT IS TYPED STAYS WHILE IT HAS THE KEYS (typed fast, the page could hand the field a word it had a moment
        // before, and that stale word went in as a thing): the page empties it by counting `clears`; the
        // page's text leads only when the field is not being typed in
        if clears != c.clears { c.clears = clears; if f.text != "" { f.text = "" } }
        else if !f.isFirstResponder, f.text != text { f.text = text }
        if typing, !f.isFirstResponder { DispatchQueue.main.async { if self.typing { f.becomeFirstResponder() } } }
        if !typing, f.isFirstResponder { DispatchQueue.main.async { if !self.typing { f.resignFirstResponder() } } }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: KeptField
        var clears: Int
        init(_ p: KeptField) { parent = p; clears = p.clears }
        @objc func changed(_ f: UITextField) { parent.text = f.text ?? "" }
        func textFieldDidBeginEditing(_ f: UITextField) { if !parent.typing { parent.typing = true } }
        func textFieldDidEndEditing(_ f: UITextField) { if parent.typing { parent.typing = false } }
        func textFieldShouldReturn(_ f: UITextField) -> Bool {
            if (f.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty { parent.typing = false; f.resignFirstResponder() }
            else {
                // (what was added leaves the field at once: cleared only by the page's next drawing, a word typed
                // straight after Return was joined onto the last one)
                if parent.onReturn() { f.text = "" }
            }
            return false
        }
    }
}

/// WORDS WITH A LIMIT: past it they go on, the count under them in red, and what fits is what is kept (24 Sep, as Details'
/// fields and your name). Cut at each letter instead, a word put into the middle of a full note took its last words away
/// unseen (24 Dec). `field` builds the text field on the binding it is given.
struct LimitedField<F: View>: View {
    let text: String
    let max: Int
    let set: (String) -> Void
    @ViewBuilder let field: (Binding<String>) -> F
    /// THE WORDS AS TYPED, WHILE IT HAS THE KEYS (24 Dec: the page's own words come back a moment late, so a field typed
    /// in fast was handed what it had said before, and letters went; as KeptField, 11 Dec)
    @State private var typed: String?
    private var over: String? { typed.flatMap { $0.count > max ? $0 : nil } }
    @FocusState private var here: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            field(Binding(get: { typed ?? text }, set: { v in
                if v.count > max, over == nil { Feel.refuse() }
                // (against what was typed last, not the page's words: a letter typed and taken back at once stayed kept)
                let was = String((typed ?? text).prefix(max))
                typed = v
                let fits = String(v.prefix(max))
                if fits != was { set(fits) }
            }))
            .focused($here)
            if let over {
                Text("\(over.count)/\(max)").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.red)
            }
        }
        // (done typing: the words that were kept)
        .onChange(of: here) { _, h in if !h { typed = nil } }
        // (changed from outside, an undo, while nobody types in it)
        .onChange(of: text) { if !here { typed = nil } }
    }
}

/// A FIELD'S WHOLE ROW TAKES THE FINGER: SwiftUI's own field answers only on its line of letters (22 pt of a 44 pt row,
/// 24 Dec); a tap over or under the words types in it too, as Details' boxes and the lists' Add
struct RoomToType: ViewModifier {
    let height: CGFloat
    @FocusState private var here: Bool
    func body(content: Content) -> some View {
        content.focused($here)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { here = true }
    }
}

extension View {
    func roomToType(_ height: CGFloat = 44) -> some View { modifier(RoomToType(height: height)) }
}
