import SwiftUI

/// YOUR LISTS, PLANS, TIER LISTS AND BOOKS, kept on the phone (Application Support, lists.json), written once per
/// change. The wishlist list is always there and always first; nothing is ever made up (an empty book is empty).
@MainActor
@Observable
final class ListsStore {
    static let shared = ListsStore()
    private(set) var book = ListsBook()

    private static var url: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("lists.json")
    }
    private init() {
        // (a file there that can't be read is moved beside itself, never written over by the next change: every list,
        // plan and book would have gone with one bad read, 26 Nov)
        if let u = Self.url, let d = try? Data(contentsOf: u) {
            if let b = try? JSONDecoder().decode(ListsBook.self, from: d) { book = b } else { PinRoutes.putAside(u) }
        }
        if !book.lists.contains(where: \.wish) {
            book.lists.insert(MyList(id: "wish", name: "Wishlist", wish: true), at: 0)
        }
        // (the Wishlist is the map's own and always on the shelf: one archived, hidden or renamed from its sheet, which
        // let it be, was gone from the shelf and the archive alike, critic 17 Dec; brought back as it was made)
        for i in book.lists.indices where book.lists[i].wish {
            book.lists[i].arch = false; book.lists[i].hid = false; book.lists[i].name = "Wishlist"
        }
    }

    /// THE LAST THING TAKEN OUT OR ADDED IN BULK, for Undo: what is said, the book before it and after it. One for
    /// every such act on every page (critic 17 Dec: only a list's rows had Undo; a plan's thing, an idea, a tier's
    /// thing, a book's page went with one tap, and "All of Europe" put 44 rows in with none). Offered in the app's one
    /// undo, the drop out of the water (UndoDrop, out of the tab capsule here), for the drop's own 4 s; gone at the next
    /// change of anything (restudy 18 Dec: a second undo look, a capsule at the page's foot for 8 s, was made first)
    struct Undo { let id = UUID(); let words: String; let before: ListsBook; let after: ListsBook }
    private(set) var undo: Undo?
    /// after a change made from `before`
    func offerUndo(_ words: String, before: ListsBook) {
        guard book != before else { return }
        undo = Undo(words: words, before: before, after: book)
        UIAccessibility.post(notification: .announcement, argument: words)
    }
    /// what an Undo says of one thing taken out: its name, "Louvre removed" (a long name kept short)
    static func removedWords(_ name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return "Removed" }
        return (n.count > 22 ? String(n.prefix(21)) + "\u{2026}" : n) + " removed"
    }
    func undoLast() {
        guard let u = undo else { return }
        undo = nil
        guard book == u.after else { Water.refuse("Changed since, can’t undo"); return }
        withAnimation(Motion.quick) { change { $0 = u.before } }
    }

    /// a change to the book, written when it changed anything
    func change(_ f: (inout ListsBook) -> Void) {
        var b = book
        f(&b)
        guard b != book else { return }
        if let u = undo, b != u.after, b != u.before { undo = nil }
        // (a plan changed: the lock screen's plan worked out again, PlanLive)
        let plansChanged = b.plans != book.plans
        book = b
        if plansChanged { PlanLive.changed() }
        write(b)
    }

    // MARK: writing

    /// A WRITE THAT FAILED IS SAID (restudy 18 Dec: lists.json was written with try?, so a full phone lost every change
    /// in silence, now that Undo and Ideas lean on it): counted here, said in the drop ("Not kept, try again") on the
    /// Lists tab, a tap writing the book again. Written off the main thread, the latest book only, one write at a time
    /// (critic 17 Dec: the whole file was written on the main thread at every keystroke of a name)
    private(set) var notKept = 0
    // (encoded off the main thread too, critic 18 Dec: the whole book was still encoded at every keystroke)
    @ObservationIgnored private var pending: ListsBook?
    @ObservationIgnored private var writing = false
    /// the test driver's "failwrites on": every write refused, to see Not kept
    @ObservationIgnored var failWrites = false
    private func write(_ b: ListsBook) {
        guard Self.url != nil else { return }
        pending = b
        if !writing { flush() }
    }
    private func flush() {
        guard let u = Self.url, let b = pending else { writing = false; return }
        pending = nil
        writing = true
        let fail = failWrites
        Task.detached(priority: .utility) {
            var ok = !fail
            if ok { do {
                let d = try JSONEncoder().encode(b)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try d.write(to: u, options: .atomic)
            } catch { ok = false } }
            await MainActor.run {
                if !ok { ListsStore.shared.notKept += 1 }
                ListsStore.shared.flush()
            }
        }
    }
    /// the drop's Try again: the book as it is now, written again
    func tryAgain() { write(book) }
}
