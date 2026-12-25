import SwiftUI
import AuthenticationServices
import PhotosUI

/// THE FIRST OPEN.
/// The loading screen holds still and is the first page: the question under the logo, Sign in with Apple, and a
/// small privacy line at the bottom. Then, swiped through or on by the arrow (no page dots):
/// who are you (the picture and the name on the Profile's own ground, shaking if the name is left empty); then, over
/// the map itself (the loading screen lifts unseen behind "who are you"), on glass where the map's sheet rests: whose
/// borders (the map redrawn as each is picked), which map (Map and Style, as Map settings has them), and location
/// (Apple's own prompt). Then the sheet is there in the card's place and the head and the column come in: the map.
/// Once, ever: an account that already has a name or a handle, or a phone the app has run on before, has had it.
@MainActor @Observable
final class Onboarding {
    static let shared = Onboarding()
    private static let key = "wya.onboarded"
    /// the first open is over (or was never needed)
    private(set) var done: Bool
    /// the page on screen (0 where you at, 1 who are you, 2 whose borders, 3 which map, 4 location)
    var page = 0
    static let pages = 5
    /// over, and its last words rolled out of the card (the map's own sheet stands in the card's place already)
    private(set) var gone: Bool
    /// its two full pages, over the loading screen and the map
    var covers: Bool { !done && page < 2 }
    /// past the first page for good: the loading screen (that page's ground) has lifted, so there is no way back to it
    private(set) var pastHello = false

    /// THE APP HAS RUN HERE BEFORE: the map settings write their count into the app's defaults every launch, and have
    /// since long before the first open existed, so finding it before they load this time means an earlier version
    /// ran on this phone. Someone updating, with stamps but never a name typed, goes straight to their map.
    private static var ranBefore = false
    /// (an app that has shown its first open and was left before the end shows it again: only runs from before the
    /// first open existed count)
    private static let shownKey = "wya.onboardShown"
    static func noteEarlierRuns() {
        let d = UserDefaults.standard
        ranBefore = d.object(forKey: "mapCount") != nil && !d.bool(forKey: shownKey)
    }

    init() {
        let me = ProfileStore.shared.me
        var d = UserDefaults.standard.bool(forKey: Self.key) || !me.name.isEmpty || !me.handle.isEmpty || Self.ranBefore
        #if DEBUG
        // (a test's first open: -wyaOnboard shows it whatever the account has)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-wyaOnboard") { d = false }
        // (-wyaOnboardPage N opens it on page N, for a look at a page on a phone the test cannot swipe)
        if let i = args.firstIndex(of: "-wyaOnboardPage"), i + 1 < args.count, let n = Int(args[i + 1]) {
            d = false
            page = max(0, min(Self.pages - 1, n))
        }
        #endif
        done = d
        gone = d
        if !d { UserDefaults.standard.set(true, forKey: Self.shownKey) }
    }

    /// over: the card gives way to the map's own sheet in its place, and the head and the column come in from their
    /// edges on the chrome's spring
    func finish() {
        UserDefaults.standard.set(true, forKey: Self.key)
        // (the last question rolls out of the top as every page before it, the sheet's own words and the tabs coming in
        // from below: the one was swapped for the other in one frame, 25 Dec)
        withAnimation(Motion.chrome) { done = true; page = Self.pages } completion: { self.gone = true }
    }
    /// waits until the first open is wholly over (the start credit and the hints wait for it)
    func over() async {
        while !done { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// waits until the loading screen may lift: the first open over, or "who are you" (whose ground covers it all)
    /// in place, its slide finished, so the lift happens unseen and the map is under the pages that follow
    func wait() async {
        while true {
            while !done, page < 1 { try? await Task.sleep(for: .milliseconds(100)) }
            if done { return }
            try? await Task.sleep(for: .milliseconds(450))
            if done || page >= 1 { pastHello = true; return }
        }
    }
}

struct OnboardingView: View {
    let water: Water
    let map: MapController
    @State private var ob = Onboarding.shared
    @State private var store = ProfileStore.shared
    /// the way the last swipe went (the card's words roll up going on, down going back)
    @State private var forward = true
    @State private var shake: CGFloat = 0
    @State private var name = ""
    @State private var bio = ""
    @FocusState private var typing: Bool
    @FocusState private var typingBio: Bool
    @State private var asking = false
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    /// whose borders picked here (nothing shows chosen until one is tapped: no default), and the
    /// countries' list up
    @State private var bordersPicked: String?
    @State private var pickingCountry = false
    /// its rows are on the move
    @State private var rowsMoving = false
    /// a question's height (one font for all of them), for the arrow's place at the end of the card's last row
    @State private var questionHeight: CGFloat = 46
    /// THE ARROW'S SLOT, MEASURED (critic 18 Dec: the arrow was placed by adding a question's height to fixed steps,
    /// and every question wrote that one height, the pages off screen too, so it stood off its row when a question took
    /// two lines or the type was larger): each card page's empty
    /// slot at the end of its last row says where it is, and the arrow stands in it
    @State private var slotY: [Int: CGFloat] = [:]

    var body: some View {
        GeometryReader { g in
            let W = g.size.width, H = g.size.height
            // ONE PAGE BECOMES THE NEXT (14 Oct: the swipe only sets it off): no page follows the finger and nothing
            // pages sideways. Where you at to who are you: the
            // Profile's ground rises from the foot over the loading screen, as the sheet rises; who are you to whose
            // borders: that ground lowers away and the map is there, the glass card already in its place; from page to
            // page on the card, the card stays and only its words roll, up out of its top and up in from below
            ZStack(alignment: .topLeading) {
                // where you at?!, over the loading screen (covered by the rising ground; gone once the screen has lifted)
                if !ob.pastHello || ob.page == 0 {
                    hello(W, H).frame(width: W, height: H).accessibilityHidden(ob.page != 0)
                }
                // the card over the map, under the ground until it lowers away
                if ob.page >= 1 { cardLayer(W, H) }
                // who are you?!, on the Profile's own ground
                // (the first card's question, unseen, laid out as the card will lay it out: on who are you the arrow
                // stands where that card's slot will be, so it does not move when the card comes)
                question("whose borders", measured: true)
                    .frame(width: W).hidden().accessibilityHidden(true).allowsHitTesting(false)
                who(W, H).frame(width: W, height: H)
                    .background(LivingField(saturation: ProfileView.look.x, power: ProfileView.look.y).ignoresSafeArea())
                    // (its top the screen's own curve, as the sheet's: rising or lowering it is a sheet of the app, never
                    // a gradient cut off at a straight line; at rest the curve is the screen's corners)
                    .clipShape(RoundedRectangle(cornerRadius: water.layout.screenCorner, style: .continuous))
                    // (Reduce Motion: it fades in its place, a whole screen never slides)
                    .offset(y: ob.page == 1 || Motion.reduce ? 0 : H + 60)
                    .opacity(ob.page == 1 || !Motion.reduce ? 1 : 0)
                    .allowsHitTesting(ob.page == 1)
                    .accessibilityHidden(ob.page != 1)
            }
            .coordinateSpace(.named("onboarding"))
            .overlay(alignment: .topLeading) {
                // THE WAY ON (a next button is an arrow circle in the bottom right corner, never a wide bar across the
                // bottom): on the pages with no button of their own, at the end
                // of the card's last row (the row stops 12 pt before it; its right edge the rows' own), and on "who are
                // you" at that same point, so it never moves from page to page: it rides up with the ground, then holds
                // still while the card's words roll; it goes down off the screen for the location page's two answers and
                // while a country is being picked
                let L = water.layout
                let shown = (ob.page == 1 || ob.page == 2 || ob.page == 3) && !pickingCountry
                let y = slotY[ob.page] ?? (L.top(.quarter) + 24 + questionHeight + 16 + 44 + 12 + 22)
                GlassCircle(icon: "next", label: "Next", filled: true) { next() }
                    .position(x: W - 32 - 22, y: y)
                    // (off the screen's foot from wherever its row stands: by a set step it stopped in the middle of the
                    // countries' list, 25 Dec)
                    .offset(y: shown || Motion.reduce ? 0 : (ob.page == 0 ? H + 60 : H - y + 40))
                    .opacity(shown || !Motion.reduce ? 1 : 0)
                    .allowsHitTesting(shown)
                    .accessibilityHidden(!shown)
                    .animation(Motion.chrome, value: shown)
            }
            .frame(width: W, height: H, alignment: .topLeading)
            .contentShape(Rectangle())
            // THE SWIPE ONLY TRIGGERS IT: a swipe to the left goes on, to the right back; past the first or the last
            // page it refuses
            .simultaneousGesture(DragGesture(minimumDistance: 20)
                .onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) * 1.2 else { return }
                    if v.translation.width < -40 || v.predictedEndTranslation.width < -140 {
                        if ob.page < Onboarding.pages - 1 { next() } else { Feel.refuse() }
                    } else if v.translation.width > 40 || v.predictedEndTranslation.width > 140 {
                        if ob.page > first { previous() } else { Feel.refuse() }
                    }
                })
            // (VoiceOver: the three-finger swipe turns the pages as the swipe does; only the page on screen is read)
            .accessibilityElement(children: .contain)
            .accessibilityScrollAction { edge in
                if edge == .trailing { next() }
                else if edge == .leading, ob.page > first { previous() }
            }
        }
        .ignoresSafeArea()
        // (its words up to the size its 44 pt buttons still hold on one line, as the country card's; at AX5 the
        // pills' words ran out of them and the card)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images, photoLibrary: .shared())
        .onChange(of: photo) { _, it in
            guard let it else { return }
            Task {
                if let d = try? await it.loadTransferable(type: Data.self) { Feel.tap(); await store.setPhoto(d) }
                else { Feel.refuse() }
                photo = nil
            }
        }
    }

    /// the first page a swipe back can reach (the first one's ground, the loading screen, goes once it is left)
    private var first: Int { ob.pastHello ? 1 : 0 }

    /// back a page (the drag's, or VoiceOver's)
    private func previous() {
        typing = false; typingBio = false
        Feel.tick()
        forward = false
        withAnimation(Motion.chrome) { ob.page -= 1; pickingCountry = false }
    }

    /// on to the next page, unless this one needs something first (an empty name shakes, with a refusing feel)
    private func next() {
        // (a name left empty, or a name or bio past its limit: the line shakes and the count stays red, never cut short)
        if ob.page == 1, name.trimmingCharacters(in: .whitespaces).isEmpty || name.count > ProfileStore.nameMax
            || bio.count > ProfileStore.bioMax {
            Feel.refuse()
            withAnimation(.linear(duration: 0.07).repeatCount(5, autoreverses: true)) { shake = 1 } completion: { shake = 0 }
            typing = true
            return
        }
        if ob.page == 1 {
            let b = bio.trimmingCharacters(in: .whitespacesAndNewlines)
            store.set {
                $0.name = String(name.trimmingCharacters(in: .whitespaces).prefix(ProfileStore.nameMax))
                if !b.isEmpty { $0.bio = String(b.prefix(ProfileStore.bioMax)) }
            }
        }
        typing = false; typingBio = false
        guard ob.page < Onboarding.pages - 1 else { return }
        Feel.tick()
        forward = true
        // (the countries' list put away with its page: left open, the next page had no arrow)
        withAnimation(Motion.chrome) { ob.page += 1; pickingCountry = false }
    }

    /// the question big and close under the logo, all of it in the app's black (its "?!" was blue, lost each time the
    /// living field turned blue, and lime on the map's glass, lost over the pale sea, 25 Dec)
    private func question(_ words: String, measured: Bool = false) -> some View {
        Text(words + "?!")
            .foregroundStyle(Palette.ink)
            // (one size on every page and phone, chosen so the longest question stands on one line on the narrowest
            // phone; never shrunk to fit; at the largest type it takes a second line)
            .font(Typeface.nature(38, relativeTo: .largeTitle))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if measured { questionHeight = $0 } }
    }

    // MARK: where you at?!

    private func hello(_ W: CGFloat, _ H: CGFloat) -> some View {
        let planet = Launch.planet(W)
        return ZStack(alignment: .top) {
            // (the loading screen's logo is behind this page, in the middle; the question 28 pt under it)
            // the question, and right under it its answer's ask, with its full stop, close to the logo (14 Oct)
            VStack(spacing: 4) {
                question("where you at")
                Text("Answer the question.")
                    .font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
            .padding(.top, H / 2 + planet / 2 + 28)
            VStack(spacing: 16) {
                Spacer()
                // CONTINUE WITH APPLE: Apple's own button, black, as Apple allows it (black, white or white outlined),
                // and black as the app's own chosen fill; a capsule like every pill
                SignInWithAppleButton(.continue) { r in
                    Feel.tap()
                    r.requestedScopes = [.fullName]
                } onCompletion: { res in
                    // (no account server yet: signed in on the phone; the name Apple gives becomes your name; put
                    // away, on all the same)
                    if case .success(let a) = res, let c = a.credential as? ASAuthorizationAppleIDCredential {
                        Account.shared.remember(c.user)
                        let n = [c.fullName?.givenName ?? "", c.fullName?.familyName ?? ""].joined(separator: " ")
                            .trimmingCharacters(in: .whitespaces)
                        if !n.isEmpty { name = n }
                    }
                    next()
                }
                .signInWithAppleButtonStyle(.black)
                .frame(width: W * 2 / 3, height: 44)
                .clipShape(Capsule())
                Text("Everything stays on your phone.")
                    .font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5))
                    .padding(.bottom, 44)
            }
            .frame(width: W, height: H)
        }
        .frame(width: W, height: H)
        .contentShape(Rectangle())
    }

    // MARK: who are you?!

    private func who(_ W: CGFloat, _ H: CGFloat) -> some View {
        VStack(spacing: 20) {
            question("who are you")
            // the picture as the Profile has it: white, your first letter on it once there is one; a tap, your photos
            ZStack {
                Circle().fill(Palette.white)
                if store.me.picture == "photo", let p = store.photo {
                    Image(uiImage: p).resizable().interpolation(.high).scaledToFill()
                } else if let first = name.trimmingCharacters(in: .whitespaces).first {
                    Text(String(first).uppercased()).font(Typeface.nature(66, relativeTo: .largeTitle)).foregroundStyle(Palette.ink)
                        .dynamicTypeSize(.large)
                } else {
                    Icon5(key: "plus", ink: Palette.ink.opacity(0.5), size: 30)
                }
            }
            .frame(width: ProfileView.picture, height: ProfileView.picture)
            .clipShape(Circle())
            .contentShape(Circle())
            .onTapGesture { Feel.tap(); typing = false; choosingPhoto = true }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Picture")
            .accessibilityHint("Chooses a photo")
            // the name and the bio as the Profile has them: the name in the app's own type, the bio a reading line under
            // it (Return in the name goes on to the bio; in the bio, Done)
            VStack(spacing: 8) {
                TextField("", text: $name, prompt: Text("Name").foregroundStyle(Palette.ink.opacity(0.5)))
                    .accessibilityLabel("Name")
                    .font(Typeface.nature(34, relativeTo: .title))
                    .multilineTextAlignment(.center)
                    .textContentType(.name)
                    .submitLabel(.next)
                    .focused($typing)
                    .onSubmit { typingBio = true }
                    // (typing never stops at the limit, 24 Sep: past it, a feel once and the count in red)
                    .onChange(of: name) { o, n in if n.count > ProfileStore.nameMax, o.count <= ProfileStore.nameMax { Feel.refuse() } }
                    .frame(width: W - 64, height: 52)
                    .offset(x: sin(shake * .pi * 2) * 10)
                if name.count > ProfileStore.nameMax {
                    Text("\(name.count)/\(ProfileStore.nameMax)").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.red)
                }
                TextField("", text: $bio, prompt: Text("Bio").foregroundStyle(Palette.ink.opacity(0.5)), axis: .vertical)
                    .accessibilityLabel("Bio")
                    .font(.body)
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(1 ... 3)
                    .submitLabel(.done)
                    .focused($typingBio)
                    .onChange(of: bio) { o, n in
                        // (one paragraph: Return is Done)
                        if n.contains("\n") { bio = o; typingBio = false; return }
                        if n.count > ProfileStore.bioMax, o.count <= ProfileStore.bioMax { Feel.refuse() }
                    }
                    .frame(maxWidth: 300)
                    .frame(minHeight: 44)
                if bio.count > ProfileStore.bioMax {
                    Text("\(bio.count)/\(ProfileStore.bioMax)").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.red)
                }
            }
        }
        .frame(width: W, height: H)
        .contentShape(Rectangle())
        .onTapGesture { typing = false; typingBio = false }
    }

    // MARK: over the map: whose borders, which map, location

    /// THE CARD OVER THE MAP: clear glass in the very shape and place of the map's sheet at 25% (half while a country
    /// is being picked), which takes its place when the first open is over; inside it, the page's question and choices,
    /// which roll from one page to the next inside the glass while the card itself holds still
    private func cardLayer(_ W: CGFloat, _ H: CGFloat) -> some View {
        let L = water.layout
        let top = L.top(ob.page == 2 && pickingCountry ? .half : .quarter)
        let roll: AnyTransition = Motion.reduce ? .opacity : forward
            ? .asymmetric(insertion: .move(edge: .bottom), removal: .move(edge: .top))
            : .asymmetric(insertion: .move(edge: .top), removal: .move(edge: .bottom))
        // (the card raised or lowered as one thing, its glass and its words from the same height every frame: the glass was
        // at half in one frame, the words still on their way up through the countries' rows, 25 Dec)
        let low = L.top(.quarter), high = L.top(.half)
        return Animated(p: top) { t in
            let k = min(1, max(0, (low - t) / max(1, low - high)))
            ZStack(alignment: .topLeading) {
                // (gone the moment it is over: the sheet itself is there, the same shape)
                if !ob.done {
                    WaterShape(form: water.form(level: t))
                        .fill(Color.clear)
                        .glassEffect(Glass.see, in: WaterShape(form: water.form(level: t)))
                        .frame(width: W, height: H)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
                ZStack(alignment: .top) {
                    Group {
                        switch ob.page {
                        case 2: borders(W, H, k)
                        case 3: whichMap(W, H)
                        case 4: location(W, H)
                        default: Color.clear.frame(width: W, height: 1)
                        }
                    }
                    .padding(.top, 24)
                    // (each as tall as the card, so all travel as far: a short page came in over the tall one leaving, 25 Dec)
                    .frame(width: W, height: H - t, alignment: .top)
                    .clipped()
                    .id(ob.page)
                    .transition(roll)
                }
                .frame(width: W, height: H - t, alignment: .top)
                // (the words leave and arrive through the card's own edges, never over the map)
                .clipShape(Rectangle())
                .offset(y: t)
            }
            .frame(width: W, height: H, alignment: .topLeading)
        }
    }

    /// a page's question and its choices, as the card holds them
    private func card<C: View>(_ words: String, @ViewBuilder _ choices: () -> C) -> some View {
        VStack(spacing: 16) {
            question(words)
            choices()
        }
        .frame(maxWidth: .infinity)
    }

    /// WHOSE BORDERS (14 Oct): the three, nothing chosen until one
    /// is tapped (a swipe on with none keeps de facto, the map's own); Pick a country raises the card to half the
    /// screen with every country that has a view of its own, as Map settings > Borders lists them
    /// (`k`: how far the card is raised, 0 to 1)
    private func borders(_ W: CGFloat, _ H: CGFloat, _ k: CGFloat) -> some View {
        let pick = MapSettingsStore.shared.value.borders ?? "deFacto"
        // (the borders the map has now, chosen from the start, as the next page shows its map and look: with nothing
        // chosen the page read as a question left open, though a swipe on keeps de facto, 11 Dec)
        let shown: String? = pick
        let half = (W - 64 - 12) / 2
        let country = shown.flatMap { $0 == "deFacto" || $0 == "un" ? nil : BordersNames.name($0, map) }
        return card("whose borders") {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    // (while a country is being picked, that one alone is black)
                    choice("De facto", on: shown == "deFacto" && !pickingCountry, width: half) { pickBorders("deFacto") }
                    choice("United Nations", on: shown == "un" && !pickingCountry, width: half) { pickBorders("un") }
                }
                // (the last row stops where the arrow begins)
                HStack(spacing: 12) {
                    choice(country ?? "Pick a country", on: country != nil || pickingCountry, width: W - 64 - 56) {
                        Feel.tap()
                        withAnimation(Motion.chrome) { pickingCountry.toggle() }
                    }
                    Color.clear.frame(width: 44, height: 44).modifier(ArrowSlot(page: 2, at: $slotY, still: pickingCountry || k > 0.001))
                }
                // (always there, under the card's foot until it rises and uncovers it)
                ScrollViewReader { rows in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Self.viewCountries(map), id: \.key) { c in
                                let on = shown == c.key
                                HStack(spacing: 12) {
                                    FlagSquare(id: BordersNames.placeId(c.key), side: 28)
                                    Text(PlacePageState.curled(c.name)).font(.body).foregroundStyle(on ? Palette.white : Palette.ink).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 32)
                                .frame(width: W, height: 48)
                                // (the one picked a black bar from side to side of the card, as every chosen row)
                                .background { if on { Rectangle().fill(Palette.ink).padding(.horizontal, water.layout.sheetInset) } }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    pickBorders(c.key)
                                    withAnimation(Motion.chrome) { pickingCountry = false }
                                }
                                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                            }
                        }
                    }
                    .scrollBlur()
                    .scrollIndicators(.hidden)
                    .onScrollPhaseChange { _, ph in withAnimation(Motion.quick) { rowsMoving = ph != .idle } }
                    // (whole rows, at rest and where a scroll stops: its last was cut through its name, 25 Dec; on the
                    // way they go in and out softly)
                    .scrollTargetBehavior(RowSnap(row: 48))
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: rowsMoving ? 12 : 0)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: rowsMoving ? 12 : 0)
                        }
                    }
                    // (down to the screen's foot: the card's top at half, its question, two rows of choices and their gaps above)
                    .frame(width: W, height: max(96, floor((H - water.layout.top(.half) - 232) / 48) * 48))
                    .offset(y: 48 * (1 - k))
                    .allowsHitTesting(pickingCountry)
                    .accessibilityHidden(!pickingCountry)
                    // (raised again: at the one already picked)
                    .onChange(of: pickingCountry) { _, up in if up, let shown { rows.scrollTo(shown, anchor: .top) } }
                }
            }
        }
    }

    private func pickBorders(_ v: String) {
        bordersPicked = v
        set("borders", v, now: MapSettingsStore.shared.value.borders == v)
    }

    /// the countries with a view of their own (disputes.json), by name
    static func viewCountries(_ map: MapController) -> [(key: String, name: String)] {
        (Bundle.main.url(forResource: "disputes", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(DisputeFile.self, from: $0) }?.views ?? [])
            .map { ($0, BordersNames.name($0, map)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// which map: Map settings' first two rows, Map and Style, their choices as they are there
    private func whichMap(_ W: CGFloat, _ H: CGFloat) -> some View {
        let s = MapSettingsStore.shared.value
        let rows = MapSettingsRows.all.filter { $0.id == "map" || $0.id == "style" }
        return card("which map") {
            VStack(spacing: 12) {
                ForEach(rows) { row in
                    let cs = MapSettingsRows.choices(row, s)
                    // (the last row stops where the arrow begins)
                    let last = row.id == rows.last?.id
                    let w = (W - 64 - (last ? 56 : 0) - 12 * CGFloat(cs.count - 1)) / CGFloat(cs.count)
                    HStack(spacing: 12) {
                        ForEach(cs) { c in
                            // The Map row's pair names itself as maps so the grid reads as two questions.
                            choice(row.id == "map" ? c.name + " map" : c.name, on: row.get(s) == c.id, width: w) {
                                set(row.id, c.id, now: row.get(s) == c.id)
                            }
                        }
                        if last { Color.clear.frame(width: 44, height: 44).modifier(ArrowSlot(page: 3, at: $slotY)) }
                    }
                }
            }
        }
    }

    /// a setting picked here is picked in Map settings, and the map behind follows at once; the page stays, so the
    /// choice is seen on the map and another can be tried, until it is swiped on
    private func set(_ id: String, _ v: String, now: Bool) {
        Feel.tap()
        if !now { Task { await MapSettingsRows.set(id, v, map: map) } }
    }

    private func location(_ W: CGFloat, _ H: CGFloat) -> some View {
        let half = (W - 64 - 12) / 2
        return card("can we find you") {
            HStack(spacing: 12) {
                choice("Not now", on: false, width: half) { Feel.tap(); ob.finish() }
                choice("Allow", on: true, width: half) {
                    guard !asking else { return }
                    asking = true
                    Feel.tap()
                    // (Apple's own prompt; whatever the answer, on into the map)
                    Task { await OneFix.shared.ask(); ob.finish() }
                }
            }
        }
    }

    /// a choice: half the row, black when it is the one (as the app's chosen chips are), clear glass otherwise
    private func choice(_ t: String, on: Bool, width: CGFloat, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.body.weight(.semibold)).foregroundStyle(on ? Palette.white : Palette.ink)
                // (a picked country's name rolls in over the words it replaces)
                .contentTransition(.numericText())
                .lineLimit(1)
                // (never shrunk: the words stop growing at the size the half-width pill holds whole)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .frame(width: width, height: 44)
                .background { if on { Capsule().fill(Palette.ink) } }
                .glassEffect(on ? Glass.see : Glass.see.interactive(), in: .capsule)
        }
        .buttonStyle(.press)
    }
}


/// an arrow slot's middle, in the first open's own space (read at rest: the card's rolling words move by a transition,
/// which the slot's place does not follow)
private struct ArrowSlot: ViewModifier {
    let page: Int
    @Binding var at: [Int: CGFloat]
    /// its row is away from its place (the card raised): the arrow's place stays the one it comes back to
    var still = false
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("onboarding")).midY } action: { y in
            if !still, abs((at[page] ?? -1) - y) > 0.5 { at[page] = y }
        }
    }
}
