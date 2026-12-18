import SwiftUI

/// THE NEXT TRIP, ON TOP OF LISTS. One line in one drop of glass under the square, on every kind's shelf: before the
/// trip how long till it, during it the day and today's first thing, for a week after it the book to make. Pressed:
/// the plan opens (during it, on today), or after it its book is started. It floats over the page: the shelf starts
/// under it and scrolls up under its glass. (It is there or not from the plans themselves, never popping in while you
/// look.)
struct NextTripLine: View {
    let trip: NextTrip
    let plan: Plan

    var body: some View {
        Button(action: press) {
            Text(Self.words(trip, plan, today: PlanDates.key(local: Date())))
                // (Apple's body size, so it follows the phone's text size, up to what its 44 pt drop holds on a line)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .glassEffect(PageGlass.head.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityHint(trip.phase == .after ? "Starts its book" : "Opens the plan")
    }

    static func words(_ t: NextTrip, _ p: Plan, today: String) -> String {
        // (A PLAN WITH NO NAME AND NO PLACES says "your trip": it read "5 days till ", "Day 2 of 4 in ", critic 17 Dec)
        let place = t.place.trimmingCharacters(in: .whitespaces)
        switch t.phase {
        case .before(let n):
            if place.isEmpty { return n <= 1 ? "Your trip is tomorrow" : "\(n) days till your trip" }
            return n <= 1 ? "\(place) tomorrow" : "\(n) days till \(place)"
        case .during(let d, let all):
            let head = "Day \(d) of \(all)"
            let inPlace = place.isEmpty ? "" : " in \(place)"
            guard d >= 1, d <= p.days.count else { return head + inPlace }
            // today's first thing still to come (one with no time counts as the day's)
            let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
            let mins = (now.hour ?? 0) * 60 + (now.minute ?? 0)
            let items = p.days[d - 1].items.sorted { $0.startMinutes < $1.startMinutes }
            let next = items.first { $0.at == nil || $0.startMinutes >= mins } ?? items.last
            guard let it = next, !it.what.trimmingCharacters(in: .whitespaces).isEmpty else { return head + inPlace }
            return head + " · " + it.what
        case .after:
            return place.isEmpty ? "Make your trip's book" : "Make the \(place) book"
        }
    }

    private func press() {
        Feel.tap()
        let s = ListsState.shared
        if trip.phase == .after {
            // the book, named as the plan is, made and opened at once, to be made (11 Dec: it was only put on the
            // Books shelf as an empty white tile, the line gone, and nothing said where it went)
            // (and a plan with no name and no places: "Trip, 10 Dec", never a book with no name)
            let place = trip.place.trimmingCharacters(in: .whitespaces)
            let name = !plan.name.trimmingCharacters(in: .whitespaces).isEmpty ? plan.name
                : !place.isEmpty ? place : "Trip" + (PlanDates.date(plan.start).map { d in
                    // (the day as kept, in UTC: in the phone's zone it was a day early west of UTC)
                    let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "d MMM"
                    return ", " + f.string(from: d)
                } ?? "")
            // (the shelf keeps the room this line had while it goes out: ListsView's shelfLine)
            let had = ListsStore.shared.book.books.first(where: { $0.name == name })
            let made = had ?? PhotoBook(name: name)
            if had == nil { ListsStore.shared.change { $0.books.append(made) } }
            s.parents = []
            withAnimation(Motion.quick) { s.kind = 3; s.open = made.id }
            return
        }
        if case .during(let d, _) = trip.phase, d >= 1, d <= plan.days.count { s.showDay = d - 1 }
        withAnimation(Motion.quick) { s.kind = 1; s.open = plan.id }
    }

    /// the trip shown, if any: the one going on, else the next, else one just back whose book is not made yet
    @MainActor static func current() -> (NextTrip, Plan)? {
        let b = ListsStore.shared.book
        let booked = Set(b.plans.filter { p in b.books.contains { $0.name == p.name } }.map(\.id))
        let shown = b.plans.filter { !$0.ai }
        guard let t = NextTrip.pick(shown, today: PlanDates.key(local: Date()), booked: booked),
              let p = shown.first(where: { $0.id == t.plan }) else { return nil }
        return (t, p)
    }
}
