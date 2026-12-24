import UIKit
import SwiftUI

/// THE NAMES ON THE PLACES MAP (7.4:; the old app's TownNames rules, its labels over the map): 13 pt semibold ink
/// with a 2 pt cream halo; from 3x the country's framing zoom; the capital first, then regional capitals, then by
/// people; a name only once its town's shape is 12 pt across; at most 8 on screen, 4 pt clear of each other, never
/// under the head, the zoom column or the 25% water; a name keeps its place while you zoom (it is pinned to its
/// town), but a bigger town's name always wins the room. Each name rolls in (its letters rising into place) across
/// its own band of zoom: the progress is the zoom's, so a pinch scrubs it both ways and nothing arrives on a timer.
@MainActor
final class TownNamesView: UIView {
    private struct Shown { let id: String; let holder: UIView; let halo: UILabel; let ink: UILabel; let size: CGSize }
    private var shown: [String: Shown] = [:]
    private var key: String?
    /// THE PLAN (LabelPlan): the zoom from which each town's and thing's name shows, worked out once per set of
    /// countries (or collection), Town dots and framing zoom
    private var plan: LabelPlan?
    private var planKey = ""
    /// a planned town's scene and index, by its plan id
    private var townPick: [String: Pick] = [:]
    /// the town names up now, by plan id (a tap on one opens its page)
    private(set) var nameFrames: [String: CGRect] = [:]
    /// the things' names up now, by thing id (a tap on one opens its page)
    private(set) var thingNameFrames: [String: CGRect] = [:]
    private static let font = UIFont.systemFont(ofSize: 13, weight: .medium)
    /// A NAME IS PLAIN WORDS (a rule: never a white shading behind text to make it read; it is black or
    /// white, and white where black would not read). The soft cream glow round the letters is gone; a name is black,
    /// and white on Apple's map at night (its view dark, Map/AppleWorld.swift), where black would not read
    static func glow(_ l: UILabel) {
        l.layer.shadowOpacity = 0
        l.layer.shouldRasterize = false
    }
    /// black, white on a dark map
    static let ink = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
    /// what a name is drawn in
    static func words(_ name: String, _ font: UIFont) -> NSAttributedString {
        NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: ink])
    }
    /// THE MAP'S ONE MARK in a view: the diamond the map draws for a set's places and the small countries
    /// (MapShaders' diamondFragment): its colour inside, a rim of 50% black, `across` tip to tip, centred on `q`
    static func diamond(_ v: UIView, _ fill: UIColor, across: CGFloat, at q: CGPoint) {
        v.backgroundColor = .clear
        v.layer.cornerRadius = 0
        v.frame = CGRect(x: q.x - across / 2, y: q.y - across / 2, width: across, height: across)
        let s = (v.layer.sublayers?.first as? CAShapeLayer) ?? {
            let l = CAShapeLayer()
            l.lineJoin = .miter
            l.lineWidth = 0.8
            l.strokeColor = UIColor(Palette.ink).withAlphaComponent(0.5).cgColor
            v.layer.addSublayer(l)
            return l
        }()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // (the rim inside the diamond, as the shader's)
        let h = across / 2, e: CGFloat = 0.57
        let p = UIBezierPath()
        p.move(to: CGPoint(x: h, y: e)); p.addLine(to: CGPoint(x: across - e, y: h))
        p.addLine(to: CGPoint(x: h, y: across - e)); p.addLine(to: CGPoint(x: e, y: h)); p.close()
        s.path = p.cgPath
        s.fillColor = fill.cgColor
        CATransaction.commit()
    }

    private static let cream = UIColor(red: 0xfb / 255, green: 0xf6 / 255, blue: 0xf2 / 255, alpha: 1)

    /// the one on screen (the test driver's `nametap`)
    nonisolated(unsafe) static weak var current: TownNamesView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        Self.current = self
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    /// TEST ONLY: `nametap <x> <y>` (a tap on a name there, as the map's confirmed tap hands it over), `names` (the names
    /// up now, logged)
    /// (the test driver's `names <town>`: the next frame's late pass says what stood in that town's way)
    static var trace: String?
    static func drive(_ p: [String], map: MapController?) {
        guard let v = current, let m = map else { return }
        if p.first == "names" {
            let towns = v.nameFrames.keys.compactMap { v.townOf($0) }.compactMap { m.townScenes[$0.cc]?.towns[$0.i].name }.sorted()
            NSLog("wya names %d towns: %@; %d things", towns.count, towns.joined(separator: ", "), v.thingNameFrames.count)
            // (`names <town>`: that town's place in the plan)
            if p.count > 1 {
                let want = p.dropFirst().joined(separator: " ")
                trace = want
                for (id, pick) in v.townPick where m.townScenes[pick.cc]?.towns[pick.i].name == want {
                    NSLog("wya names %@ %@: start %.4f zoom %.4f now %.4f choice %d up %@", want, id, v.plan?.start[id] ?? -1,
                          v.plan?.zoom[id] ?? -1, m.k, v.plan?.choice[id] ?? 0, v.nameFrames[id].map { NSCoder.string(for: $0) } ?? "no")
                }
                if !v.townPick.values.contains(where: { m.townScenes[$0.cc]?.towns[$0.i].name == want }) { NSLog("wya names %@: not planned", want) }
                v.update(m, moving: false)
            }
            return
        }
        guard p.count > 2 else { return }
        let pt = CGPoint(x: Double(p[1]) ?? 0, y: Double(p[2]) ?? 0)
        if let h = v.nameHit(pt) { NSLog("wya nametap %@ %@: %@", h.town ?? "-", h.thing ?? "-", v.openPage(h, m) ? "page" : "no page") }
        else { NSLog("wya nametap: nothing") }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// called every frame the map draws; `moving`: the camera or a finger is moving it
    func update(_ m: MapController, moving: Bool) {
        #if DEBUG
        // (the test driver's `names`/`nametap` read the layer over our own map: the one over Apple's, made last, was
        // what `current` held)
        if !marksHere, Self.current !== self { Self.current = self }
        #endif
        // (the list up at full: the map's names and marks step back under its rows and caption, gone by the time the
        // water passes half way to full, back as it comes down)
        let half = m.layout.top(.half)
        let a = (m.sheetTop <= 0 ? 1 : min(1, max(0, (m.sheetTop - half * 0.4) / (half * 0.6)))) * focus
        if abs(alpha - a) > 0.001 { alpha = a }
        // (the journey's capsules are clear glass: names under them read through as a muddle, so they keep clear)
        let own = ownMarks(m) + (HistoryLineView.current?.capsuleFrames ?? [])
        ensurePlan(m)
        let named = names(m, moving: moving, taken: own)
        thingMarks(m, taken: named, moving: moving)
        setMarks(m)
    }

    // A SET'S MARKS ON APPLE'S MAP (Map/AppleWorld.swift): there our renderer's diamonds are under Apple's map, so the
    // names' layer draws them, as the renderer does (MapRenderer, 6'): the map's one mark, ink until yours, the one
    // pressed half as big again; one that is yours and big enough to see is its shape, one named on its middle its name
    /// this layer is the one over Apple's map
    var marksHere = false
    /// how far in focus the map under the names is (1 sharp, 0 a card's or the passport's lens fully in)
    var focus: CGFloat = 1
    private var setMarkViews: [String: UIView] = [:]
    private var setMarkKey: [Double] = []
    private func setMarks(_ m: MapController) {
        guard marksHere, m.placesMode, let c = m.markCollection, !(c.shapes != nil && m.setScene == nil) else {
            for v in setMarkViews.values { v.removeFromSuperview() }
            setMarkViews = [:]; setMarkKey = []
            return
        }
        let key: [Double] = [m.c.x, m.c.y, m.k, Double(bounds.width), Double(MarkStore.shared.version), Double(c.items.count),
                             Double(m.thingPressed?.hashValue ?? 0), Double(m.setMiddleNamed.count), Double(m.filter),
                             Double(traitCollection.userInterfaceStyle.rawValue)]
        guard key != setMarkKey else { return }
        setMarkKey = key
        let scene = m.setScene
        let size = m.markAcross
        // (white over the photo of the earth and at night, as the names are: black specks on dark forest, 24 Dec)
        let plain = Self.ink.resolvedColor(with: traitCollection)
        var seen = Set<String>()
        for it in c.items where m.setMarkShown(it, scene) {
            let q = m.screenPoint(SIMD2(Double(it.at.x), Double(it.at.y)))
            guard bounds.insetBy(dx: -10, dy: -10).contains(q) else { continue }
            let st = MarkStore.shared.state(it.key)
            if st.stamped || st.wished, let a = scene?.across(it.id), Double(a) * m.k >= 8 { continue }
            if m.setMiddleNamed.contains(it.id), m.thingPressed != it.id { continue }
            let pressed = m.thingPressed == it.id
            let fill = pressed && (st.stamped || st.wished) ? Self.pressed
                : st.stamped && m.showsStamped ? UIColor(Palette.lime) : st.wished && m.showsWished ? UIColor(Palette.blue) : plain
            let v = setMarkViews[it.id] ?? {
                let d = UIView()
                d.isUserInteractionEnabled = false
                insertSubview(d, at: 0)
                setMarkViews[it.id] = d
                return d
            }()
            Self.diamond(v, fill, across: pressed ? size * 1.5 : size, at: q)
            if pressed { bringSubviewToFront(v) }
            seen.insert(it.id)
        }
        for (id, v) in setMarkViews where !seen.contains(id) { v.removeFromSuperview(); setMarkViews[id] = nil }
    }

    /// the plan for what is on the map now: the towns of the countries in play (the same candidates as before: a shape,
    /// a big town with none, or every town with Town dots on; sections from 10x), and their things (or a collection's
    /// places), all in one plan so a thing's name and a town's never overlap
    private func ensurePlan(_ m: MapController) {
        let ccs = (m.placesMode || m.regionTowns || m.countryNames) ? m.townCountries.filter { m.townScenes[$0] != nil } : []
        let near = m.placesMode && m.placeOpen == nil
        // (the Countries map close up: cities of 500,000 from where Apple's names came in, 100,000 a little nearer)
        let cities = m.countryNames
        let k0 = cities ? MapController.closeIn / 2 : near ? m.townsK / 3 : m.continentK
        let collection = m.markCollection
        let kThing: Double? = collection != nil ? (m.continentK ?? m.worldKMin) : nil
        let dotsOn = MapSettingsStore.shared.value.townDots
        let thingsCount = ccs.reduce(0) { $0 + (ThingStore.shared.things($1)?.count ?? 0) }
        let pk = "\(cities)|\(ccs.joined(separator: ","))|\(dotsOn)|\(k0 ?? -1)|\(kThing ?? -1)|\(collection?.id ?? "")|\(collection?.items.count ?? 0)|\(thingsCount)|\(m.placeOpen ?? -1)|\(m.setScene == nil ? 0 : 1)|\(m.regionTowns)"
        guard pk != planKey else { return }
        planKey = pk
        var items: [LabelPlan.Item] = []
        townPick = [:]
        if let k0 {
            for cc in ccs {
                guard let sc = m.townScenes[cc] else { continue }
                for i in sc.towns.indices {
                    let t = sc.towns[i]
                    let whole = t.part.isEmpty
                    guard dotsOn || sc.runs[i] != nil || (whole && Self.bigShapeless(sc, i)) else { continue }
                    // (only cities on the Countries map, at their points: its towns aren't drawn)
                    if cities, !whole || t.people < 100_000 { continue }
                    let size = Self.measure(t.name)
                    // a name once its shape is 12 pt across (a big shapeless city at its point by the zoom alone), from 3x
                    // the framing zoom; a city's sections from 10x
                    let b = sc.box(i)
                    let across = Double(max(b.z - b.x, b.w - b.y))
                    let atPoint = sc.runs[i] == nil
                    var th = (t.people >= 500_000 ? 2 : t.people >= 100_000 ? 2.5 : 3) * k0
                    if m.regionTowns { th = k0 * (t.people >= 500_000 ? 1 : t.people >= 100_000 ? 1.00001 : 1.00002) } else if !cities, !atPoint, across > 0 { th = max(th, 12 / across) }
                    if !whole { th = max(th, 10 * k0) }
                    let id = "t:\(cc)#\(i)"
                    townPick[id] = Pick(cc: cc, i: i)
                    let own = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
                    var item = LabelPlan.Item(id: id, at: SIMD2(Double(sc.at[i].x), Double(sc.at[i].y)), box: own,
                                              threshold: th,
                                              // (on the Countries map the country's capital, then by people: a state's capital
                                              // kept Cologne, a million people, unnamed beside Düsseldorf, 25 Nov)
                                              rank: cities ? (t.kind == 2 ? 1e10 : 0) + Double(t.people) : Double(t.kind) * 1e9 + Double(t.people))
                    // (the Towns level: a name kept back by a bigger one's may stand just over or under its town, so
                    // Nice is named beside Marseille, and Nagoya and Yokohama beside Osaka and Tokyo, from the framing zoom)
                    // (or to its left or right, its town still under the name's end: Rio de Janeiro was kept off Brazil's
                    // Towns level by São Paulo's name, over, on and under it, 3 Dec)
                    if m.regionTowns { item.alts = [own.offsetBy(dx: 0, dy: -size.height * 0.8), own.offsetBy(dx: 0, dy: size.height * 0.8),
                                                    own.offsetBy(dx: size.width * 0.4, dy: 0), own.offsetBy(dx: -size.width * 0.4, dy: 0)] }
                    items.append(item)
                }
            }
        }
        _ = kThing
        thingStart = [:]
        plan = items.isEmpty ? nil : LabelPlan(items)
        thingKey = []
    }

    /// a name under a finger (a town's or a thing's, as it is on screen now), for its page
    func nameHit(_ p: CGPoint) -> (town: String?, thing: String?)? {
        for (id, f) in nameFrames where f.insetBy(dx: -4, dy: -6).contains(p) { return (id, nil) }
        for (id, f) in thingNameFrames where f.insetBy(dx: -4, dy: -6).contains(p) { return (nil, id) }
        return nil
    }
    /// a planned town's scene and index
    func townOf(_ id: String) -> (cc: String, i: Int)? { townPick[id].map { ($0.cc, $0.i) } }

    /// A NAME TAPPED: the town's or thing's page, growing from its name; false when it has none (a collection's stop)
    @discardableResult
    func openPage(_ hit: (town: String?, thing: String?), _ m: MapController) -> Bool {
        let country = { (cc: String) -> String in m.world.flatMap { w in w.placeIndex[cc].map { w.places[$0].n } } ?? "" }
        if let id = hit.town, let (cc, i) = townOf(id), let sc = m.townScenes[cc], i < sc.towns.count {
            let t = sc.towns[i]
            // (its region in English, as its card says it, 3 Dec)
            let region = TownIndex.shared.regionName(t.region, cc: cc)
            let parents = region.isEmpty ? country(cc) : "\(region), \(country(cc))"
            Feel.tap()
            PlacePageState.shared.open(t.key, name: t.name, what: "Town in \(parents)", country: cc, from: nameFrames[id] ?? .zero)
            return true
        }
        if let id = hit.thing, let (cc, t) = ThingStore.shared.thing(id) {
            let line = t.cardLine(country(cc))
            Feel.tap()
            PlacePageState.shared.open(t.key, name: t.name, what: line, country: cc, from: thingNameFrames[id] ?? .zero)
            return true
        }
        return false
    }

    // MARK: THINGS' MARKS: as Apple Maps shows its places: a thing comes with its name or not at all (a mark without
    // words says nothing), by the zoom across its fame's own band (World Heritage and the best known, in 40+
    // Wikipedias, from 2.5x the country's framing zoom, 12+ from 5x, 4+ from 9x, the rest from 16x; the best known
    // first within each); its mark small and round, growing with the zoom from 6 pt to 10 pt over that band, never
    // bigger; the map's darker grey, lime when stamped, blue when wished; no outline, no shadow; its name (12 pt
    // semibold, the cream halo) beside it on the right; a thing whose name has no room (a town's name, another thing)
    // is not shown, except one you stamped or wished, whose mark always shows; famous first, at most 40 on screen.
    // The kind's icon inside waits for the twelve kinds' icons (their review, Step 3b).
    /// A THING'S ZOOM BAND (times the framing zoom from which it may show): a collection's stop at once; a picked
    /// country's best known at once; otherwise by fame from 2.5x out to 16x
    static func start(fame: Int, picked: Bool) -> Double {
        if fame >= 9 { return 0 }
        return fame >= 3 ? (picked ? 1 : 2.5) : fame == 2 ? (picked ? 2.5 : 5) : fame == 1 ? 9 : 16
    }
    /// each planned thing's zoom from which it may show (its band), for its mark's growth
    private var thingStart: [String: Double] = [:]
    private var thingViews: [String: (dot: UIView, name: UILabel)] = [:]
    private static let thingFont = UIFont.systemFont(ofSize: 12, weight: .medium)
    /// each thing's name's width (measured once)
    private var thingWidths: [String: CGFloat] = [:]
    /// what the marks were last laid out for (the camera, the room, the marks, the town names): unchanged, nothing is done
    private var thingKey: [Double] = []
    private func thingMarks(_ m: MapController, taken: [CGRect], moving: Bool) {
        // the things of the open country, or a collection's places (its map up: every one of them is its map's place, so
        // all are shown from the start, names where they have room)
        let collection = m.markCollection
        if let c = collection { setNames(m, c, taken: taken, moving: moving); return }
        clearSet()
        let all: [ThingStore.Thing]
        if let c = collection, c.shapes != nil, m.setScene == nil {
            all = []
        } else if let c = collection {
            all = c.items.map { ThingStore.Thing(id: $0.id, name: $0.short, kind: 11, at: $0.at, fame: $0.fame, line: "", photo: "") }
        } else if m.placesMode {
            // the towns' map: the things of the countries shown that are yours (stamped or wished), or found by search
            all = m.townCountries.compactMap { ThingStore.shared.things($0) }.flatMap { $0 }.filter {
                let st = MarkStore.shared.state($0.key)
                return st.stamped || st.wished || m.thingPressed == $0.id
            }
        } else { all = [] }
        // (close in with none open the things count from about 1,000 km across, the framing of a mid-size country, so they
        // come in no sooner than in an open Germany and never crowd the towns of the countries round)
        guard m.placesMode, !all.isEmpty,
              let k0 = collection != nil ? (m.continentK ?? m.worldKMin) : m.placeOpen == nil ? m.townsK : m.continentK else {
            clearThings(); m.thingFrames = [:]; thingNameFrames = [:]; thingKey = []; return
        }
        let marksNow = Double(MarkStore.shared.marks.count) + Double(MarkStore.shared.marks.values.filter { $0.stamped }.count) * 1e6
        let key: [Double] = [m.c.x, m.c.y, m.k, Double(bounds.width), Double(bounds.height), marksNow, Double(all.count),
                             Double(m.thingPressed?.hashValue ?? 0), Double(taken.count)]
        guard key != thingKey else { return }
        thingKey = key
        _ = k0
        let room = m.layout.room(sheetTop: m.layout.top(.quarter))
        let box = CGRect(x: 6, y: room.lowerBound, width: bounds.width - 6 - 64, height: room.upperBound - room.lowerBound)
        // FROM THE PLAN: a thing is up once the zoom is past its own (its fame's band, kept clear of every name
        // before it), its name always to its right; one you stamped or wished keeps its mark before that, without its
        // name
        var frames: [String: CGRect] = [:]
        var named = Set<String>()
        var nameRects: [String: CGRect] = [:]
        // ONE MARK, ONE SIZE: the map's diamond, ink until it is yours
        let size = m.markAcross
        var centres: [CGPoint] = []
        let scene = m.setScene
        func put(_ t: ThingStore.Thing, _ st: MarkState, _ r: CGRect, _ nr: CGRect, name: Bool, dot: Bool = true) {
            let v = thingViews[t.id] ?? {
                let d = UIView(), l = UILabel()
                d.isUserInteractionEnabled = false; l.isUserInteractionEnabled = false
                l.attributedText = Self.words(t.name, Self.thingFont)
                Self.glow(l)
                l.lineBreakMode = .byTruncatingTail
                addSubview(d); addSubview(l)
                thingViews[t.id] = (d, l)
                return (d, l)
            }()
            // (one found by search, not yours, is held while its card is up: ink, the one mark to look for; the press
            // shade on white land was the faintest thing on the map)
            let fill = m.thingPressed == t.id && (st.stamped || st.wished) ? Self.pressed
                : st.stamped ? UIColor(Palette.lime) : st.wished ? UIColor(Palette.blue) : UIColor(Palette.ink)
            // (the one pressed or found: half as big again, as a set's)
            Self.diamond(v.dot, fill, across: m.thingPressed == t.id ? size * 1.5 : size, at: CGPoint(x: r.midX, y: r.midY))
            v.dot.isHidden = !dot
            frames[t.id] = dot ? r : nr
            if dot { centres.append(CGPoint(x: r.midX, y: r.midY)) }
            v.name.frame = nr
            v.name.textAlignment = dot ? .left : .center
            v.name.isHidden = !name
            if name { named.insert(t.id); nameRects[t.id] = nr }
        }
        // first the named ones and yours; then (a set's map) the marks still without a name, each only where it
        // stands clear of the names and of the marks already up (16 pt), the list's best known first: a set far out
        // reads as its places, never as a blot, and zooming in only ever adds marks
        var waiting: [(ThingStore.Thing, MarkState, CGRect, CGRect)] = []
        // AN AREA SET'S BIG PLACES FIRST: one whose shape is as long as its name has its name alone in the shape's
        // middle, no mark, as a sea's on any map (its shape is what is filled and pressed); the marks' names after
        // them keep clear of these
        var centred: [CGRect] = []
        var big = Set<String>()
        if let scene {
            for t in all {
                guard let across = scene.across(t.id) else { continue }
                let w = thingWidths[t.id] ?? ceil((t.name as NSString).size(withAttributes: [.font: Self.thingFont]).width) + 4
                guard CGFloat(across) * CGFloat(m.k) >= max(44, w) else { continue }
                big.insert(t.id)
                let q = m.screenPoint(SIMD2(Double(t.at.x), Double(t.at.y)))
                let nr = CGRect(x: q.x - w / 2, y: q.y - 9, width: w, height: 18)
                guard box.contains(nr), !taken.contains(where: { $0.intersects(nr.insetBy(dx: -1, dy: -1)) }),
                      !centred.contains(where: { $0.intersects(nr.insetBy(dx: -4, dy: -2)) }) else { continue }
                put(t, MarkStore.shared.state(t.key), CGRect(x: q.x, y: q.y, width: 0, height: 0), nr, name: true, dot: false)
                centred.append(nr)
            }
        }
        for t in all where !big.contains(t.id) {
            let st = MarkStore.shared.state(t.key)
            // (one found by search and shown is marked too while it is darkened)
            let marked = st.stamped || st.wished || m.thingPressed == t.id
            let up = (plan?.zoom["h:" + t.id] ?? .infinity) <= m.k * 1.0001
            // (a set's place: its mark from its own band on, whether or not its name has room yet)
            let inBand = collection != nil && (thingStart[t.id] ?? .infinity) <= m.k * 1.0001
            guard up || marked || inBand else { continue }
            let q = m.screenPoint(SIMD2(Double(t.at.x), Double(t.at.y)))
            guard box.contains(q) else { continue }
            let r = CGRect(x: q.x - size / 2, y: q.y - size / 2, width: size, height: size)
            let w = thingWidths[t.id] ?? ceil((t.name as NSString).size(withAttributes: [.font: Self.thingFont]).width) + 4
            let nr = CGRect(x: q.x + 7, y: q.y - 9, width: w, height: 18)
            // (only what is not planned can still be in the way: your own places' marks, the journey's capsules)
            let nameFree = up && box.contains(nr) && !taken.contains { $0.intersects(nr.insetBy(dx: -1, dy: -1)) }
                && !centred.contains { $0.intersects(nr.insetBy(dx: -3, dy: -1)) }
            // (a mark never stands on a big place's name)
            if centred.contains(where: { $0.insetBy(dx: -3, dy: -1).intersects(r) }), !marked { continue }
            if nameFree || marked { put(t, st, r, nr, name: nameFree) }
            else if inBand { waiting.append((t, st, r, nr)) }
        }
        let rects = Array(nameRects.values)
        for (t, st, r, nr) in waiting {
            let c = CGPoint(x: r.midX, y: r.midY)
            guard !rects.contains(where: { $0.insetBy(dx: -3, dy: -1).intersects(r) }),
                  !centres.contains(where: { abs($0.x - c.x) < 16 && abs($0.y - c.y) < 16 }) else { continue }
            put(t, st, r, nr, name: false)
        }
        thingNameFrames = nameRects
        for (id, v) in thingViews where frames[id] == nil { v.dot.removeFromSuperview(); v.name.removeFromSuperview(); thingViews[id] = nil }
        // (a named thing answers a finger on its name too)
        var hits = frames
        for id in named { if let f = frames[id], let v = thingViews[id] { hits[id] = f.union(v.name.frame) } }
        m.thingFrames = hits
    }
    private static let pressed = UIColor(red: 0xa1 / 255, green: 0x9e / 255, blue: 0x95 / 255, alpha: 1)

    // MARK: A SET'S NAMES. The places themselves are the map's (their shapes and marks, MapRenderer: all of them at
    // every zoom). Here only their names, every one of them planned once per list (LabelPlan), so a name is up
    // exactly when the zoom is past its own and panning never changes which are up: - a sea or a range has its name
    // in its middle once it is big enough on screen to hold it, a bigger one first, as on any map; - a mark's name
    // stands to its right (a park's on its shape), the list's best known first. These names are all up or all away:
    // up when at most 30 of the list's marks are in sight and every one of them has room for its name, away otherwise
    // (half of them named was still some with and some without). Decided when the map comes to rest, never while it
    // moves. Names just appear.
    private var setLabels: [String: UILabel] = [:]
    private var setKey: [Double] = []
    private func clearSet() {
        guard !setLabels.isEmpty || !setKey.isEmpty else { return }
        for l in setLabels.values { l.removeFromSuperview() }
        setLabels = [:]; setKey = []; setPlan = nil; setPlanKey = ""; setOn = false
        (superview as? MapMTKView)?.controller?.setMiddleNamed = []
    }
    private var setPlan: LabelPlan?
    private var setPlanKey = ""
    /// the list's places by id, and those whose names are a mark's (up together or not at all)
    private var setItems: [String: CollectionStore.Item] = [:]
    private var setGated = Set<String>()
    /// each name's box about its place's point
    private var setBoxes: [String: CGRect] = [:]
    /// the marks' names are up
    private var setOn = false
    private func setNames(_ m: MapController, _ c: CollectionStore.Collection, taken: [CGRect], moving: Bool) {
        clearThings()
        let scene = m.setScene
        guard m.placesMode, !(c.shapes != nil && scene == nil) else { clearSet(); m.thingFrames = [:]; thingNameFrames = [:]; return }
        var fresh = false
        if setPlanKey != c.tag + (scene == nil ? "" : "+") {
            setPlanKey = c.tag + (scene == nil ? "" : "+")
            fresh = true
            setItems = Dictionary(c.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            setGated = []; setBoxes = [:]
            var items: [LabelPlan.Item] = []
            var markNames: [String: [CGRect]] = [:]
            // (a set drawn as shapes: its places with no shape are named from the zoom its first shape is, 2 Dec: at
            // world zoom the Lakes named Chaubunagungamaug, Texcoco and Atitlán, their shapes not in the file, while
            // Superior and Huron were still bare dots)
            var shapeless: [Int] = [], firstShape = Double.infinity
            for (n, it) in c.items.enumerated() where setBoxes[it.id] == nil {
                let w = thingWidths["s:" + it.id] ?? {
                    let w = ceil((Self.setName(it, c) as NSString).size(withAttributes: [.font: Self.thingFont]).width) + 4
                    thingWidths["s:" + it.id] = w
                    return w
                }()
                let at = SIMD2(Double(it.at.x), Double(it.at.y))
                if let scene, let across = scene.across(it.id), across > 0, !scene.outlined {
                    let box = CGRect(x: -w / 2, y: -9, width: w, height: 18)
                    setBoxes[it.id] = box
                    items.append(LabelPlan.Item(id: it.id, at: at, box: box, threshold: Double(w + 8) / Double(across), rank: Double(across)))
                    firstShape = min(firstShape, Double(w + 8) / Double(across))
                } else {
                    // a mark and its name beside it, kept clear together: to its right, or its left, under it, over it,
                    // whichever lets the name show soonest (the name's own box is set once the plan has chosen)
                    // (a park too, with or without a boundary: every park has the mark, and a name set on a small
                    // park's middle ran through its own mark)
                    setBoxes[it.id] = CGRect(x: 8, y: -9, width: w, height: 18); setGated.insert(it.id)
                    if let scene, !scene.outlined { shapeless.append(items.count) }
                    markNames[it.id] = [CGRect(x: 8, y: -9, width: w, height: 18), CGRect(x: -8 - w, y: -9, width: w, height: 18),
                                        CGRect(x: -w / 2, y: 6, width: w, height: 18), CGRect(x: -w / 2, y: -24, width: w, height: 18),
                                        CGRect(x: 6, y: 3, width: w, height: 18), CGRect(x: 6, y: -21, width: w, height: 18),
                                        CGRect(x: -6 - w, y: 3, width: w, height: 18), CGRect(x: -6 - w, y: -21, width: w, height: 18)]
                    items.append(LabelPlan.Item(id: it.id, at: at, box: CGRect(x: -5, y: -9, width: 13 + w, height: 18),
                                                threshold: 0, rank: Double(c.items.count - n),
                                                alts: [CGRect(x: -8 - w, y: -9, width: 13 + w, height: 18), CGRect(x: -w / 2, y: -5, width: w, height: 29),
                                                       CGRect(x: -w / 2, y: -24, width: w, height: 29),
                                                       CGRect(x: -5, y: -5, width: 11 + w, height: 26), CGRect(x: -5, y: -21, width: 11 + w, height: 26),
                                                       CGRect(x: -6 - w, y: -5, width: 11 + w, height: 26), CGRect(x: -6 - w, y: -21, width: 11 + w, height: 26)]))
                }
            }
            if firstShape.isFinite { for i in shapeless { items[i].threshold = firstShape } }
            setPlan = items.isEmpty ? nil : LabelPlan(items, gap: 5)
            for (id, n) in setPlan?.choice ?? [:] { if let r = markNames[id], n < r.count { setBoxes[id] = r[n] } }
        }
        // (the map's room: under the head, above the water where it rests, clear of the zoom column)
        let top = m.sheetTop > 0 ? min(max(m.sheetTop, m.layout.top(.half)), m.layout.top(.quarter)) : m.layout.top(.quarter)
        let room = m.layout.room(sheetTop: top)
        let box = CGRect(x: 6, y: room.lowerBound, width: bounds.width - 6 - 64, height: room.upperBound - room.lowerBound)
        let card = RegionCardState.shared.isOpen
        let key: [Double] = [m.c.x, m.c.y, m.k, Double(bounds.width), Double(box.minY), Double(box.maxY), Double(c.tag.hashValue),
                             Double(c.items.count), scene == nil ? 0 : 1, card ? 1 : 0, moving ? 1 : 0,
                             Double(m.thingPressed?.hashValue ?? 0)]
        guard key != setKey else { return }
        setKey = key
        guard let plan = setPlan else { clearSet(); m.thingFrames = [:]; thingNameFrames = [:]; return }
        // ALL OF THE MARKS' NAMES OR NONE, decided at rest (and at once for a list just picked)
        if !moving || fresh {
            var seen = 0, named = 0
            for it in c.items where setGated.contains(it.id) {
                let q = m.screenPoint(SIMD2(Double(it.at.x), Double(it.at.y)))
                guard box.contains(q) else { continue }
                seen += 1
                if (plan.zoom[it.id] ?? .infinity) <= m.k * 1.0001 { named += 1 }
                if seen > 30 { break }
            }
            setOn = seen > 0 && seen <= 30 && named == seen
        }
        // (a card up: it stands on the 25% water, its name about 220 pt above it; no name of the map's under it)
        let cardTop: CGFloat = card ? m.layout.top(.quarter) - 240 - RegionCard.lift(m) : .greatestFiniteMagnitude
        let live = bounds.insetBy(dx: -80, dy: -20)
        var rects: [String: CGRect] = [:]
        // (the shapes' names first, then the marks' beside them, each kept clear of those already up: the plan keeps
        // them apart on our own map, but over Apple's map the places stand apart differently)
        // (nor over another place's mark: Lake Erie's name was written across Lake St Clair's, 2 Dec)
        var marked: [(id: String, q: CGPoint)]?
        func free(_ r: CGRect, _ me: String) -> Bool {
            if rects.values.contains(where: { $0.intersects(r.insetBy(dx: -3, dy: -1)) }) { return false }
            if marked == nil {
                marked = c.items.compactMap { it in
                    guard m.setMarkShown(it, scene) else { return nil }
                    let q = m.screenPoint(SIMD2(Double(it.at.x), Double(it.at.y)))
                    return live.contains(q) ? (it.id, q) : nil
                }
            }
            let near = r.insetBy(dx: -4, dy: -4)
            return !(marked ?? []).contains { $0.id != me && (rects[$0.id] == nil || setGated.contains($0.id)) && near.contains($0.q) }
        }
        for pass in 0 ..< 2 {
        for (id, z) in plan.ordered {
            if z > m.k * 1.0001 { break }
            if setGated.contains(id) != (pass == 1) { continue }
            guard let it = setItems[id], let b = setBoxes[id] else { continue }
            // (a card up: none of the marks' names. Only the ones above the card had room, and some named with others
            // not is what the marks' names never are; the card says the name of the one it is on)
            if setGated.contains(id), !setOn || card { continue }
            let q = m.screenPoint(SIMD2(Double(it.at.x), Double(it.at.y)))
            guard live.contains(q) else { continue }
            var r = b.offsetBy(dx: q.x, dy: q.y)
            // (the chosen place's mark stands on its middle while its card is up, larger: its name goes just under the
            // mark, never through it, as Lake Victoria's mark sat in the middle of its name, 2 Dec)
            if !setGated.contains(id), m.thingPressed == id { r.origin.y = q.y + m.markAcross * 0.75 + 2 }
            guard r.maxY < cardTop else { continue }
            // (a mark's name that would run under the zoom column or off the screen's side stands on another side of
            // its mark, the first that is whole and free: right, left, under, over. Switzerland's one park, at its
            // east end, read; a mark under the zoom column has the screen's edge as its limit)
            if setGated.contains(id) {
                let lo: CGFloat = 4, hi = q.x <= box.maxX ? box.maxX : bounds.width - 4
                if r.minX < lo || r.maxX > hi || !free(r, id) {
                    let w = r.width
                    let sides = [CGRect(x: q.x + 8, y: q.y - 9, width: w, height: 18), CGRect(x: q.x - 8 - w, y: q.y - 9, width: w, height: 18),
                                 CGRect(x: q.x - w / 2, y: q.y + 6, width: w, height: 18), CGRect(x: q.x - w / 2, y: q.y - 24, width: w, height: 18)]
                    // (none whole: a mark at the very edge of the screen goes without, never with half a name)
                    guard let side = sides.first(where: { s in
                        s.minX >= lo && s.maxX <= hi && free(s, id)
                    }) else { continue }
                    r = side
                }
            }
            // (every name whole inside the map's room, under the head, over the water's rest, clear of the zoom
            // column and the screen's sides, or not shown: was cut by the top edge, stood in the head's row, ran into
            // the column's lock) (a mark under the zoom column keeps the screen's edge as its limit, as above)
            let right = setGated.contains(id) && q.x > box.maxX ? bounds.width - 4 : box.maxX
            guard r.minX >= 4, r.maxX <= right, r.minY >= box.minY, r.maxY <= box.maxY, free(r, id) else { continue }
            rects[id] = r
        }
        }
        // (a place named on its own middle, a sea or a range, has its name for a mark: the mark stood in the middle
        // of the words,)
        m.setMiddleNamed = Set(rects.keys.filter { !setGated.contains($0) })
        for (id, r) in rects {
            guard let it = setItems[id] else { continue }
            let l = setLabels[id] ?? {
                let l = UILabel()
                l.isUserInteractionEnabled = false
                l.attributedText = Self.words(Self.setName(it, c), Self.thingFont)
                l.textAlignment = .center
                Self.glow(l)
                addSubview(l)
                setLabels[id] = l
                return l
            }()
            l.frame = r
        }
        for (id, l) in setLabels where rects[id] == nil { l.removeFromSuperview(); setLabels[id] = nil }
        thingNameFrames = rects
        m.thingFrames = rects
    }
    /// a set's place's name on the map: under National parks a park is, (the set says what they are, and the two
    /// words on every long name left few with room); a short one keeps them ( is short as it is, and "Swiss" alone is
    /// no name)
    private static func setName(_ it: CollectionStore.Item, _ c: CollectionStore.Collection) -> String {
        guard c.id == "parks" else { return it.short }
        var s = it.short
        for tail in [" National Park and Preserve", " National Park Reserve", " National Park"] where s.lowercased().hasSuffix(tail.lowercased()) {
            s = String(s.dropLast(tail.count)); break
        }
        // (: the words in front; never)
        let head = "National Park "
        if s.lowercased().hasPrefix(head.lowercased()), !s.dropFirst(head.count).lowercased().hasPrefix("of ") { s = String(s.dropFirst(head.count)) }
        return s.count >= 6 ? s : it.short
    }
    private func clearThings() {
        for v in thingViews.values { v.dot.removeFromSuperview(); v.name.removeFromSuperview() }
        thingViews = [:]
    }

    // MARK: YOUR OWN PLACES' MARKS: the map's diamond at the map's one size (by the zoom, never on a timer); lime
    // when stamped, blue when wished, ink otherwise; its name (13 pt semibold, the cream halo) under it from twice
    // the country's framing zoom. The kind's icon inside waits for the twelve kinds' icons (their review, Step 3b).
    private var marks: [String: (dot: UIView, name: UILabel)] = [:]
    /// returns the frames of the names it put up (the towns' names keep clear of them)
    private func ownMarks(_ m: MapController) -> [CGRect] {
        guard m.placesMode, let k0 = m.continentK ?? Optional(m.worldKMin) else { clearMarks(); return [] }
        // names stay in the map's room: under the head, above the 25% water, clear of the zoom column
        let room = m.layout.room(sheetTop: m.layout.top(.quarter))
        let box = CGRect(x: 6, y: room.lowerBound, width: bounds.width - 6 - 64, height: room.upperBound - room.lowerBound)
        var taken: [CGRect] = []
        let z = m.k / k0
        let size = m.markAcross
        let named = z >= 6
        var seen = Set<String>()
        for o in OwnPlaces.shared.all {
            let q = m.screenPoint(SIMD2(Double(o.point.x), Double(o.point.y)))
            guard bounds.insetBy(dx: -40, dy: -40).contains(q) else { continue }
            seen.insert(o.id)
            let mk = marks[o.id] ?? {
                let d = UIView(), l = UILabel()
                d.isUserInteractionEnabled = false; l.isUserInteractionEnabled = false
                l.textAlignment = .center
                addSubview(d); addSubview(l)
                marks[o.id] = (d, l)
                return (d, l)
            }()
            let st = MarkStore.shared.state(o.key)
            let tint = st.stamped ? UIColor(Palette.lime) : st.wished ? UIColor(Palette.blue) : UIColor(Palette.ink)
            Self.diamond(mk.dot, tint, across: size, at: q)
            // A DRAWN PLACE (Map/DrawTool.swift): its outline on the map, filled in the mark's colour, once it is more than
            // a mark across on screen; smaller, the mark as any place's
            var drawn = false
            if let ring = o.ring, ring.count > 2 {
                let pts = ring.map { c -> CGPoint in let p = EqualEarth.project(lon: c[1], lat: c[0]); return m.screenPoint(SIMD2(Double(p.x), Double(p.y))) }
                let b = pts.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                if max(b.width, b.height) > 24 {
                    let path = UIBezierPath()
                    path.move(to: pts[0]); for p in pts.dropFirst() { path.addLine(to: p) }; path.close()
                    let s = shapes[o.id] ?? {
                        let l = CAShapeLayer()
                        l.lineWidth = 1; l.lineJoin = .round
                        layer.insertSublayer(l, at: 0)
                        shapes[o.id] = l
                        return l
                    }()
                    CATransaction.begin(); CATransaction.setDisableActions(true)
                    s.path = path.cgPath
                    // (a drawn place not yours yet: its outline on a light fill, never a black blot)
                    s.fillColor = (st.stamped || st.wished ? tint : Self.cream).withAlphaComponent(0.6).cgColor
                    s.strokeColor = UIColor(Palette.ink).withAlphaComponent(0.5).cgColor
                    CATransaction.commit()
                    drawn = true
                }
            }
            if !drawn, let s = shapes[o.id] { s.removeFromSuperlayer(); shapes[o.id] = nil }
            mk.dot.isHidden = drawn
            if named || drawn {
                if mk.name.attributedText?.string != o.name { mk.name.attributedText = Self.words(o.name, Self.font); Self.glow(mk.name) }
                let w = ceil((o.name as NSString).size(withAttributes: [.font: Self.font]).width) + 4
                // (a drawn place's name in its middle; a mark's under it)
                let r = CGRect(x: q.x - w / 2, y: drawn ? q.y - 9 : q.y + size / 2 + 2, width: w, height: 18)
                let fits = box.contains(r) && !taken.contains { $0.intersects(r.insetBy(dx: -4, dy: -4)) }
                mk.name.frame = r
                mk.name.isHidden = !fits
                if fits { taken.append(r) }
            } else { mk.name.isHidden = true }
            // the mark itself is kept clear of too (a town's name never sits on it)
            if !drawn { taken.append(mk.dot.frame) }
        }
        for (id, mk) in marks where !seen.contains(id) { mk.dot.removeFromSuperview(); mk.name.removeFromSuperview(); marks[id] = nil }
        for (id, s) in shapes where !seen.contains(id) { s.removeFromSuperlayer(); shapes[id] = nil }
        return taken
    }
    /// the drawn places' outlines on screen, by place
    private var shapes: [String: CAShapeLayer] = [:]
    private func clearMarks() {
        for mk in marks.values { mk.dot.removeFromSuperview(); mk.name.removeFromSuperview() }
        marks = [:]
        for s in shapes.values { s.removeFromSuperlayer() }
        shapes = [:]
    }

    @discardableResult
    private func names(_ m: MapController, moving: Bool, taken own: [CGRect]) -> [CGRect] {
        // the open country's towns, or (Places close in with none open) the towns of the countries in view
        let ccs = (m.placesMode || m.regionTowns || m.countryNames) ? m.townCountries.filter { m.townScenes[$0] != nil } : []
        // (close in with none open, the same zoom whatever framed the camera last: a country flown to, a continent or the world)
        let near = m.placesMode && m.placeOpen == nil
        // (over Apple's map Apple names the towns itself: none of ours over its own, as in the old app; a town still
        // answers a tap through its shape)
        guard !marksHere, !ccs.isEmpty, let k0 = m.countryNames ? MapController.closeIn / 2 : near ? m.townsK / 3 : m.continentK else { clear(); return own }
        let setKey = ccs.joined(separator: ",")
        if key != setKey { clear(); key = setKey }
        let k = m.k
        // from 3x the country's framing zoom (each name rolling in across its own band from there); the Towns level
        // names its towns from the framing zoom itself
        guard m.regionTowns || k >= 2 * k0 * 0.999 else { clear(); return own }
        let W = bounds.width
        let room = m.layout.room(sheetTop: m.layout.top(.quarter))
        let box = CGRect(x: 6, y: room.lowerBound, width: W - 6 - 64, height: room.upperBound - room.lowerBound)
        // (a card up: it stands on the 25% water, its name about 220 pt above it; no town's name under it, as the sets'
        // names: they ran through the card's own name and its buttons)
        let cardTop: CGFloat = RegionCardState.shared.isOpen ? m.layout.top(.quarter) - 240 - RegionCard.lift(m) : .greatestFiniteMagnitude
        // FROM THE PLAN: a name is up once the zoom is past its own (LabelPlan), so names never swap while you zoom
        // or pan; it rolls in over the first 8% of zoom past it (by the zoom), whole at rest
        var taken: [CGRect] = own
        var keep: [String: CGFloat] = [:]
        var moved: [CGRect] = []
        /// (the Towns level: each name up this frame, so one in a held-back city's way can step aside)
        var up: [String: (r: CGRect, pt: CGPoint, size: CGSize, name: String, people: Int)] = [:]
        if let plan {
            for e in plan.ordered {
                guard e.zoom <= k * 1.0001 else { break }
                guard e.id.hasPrefix("t:"), let pick = townPick[e.id], let sc = m.townScenes[pick.cc], pick.i < sc.towns.count else { continue }
                var p = CGFloat(min(1, max(0, (k / e.zoom - 1) / 0.08)))
                // (the Towns level's names from the framing zoom are whole while the map moves too: the zoom never
                // goes below theirs there, so they would never roll in)
                if !moving || (m.regionTowns && e.zoom <= k0 * 1.0001) { p = 1 }
                let size = shown[e.id]?.size ?? Self.measure(sc.towns[pick.i].name)
                let pt = m.screenPoint(SIMD2(Double(sc.at[pick.i].x), Double(sc.at[pick.i].y)))
                // (over or under its town where the plan put it there)
                let alt = plan.choice[e.id] ?? 0
                // (a name that would run into the zoom column's strip or off the side slides in, its town still under
                // the name's end: Salvador and Recife were never named on Brazil's Towns level, 3 Dec; the plan can't
                // know the screen's sides, so a slid name keeps clear of every name up, before and after it)
                guard let (r, slid) = Self.fit(alt, pt, size, box, cardTop) else { continue }
                if slid, taken.contains(where: { $0.intersects(r.insetBy(dx: -4, dy: -4)) }) { continue }
                guard !moved.contains(where: { $0.intersects(r.insetBy(dx: -4, dy: -4)) }) else { continue }
                if slid { moved.append(r) }
                // (only your own places' marks and the journey's capsules can still be in the way: they are not planned)
                guard !own.contains(where: { $0.intersects(r.insetBy(dx: -4, dy: -4)) }) else { continue }
                taken.append(r)
                keep[e.id] = p
                if m.regionTowns { up[e.id] = (r, pt, size, sc.towns[pick.i].name, sc.towns[pick.i].kind == 2 ? .max : sc.towns[pick.i].people) }
                place(e.id, name: sc.towns[pick.i].name, at: r, progress: p, size: size)
            }
        }
        // (the Towns level: a city of 100,000, or a capital (Venice, held back by Verona's and Trieste's names, 3 Dec),
        // the plan held back past the framing zoom, or put where the screen had no room, takes, biggest first, whichever of
        // its five places is free on screen now: Rio de Janeiro was never named on Brazil's, São Paulo's name was in
        // the way over, on and under it, 3 Dec)
        if m.regionTowns, let plan {
            var late: [(id: String, pick: Pick, people: Int)] = []
            // (and one planned that found no room on screen: Rio's name was planned beside it, into the column's strip)
            for e in plan.ordered where keep[e.id] == nil {
                guard (plan.start[e.id] ?? .infinity) <= k * 1.0001, let pick = townPick[e.id], let sc = m.townScenes[pick.cc],
                      pick.i < sc.towns.count, sc.towns[pick.i].people >= 100_000 || sc.towns[pick.i].kind >= 1 else { continue }
                late.append((e.id, pick, sc.towns[pick.i].people))
            }
            // (a name that gave its room to a bigger one's is back in the queue at its own size, ahead of every smaller
            // town: Antakya's room went to Samandağ, a tenth of its size, once Gaziantep had it, 3 Dec)
            var queue = late.sorted(by: { $0.people > $1.people })
            // (where a city's name found no room, a town of half its people or fewer is not named in its place:
            // Iwata, 166,000, stood where Hamamatsu, 790,000 and 10 km off, is, 3 Dec)
            var shadows: [(r: CGRect, people: Int)] = []
            var turns = 0
            while !queue.isEmpty, turns < 400 {
                let l = queue.removeFirst()
                turns += 1
                guard let sc = m.townScenes[l.pick.cc] else { continue }
                let size = shown[l.id]?.size ?? Self.measure(sc.towns[l.pick.i].name)
                let pt = m.screenPoint(SIMD2(Double(sc.at[l.pick.i].x), Double(sc.at[l.pick.i].y)))
                let name = sc.towns[l.pick.i].name
                let put = { (r: CGRect) in
                    taken.append(r); keep[l.id] = 1; up[l.id] = (r, pt, size, name, l.people)
                    self.place(l.id, name: name, at: r, progress: 1, size: size)
                }
                // (a town that stands within such a city's name, not one whose name only crosses it: Okayama beside Kobe)
                if shadows.contains(where: { $0.people >= l.people * 2 && $0.r.contains(pt) }) { continue }
                let free = { (r: CGRect, but: CGRect?) in !taken.contains { $0 != but && $0.intersects(r.insetBy(dx: -4, dy: -4)) } }
                if let r = (0 ... 4).lazy.compactMap({ Self.fit($0, pt, size, box, cardTop)?.0 }).first(where: { free($0, nil) }) { put(r); continue }
                // (none free: one town's name in the way steps over, under or beside its own town if that makes the room,
                // as a map's maker would set them; Rio de Janeiro beside São Paulo, 3 Dec)
                // (and if that is not enough, the names of towns of half its people or fewer give it their room, as a
                // map's maker would drop them for it: Turkey's named Şanlıurfa and Antakya and left out Gaziantep,
                // 1.7 million, whose name Adana's had kept back, 3 Dec)
                let attempt = { (yield: Bool) -> Bool in
                    for alt in 0 ... 6 {
                        guard let r = Self.fit(alt, pt, size, box, cardTop)?.0,
                              !own.contains(where: { $0.intersects(r.insetBy(dx: -4, dy: -4)) }) else { continue }
                        let inWay = up.filter { $0.value.r.intersects(r.insetBy(dx: -4, dy: -4)) }
                        let small = yield ? inWay.filter { $0.value.people <= l.people / 2 } : [:]
                        let rest = inWay.filter { small[$0.key] == nil }
                        let gone = small.values.map(\.r)
                        let drop = {
                            for (sid, sv) in small {
                                taken.removeAll { $0 == sv.r }; up[sid] = nil; keep[sid] = nil
                                if sv.people >= 100_000, let pk = self.townPick[sid] { queue.append((sid, pk, sv.people)) }
                            }
                            queue.sort { $0.people > $1.people }
                        }
                        // (nothing in the way a whole line over or under it, or only names that give way)
                        if rest.isEmpty { drop(); put(r); return true }
                        guard rest.count == 1, let (bid, b) = rest.first else { continue }
                        for balt in 0 ... 6 {
                            guard let br = Self.fit(balt, b.pt, b.size, box, cardTop)?.0, br != b.r,
                                  !br.intersects(r.insetBy(dx: -4, dy: -4)),
                                  !taken.contains(where: { $0 != b.r && !gone.contains($0) && $0.intersects(br.insetBy(dx: -4, dy: -4)) })
                            else { continue }
                            drop()
                            taken.removeAll { $0 == b.r }
                            taken.append(br)
                            up[bid] = (br, b.pt, b.size, b.name, b.people)
                            self.place(bid, name: b.name, at: br, progress: keep[bid] ?? 1, size: b.size)
                            put(r)
                            return true
                        }
                    }
                    return false
                }
                #if DEBUG
                if Self.trace == name {
                    Self.trace = nil
                    for alt in 0 ... 6 {
                        guard let r = Self.fit(alt, pt, size, box, cardTop)?.0 else { NSLog("wya late %@ alt %d: off the room", name, alt); continue }
                        let way = up.filter { $0.value.r.intersects(r.insetBy(dx: -4, dy: -4)) }.map { "\($0.value.name) \($0.value.people)" }
                        NSLog("wya late %@ alt %d: %@", name, alt, way.joined(separator: ", "))
                    }
                }
                #endif
                if !attempt(false), !attempt(true) {
                    shadows.append((CGRect(x: pt.x - size.width / 2, y: pt.y - size.height / 2, width: size.width, height: size.height), l.people))
                }
            }
        }
        for (id, s) in shown where keep[id] == nil { s.holder.removeFromSuperview(); shown[id] = nil }
        // (a name not yet rolled in takes no tap)
        nameFrames = keep.reduce(into: [:]) { d, kv in if kv.value > 0.001, let s = shown[kv.key] { d[kv.key] = s.holder.frame } }
        return taken
    }
    private struct Pick { let cc: String; let i: Int; var id: String { "\(cc)#\(i)" } }

    private func place(_ i: String, name: String, at r: CGRect, progress p: CGFloat, size: CGSize) {
        let s: Shown
        if let have = shown[i] { s = have } else {
            let holder = UIView()
            holder.clipsToBounds = true
            holder.isUserInteractionEnabled = false
            let halo = UILabel(), ink = UILabel()
            halo.isHidden = true
            ink.attributedText = Self.words(name, Self.font)
            Self.glow(ink)
            halo.textAlignment = .center; ink.textAlignment = .center
            holder.addSubview(halo); holder.addSubview(ink)
            addSubview(holder)
            s = Shown(id: i, holder: holder, halo: halo, ink: ink, size: size)
            shown[i] = s
        }
        // the holder is the name's box with room for its halo; the letters rise into it by the zoom's progress
        let pad: CGFloat = 4
        s.holder.frame = r.insetBy(dx: -pad, dy: -pad)
        let y = pad + (1 - p) * (size.height + pad)
        let f = CGRect(x: pad, y: y, width: size.width, height: size.height)
        s.halo.frame = f; s.ink.frame = f
        s.holder.isHidden = p <= 0.001
    }

    /// a town of 100,000 people or more with no shape of its own
    /// a town's name in one of its places (0 on its town, 1 over, 2 under, 3 to the right, 4 to the left, 5 and 6 a
    /// whole line over and under), slid in from
    /// the screen's side or the zoom column's strip while its town stays under the name; nil when it can't stand there
    private static func fit(_ alt: Int, _ pt: CGPoint, _ size: CGSize, _ box: CGRect, _ cardTop: CGFloat) -> (CGRect, Bool)? {
        // (5 and 6, a whole line over or under, only for a name stepping aside: Rio's and São Paulo's towns are 26 pt
        // apart on Brazil's Towns level, one over and one under by 0.8 of a line still touched)
        let dy: CGFloat = alt == 1 ? -size.height * 0.8 : alt == 2 ? size.height * 0.8 : alt == 5 ? -size.height : alt == 6 ? size.height : 0
        let dx: CGFloat = alt == 3 ? size.width * 0.4 : alt == 4 ? -size.width * 0.4 : 0
        var r = CGRect(x: pt.x - size.width / 2 + dx, y: pt.y - size.height / 2 + dy, width: size.width, height: size.height)
        var slid = false
        if !box.contains(r), r.minY >= box.minY, r.maxY <= box.maxY, r.width < box.width {
            let inX = min(max(r.minX, box.minX), box.maxX - r.width)
            // (its town under the name, its last letter at most: Recife stands on the coast at the column's strip)
            if abs(pt.x - (inX + r.width / 2)) <= r.width / 2 + 6 { r.origin.x = inX; slid = true }
        }
        guard box.contains(r), r.maxY < cardTop else { return nil }
        return (r, slid)
    }

    // (a capital too, whatever its size: Venice, the Veneto's capital, has no shape and 51,000 people, and was left off
    // Italy's Towns level while Mestre across its lagoon was named, 3 Dec)
    static func bigShapeless(_ sc: TownScene, _ i: Int) -> Bool { sc.runs[i] == nil && (sc.towns[i].people >= 100_000 || sc.towns[i].kind >= 1) }

    private static func measure(_ name: String) -> CGSize {
        let z = (name as NSString).size(withAttributes: [.font: font])
        return CGSize(width: ceil(z.width) + 2, height: ceil(z.height))
    }

    private func clear() {
        for s in shown.values { s.holder.removeFromSuperview() }
        shown = [:]
        nameFrames = [:]
    }
}
