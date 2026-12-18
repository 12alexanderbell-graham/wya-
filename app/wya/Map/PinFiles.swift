import SwiftUI
import MapKit
import UniformTypeIdentifiers
import Compression

/// PINS' FILES (the Files circle, Google Maps' and Google Earth's file tools): what the shown map holds goes out as
/// GeoJSON, KML and GPX together (the share sheet offers all three), and a GeoJSON, KML or GPX file comes in: its points
/// become pins, its routes routes (GPX's, and the ones this circle sent out), its other lines and its shapes drawings,
/// all in the map shown. The file is read off the main thread; what is counted is what was added.
@MainActor
enum PinFiles {
    static let types: [UTType] = [
        UTType(filenameExtension: "geojson") ?? .json, .json,
        UTType(filenameExtension: "kml") ?? .xml,
        UTType(filenameExtension: "gpx") ?? .xml,
        // (KMZ, Google My Maps' own export, a KML zipped: it could not be picked, critic 17 Dec)
        UTType(filenameExtension: "kmz") ?? .zip,
        .xml,
    ]

    // MARK: out

    /// what is shown: the map's pins, routes and drawings (All pins: everything, every map's routes and drawings too:
    /// All pins' file left out every route and drawing made in a map, a copy that was not one, critic 17 Dec)
    private static func shown() -> (pins: [Pin], routes: [PinRoute], drawings: [PinDrawing]) {
        let maps = PinMaps.shared
        guard maps.shown != nil else { return (PinStore.shared.pins, PinRoutes.shared.routes, PinDrawings.shared.all) }
        return (PinStore.shared.pins.filter { maps.shows(pin: $0.map) },
                PinRoutes.shared.routes.filter { maps.shows(extra: $0.map) },
                PinDrawings.shared.all.filter { maps.shows(extra: $0.map) })
    }

    private static var name: String { PinMaps.shared.map(PinMaps.shared.shown)?.name ?? "All pins" }

    static func geoJSON() -> Data {
        let s = shown()
        var features: [[String: Any]] = []
        for p in s.pins {
            features.append(["type": "Feature", "properties": ["name": p.title, "note": p.note ?? ""],
                             "geometry": ["type": "Point", "coordinates": [p.lon, p.lat]]])
        }
        for r in s.routes {
            features.append(["type": "Feature", "properties": ["name": "Route", "kind": "route"],
                             "geometry": ["type": "LineString", "coordinates": r.points.map { [$0[1], $0[0]] }]])
        }
        for d in s.drawings {
            let line = d.points.map { [$0[1], $0[0]] }
            features.append(["type": "Feature", "properties": ["name": d.name, "note": d.note],
                             "geometry": d.isShape ? ["type": "Polygon", "coordinates": [line + (line.first.map { [$0] } ?? [])]]
                                                   : ["type": "LineString", "coordinates": line]])
        }
        let all: [String: Any] = ["type": "FeatureCollection", "name": name, "features": features]
        return (try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func kml() -> Data {
        let s = shown()
        var o = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document><name>\(esc(name))</name>\n"
        for p in s.pins {
            o += "<Placemark><name>\(esc(p.title))</name><description>\(esc(p.note ?? ""))</description><Point><coordinates>\(p.lon),\(p.lat),0</coordinates></Point></Placemark>\n"
        }
        for r in s.routes {
            o += "<Placemark><name>Route</name><LineString><coordinates>\(r.points.map { "\($0[1]),\($0[0]),0" }.joined(separator: " "))</coordinates></LineString></Placemark>\n"
        }
        for d in s.drawings {
            let c = d.points.map { "\($0[1]),\($0[0]),0" }
            if d.isShape {
                o += "<Placemark><name>\(esc(d.name))</name><Polygon><outerBoundaryIs><LinearRing><coordinates>\((c + c.prefix(1)).joined(separator: " "))</coordinates></LinearRing></outerBoundaryIs></Polygon></Placemark>\n"
            } else {
                o += "<Placemark><name>\(esc(d.name))</name><LineString><coordinates>\(c.joined(separator: " "))</coordinates></LineString></Placemark>\n"
            }
        }
        return Data((o + "</Document></kml>\n").utf8)
    }

    static func gpx() -> Data {
        let s = shown()
        var o = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"wya?!\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n<metadata><name>\(esc(name))</name></metadata>\n"
        for p in s.pins { o += "<wpt lat=\"\(p.lat)\" lon=\"\(p.lon)\"><name>\(esc(p.title))</name></wpt>\n" }
        for r in s.routes {
            o += "<rte><name>Route</name>\(r.points.map { "<rtept lat=\"\($0[0])\" lon=\"\($0[1])\"/>" }.joined())</rte>\n"
        }
        for d in s.drawings {
            let pts = d.isShape ? d.points + d.points.prefix(1) : d.points
            o += "<trk><name>\(esc(d.name))</name><trkseg>\(pts.map { "<trkpt lat=\"\($0[0])\" lon=\"\($0[1])\"/>" }.joined())</trkseg></trk>\n"
        }
        return Data((o + "</gpx>\n").utf8)
    }

    /// the share sheet with all three files, named after the map
    static func export() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pins-out", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = name.replacingOccurrences(of: "/", with: "-")
        let files: [(String, Data)] = [("geojson", geoJSON()), ("kml", kml()), ("gpx", gpx())]
        var urls: [URL] = []
        for (ext, d) in files {
            let u = dir.appendingPathComponent("\(base).\(ext)")
            if (try? d.write(to: u, options: .atomic)) != nil { urls.append(u) }
        }
        guard !urls.isEmpty else { Feel.refuse(); return }
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        while let next = top?.presentedViewController { top = next }
        top?.present(UIActivityViewController(activityItems: urls, applicationActivities: nil), animated: true)
    }

    // MARK: in

    nonisolated struct Found: Sendable {
        var points: [(name: String, lat: Double, lon: Double)] = []
        var routes: [[DrawTool.Geo]] = []
        var lines: [[DrawTool.Geo]] = []
        var shapes: [[DrawTool.Geo]] = []
    }

    /// a file read into pins, routes and drawings in the map shown: how many came in (0: nothing could be used)
    static func bring(_ url: URL, country: @escaping (CLLocationCoordinate2D) -> (id: String, name: String)?) async -> Int {
        // (the towns, to name a route's ends by: read alongside the file, waited for up to 3 s)
        TownIndex.shared.load()
        let f = await Task.detached { () -> Found? in
            let open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url) else { return nil }
            return read(d)
        }.value
        guard let f else { return 0 }
        if !f.routes.isEmpty { for _ in 0 ..< 30 where !TownIndex.shared.ready { try? await Task.sleep(for: .milliseconds(100)) } }
        // (all of it at once and one undo step for the whole file: a 500-point GPX made 500 steps and 500 saves)
        var pts: [(c: CLLocationCoordinate2D, named: String, country: (id: String, name: String)?)] = []
        for p in f.points {
            let c = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
            if CLLocationCoordinate2DIsValid(c) { pts.append((c: c, named: p.name, country: country(c))) }
        }
        let pins = PinStore.shared.bringIn(pts)
        var routeIDs: [UUID] = []
        for r in f.routes where r.count >= 2 {
            // (its ends named as a route drawn here names them, the town there first: every route brought in read
            // "Germany to Germany", critic 17 Dec)
            if let id = PinRoutes.shared.bring(r, undoable: false, named: { g in
                let c = CLLocationCoordinate2D(latitude: g.lat, longitude: g.lon)
                return PinRoutes.spotName(c, country: country(c)?.name ?? "") }) { routeIDs.append(id) }
        }
        var drawings: [PinDrawing] = []
        // (thinned to 5 m, finer than a phone's GPS can tell apart)
        for l in f.lines where l.count >= 2 { drawings.append(PinDrawings.shared.add(.line, DrawTool.thin(l, metres: 5), undoable: false, pen: false)) }
        for s in f.shapes where s.count >= 3 {
            let t = DrawTool.thin(s, metres: 5)
            drawings.append(PinDrawings.shared.add(.shape, t.count >= 3 ? t : s, undoable: false, pen: false))
        }
        let routes = PinRoutes.shared.routes.filter { routeIDs.contains($0.id) }
        let n = pins.count + routes.count + drawings.count
        guard n > 0 else { return 0 }
        MarkStore.shared.did("\(n) brought in", back: {
            PinStore.shared.takeAway(Set(pins.map { (p: Pin) in p.id }))
            for r in routes { PinRoutes.shared.remove(r.id, undoable: false) }
            for d in drawings { PinDrawings.shared.remove(d.id, undoable: false) }
        }, forth: {
            PinStore.shared.putBack(pins)
            PinRoutes.shared.restore(routes)
            for d in drawings { PinDrawings.shared.put(d) }
        })
        return n
    }

    /// a file's contents read: GeoJSON, else KML or GPX
    nonisolated static func read(_ d: Data) -> Found {
        if let k = kmlInZip(d) { return XMLRead.read(k) }
        if let j = try? JSONSerialization.jsonObject(with: d) { return fromGeoJSON(j) }
        return XMLRead.read(d)
    }

    /// A KMZ'S KML: the first .kml file in a zip (stored or deflated), read from the zip's own list of what it holds;
    /// nil when the data is no zip or holds no KML
    nonisolated static func kmlInZip(_ d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count > 22, b[0] == 0x50, b[1] == 0x4b, b[2] == 0x03, b[3] == 0x04 else { return nil }
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { i + 3 < b.count ? u16(i) | u16(i + 2) << 16 : 0 }
        // the end of the list, found from the file's end (a comment may follow it)
        var end = -1
        for i in stride(from: b.count - 22, through: max(0, b.count - 22 - 65_535), by: -1) where u32(i) == 0x06054b50 { end = i; break }
        guard end >= 0 else { return nil }
        var at = u32(end + 16)
        for _ in 0 ..< u16(end + 10) {
            guard u32(at) == 0x02014b50 else { return nil }
            let method = u16(at + 10), packed = u32(at + 20), size = u32(at + 24)
            let nameLen = u16(at + 28), extraLen = u16(at + 30), noteLen = u16(at + 32), local = u32(at + 42)
            let name = String(decoding: b[min(b.count, at + 46) ..< min(b.count, at + 46 + nameLen)], as: UTF8.self)
            at += 46 + nameLen + extraLen + noteLen
            guard name.lowercased().hasSuffix(".kml"), u32(local) == 0x04034b50 else { continue }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + packed <= b.count, size > 0, size < 200_000_000 else { return nil }
            let raw = Array(b[start ..< start + packed])
            if method == 0 { return Data(raw) }
            guard method == 8 else { return nil }
            var out = [UInt8](repeating: 0, count: size)
            let n = compression_decode_buffer(&out, size, raw, raw.count, nil, COMPRESSION_ZLIB)
            return n > 0 ? Data(out.prefix(n)) : nil
        }
        return nil
    }

    nonisolated private static func geo(_ a: Any) -> DrawTool.Geo? {
        guard let c = a as? [Any], c.count >= 2, let lon = (c[0] as? NSNumber)?.doubleValue, let lat = (c[1] as? NSNumber)?.doubleValue else { return nil }
        return DrawTool.Geo(lat: lat, lon: lon)
    }

    nonisolated static func fromGeoJSON(_ j: Any) -> Found {
        var f = Found()
        func geometry(_ g: [String: Any], name: String, route: Bool = false) {
            let c = g["coordinates"]
            switch g["type"] as? String {
            case "Point": if let p = c.flatMap(geo) { f.points.append((name, p.lat, p.lon)) }
            case "MultiPoint": for p in (c as? [Any] ?? []).compactMap(geo) { f.points.append((name, p.lat, p.lon)) }
            case "LineString":
                let l = (c as? [Any] ?? []).compactMap(geo)
                if route { f.routes.append(l) } else { f.lines.append(l) }
            case "MultiLineString": for l in c as? [Any] ?? [] { f.lines.append((l as? [Any] ?? []).compactMap(geo)) }
            case "Polygon": if let r = (c as? [Any])?.first { f.shapes.append(Array((r as? [Any] ?? []).compactMap(geo).dropLast())) }
            case "MultiPolygon": for poly in c as? [Any] ?? [] { if let r = (poly as? [Any])?.first { f.shapes.append(Array((r as? [Any] ?? []).compactMap(geo).dropLast())) } }
            case "GeometryCollection": for g2 in g["geometries"] as? [[String: Any]] ?? [] { geometry(g2, name: name) }
            default: break
            }
        }
        guard let o = j as? [String: Any] else { return f }
        let features = (o["features"] as? [[String: Any]]) ?? (o["type"] as? String == "Feature" ? [o] : [])
        for ft in features {
            let props = ft["properties"] as? [String: Any]
            let name = (props?["name"] as? String) ?? ""
            if let g = ft["geometry"] as? [String: Any] { geometry(g, name: name, route: props?["kind"] as? String == "route") }
        }
        if features.isEmpty, o["coordinates"] != nil { geometry(o, name: "") }
        return f
    }
}

/// KML and GPX read with Apple's XML parser: KML's Placemarks (Point, LineString, Polygon's outer ring), GPX's
/// waypoints, routes and tracks
nonisolated private final class XMLRead: NSObject, XMLParserDelegate {
    var found = PinFiles.Found()
    private var text = ""
    private var name = ""
    private var inPlacemark = false
    private var kind = ""
    /// inside a polygon's hole (KML's innerBoundaryIs): its ring is no shape of its own
    private var inHole = false
    private var gpxPoints: [DrawTool.Geo] = []
    private var wpt: DrawTool.Geo?

    static func read(_ d: Data) -> PinFiles.Found {
        let r = XMLRead()
        let p = XMLParser(data: d)
        p.delegate = r
        p.parse()
        return r.found
    }

    private static func coords(_ s: String) -> [DrawTool.Geo] {
        s.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).compactMap { t in
            let v = t.split(separator: ",").compactMap { Double($0) }
            return v.count >= 2 ? DrawTool.Geo(lat: v[1], lon: v[0]) : nil
        }
    }

    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        text = ""
        switch e {
        case "Placemark": inPlacemark = true; name = ""; kind = ""
        // (each geometry its own kind: in a MultiGeometry a point after a polygon was read as a polygon)
        case "Point", "LineString", "Polygon": kind = e
        // (a park's lake came in as a second filled shape on the park, critic 17 Dec: a hole is left out)
        case "innerBoundaryIs": inHole = true
        case "wpt", "rtept", "trkpt":
            if let la = a["lat"].flatMap(Double.init), let lo = a["lon"].flatMap(Double.init) {
                if e == "wpt" { wpt = DrawTool.Geo(lat: la, lon: lo); name = "" } else { gpxPoints.append(DrawTool.Geo(lat: la, lon: lo)) }
            }
        case "rte", "trkseg": gpxPoints = []
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }

    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch e {
        case "name": if inPlacemark || wpt != nil { name = t }
        case "innerBoundaryIs": inHole = false
        case "coordinates" where inPlacemark && !inHole:
            let c = Self.coords(t)
            switch kind {
            case "Point": if let p = c.first { found.points.append((name, p.lat, p.lon)) }
            case "Polygon": found.shapes.append(c.count > 1 && c.first == c.last ? Array(c.dropLast()) : c)
            // (a placemark named Route is one the Files circle sent out)
            default: if name == "Route" { found.routes.append(c) } else { found.lines.append(c) }
            }
        case "Placemark": inPlacemark = false
        case "wpt": if let w = wpt { found.points.append((name, w.lat, w.lon)) }; wpt = nil
        case "rte": if gpxPoints.count >= 2 { found.routes.append(gpxPoints) }; gpxPoints = []
        case "trkseg": if gpxPoints.count >= 2 { found.lines.append(gpxPoints) }; gpxPoints = []
        default: break
        }
        text = ""
    }
}
