import SwiftUI

/// THE REGION MAP'S LINE IN THE SHEET (6.6, as the old native app had it in its band: paintLevels / levelWords): the
/// country's name, and under it every level the country has on one line that slides sideways when it is wider than
/// the sheet (14 Nov; it never wraps onto a second line), the level shown a black chip with white words. No flag, no
/// number.
/// A tap on a level shows it. A level that can't be had now says "Not ready" in its place (no network), or
/// "Couldn't load" (the server answered wrong); a tap on either tries again. A finer level still coming after 0.4 s
/// has the small working mark beside its word (12.5).
struct RegionLevels: View {
    struct Level: Identifiable, Equatable { let row: Int; let word: String; var id: Int { row } }
    let name: String
    let levels: [Level]
    let current: Int
    let notReady: Int?
    var failed = false
    var loading: Int? = nil
    /// over a photo of the earth the words are white, as the shapes under them are (black on a night sea was not to be
    /// read, 24 Dec); the chip stays black
    var night = false
    private var ink: Color { night ? Palette.white : Palette.ink }
    let width: CGFloat
    let visible: Bool
    let pick: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// a level's chip width: its word at body semibold for the type size in use, and the chip's 12 pt each side
    static func chipWidth(_ s: String, size: DynamicTypeSize) -> CGFloat {
        let base = UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(size, .xxxLarge))))
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        return ceil((s as NSString).size(withAttributes: [.font: font]).width) + 24
    }

    var body: some View {
        VStack(spacing: 12) {
            // the name at the Countries caption's name size, the levels at the size of its tail (17 pt), set to use the
            // water: lines 10 pt apart, words 18 pt apart
            // (one line inside the levels' 24 pt margins, never past them; the type never shrinks to fit, 15 Nov)
            roll(name).font(.title2.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: width - 48)
                .accessibilityAddTraits(.isHeader)
            if levels.count > 1 {
                let words = levels.map { $0.row == notReady ? (failed ? "Couldn’t load" : "Not ready") : $0.word }
                let ws = words.enumerated().map { Self.chipWidth($0.element, size: typeSize) + (levels[$0.offset].row == loading ? 26 : 0) }
                // ALL ON THE SCREEN, WHOLE (critic 11 Dec: France's "Arrondissements" ran out through the line's soft
                // end, read as cut): the levels on one centred line; too many for it, on two, the first line ending
                // where the next word would not fit and each centred. Never a word faded at an edge, never the type
                // made smaller to fit, no sideways scrolling: every level is a tap away where it stands.
                let cur = levels.firstIndex { $0.row == current } ?? 0
                let laid = Self.lines(ws, current: cur, width: width - 16, gap: 2, more: 52)
                let hidden = levels.indices.filter { k in !laid.joined().contains(k) }
                // ONE CHIP SLIDING (11 Dec films: a chip fading out on one level and in on the other left the picked word
                // white on nothing, the old one black on black; two chips matched crossfaded grey mid-way): one black
                // chip, drawn once where the level shown is, slides to the one picked; every word is ink, and a white
                // copy of the words shows only inside the chip, so a word turns white just as far as the chip is over it
                lines(laid, hidden: hidden, words: words, white: false)
                    .backgroundPreferenceValue(ChipAt.self) { a in
                        GeometryReader { g in if let a, visible { Capsule().fill(Palette.ink).frame(width: g[a].width, height: g[a].height).position(x: g[a].midX, y: g[a].midY) } }
                    }
                    .overlayPreferenceValue(ChipAt.self) { a in
                        lines(laid, hidden: hidden, words: words, white: true)
                            .allowsHitTesting(false).accessibilityHidden(true)
                            .mask { GeometryReader { g in if let a { Capsule().frame(width: g[a].width, height: g[a].height).position(x: g[a].midX, y: g[a].midY) } } }
                    }
                // (two lines 40 pt apart and 8 under the name, not 44 and 12: the second line's chip stood in the soft
                // edge above the tabs, its foot fading to nothing)
                .padding(.top, laid.count > 1 ? -4 : 0)
                // another country's levels come in one frame, never moved from the last one's (11 Dec film: Algeria's
                // "Towns" faded out where it stood, over France's "Departments", for six frames); within one country
                // the chip still slides
                .transaction(value: levels) { $0.animation = nil; $0.disablesAnimations = true }
                .animation(Motion.quick, value: current)
                .animation(Motion.quick, value: loading)
                // (the words' places change with the words, in the same frame: see `roll`)
                .transaction(value: visible) { $0.animation = nil; $0.disablesAnimations = true }
            }
        }
        .foregroundStyle(ink)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// the lines the levels take, in their order (-1 is the more chip): one if they fit; else two, split where the
    /// longer line is the shortest (France's five: Regions Departments / Arrondissements Cantons Towns); more than two
    /// lines hold (France's six with Communes: the 25% water has room for two), the first that fit, the level shown
    /// always among them, and the more chip with the rest
    static func lines(_ ws: [CGFloat], current: Int, width: CGFloat, gap: CGFloat, more: CGFloat) -> [[Int]] {
        func w(_ ks: ArraySlice<Int>) -> CGFloat { ks.map { $0 < 0 ? more : ws[$0] }.reduce(0, +) + gap * CGFloat(max(0, ks.count - 1)) }
        func two(_ ks: [Int]) -> [[Int]]? {
            if w(ks[...]) <= width || ks.count < 2 { return [ks] }
            let k = (1..<ks.count).filter { w(ks[..<$0]) <= width && w(ks[$0...]) <= width }
                .min { max(w(ks[..<$0]), w(ks[$0...])) < max(w(ks[..<$1]), w(ks[$1...])) }
            return k.map { [Array(ks[..<$0]), Array(ks[$0...])] }
        }
        if let l = two(Array(ws.indices)) { return l }
        for m in stride(from: ws.count - 1, through: 1, by: -1) {
            var ks = Array(0..<m)
            if current >= m { ks[m - 1] = current }
            if let l = two(ks + [-1]) { return l }
        }
        return [[current, -1]]
    }

    /// THE MORE CHIP: three dots where the levels that did not fit would go; a tap lists them, a pick turns to it
    private func more(_ rest: [Level]) -> some View {
        Menu {
            ForEach(rest) { m in Button(m.word) { pick(m.row) } }
        } label: {
            ToolDots(ink: ink)
                .frame(width: 52, height: 34)
                .frame(height: 40)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        // (in the levels' own order: opening upward, the menu turned them round, Towns over Communes)
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More levels")
    }

    /// a level's word, and its working mark while it loads
    private func label(_ word: String, _ coming: Bool) -> some View {
        HStack(spacing: 0) {
            roll(word)
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
            // the mark grows from its own centre (A12.2) as its room opens beside the word, and goes
            // back into it as the level arrives (A12.3); the words beside it move, never jump
            WorkingMark(size: 20, running: coming)
                .opacity(coming ? 1 : 0)
                .transaction { $0.animation = nil }
                .frame(width: coming ? 26 : 0, alignment: .trailing)
        }
    }

    /// one level's word: black chip on the level shown, a tap on another turns to it, held the levels as a menu
    /// the levels' lines, in ink, or their white copy (words only, nothing to tap)
    private func lines(_ laid: [[Int]], hidden: [Int], words: [String], white: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(laid.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 2) {
                    ForEach(line, id: \.self) { k in
                        if white {
                            label(k < 0 ? "" : words[k], levels.indices.contains(k) && levels[k].row == loading)
                                .opacity(k < 0 ? 0 : 1)
                                .padding(.horizontal, 12).frame(width: k < 0 ? 52 : nil, height: 40)
                        } else if k < 0 { more(hidden.map { levels[$0] }) } else { chip(k, levels[k], words[k]) }
                    }
                }
                .fixedSize()
                .frame(width: width, height: laid.count > 1 ? 40 : 44)
            }
        }
        .foregroundStyle(white ? Palette.white : ink)
    }

    @ViewBuilder private func chip(_ k: Int, _ l: Level, _ word: String) -> some View {
        let here = l.row == current
        let coming = l.row == loading
        label(word, coming)
            .padding(.horizontal, 12)
            .frame(height: 34)
            // (where the chip goes: it goes with the words; left behind, it lay over Upload's Photos as a black bar)
            .anchorPreference(key: ChipAt.self, value: .bounds) { here ? $0 : nil }
        .frame(height: 40)
        .accessibilityElement(children: .combine)
        .accessibilityValue(coming ? "Loading" : "")
        .contentShape(Rectangle())
        .onTapGesture {
            guard !here else { return }
            Feel.tap()
            pick(l.row)
        }
        .accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
        // A LEVEL'S WORD HELD (11.5): the country's levels as rows, a quicker pick on a small
        // phone; the one shown unavailable (the current row, 11.3)
        .contextMenu {
            Section(name) {
                ForEach(levels) { m in
                    Button(m.word.prefix(1).uppercased() + m.word.dropFirst()) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pick(m.row) }
                    }
                    .disabled(m.row == current)
                }
            }
        }
    }

    /// a word: there, or a blank of its length (never faded, never scaled). It changes in one frame, its place with
    /// it: while the change was still animated the words cut in at once but the line took a quarter of a second to
    /// re-space from the blanks' widths, so for a frame "communes" and "towns" stood as one word (12 Nov strip)
    private func roll(_ s: String) -> some View {
        Text(visible ? s : Caption.blank(s, "\u{2002}"))
            .contentTransition(.identity)
            .transaction(value: visible) { $0.animation = nil; $0.disablesAnimations = true }
            .transaction(value: s) { $0.animation = nil; $0.disablesAnimations = true }
    }
}

/// where the level shown stands, for its one chip
private struct ChipAt: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
