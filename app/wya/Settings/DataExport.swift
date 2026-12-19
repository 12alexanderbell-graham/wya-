import SwiftUI
import UIKit

/// YOUR DATA, SAVED WHERE YOU CHOOSE: everything you made in the app (your stamps, wishes and visits; your lists, plans,
/// pins, routes and drawings; your profile; your map settings and your own photos) as one zip, "wya 2 Dec 2026.zip",
/// with "Your places.csv" first, the one file in it a person reads,
/// handed to Apple's share sheet (Save to Files, AirDrop, Mail). Nothing the app can fetch again goes in (the map's
/// data, page photos, caches). Made away from the screen; the share sheet comes up when it is ready.
enum DataExport {
    /// the app's own files that are not yours: the data server's copy (a gigabyte), kept copies of earlier versions
    nonisolated private static func skip(_ name: String) -> Bool {
        name == "data" || name.contains(".backup-") || name.hasPrefix("pins-backup-") || name.hasPrefix(".")
    }

    @MainActor static func run(done: @escaping @MainActor () -> Void = {}) {
        let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MarkStore.group)
        Task { @MainActor in
            let places = await MarkStore.shared.exportCSV()
            let zip = await Task.detached(priority: .userInitiated) { make(group: group, places: places) }.value
            guard let zip else { done(); Water.refuse("Can’t make the export"); return }
            let vc = UIActivityViewController(activityItems: [zip], applicationActivities: nil)
            let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
            var top = root
            while let next = top?.presentedViewController { top = next }
            // (the row says it is making a copy until the share sheet is up: the sheet takes a moment to come, and the row stood blank
            // over a second with nothing saying the copy was on its way)
            guard let top else { done(); return }
            top.present(vc, animated: true) { done() }
        }
    }

    /// the folder of copies, zipped by the system (a folder read "for uploading" comes back as a zip of it)
    nonisolated static func make(group: URL?, places: String = "") -> URL? {
        let fm = FileManager.default
        let day = Date().formatted(.dateTime.day().month(.abbreviated).year().locale(Dates.locale))
        let name = "wya " + day
        let work = fm.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
        try? fm.removeItem(at: work)
        let dir = work.appendingPathComponent(name, isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        // YOUR PLACES, READABLE: one table a spreadsheet opens, first in the folder (the files after it are the app's own,
        // kept whole so nothing is lost; they are not for reading)
        if !places.isEmpty { try? places.data(using: .utf8)?.write(to: dir.appendingPathComponent("Your places.csv")) }
        // your passports: the profile keeps them in the app's settings, not in a file, so they are written out here
        // (the key is MapController.nationalitiesKey, spelled out because this runs away from the main actor)
        if let n = UserDefaults.standard.stringArray(forKey: "profileNationalities"), !n.isEmpty,
           let d = try? JSONSerialization.data(withJSONObject: ["nationalities": n], options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: dir.appendingPathComponent("profile-passports.json"))
        }
        // the day each badge level was earned: kept in the app's settings too (BadgeMoment's "wya.badges.when", badge id and
        // level to seconds since 1970), written out as dates (9 Dec: the export had the badges' days nowhere)
        if let when = UserDefaults.standard.dictionary(forKey: "wya.badges.when") as? [String: Double], !when.isEmpty {
            let iso = ISO8601DateFormatter()
            let days = when.mapValues { iso.string(from: Date(timeIntervalSince1970: $0)) }
            if let d = try? JSONSerialization.data(withJSONObject: ["earned": days], options: [.prettyPrinted, .sortedKeys]) {
                try? d.write(to: dir.appendingPathComponent("badges-earned.json"))
            }
        }
        // the app's own files (lists, profile, pins, routes, drawings, your places, your photos)
        if let own = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
           let items = try? fm.contentsOfDirectory(atPath: own.path) {
            for n in items where !skip(n) {
                try? fm.copyItem(at: own.appendingPathComponent(n), to: dir.appendingPathComponent(n))
            }
        }
        // the shared ones: your stamps (the store and its two journal files, together) and the map's settings
        if let shared = group?.appendingPathComponent("Library/Application Support", isDirectory: true),
           let items = try? fm.contentsOfDirectory(atPath: shared.path) {
            let into = dir.appendingPathComponent("stamps", isDirectory: true)
            try? fm.createDirectory(at: into, withIntermediateDirectories: true)
            for n in items where !skip(n) {
                try? fm.copyItem(at: shared.appendingPathComponent(n), to: into.appendingPathComponent(n))
            }
        }
        var out: URL?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: dir, options: .forUploading, error: &error) { zipped in
            let to = work.appendingPathComponent(name + ".zip")
            try? fm.removeItem(at: to)
            if (try? fm.copyItem(at: zipped, to: to)) != nil { out = to }
        }
        try? fm.removeItem(at: dir)
        return out
    }
}
