import SwiftUI
import UIKit

/// A LIST'S NAME (14 Oct): it may take two rows of the page's big title, broken between words, and is never cut off
/// with "..." at a set number of letters; a name that would need a third row is not a name, so the letter that would
/// start that row is refused (a pasted name keeps what fits). Lists, plans, tier lists and books alike.
enum ListName {
    /// the page's title: large title, bold
    static var font: UIFont {
        UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .largeTitle).pointSize, weight: .bold)
    }
    /// it sits in two rows of the title at this width
    static func fits(_ s: String, width: CGFloat) -> Bool {
        guard !s.isEmpty, width > 0 else { return true }
        let f = font
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        // (2 points in hand: the title's own text layout breaks a hair earlier than this measure)
        let r = (s as NSString).boundingRect(with: CGSize(width: width - 2, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin],
                                             attributes: [.font: f, .paragraphStyle: style], context: nil)
        return r.height <= f.lineHeight * 2 + 1
    }
    /// the most of it that fits (a paste too long for two rows)
    static func cut(_ s: String, width: CGFloat) -> String {
        if fits(s, width: width) { return s }
        var lo = 0, hi = s.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if fits(String(s.prefix(mid)), width: width) { lo = mid } else { hi = mid - 1 }
        }
        return String(s.prefix(lo))
    }
}

/// the name typed in place: what does not fit two rows does not go in (the field shows only what is kept)
struct ListNameField: View {
    let name: String
    /// the page's title width
    let width: CGFloat
    let save: (String) -> Void
    @State private var text = ""

    var body: some View {
        TextField("", text: $text, prompt: Text("Name").foregroundStyle(Palette.ink.opacity(0.5)))
            .accessibilityLabel("Name")
            .onAppear { text = name }
            // (another change to the name, the AI's or a sync: the field takes it)
            .onChange(of: name) { _, n in if n != text { text = n } }
            .onChange(of: text) { old, v in
                // (shorter is always kept: a name from before this rule can be cut down)
                if v.count < old.count || ListName.fits(v, width: width) { if v != name { save(v) }; return }
                // (one letter too many: refused; a paste: what fits)
                if v.count > old.count { Feel.refuse() }
                let kept = ListName.cut(v, width: width)
                text = kept
                if kept != name { save(kept) }
            }
    }
}
