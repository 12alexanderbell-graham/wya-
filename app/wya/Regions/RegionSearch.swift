import Foundation

/// SEARCH ON A REGION MAP (6.5: "search: this country's regions at every level"): the open country's regions at every
/// level the phone has (the bundled first level and any finer one already come), names starting with what was typed
/// first, then names holding it; coarser levels before finer ones; at most eight.
@MainActor
enum RegionSearch {
    struct Hit: Hashable {
        let row: Int
        let id: String
        let name: String
        /// what it is, the level's singular word ("department")
        let word: String
        var key: String { "\(row)|\(id)" }
    }
    /// each level's names folded once (key "fr-2")
    private static var names: [String: [(folded: String, id: String, name: String)]] = [:]

    /// the last answer, so the results' every redraw (their slots move on their own clock) doesn't search again
    private static var last: (q: String, id: String, hits: [Hit])?

    /// LEVELS' NAMES READ OFF THE MAIN THREAD (11 Dec: France picked from search over Algeria's map held the screen
    /// still for over a second, the closing results reading all France's levels' files inside their own drawing): a
    /// level not read yet is read in the background and the results are drawn again when it has come
    @Observable final class Built { var n = 0 }
    static let built = Built()
    private static var reading: Set<String> = []
    private static func read(_ key: String, _ id: String, row: Int) {
        guard reading.insert(key).inserted else { return }
        Task.detached(priority: .userInitiated) {
            var seen = Set<String>()
            let list = RegionCatalog.shared.file(id, row: row)?.units.compactMap { u in
                seen.insert(u.id).inserted ? (folded: u.name.townFolded, id: u.id, name: u.name) : nil
            }
            await MainActor.run {
                reading.remove(key)
                // (a level not on the phone yet stays unread, asked again when next searched)
                guard let list else { return }
                names[key] = list
                last = nil
                built.n += 1
            }
        }
    }

    static func hits(_ query: String, place id: String) -> [Hit] {
        let q = SearchResults.fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return [] }
        _ = built.n
        if let l = last, l.q == q, l.id == id { return l.hits }
        let h = search(q, place: id)
        last = (q, id, h)
        return h
    }

    private static func search(_ q: String, place id: String) -> [Hit] {
        var starts: [Hit] = [], inside: [Hit] = []
        for (row, level) in RegionCatalog.shared.used(id) {
            let key = "\(id)-\(row)"
            if names[key] == nil { read(key, id, row: row); continue }
            let word = RegionsMenuModel.word(level.one)
            // (the first level in English, as its card names it, found by either name: its English or its own spelling gives
            // Andalusia, 3 Dec)
            let first = row == RegionCatalog.shared.first(id)?.row
            for n in names[key] ?? [] {
                let said = first ? RegionNames.english(id, n.name) : n.name
                let other = said == n.name ? n.folded : SearchResults.fold(said)
                if n.folded.hasPrefix(q) || other.hasPrefix(q) { starts.append(Hit(row: row, id: n.id, name: said, word: word)) }
                else if q.count >= 3, n.folded.contains(q) || other.contains(q) { inside.append(Hit(row: row, id: n.id, name: said, word: word)) }
                if starts.count >= 8 { break }
            }
            if starts.count >= 8 { break }
        }
        return Array((starts + inside).prefix(8))
    }
}
