import SwiftUI
import UIKit

/// THE LARGE CONTENT VIEWER for words that stop growing (Apple's own, as a tab bar's): at the accessibility type
/// sizes a hold on such a control shows its words large in the middle of the screen, and lifting the finger there
/// presses it. The passport's pills hold their words whole only up to xLarge ("Stamped" is 116 pt at the first
/// accessibility size, the pill 104 to 118), critic 18 Dec. One interaction on the window; each control says where it
/// is and what it says
@MainActor
final class LargeWords: NSObject, UILargeContentViewerInteractionDelegate {
    /// the viewer's hold, run beside the app's own gestures; everything else is still the system's to answer
    final class Beside: NSObject, UIGestureRecognizerDelegate {
        weak var inner: (any UIGestureRecognizerDelegate)?
        init(_ inner: (any UIGestureRecognizerDelegate)?) { self.inner = inner }
        override func responds(to s: Selector!) -> Bool { super.responds(to: s) || (inner?.responds(to: s) ?? false) }
        override func forwardingTarget(for s: Selector!) -> Any? { inner }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    private var beside: Beside?
    static let shared = LargeWords()

    final class Item: NSObject, UILargeContentViewerItem {
        var showsLargeContentViewer: Bool { true }
        var largeContentTitle: String?
        var largeContentImage: UIImage? { nil }
        var scalesLargeContentImage: Bool { false }
        var largeContentImageInsets: UIEdgeInsets { .zero }
        var frame: CGRect = .zero
        var act: () -> Void = {}
        init(_ words: String) { largeContentTitle = words }
    }

    private var items: [String: Item] = [:]
    private weak var window: UIWindow?

    func set(_ id: String, words: String, frame: CGRect, act: @escaping () -> Void) {
        let it = items[id] ?? Item(words)
        it.largeContentTitle = words; it.frame = frame; it.act = act
        items[id] = it
        install()
    }
    func remove(_ id: String) { items[id] = nil }

    private func install() {
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              w !== window else { return }
        window = w
        let i = UILargeContentViewerInteraction(delegate: self)
        w.addInteraction(i)
        // (the map's, the water's and the buttons' own gestures took every hold first and the viewer was never asked
        // for an item: its hold now runs beside them)
        let g = i.gestureRecognizerForExclusionRelationship
        let b = Beside(g.delegate); beside = b; g.delegate = b
    }

    func largeContentViewerInteraction(_ interaction: UILargeContentViewerInteraction, itemAt point: CGPoint) -> (any UILargeContentViewerItem)? {
        guard UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory else { return nil }
        return items.values.first { $0.frame.contains(point) }
    }
    /// (shown from the window's top controller: a window is in none, and nothing was shown)
    func viewController(for interaction: UILargeContentViewerInteraction) -> UIViewController {
        var top = window?.rootViewController ?? UIViewController()
        while let p = top.presentedViewController { top = p }
        return top
    }
    func largeContentViewerInteraction(_ interaction: UILargeContentViewerInteraction, didEndOn item: (any UILargeContentViewerItem)?, at point: CGPoint) {
        (item as? Item)?.act()
    }
}

extension View {
    /// this control's words in the Large Content Viewer while `on` (see LargeWords)
    func largeWords(_ id: String, _ words: String, on: Bool, act: @escaping () -> Void) -> some View {
        modifier(LargeWordsTag(id: id, words: words, on: on, act: act))
    }
}

private struct LargeWordsTag: ViewModifier {
    let id: String, words: String, on: Bool, act: () -> Void
    @State private var frame: CGRect = .zero
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0; tell() }
            .onChange(of: on) { tell() }
            .onChange(of: words) { tell() }
            // (a control whose id follows its words: the old one is taken out, or it would keep its old action)
            .onChange(of: id) { old, _ in LargeWords.shared.remove(old); tell() }
            .onAppear { tell() }
            .onDisappear { LargeWords.shared.remove(id) }
    }
    private func tell() {
        if on, frame.width > 0 { LargeWords.shared.set(id, words: words, frame: frame, act: act) }
        else { LargeWords.shared.remove(id) }
    }
}
