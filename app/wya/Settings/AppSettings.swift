import SwiftUI
import AuthenticationServices

/// THE APP'S OWN SETTINGS (Part 6): their own page, pushed from the Profile's settings circle as Stats and Badges are
/// (settings open as a whole page, not a sheet; they live in the Profile; Map settings stay on the map's dot). Only rows
/// that do something, no empty boxes: Units (the phone's own by default, changed here), Sounds, Tabs (start over or keep your place), and the version. Rows
/// as Map settings' rows: the name, the value at 50%, a tap; a row of three opens its choices under it with the black
/// band on the one in use. Kept in the app's defaults the moment it changes. ABOUT, last: Sources (pushed inside the page as
/// Map settings pushes it: everything the app's maps, words, pictures, sounds and type come from, each with its
/// licence), Privacy and Terms (Account.swift), and the version. ACCOUNT first (Apple's sign-in, Sign out) and Delete
/// account alone at the foot. Three groups under their names (General, Your data, About), each name a page's section
/// title so it is never read as a row (2 Dec); Your data's Export saves everything you made as one file (DataExport).
nonisolated enum AppSettings {
    static let unitsKey = "wya.units"
    static let soundsKey = "wya.sounds"
    static let tabsKey = "wya.tabs"
    /// "phone" (the phone's region decides), "metric" or "imperial"
    static var units: String { UserDefaults.standard.string(forKey: unitsKey) ?? "phone" }
    /// the app's sounds (a stamp's thud and the few others): on unless turned off here
    static var sounds: Bool { UserDefaults.standard.object(forKey: soundsKey) as? Bool ?? true }
    /// a tab you come back to keeps your place (the default; Reset is what starts one over) or starts over ("reset");
    /// a choice made here is kept
    static var tabsReset: Bool { (UserDefaults.standard.string(forKey: tabsKey) ?? "keep") == "reset" }
}

/// THE SETTINGS PAGE'S LIST: the whole screen's height as the Stats page's list, its name in the top row
struct AppSettingsList: View {
    let room: CGFloat
    let top: CGFloat
    let foot: CGFloat
    let title: String
    let titleY: CGFloat
    @AppStorage(AppSettings.unitsKey) private var units = "phone"
    @AppStorage(AppSettings.soundsKey) private var sounds = true
    @AppStorage(AppSettings.tabsKey) private var tabs = "keep"
    /// Units' choices are open under it
    @State private var open = false
    @State private var edit = ProfileEdit.shared
    /// the export is being made (its row says so until the share sheet comes)
    @State private var saving = false
    @State private var account = Account.shared
    /// Delete account's confirm is open under it
    @State private var deleting = false

    /// a page pushed inside Settings, and its title
    private static let pages: [String: String] = ["sources": "Sources", "privacy": "Privacy", "terms": "Terms"]

    private static let unitChoices: [(String, String)] = [("phone", "Phone"), ("metric", "Metric"), ("imperial", "Imperial")]

    var body: some View {
        let sub = edit.settingsPage.flatMap { Self.pages[$0] != nil ? $0 : nil }
        // (a push of its own, as Map settings': the list out to the left as Sources comes in from the right; back the
        // other way, by the page's back circle)
        ZStack(alignment: .top) {
            if let sub {
                ScrollView {
                    Group { if sub == "sources" { SourcesPage() } else { LegalPage(kind: sub) } }.padding(.top, 8)
                }
                    .id(sub)
                    .scrollBlur(underTabs: true)
                    .scrollIndicators(.hidden)
                    .modifier(TopBar(title: Self.pages[sub], titleY: titleY, top: top))
                    .modifier(FootBar(foot: foot))
                    .transition(.move(edge: .trailing))
            } else {
                list.transition(.move(edge: .leading))
            }
        }
        .frame(height: room, alignment: .top)
        .clipped()
        // (a page: its rows are on it as it slides in, never rolled in after it has stopped)
        .environment(\.rowsRollIn, false)
        // (every line up to the size Map settings' rows hold, as those rows are: the type's line and Sources' rows grew
        // past them at the largest text)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                // ACCOUNT (the finish plan, Part A): Apple's sign-in, kept on this phone; no account server
                heading("Account")
                if account.signedIn {
                    RowWords(name: "Apple", value: "Signed in")
                        .accessibilityElement(children: .combine)
                    Button {
                        Feel.notch()
                        withAnimation(Motion.chrome) { account.signOut() }
                    } label: {
                        RowWords(name: "Sign out", value: "")
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Your stamps and lists stay on this phone")
                } else {
                    // (Apple's own button, black, a capsule, as on the first open: Apple's look rules for its sign-in)
                    SignInWithAppleButton(.continue) { r in
                        Feel.tap()
                        r.requestedScopes = [.fullName]
                    } onCompletion: { res in
                        if case .success(let a) = res, let c = a.credential as? ASAuthorizationAppleIDCredential {
                            withAnimation(Motion.chrome) { account.took(c) }
                        }
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 44)
                    .clipShape(Capsule())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
                heading("General")
                Button {
                    Feel.tap()
                    withAnimation(Motion.chrome) { open.toggle() }
                } label: {
                    RowWords(name: "Units", value: Self.unitChoices.first { $0.0 == units }?.1 ?? "Phone")
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the choices")
                if open {
                    ForEach(Array(Self.unitChoices.enumerated()), id: \.element.0) { i, c in
                        ChoiceRow(name: c.1, picked: units == c.0, delay: 0.04 * Double(i)) { pick(c.0) }
                            .transition(.identity)
                    }
                }
                // two choices: one tap switches (notch, as Map settings' two-choice rows)
                Button {
                    Feel.notch()
                    sounds.toggle()
                } label: {
                    RowWords(name: "Sounds", value: sounds ? "On" : "Off")
                }
                .buttonStyle(.plain)
                // a tab you come back to: as when the app opens, or where you left it (start over by default)
                Button {
                    Feel.notch()
                    tabs = tabs == "reset" ? "keep" : "reset"
                } label: {
                    RowWords(name: "Tabs", value: tabs == "reset" ? "Start over" : "Keep place")
                }
                .buttonStyle(.plain)
                // YOUR DATA (settings hold a place for everything): all you made in the app, saved where
                // you choose (Files, AirDrop, Mail) as one zip; the stamps live only on the phone until then
                heading("Your data")
                Button {
                    guard !saving else { return }
                    Feel.tap()
                    saving = true
                    DataExport.run { saving = false }
                } label: {
                    RowWords(name: "Export", value: saving ? "Making a copy" : "")
                }
                .buttonStyle(.plain)
                .accessibilityHint("Saves your stamps, lists, pins and profile as one file")
                // ABOUT: Sources (the type's credit is there with the rest), the version (2 Dec: the type's own line and
                // its explanation taken out)
                heading("About")
                ForEach(["privacy", "terms", "sources"], id: \.self) { k in
                    Button {
                        Feel.tap()
                        withAnimation(Motion.chrome) { edit.settingsPage = k }
                    } label: {
                        RowWords(name: Self.pages[k] ?? k, value: "", chevron: true)
                    }
                    .buttonStyle(.plain)
                }
                RowWords(name: "Version", value: Self.version)
                    .accessibilityElement(children: .combine)
                // DELETE ACCOUNT, alone at the foot as Apple puts it: a tap opens what it does and the two answers in
                // place (no alert); the black bar is the one that deletes
                Button {
                    Feel.tap()
                    withAnimation(Motion.chrome) { deleting.toggle() }
                } label: {
                    RowWords(name: "Delete account", value: "")
                }
                .buttonStyle(.plain)
                .padding(.top, 28)
                .accessibilityHint("Shows what it deletes")
                if deleting {
                    Text("Deletes your stamps, lists, pins, routes, drawings, photos and profile from this phone. It can't be undone. Export first to keep a copy.")
                        .font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.bottom, 8)
                        .transition(.identity)
                    ChoiceRow(name: "Delete everything", picked: true, delay: 0) {
                        Feel.stamp(sound: false)
                        account.deleteEverything()
                    }
                    .transition(.identity)
                    .accessibilityAddTraits(.isButton)
                    ChoiceRow(name: "Keep everything", picked: false, delay: 0.04) {
                        Feel.tap()
                        withAnimation(Motion.chrome) { deleting = false }
                    }
                    .transition(.identity)
                    .accessibilityAddTraits(.isButton)
                }
            }
            .padding(.top, 8)
        }
        .scrollBlur(underTabs: true)
        .scrollIndicators(.hidden)
        .modifier(TopBar(title: title, titleY: titleY, top: top))
        .modifier(FootBar(foot: foot))
        .frame(height: room, alignment: .top)
    }

    /// a group's name: a page's section title, larger than its rows, so a title is never read as a row
    private func heading(_ t: String) -> some View {
        Text(t).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 20).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func pick(_ id: String) {
        Feel.tap()
        units = id
        // (the choices close 0.15 s after the pick, so the black is seen on the new choice first, as Map settings')
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { withAnimation(Motion.chrome) { open = false } }
    }

    /// "1.0 (12)"
    private static var version: String {
        let i = Bundle.main.infoDictionary
        let v = i?["CFBundleShortVersionString"] as? String ?? ""
        let b = i?["CFBundleVersion"] as? String ?? ""
        return b.isEmpty || b == v ? v : "\(v) (\(b))"
    }
}
