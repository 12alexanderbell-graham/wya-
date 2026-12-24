import UIKit

/// THE KEYBOARD MADE READY UNSEEN (19 Dec, traced): the first search after a launch stood as a small square at the circle
/// for about 100 ms and then jumped to two thirds of its width, in the build people get as in the test build. Half of the
/// main thread's time at that moment was the system setting up its keyboard for the first time (the field taking the
/// keys, from inside the grow), so the grow's clock ran on while nothing was drawn. Here an unseen field takes the keys
/// and gives them back in the same turn, once, at the first moment nothing is touched or moving after the start, so the
/// first search's keyboard is as quick as every later one. Nothing is drawn: the keys never come up.
@MainActor
enum KeysWarm {
    private static var done = false

    static func soon() {
        guard !done else { return }
        done = true
        tryNow(left: 60)
    }

    /// every half second until it is still for a second (a hint playing or a finger down waits); a field already taking
    /// the keys has done it
    private static func tryNow(left: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if Typing.now { return }
            guard Hints.shared.quietFor >= 1 || left <= 0 else { tryNow(left: left - 1); return }
            guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            let f = UITextField(frame: CGRect(x: -200, y: -200, width: 10, height: 10))
            f.isAccessibilityElement = false
            f.autocorrectionType = .no
            w.addSubview(f)
            f.becomeFirstResponder()
            f.resignFirstResponder()
            f.removeFromSuperview()
        }
    }
}

/// A NAME IS NEVER TAKEN FOR A MISTAKE (24 Dec): a field with the keyboard's corrections off still had iOS's spell check
/// on, and a tap on a word it does not know (Telavi, Mestia) picked the whole word to offer another for it, "No
/// Replacements Found"; the next letter typed took the place's name away. SwiftUI has no word for it, so each field whose
/// corrections are off has the check turned off as it takes the keys.
@MainActor
enum NamesUnchecked {
    private static var on: [NSObjectProtocol] = []

    static func install() {
        guard on.isEmpty else { return }
        on = [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification].map { n in
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { note in
                MainActor.assumeIsolated {
                    if let f = note.object as? UITextField, f.autocorrectionType == .no { f.spellCheckingType = .no }
                    if let f = note.object as? UITextView, f.autocorrectionType == .no { f.spellCheckingType = .no }
                }
            }
        }
    }
}
