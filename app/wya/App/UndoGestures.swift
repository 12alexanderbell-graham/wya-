import SwiftUI
import UIKit

/// THE UNDO GESTURES (Part 3.10): a three-finger swipe left undoes the store's last step, up to the session's 20
/// steps, and the drop says what it took back; a three-finger swipe right redoes (the book's proposal). A shake asks
/// first, as iOS's own does: it raises the undo drop with the last step's words, and the drop's tap undoes (17 Dec
/// critic: a jostle on a bus took back the last stamp with only a tap of haptics to say so). A shake is heard only
/// with iOS's Shake to Undo on, and neither gesture is ours while a field is being typed in (iOS's own undo of the
/// typing is). The window reports the shake and owns the swipes, so they work over the map, the water and every
/// sheet alike.
extension Notification.Name {
    /// a shake: the drop offers the last step
    static let wyaShake = Notification.Name("wyaShake")
    /// a three-finger swipe left: the last step undone now
    static let wyaUndoNow = Notification.Name("wyaUndoNow")
    static let wyaRedo = Notification.Name("wyaRedo")
    /// a step undone or redone by a swipe: its words (object), for the drop to say
    static let wyaUndone = Notification.Name("wyaUndone")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake, UIAccessibility.isShakeToUndoEnabled, !Typing.now {
            NotificationCenter.default.post(name: .wyaShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}

/// a field being typed in (the first responder takes text): the undo gestures are iOS's own there
@MainActor
enum Typing {
    fileprivate static weak var found: UIResponder?
    static var now: Bool {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.wyaFindFirst), to: nil, from: nil, for: nil)
        return found is UITextInput
    }
}
extension UIResponder {
    @objc fileprivate func wyaFindFirst() { Typing.found = self }
}

/// the three-finger swipes, put on the app's window once
@MainActor
enum ThreeFingerSwipes {
    private static var installed = false
    private final class Target: NSObject {
        @objc func left() { if !Typing.now { NotificationCenter.default.post(name: .wyaUndoNow, object: nil) } }
        @objc func right() { if !Typing.now { NotificationCenter.default.post(name: .wyaRedo, object: nil) } }
    }
    private static let target = Target()

    static func install() {
        guard !installed else { return }
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow ?? ($0 as? UIWindowScene)?.windows.first }.first
        guard let window else { return }
        installed = true
        for (dir, sel) in [(UISwipeGestureRecognizer.Direction.left, #selector(Target.left)),
                           (.right, #selector(Target.right))] {
            let g = UISwipeGestureRecognizer(target: target, action: sel)
            g.direction = dir
            g.numberOfTouchesRequired = 3
            // the map and the sheets keep their touches until the swipe is certain
            g.cancelsTouchesInView = true
            g.delaysTouchesBegan = false
            window.addGestureRecognizer(g)
        }
    }
}

/// WHICH TAB THE UNDO GESTURES ACT ON (restudy 18 Dec: a three-finger swipe on Lists undid a map stamp from another
/// tab): mirrored from the water's own flags
@MainActor
enum UndoTab {
    static var lists = false
    static var profile = false
    /// Pins is the map on screen: the map's undo takes back Pins' own steps there, and the other maps' elsewhere
    static var pins = false
}

/// the gestures handled once for the whole app
struct ShakeToUndo: ViewModifier {
    func body(content: Content) -> some View {
        content
            // (a shake is the drop's to answer: Water/UndoDrop.swift)
            .onReceive(NotificationCenter.default.publisher(for: .wyaUndoNow)) { _ in
                // (on Lists: the Lists' last change; on the Profile: nothing to undo)
                if UndoTab.lists {
                    let l = ListsStore.shared
                    // (said, as iOS's own undo says it: the swipe with nothing to undo was a buzz alone, 19 Dec)
                    guard let u = l.undo else { Water.refuse("Nothing to undo"); return }
                    guard l.book == u.after else { Water.refuse("Changed since, can’t undo"); return }
                    Feel.tap()
                    l.undoLast()
                    Self.say("Undone: \(u.words)")
                    return
                }
                guard !UndoTab.profile else { Water.refuse("Nothing to undo"); return }
                let m = MarkStore.shared
                guard m.canUndo else { Water.refuse("Nothing to undo"); return }
                let words = m.lastWords
                Feel.tap()
                Task {
                    // (said only when it was undone: "Undone: X" came though the step back failed, critic 18 Dec)
                    if await m.undo() { Self.say(words.map { "Undone: \($0)" } ?? "Undone") } else { Water.refuse("Can’t undo") }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .wyaRedo)) { _ in
                guard !UndoTab.lists, !UndoTab.profile else { Water.refuse("Nothing to redo"); return }
                let m = MarkStore.shared
                guard m.canRedo else { Water.refuse("Nothing to redo"); return }
                Feel.tap()
                Task {
                    if await m.redo() { Self.say(m.lastWords.map { "Redone: \($0)" } ?? "Redone") } else { Water.refuse("Can’t redo") }
                }
            }
            .onAppear { DispatchQueue.main.async { ThreeFingerSwipes.install(); NamesUnchecked.install() } }
    }
    /// what a swipe did, said in the drop and to VoiceOver
    /// (an import's words without where it came from: "Redone: 23 places and 23 regions from your history" was wider than
    /// the drop and lost its middle, 24 Dec)
    @MainActor private static func say(_ said: String) {
        let words = said.range(of: " from your ", options: .backwards).map { String(said[..<$0.lowerBound]) } ?? said
        UIAccessibility.post(notification: .announcement, argument: words)
        NotificationCenter.default.post(name: .wyaUndone, object: words)
    }
}
