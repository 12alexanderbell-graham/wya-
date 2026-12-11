import SwiftUI
import UniformTypeIdentifiers

/// A DROP THAT MOVES (11 Dec): a thing dragged within the app goes from one place to another, so it is a move, not a
/// copy; SwiftUI's own drop said copy, and the thing carried the system's green plus all the way
struct MoveDrop: DropDelegate {
    var targeted: ((Bool) -> Void)? = nil
    let take: ([String]) -> Bool

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropEntered(info: DropInfo) { targeted?(true) }
    func dropExited(info: DropInfo) { targeted?(false) }

    func performDrop(info: DropInfo) -> Bool {
        targeted?(false)
        guard let p = info.itemProviders(for: [.plainText]).first else { return false }
        _ = p.loadObject(ofClass: String.self) { s, _ in
            guard let s else { return }
            DispatchQueue.main.async { _ = take([s]) }
        }
        return true
    }
}
