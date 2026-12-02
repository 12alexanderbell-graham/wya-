import SwiftUI
import UIKit

/// YOUR DATA, SAVED WHERE YOU CHOOSE: everything you made in the app (your stamps, wishes and visits; your lists, plans,
/// pins, routes and drawings; your profile; your map settings and your own photos) as one zip, "wya 2 Dec 2026.zip",
/// handed to Apple's share sheet (Save to Files, AirDrop, Mail). Nothing the app can fetch again goes in (the map's
/// data, page photos, caches). Made away from the screen; the share sheet comes up when it is ready.
enum DataExport {
    /// the app's own files that are not yours: the data server's copy (a gigabyte), kept copies of earlier versions
    nonisolated private static func skip(_ name: String) -> Bool {
        name == "data" || name.contains(".backup-") || name.hasPrefix("pins-backup-") || name.hasPrefix(".")
    }

    @MainActor static func run(done: @escaping @MainActor () -> Void = {}) {
        let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MarkStore.group)
        Task.detached(priority: .userInitiated) {
            let zip = make(group: group)
            await MainActor.run {
                done()
                guard let zip else { Feel.refuse(); return }
                let vc = UIActivityViewController(activityItems: [zip], applicationActivities: nil)
                let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
                var top = root
                while let next = top?.presentedViewController { top = next }
                top?.present(vc, animated: true)
            }
        }
    }

    /// the folder of copies, zipped by the system (a folder read "for uploading" comes back as a zip of it)
    nonisolated static func make(group: URL?) -> URL? {
        let fm = FileManager.default
        let day = Date().formatted(.dateTime.day().month(.abbreviated).year())
        let name = "wya " + day
        let work = fm.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
        try? fm.removeItem(at: work)
        let dir = work.appendingPathComponent(name, isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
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
