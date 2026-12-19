import SwiftUI

/// A PLACE IN A PLAN, OPENED: the place under a thing tapped goes to the Map and opens it: the town's page when the
/// town is one of ours (in that country first), else the country on the map. The plan stays as it was in Lists.
@MainActor
enum PlanPlaces {
    /// `from`: the tapped row's frame on the screen, the page grows out of it
    static func open(_ place: String, cc: String?, from: CGRect? = nil) {
        guard let map = AIContext.map else { return }
        Feel.tap()
        Task {
            var url: URL?
            let name = place.split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? place
            // (a row that is the country itself opens the country: the Wishlist's Iran opened Iranshahr, a town in
            // Iran's south east, as the first town whose name starts with it)
            let same = { (a: String, b: String) in a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            if let cc, !cc.isEmpty, same(name, PlacePageState.countryName(cc)) {
                url = URL(string: "wya://page/" + (PlaceKey(.country, cc.lowercased()).description.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""))
            }
            if url == nil, !name.isEmpty {
                TownIndex.shared.load()
                for _ in 0 ..< 50 where !TownIndex.shared.ready { try? await Task.sleep(for: .milliseconds(100)) }
                let hits = TownIndex.shared.hits(name, open: cc, limit: 12)
                let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
                let inCountry = hits.filter { cc == nil || $0.file.lowercased() == cc!.lowercased() }
                let page = { (k: PlaceKey) in URL(string: "wya://page/" + (k.description.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")) }
                // (a town of some size: Pasta in a list of dishes is not the hamlet of Pasta near Turin, as the list's map;
                // a small town named by an everyday word is not taken for it, the cover's own rule, ListTicks.town: its dot
                // stood in Italy's middle while a tap opened the hamlet's page)
                let word = ListTicks.everyday(name)
                if let t = inCountry.first(where: { fold($0.name) == fold(name) && $0.people >= 1_000 && ($0.people >= 50_000 || !word) }) {
                    url = page(PlaceKey(.town, t.id))
                } else {
                    // A SIGHT OF THAT NAME IN THAT COUNTRY: its own page, before a town that only starts like it
                    ThingIndex.shared.load()
                    for _ in 0 ..< 80 where !ThingIndex.shared.ready { try? await Task.sleep(for: .milliseconds(100)) }
                    let things = ThingIndex.shared.hits(name, open: cc, limit: 6, near: false)
                    if let h = things.first(where: { (cc == nil || $0.file.lowercased() == cc!.lowercased()) && fold($0.name) == fold(name) }) {
                        url = page(PlaceKey(.thing, "wd:" + h.id))
                    } else if !word, cc.flatMap({ ListSuggestions.setPlace(name, $0) }) == nil, let t = inCountry.first(where: { $0.people >= 1_000 }) {
                        url = page(PlaceKey(.town, t.id))
                    }
                }
            }
            if url == nil, let cc, let f = ListSuggestions.setPlace(name, cc), let head = AIContext.head {
                NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: 0)
                try? await Task.sleep(for: .milliseconds(350))
                head.quickStamp = false
                if !map.placesMode { head.mode = .places }
                for _ in 0 ..< 40 where !map.placesMode { try? await Task.sleep(for: .milliseconds(50)) }
                map.showSetPlace(f.list, id: f.item.id)
                return
            }
            // (else its country's own page, grown from the row as every other place's: a dish filed under a country
            // used to only fly the map there, with no card and no page)
            if url == nil, let cc, !cc.isEmpty {
                url = URL(string: "wya://page/" + (PlaceKey(.country, cc.lowercased()).description.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""))
            }
            guard let u = url else { Water.refuse("No page for it yet"); return }
            // (the list as it is now: going to the Map puts it away when the tabs start over, so the way back holds it)
            let ls = ListsState.shared
            let was = (kind: ls.kind, open: ls.open, parents: ls.parents, day: ls.showDay)
            NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: 0)
            // (the Map drawn first, then the page grows at once: the map stood bare for over half a second, far from the
            // place; at 50 ms a page already loaded was full at the cut, its growth never drawn, 2 Dec)
            try? await Task.sleep(for: .milliseconds(150))
            // (closed, the page goes back into the row's spot and the list is there again round it, as it was: it
            // left you on whatever the map showed, far from the place, 2 Dec)
            let opened = await DeepLink.open(u, map: map, from: from, close: {})
            if opened, from != nil, PlacePageState.shared.isOpen {
                PlacePageState.shared.back = {
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) { ls.kind = was.kind; ls.parents = was.parents; ls.open = was.open; ls.showDay = was.day }
                    NotificationCenter.default.post(name: Notification.Name("wyaTestTab"), object: 1)
                }
            }
        }
    }
}

/// A TAP THAT KNOWS WHERE IT WAS: the view's frame on the screen handed to the tap, so what it opens grows out of it
/// (a list's place grew its page from a small square in the map's middle, 2 Dec)
struct TapFrame: ViewModifier {
    let action: (CGRect) -> Void
    @State private var frame: CGRect = .zero
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onTapGesture { action(frame) }
    }
}

extension View {
    func onTapFrame(_ action: @escaping (CGRect) -> Void) -> some View { modifier(TapFrame(action: action)) }
}
