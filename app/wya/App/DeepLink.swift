import Foundation

/// the tab on screen (0 the Map, 1 Lists, 2 the Profile), for what opens from outside it (Siri, a page's button)
@MainActor enum TabNow {
    static var value = 0
    /// the tab chosen, as the tab bar chooses it
    static func choose(_ t: Int) { NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: t) }
}
import CoreGraphics

/// A PLACE SHARED (critic 17 Dec): Messages got `wya://country/fr`, dead text for anyone without the app (and two link
/// forms, `wya://country/fr` and `wya://page/c:fr`). Now the name and an Apple Maps link, which opens for everyone, as a
/// pin and your own place already share; a town or region named with its country so the link finds the right one
@MainActor enum PlaceShare {
    static func url(name: String, key: PlaceKey, cc: String) -> URL? {
        let country = key.kind == .country || cc.isEmpty ? "" : PlacePageState.countryName(cc)
        // (a town or a sight with its point, as Apple's own share has it: by name alone Portland lost its state and the
        // link could open the other one, critic 18 Dec)
        var at: (lat: Double, lon: Double)?
        if key.kind == .town, let h = TownIndex.shared.hit(key.id) { at = (h.lat, h.lon) }
        if key.kind == .thing, let t = ThingStore.shared.thing(key.id)?.thing {
            let g = EqualEarth.unproject(SIMD2(Double(t.at.x), Double(t.at.y)))
            at = (g.lat, g.lon)
        }
        return url(query: country.isEmpty || name.hasSuffix(country) ? name : name + ", " + country, at: at)
    }
    /// what to look for ("Kyoto, Japan") as an Apple Maps link, near its point where it is known
    /// (+, & and = written as themselves: a "+" in a name read as a space)
    static func url(query q: String, at: (lat: Double, lon: Double)? = nil) -> URL? {
        var safe = CharacterSet.urlQueryAllowed
        safe.remove(charactersIn: "+&=")
        guard let e = q.addingPercentEncoding(withAllowedCharacters: safe) else { return nil }
        let near = at.map { String(format: "&ll=%.5f,%.5f", $0.lat, $0.lon) } ?? ""
        return URL(string: "https://maps.apple.com/?q=" + e + near)
    }
    /// a town, region or thing's share: its name with its country, and the link
    static func items(_ words: String) -> [Any] { [words] + (url(query: words).map { [$0] } ?? []) }
}

/// LINKS INTO THE MAP (Part 19.6): `wya://place/<id>` and `wya://country/<id>` open the Map and fly to the place
/// exactly as a search result does, through the same action (`map.show`, source `link`). Everything transient closes
/// first, keeping its changes, as a tab change does; a locked map still flies (looking is allowed); no haptic (no
/// finger touched the app). From a cold launch the camera is framed on the place before the loading screen lifts, so
/// no flight from home is seen. An unknown id leaves the app where it was and is said (`follow`); an unknown kind is logged.
/// `wya://list|plan|tier|book/<id>` open that one in Lists. Not here yet (logged): settings links, universal links.
@MainActor
enum DeepLink {
    /// a link that came before the map was ready (a cold launch): opened once it is, under the loading screen
    static var waiting: URL?

    /// the place's index for a link the Map can open, or nil
    static func place(_ url: URL, map: MapController) -> String? {
        guard url.scheme?.lowercased() == "wya", let kind = url.host?.lowercased(), kind == "place" || kind == "country",
              let id = url.pathComponents.dropFirst().first?.lowercased(), map.world?.placeIndex[id] != nil else { return nil }
        return id
    }

    /// a link handed over by iOS: opened, or said why not (a plan deleted since its lock screen was drawn, a place no
    /// longer known: the app came up and nothing happened, 25 Dec)
    static func follow(_ url: URL, map: MapController, close: () -> Void) async {
        guard map.ready else { waiting = url; return }
        if await !open(url, map: map, close: close) { say(url) }
    }
    /// the link that opened the app led nowhere: said once the loading screen has gone
    static var missed: URL?
    static func say(_ url: URL) {
        guard url.scheme?.lowercased() == "wya" else { return }
        switch url.host?.lowercased() {
        case "list": Water.refuse("List not found")
        case "plan": Water.refuse("Plan not found")
        case "tier": Water.refuse("Tier list not found")
        case "book": Water.refuse("Book not found")
        case "page", "place", "country": Water.refuse("Place not found")
        default: break
        }
    }

    /// open it now (the map is ready): `close` puts away whatever is out; true when it was opened
    @discardableResult
    static func open(_ url: URL, map: MapController, from origin: CGRect? = nil, close: () -> Void) async -> Bool {
        guard map.ready else { waiting = url; return false }
        // A LIST'S, PLAN'S, TIER LIST'S OR BOOK'S LINK (`wya://plan/<id>`, the lock screen's plan tapped, PlanLive;
        // `wya://list/<id>`, Siri's Open a list; `wya://tier/<id>`, `wya://book/<id>`): Lists, that kind, that one open
        if url.scheme?.lowercased() == "wya", let host = url.host?.lowercased(), ["list", "plan", "tier", "book"].contains(host) {
            let id = url.pathComponents.dropFirst().first ?? ""
            let b = ListsStore.shared.book
            let kind: Int? = switch host {
            case "list": b.lists.contains { $0.id == id } ? 0 : nil
            case "plan": b.plans.contains { $0.id == id } ? 1 : nil
            case "tier": b.tiers.contains { $0.id == id } ? 2 : nil
            default: b.books.contains { $0.id == id } ? 3 : nil
            }
            guard let kind else {
                NSLog("wya link not opened: %@", url.absoluteString)
                return false
            }
            close()
            NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: 1)
            ListsState.shared.kind = kind
            ListsState.shared.open = id
            return true
        }
        // A PAGE'S LINK (16.6's Share, 19.6): `wya://page/<key>` (c:it, t:de/2925533, m:wd:Q19675): the page opened over
        // the Map as it is, growing from what was tapped (a list's place, its row) or else coming up from below
        if url.scheme?.lowercased() == "wya", url.host?.lowercased() == "page" {
            let raw = url.pathComponents.dropFirst().joined(separator: "/")
            guard let key = PlaceKey(raw.removingPercentEncoding ?? raw), let w = map.world else { return false }
            let from = origin ?? .zero
            switch key.kind {
            case .country:
                guard let i = w.placeIndex[key.id.lowercased()] else { return false }
                close(); await PlacePageState.shared.closeAllAndWait()
                PlacePageState.shared.open(key, name: w.places[i].n, country: w.places[i].id, from: from)
            case .town:
                TownIndex.shared.load()
                for _ in 0 ..< 150 where !TownIndex.shared.ready { try? await Task.sleep(for: .milliseconds(100)) }
                guard let t = TownIndex.shared.hit(key.id) else { return false }
                let country = w.placeIndex[t.file].map { w.places[$0].n } ?? ""
                // (its region in English, as its card says it, 3 Dec)
                let region = TownIndex.shared.regionName(t.region, cc: t.file)
                close(); await PlacePageState.shared.closeAllAndWait()
                PlacePageState.shared.open(key, name: t.name, what: region.isEmpty ? "Town in \(country)" : "Town in \(region), \(country)",
                                           country: t.file, from: from)
            case .thing:
                ThingIndex.shared.load()
                for _ in 0 ..< 150 where !ThingIndex.shared.ready { try? await Task.sleep(for: .milliseconds(100)) }
                guard let h = ThingIndex.shared.hit(key.id) else { return false }
                ThingStore.shared.load(h.file)
                close(); await PlacePageState.shared.closeAllAndWait()
                PlacePageState.shared.open(key, name: h.name, country: h.file, from: from)
            default:
                NSLog("wya link not opened: %@", url.absoluteString)
                return false
            }
            return true
        }
        guard let id = place(url, map: map) else {
            NSLog("wya link not opened: %@", url.absoluteString)
            return false
        }
        close()
        // (a place shown is the Map's, whoever asked: Siri's "Show ..." too)
        TabNow.choose(0)
        return await Actions.shared.perform("map.show", id, source: .link)
    }
}
