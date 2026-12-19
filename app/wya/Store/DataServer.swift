import Foundation
import CryptoKit

/// THE DATA CLIENT (Part 17.7): the files that are not in the app (finer region levels first; towns, things and
/// collections later), asked for by their path under `v1/` and kept in a cache in Application Support, so a file read
/// once works offline from then on. The base address is the Mac's dev server (`server/serve.py` on :8787, which the
/// Simulator reaches as localhost) until the real host (Step 16, Cloudflare R2): one setting, `hosted`, here.
/// A Release build never asks localhost: with no host set it asks no server at all, and reads only its own pack.
///
/// On the Simulator, when the dev server is not running, the same files are read from the server's own folder on the
/// Mac (`server/public.nosync/v1/`, which the Simulator can read), so testing never depends on the server having been
/// started. A phone has no such fallback: no server, no file ("Not ready", 6.6).
nonisolated struct DevDataClient: DataClient {
    /// THE REAL HOST (its `v1/` folder, https), set once the bucket is up; nil until then
    static let hosted: URL? = nil
    /// where files are asked for: the host, else (Debug only) the Mac's dev server
    static let base: URL? = {
        #if DEBUG
        return hosted ?? URL(string: "http://localhost:8787/v1/")!
        #else
        return hosted
        #endif
    }()

    #if DEBUG
    /// TEST ONLY, the driver's phonelike switch: read nothing but the app's own pack, as a phone with no host would
    nonisolated(unsafe) static var phoneLike = false
    nonisolated(unsafe) static var refused: String? = ProcessInfo.processInfo.environment["WYA_REFUSE_FILES"]
    #endif

    func file(_ path: String) async -> ServerAnswer<Data> {
        #if DEBUG
        // (the test driver's `refusefiles <prefix>`: those files answered as with no connection)
        if let r = Self.refused, path.hasPrefix(r) { return .offline }
        if Self.phoneLike {
            if let d = DataPack.core.file(path) { return .ok(d) }
            NSLog("wya phonelike miss %@", path)
            return .offline
        }
        #endif
        if let d = try? Data(contentsOf: Self.cache(path)) { return .ok(d) }
        // the app's own copy next (DataPack): a phone with no server has these from its first open
        if let d = DataPack.core.file(path) { return .ok(d) }
        var answer: ServerAnswer<Data> = .offline
        if let base = Self.base {
            var req = URLRequest(url: base.appending(path: path), timeoutInterval: 20)
            req.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
            if let (d, r) = try? await URLSession.shared.data(for: req), let h = r as? HTTPURLResponse {
                answer = h.statusCode == 200 ? .ok(d) : h.statusCode == 404 ? .missing : .failed
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        if case .offline = answer, let d = Self.fromServerFolder(path) { answer = .ok(d) }
        #endif
        if case .ok(let d) = answer {
            let url = Self.cache(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: url, options: .atomic)
        }
        return answer
    }

    /// a kept file that turned out unreadable goes, so the next ask downloads it again (never "Couldn't load" for ever)
    static func forget(_ path: String) { try? FileManager.default.removeItem(at: cache(path)) }

    /// THE KEPT FILES BROUGHT UP TO DATE, once a launch: when the server's data was built again since the last look, every
    /// kept file whose size is not the size the server's manifest now gives is dropped, so it comes again the next time
    /// it is asked for. (A kept file was used for ever: a city's photo added on the server never reached a phone that had
    /// opened that country before.) Offline, nothing changes.
    /// Where the manifest also gives a file's fingerprint (`sha256`: hex of its unpacked bytes), that is compared
    /// instead: a rebuilt file of the same size was kept for ever when only sizes were compared (9 Dec dry run).
    /// Every file is described in the `index` file the manifest names, when it names one (a list of all of them, kept
    /// out of the manifest so the manifest read at each launch stays small; its name changes with each build, so no
    /// cache can hand back an old one); its entries win over the manifest's own.
    static func refresh() async {
        guard let d = await ask("manifest.json"), let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let built = m["built"] as? String, var files = m["files"] as? [String: [String: Any]] else { return }
        let seen = "wya.data.built"
        guard UserDefaults.standard.string(forKey: seen) != built else { return }
        if let index = m["index"] as? String {
            // (the index named but not had: try again next launch rather than refresh by half a list)
            guard let x = await ask(index), let j = try? JSONSerialization.jsonObject(with: x) as? [String: Any],
                  let all = j["files"] as? [String: [String: Any]] else { return }
            files.merge(all) { _, new in new }
        }
        var dropped = 0
        for (path, info) in files where changed(path, info) {
            forget(path); dropped += 1
        }
        UserDefaults.standard.set(built, forKey: seen)
        NSLog("wya data built %@: %d kept files dropped as changed", built, dropped)
    }

    /// one of the server's files, read fresh, never kept (the manifest and its index)
    private static func ask(_ path: String) async -> Data? {
        var data: Data?
        if let base {
            var req = URLRequest(url: base.appending(path: path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
            if let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 { data = d }
        }
        #if DEBUG && targetEnvironment(simulator)
        if data == nil { data = fromServerFolder(path) }
        #endif
        return data
    }

    /// a kept file the manifest now describes differently (no kept copy: nothing to compare)
    nonisolated static func changed(_ path: String, _ info: [String: Any]) -> Bool {
        let url = cache(path)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber else { return false }
        if let bytes = (info["bytes"] as? NSNumber)?.intValue, size.intValue != bytes { return true }
        guard let want = (info["sha256"] as? String)?.lowercased(), !want.isEmpty,
              let kept = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        let have = SHA256.hash(data: kept).map { String(format: "%02x", $0) }.joined()
        return !have.hasPrefix(want)
    }

    /// where a file is kept once it has come (Application Support/data/v1/<path>)
    static func cache(_ path: String) -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appending(path: "data/v1").appending(path: path)
    }

    #if DEBUG && targetEnvironment(simulator)
    /// the server's own gzipped copy, read from the Mac's disk (Simulator only)
    static func fromServerFolder(_ path: String) -> Data? {
        guard let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] else { return nil }
        let folder = home + "/Library/Mobile Documents/com~apple~CloudDocs/wya?!/server/public.nosync/v1/"
        guard let gz = try? Data(contentsOf: URL(fileURLWithPath: folder + path + ".gz")) else { return nil }
        return gunzip(gz)
    }
    #endif

    /// a gzip member's body (the header's optional fields skipped), inflated
    static func gunzip(_ d: Data) -> Data? {
        guard d.count > 18, d[d.startIndex] == 0x1f, d[d.startIndex + 1] == 0x8b else { return d }
        let b = [UInt8](d)
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 { i += 2 + Int(b[i]) + Int(b[i + 1]) << 8 }
        if flags & 8 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flags & 16 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flags & 2 != 0 { i += 2 }
        guard i < b.count - 8 else { return nil }
        return try? (Data(b[i ..< b.count - 8]) as NSData).decompressed(using: .zlib) as Data
    }
}

/// THE DATA THE APP CARRIES (the finish plan's Part A, 9 Dec): the core of the server's files in one file in the app
/// (`Resources/Data/core.wypk`, made by the plan's `tools/pack-data.py`), so the map's countries, cities, regions'
/// lists, sights, towns, sets and badges are there with no server at all. Read in place (mapped, never loaded whole);
/// a file asked for is inflated then. The heavy per-place detail (fine relief, finer region levels, town pages,
/// listings) is not in it and still comes from the data server.
///
/// The pack: "WYPK0001", the index's length (4 bytes, little end first), the index (JSON: path to offset and length,
/// offsets counted from the first byte after the index), then the files as the server sends them (gzipped).
nonisolated final class DataPack: @unchecked Sendable {
    static let core = DataPack(Bundle.main.url(forResource: "core", withExtension: "wypk"))
    private let data: Data?
    private let index: [String: [Int]]
    private let start: Int

    init(_ url: URL?) {
        guard let url, let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 12,
              d.prefix(8) == Data("WYPK0001".utf8) else { data = nil; index = [:]; start = 0; return }
        let n = d.subdata(in: 8 ..< 12).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).littleEndian) }
        guard d.count >= 12 + n, let i = try? JSONDecoder().decode([String: [Int]].self, from: d.subdata(in: 12 ..< 12 + n))
        else { data = nil; index = [:]; start = 0; return }
        data = d; index = i; start = 12 + n
    }

    /// is this path in the pack (without reading it)
    func has(_ path: String) -> Bool { index[path] != nil }

    /// the file, inflated; nil when the pack has no such path
    func file(_ path: String) -> Data? {
        guard let d = data, let e = index[path], e.count == 2 else { return nil }
        let a = start + e[0], b = a + e[1]
        guard a >= 0, b <= d.count else { return nil }
        return DevDataClient.gunzip(d.subdata(in: a ..< b))
    }
}
