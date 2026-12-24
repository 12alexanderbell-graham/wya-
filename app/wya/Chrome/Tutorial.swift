import SwiftUI

/// THE TUTORIAL (Part 5): a box under the head saying one thing to do, in a few words; once you have done it (or
/// tapped the box) the next. It comes once, right after the first open, and never again. Each line is shown with the
/// wordless hint that already plays that gesture (the dot turning, the gear coming), so the words and the move come
/// together. Four lines: a country's card, turning the dot, holding it, the two other tabs.
@MainActor @Observable
final class Tutorial {
    static let shared = Tutorial()
    private static let key = "wya.tutorial.done"
    /// begun once (set as its first line shows): a tutorial begun and left before its end, the app closed on it, comes
    /// back at the next open; one never begun (the first open over before it existed) stays away
    private static let begunKey = "wya.tutorial.begun"

    enum Step: Int, CaseIterable { case card, turn, hold, tabs }
    /// the line on screen (nil: no tutorial)
    private(set) var step: Step?

    static let words: [Step: String] = [
        .card: "Tap a country to open it.",
        // (the circle, as the last line names the square and the triangle; the map has many dots)
        // (the long two broken by hand at their phrase, two even lines: left to wrap they broke "for / your profile")
        .turn: "Swipe the circle sideways\nfor regions, places and pins.",
        .hold: "Hold the circle for map settings.",
        // (as the three before it, a move and what it gives: "The triangle is you" named a shape, not a place to go,
        // critic 17 Dec)
        .tabs: "Tap the square for your lists,\nthe triangle for your profile.",
    ]

    var done: Bool { UserDefaults.standard.bool(forKey: Self.key) }

    /// after the first open: once, unless it has been seen
    func begin() {
        guard !done, step == nil else { return }
        UserDefaults.standard.set(true, forKey: Self.begunKey)
        withAnimation(Motion.chrome) { step = .card }
    }
    /// at an open after the first: the tutorial again if it was begun and not finished
    func resume() {
        guard UserDefaults.standard.bool(forKey: Self.begunKey) else { return }
        begin()
    }
    /// shown again whatever was seen (the test driver)
    func replay() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        step = nil
        // (a test's look: not marked begun, so one left unfinished does not come back at the next open)
        withAnimation(Motion.chrome) { step = .card }
    }

    /// that thing done (or the box tapped on it): the next line, or the end
    func did(_ s: Step) {
        guard step == s else { return }
        next()
    }
    func next() {
        guard let s = step else { return }
        if let n = Step(rawValue: s.rawValue + 1) {
            // (animated: the old line rolls up out of the box as the next rolls in, the box easing to the new line's
            // height; set bare, the words and the height changed in one frame, film 181)
            withAnimation(Motion.chrome) { step = n }
        } else {
            UserDefaults.standard.set(true, forKey: Self.key)
            withAnimation(Motion.chrome) { step = nil }
        }
    }
    /// put away without being finished (it comes back at the next open, resume())
    func stop() { withAnimation(Motion.chrome) { step = nil } }
}

/// THE BOX: the width of the head's row, 8 pt under it, one or two centred lines in the app's black, the system's frosted glass
/// (words over the map need it, as search's results box and What's here? have it). It comes out from under the head
/// row and goes back under it (cut at the row's foot, so it never crosses the circles); its words change at once.
struct TutorialBox: View {
    let layout: Layout
    /// the map is on screen with nothing over it that the box would sit on
    let on: Bool
    /// a country's region map is up: its first line names a region, as a region is what a tap opens there
    var regionMap = false
    /// a tap on this map opens a country or a region (Countries, Regions): the first line waits on Places and Pins,
    /// where no tap opens one (the line asking for a country tap stood over Pins for a person who swiped there first)
    var tapOpens = true
    @State private var tutorial = Tutorial.shared
    @State private var card = CardState.shared
    @State private var region = RegionCardState.shared
    @State private var passport = Passport.shared
    /// the box's height, for how far it slides back under the head row
    @State private var boxH: CGFloat = 52
    @Environment(\.greyAway) private var away
    /// it has come all the way out from under the head
    @State private var landed = false
    /// nothing has stood where it comes for a second
    @State private var clear = false

    var body: some View {
        let L = layout
        let w = L.W - 2 * L.side
        // (a card up: the box steps back under the head, its card's title and buttons are where it stood, and its next
        // line comes once the card has gone)
        // (the passport is a country's card now: out, the box steps back as for a card; left up, "Tap a country to open
        // it" stood over the open passport's name and never went, as only the old card counted as opened, 10 Dec)
        let free = on && !card.isOpen && !region.isOpen && !passport.shown && (tutorial.step != .card || tapOpens)
        // (it goes at once and comes back once the place has been free a second: it came out while search was still
        // closing, the list sliding over its words, and went again as the flight's passport opened)
        let shown = free && clear
        let up = shown && tutorial.step != nil
        ZStack(alignment: .top) {
            if shown, let s = tutorial.step {
                Button {
                    Feel.tap()
                    tutorial.next()
                } label: {
                    // (no count of how many lines come)
                    let line = s == .card && regionMap ? "Tap a region to open it." : Tutorial.words[s] ?? ""
                    ZStack {
                        Text(line)
                            .font(.body)
                            .foregroundStyle(Palette.ink)
                            // (centred, as the head row over it is: the dot, the caption and its number all stand on
                            // the screen's middle line, 2 Dec)
                            .multilineTextAlignment(.center)
                            // (two lines; at the largest type a half may wrap once more)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .frame(minHeight: 52)
                            // (the next line: this one rolls up out of the box and the next comes up from under it,
                            // edge to edge, cut at the box's edge, never faded; by the box's height, not 90: further,
                            // the box stood empty between the two, film 182)
                            .id(line)
                            .transition(.asymmetric(insertion: .offset(y: boxH), removal: .offset(y: -boxH)))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(width: w)
                .glassEffect(PageGlass.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .greysMap(radius: 22)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { boxH = $0 }
                .padding(.top, 8)
                .accessibilityHint(tutorial.step == .tabs ? "Ends the tips" : "Shows the next tip")
                // (out from under the head row: moved its own height and the gap, cut at the row's foot; exactly
                // that, not 120: a 60 pt box moved 120 was gone before half its way and left in a frame, film 181)
                // (Reduce Motion: it fades where it stands, as the cards do)
                .transition(Motion.reduce ? .opacity : .offset(y: -(boxH + 8)))
            }
        }
        // (its grey is there only while it stands: told only where the box ends up, never where it is on the way, the grey
        // stood behind the head row as a bar all the while the box stepped back, and lay below it as it came out, 23 Dec)
        .environment(\.greyAway, away || !up || !landed)
        .task(id: up) {
            landed = false
            guard up, (try? await Task.sleep(for: .seconds(0.38 * Motion.slow))) != nil else { return }
            landed = true
        }
        .task(id: free) {
            guard free else { clear = false; return }
            guard (try? await Task.sleep(for: .seconds(1 * Motion.slow))) != nil else { return }
            clear = true
        }
        .frame(width: L.W, height: 140, alignment: .top)
        .clipped()
        .position(x: L.W / 2, y: L.headBottom + 70)
        .animation(Motion.chrome, value: shown)
        .allowsHitTesting(shown && tutorial.step != nil)
        // a card opened: its line is done
        .onChange(of: card.isOpen) { _, open in if open { tutorial.did(.card) } }
        .onChange(of: region.isOpen) { _, open in if open { tutorial.did(.card) } }
        .onChange(of: passport.isOpen) { _, open in if open, !passport.browsing { tutorial.did(.card) } }
        // the gesture's own wordless hint plays under its words, once they are on screen
        .onChange(of: shown ? tutorial.step : nil) { _, s in
            if s == .turn { Hints.shared.show(turn: true) }
            if s == .hold { Hints.shared.show(turn: false) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityHidden(!shown || tutorial.step == nil)
    }
}
