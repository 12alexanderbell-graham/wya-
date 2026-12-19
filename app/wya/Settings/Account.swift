import SwiftUI
import AuthenticationServices
import ActivityKit

/// YOUR ACCOUNT (the finish plan, Part A): there is no account server; everything you make stays on this phone. Signing
/// in with Apple gives the app your name and nothing else is kept but Apple's id for you, so Settings can say you are
/// signed in, sign you out, and delete everything. Delete takes every file you made off the phone (stamps, lists, pins,
/// routes, drawings, your photos, your profile, the app's settings) and asks for it again at the next launch, before
/// anything is read, so nothing the open app writes on its way out survives. The map's own data (the copy the app
/// downloads, not yours) stays.
@MainActor @Observable
final class Account {
    static let shared = Account()
    nonisolated static let userKey = "wya.apple.user"
    /// Apple's id for you, kept when you sign in (nil: not signed in on this phone)
    private(set) var user: String? = UserDefaults.standard.string(forKey: Account.userKey)
    /// everything was deleted this run: the app shows only that, until it is opened again
    private(set) var deleted = false

    var signedIn: Bool { user != nil }

    /// Apple's sign-in, from Settings' own Apple button: its id kept; the name it gives (only the first time) fills an
    /// empty name
    func took(_ c: ASAuthorizationAppleIDCredential) {
        remember(c.user)
        let n = [c.fullName?.givenName ?? "", c.fullName?.familyName ?? ""].joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if !n.isEmpty, ProfileStore.shared.me.name.isEmpty { ProfileStore.shared.set { $0.name = n } }
    }

    func remember(_ id: String) {
        user = id
        UserDefaults.standard.set(id, forKey: Self.userKey)
    }

    /// signed out: Apple's id forgotten on this phone; your stamps and lists stay (they were never on a server)
    func signOut() {
        user = nil
        UserDefaults.standard.removeObject(forKey: Self.userKey)
    }

    /// at launch: an id Apple says is revoked (turned off in the phone's Apple Account settings) is forgotten
    func check() {
        guard let u = user else { return }
        ASAuthorizationAppleIDProvider().getCredentialState(forUserID: u) { state, _ in
            guard state == .revoked || state == .notFound else { return }
            Task { @MainActor in Account.shared.signOut() }
        }
    }

    /// DELETE: the lock screen's plan taken off, every file you made removed, and the same asked of the next launch
    func deleteEverything() {
        Self.ask()
        // (Pins' tracking stopped first: it kept watching where you went and would have written a new Tracked map
        // after the wipe, critic 17 Dec)
        PinTracker.shared.follow("off")
        PlanLive.stop()
        Task { for a in Activity<PlanLiveAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
        Self.wipe()
        Self.ask()
        user = nil
        deleted = true
    }

    // MARK: the files

    /// the mark that asks the next launch to delete again, kept outside every folder that is cleared
    nonisolated private static var pendingFile: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appendingPathComponent("wya-delete-pending")
    }
    nonisolated private static func ask() {
        if let f = pendingFile { try? Data().write(to: f) }
    }

    /// at launch, first thing: a delete asked for last run is done again before any store reads its file
    nonisolated static func finishDelete() {
        guard let f = pendingFile, FileManager.default.fileExists(atPath: f.path) else { return }
        wipe()
        try? FileManager.default.removeItem(at: f)
    }

    nonisolated private static func wipe() {
        let fm = FileManager.default
        func clear(_ dir: URL?, keep: (String) -> Bool = { _ in false }) {
            guard let dir, let items = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            for n in items where !keep(n) { try? fm.removeItem(at: dir.appendingPathComponent(n)) }
        }
        // your files (lists, profile, pins, routes, drawings, your photos); "data" is the map's downloaded copy
        clear(fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first) { $0 == "data" }
        clear(fm.urls(for: .documentDirectory, in: .userDomainMask).first)
        clear(fm.urls(for: .cachesDirectory, in: .userDomainMask).first)
        // what was made to be sent or opened elsewhere: pin files, books as PDF, plans as calendar files, your photos
        // and files copied in to upload (9 Dec: these stayed until iOS emptied the folder)
        clear(fm.temporaryDirectory)
        // the shared ones: your stamps and the map's settings, the plans' maps for the lock screen, and the shared
        // defaults (9 Dec: the lock screen's map pictures in "live" stayed)
        if let g = fm.containerURL(forSecurityApplicationGroupIdentifier: MarkStore.group) {
            clear(g.appendingPathComponent("Library/Application Support", isDirectory: true))
            clear(g.appendingPathComponent("Library/Caches", isDirectory: true))
            clear(g.appendingPathComponent("live", isDirectory: true))
        }
        // the web's own memory of what was looked at (Wikipedia, Commons): its kept answers and its cookies
        URLCache.shared.removeAllCachedResponses()
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        UserDefaults(suiteName: MarkStore.group)?.removePersistentDomain(forName: MarkStore.group)
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
    }
}

/// AFTER DELETE: the app's ground, the mark at rest, and what happened. Nothing else can be touched this run.
struct DeletedCover: View {
    var body: some View {
        ZStack {
            Palette.cream
            VStack(spacing: 20) {
                LogoMark().frame(width: 88, height: 88)
                VStack(spacing: 6) {
                    Text("Everything is deleted.").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
                    Text("wya starts fresh the next time it opens.")
                        .font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 32)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// PRIVACY AND TERMS: plain words, what is true of this app today. Pushed inside Settings as Sources is.
struct LegalPage: View {
    let kind: String

    private typealias Part = (String?, String)

    /// (only what is true of this build: the data server named only once the app asks one, and the phone's own backups
    /// named, restudy 17 Dec)
    /// (the AI's part only in a build that has it on: the first release has none, and its page said nothing of what a
    /// question sends when it is on, critic 18 Dec; a taken-off stamp's 30 days said, as Keep it does them)
    private static var privacy: [Part] { [
        (nil, "Last changed 19 December 2026."),
        ("Your things stay on your phone", "Your stamps, wishes, visits, lists, plans, pins, routes, drawings, photos and profile are kept on this phone, and in the phone’s own backups if you have them on (iCloud or your computer, which are yours). We have no server that holds them, and we never see them."),
        ("Signing in with Apple", "Apple gives the app your name, which becomes the name on your profile, and an id that stays on this phone so the app knows you signed in. We keep no account. You can sign out, or stop using Apple’s sign-in for wya in your phone’s Apple Account settings."),
        ("Your location", "Used on the phone to show where you are on the map and, if you turn on Pins’ tracking, to drop pins where you go. It is never sent to us."),
        ("What the app asks other services for", "Pictures of places come from Wikimedia Commons; facts and short descriptions from Wikidata and Wikipedia; the Apple map and place search from Apple\(DevDataClient.hosted == nil ? "" : "; and place data the app does not carry from wya’s own data server, run on Cloudflare, which keeps no record of who asked"). Your phone asks them as any browser would, so they see the request and your phone’s internet address, never your stamps or anything you made. Their own privacy policies apply."),
        ("No ads, no tracking", "There are no ads, no analytics and nothing that follows you between apps."),
    ] + (FirstRelease.ai && AIService.connected ? [
        ("Asking the AI", "When you ask wya something through Siri, your question goes to Anthropic’s Claude, which answers it, with what it needs to: the countries you stamped, lived in and wish to visit, your nationality, your name and what is on the screen. Nothing is sent until you ask. Anthropic’s own privacy policy applies."),
    ] : []) + [
        ("Keeping a copy, deleting it all", "Settings, Export saves everything you made as one file wherever you choose. A stamp you take off keeps what you wrote about it on this phone for 30 days, so stamping it again brings it all back; then it is deleted. Settings, Delete account (Delete, when you are not signed in) deletes all of it from this phone at once. It cannot be undone."),
    ] }

    private static let terms: [Part] = [
        (nil, "Last changed 9 December 2026."),
        ("Using wya", "wya is free to use for your own travels. Please don’t use it to break the law or to harm anyone."),
        ("The facts are a guide", "Places, borders, facts, travel advice and holidays come from open sources (all listed in Sources) and can be wrong or out of date. Check anything that matters, such as visas, safety and entry rules, with the official source before you go."),
        ("What you make is yours", "Your stamps, lists, notes and photos belong to you. They stay on your phone, and you can export or delete them at any time."),
        ("The app as it is", "wya is offered as it is, without promises that it will always work or always be right. As far as the law allows, we are not responsible for losses from using it."),
        ("Other people’s work", "Maps, pictures, type and sounds in wya belong to their makers and are used under their licences, listed in Sources."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array((kind == "terms" ? Self.terms : Self.privacy).enumerated()), id: \.offset) { _, p in
                VStack(alignment: .leading, spacing: 4) {
                    if let h = p.0 {
                        Text(h).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Text(p.1).font(p.0 == nil ? .subheadline : .body)
                        .foregroundStyle(Palette.ink.opacity(p.0 == nil ? 0.5 : 1))
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .padding(.bottom, 24)
    }
}
