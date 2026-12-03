import SwiftUI

/// YOUR STATS AND YOUR BADGES AS THEIR OWN PAGES: a number tapped on the Profile slides its page in from the right
/// over the Profile's own moving ground; the water closes to its tab capsule while it is up (as a place page's does).
/// The back circle at the top left, where the head's left circle sits on the Map; the page's name large under it; the
/// list under that, scrolling under the one soft edge. A swipe to the right, or the back circle, slides it away and
/// the water comes back to 25%.
struct ProfilePushedPage: View {
    let kind: ProfileEdit.Sheet
    let water: Water
    @State private var edit = ProfileEdit.shared
    /// how far a swipe back has taken the page (0 at rest), shared with the Profile's words, which come back with it
    private var pull: CGFloat {
        get { edit.pagePull }
        nonmutating set { edit.pagePull = newValue }
    }

    var body: some View {
        let L = water.layout
        let w = L.W - 2 * L.side
        // (the page's name in the top row, in the middle, between the back circle and the far side, 19 Oct; it stood
        // large under the back circle)
        let listTop = L.headBottom + 12
        ZStack(alignment: .topLeading) {
            // the Profile's own ground, not a copy: the page brings only its words and its back circle, and the Profile's
            // words go out to the left as they come in (a copy of the field slid in with the page and met the one behind
            // it in a hard upright edge). It takes the taps on its empty parts, so none reaches the Profile's ground
            Color.clear
                .frame(width: L.W, height: L.H)
                .contentShape(Rectangle())
            // (the list under the title and the back circle, which float over it)
            Group {
                // THE WHOLE SCREEN'S HEIGHT (26 Nov): resting where it did, it scrolls up under the title and the back
                // circle to the screen's top with Apple's soft edge, and down under the tab capsule's glass to the
                // screen's foot, its end kept clear of the capsule (it was cut hard under the title row and through a row
                // of badges over the capsule, as Lists was this morning)
                let foot = L.H - (L.capsule.minY - 8)
                // (the page's name is the list's own top bar, in the middle of the head's row)
                let name = kind == .stats ? "Stats" : kind == .settings ? "Settings" : "Badges"
                if kind == .settings { AppSettingsList(room: L.H, top: listTop, foot: foot, title: name, titleY: L.headY) }
                else if kind == .stats { ProfileStatsList(width: w, room: L.H, top: listTop, foot: foot, side: L.side, title: name, titleY: L.headY) }
                else { ProfileBadgesList(width: w, room: L.H, top: listTop, foot: foot, side: L.side, title: name, titleY: L.headY) }
            }
            GlassCircle(icon: "back", label: "Back") { back() }
                .position(x: L.side + 22, y: L.headY)
        }
        .frame(width: L.W, height: L.H, alignment: .topLeading)
        .offset(x: pull)
        // the system's swipe back: from the left edge, the page follows the finger and goes past a third or a flick
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .onChanged { v in
                guard v.startLocation.x < 32, v.translation.width > 0 else { return }
                pull = v.translation.width
            }
            .onEnded { v in
                guard v.startLocation.x < 32 else { return }
                if v.translation.width > L.W / 3 || v.predictedEndTranslation.width > L.W / 2 { back() }
                else { withAnimation(Motion.settle) { pull = 0 } }
            })
        .accessibilityAction(.escape) { back() }
        // (opened while the tab was still switching, the water's move to closed was lost and it stood at 25% over the
        // list: once settled, it is closed again)
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            if water.stop != .closed { water.go(.closed) }
        }
    }

    private func back() {
        // (one badge open: back to all of them first)
        // (Sources open inside Settings: back to Settings first)
        if kind == .settings, edit.settingsPage != nil {
            Feel.tap()
            withAnimation(Motion.chrome) { edit.settingsPage = nil }
            withAnimation(Motion.settle) { pull = 0 }
            return
        }
        if kind == .badges, edit.badge != nil {
            Feel.tap()
            edit.badge = nil
            withAnimation(Motion.settle) { pull = 0 }
            return
        }
        withAnimation(Motion.chrome) { edit.close(water: water); pull = 0 }
    }
}
