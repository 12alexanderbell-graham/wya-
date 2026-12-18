import SwiftUI

/// A DAY HOUR BY HOUR. The day's name tapped opens it: the things with no time stay above as they are, and the hours
/// run down the page, each timed thing a box from its start to its end in its colour (lime glass while the AI's plan
/// isn't kept). A box tapped opens the thing's sheet; an empty hour tapped makes a thing at that hour and opens its
/// sheet. From 06:00 unless something starts earlier.
struct PlanDayHours: View {
    let items: [PlanItem]
    let ai: Bool
    let open: (PlanItem) -> Void
    let add: (Int) -> Void

    static let hour: CGFloat = 48
    /// between boxes side by side
    static let gap: CGFloat = 2

    /// each timed thing's lane and how many lanes its run of overlapping things has (a run: things joined by overlaps,
    /// each as tall as it is drawn, 30 pt at least); first come, first lane, the longer first at the same start
    static func lanes(_ items: [PlanItem]) -> [String: (lane: Int, of: Int)] {
        let least = Int((30 / hour * 60).rounded(.up))
        let spans = items.compactMap { it in it.span.map { (it.id, $0.0, max($0.1, $0.0 + least)) } }
            .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.2 > $1.2 }
        var out: [String: (lane: Int, of: Int)] = [:]
        var run: [(String, Int)] = [], ends: [Int] = [], runEnd = Int.min
        func close() { for (id, l) in run { out[id] = (l, ends.count) }; run = []; ends = [] }
        for (id, a, b) in spans {
            if a >= runEnd { close() }
            if let l = ends.firstIndex(where: { $0 <= a }) { ends[l] = b; run.append((id, l)) }
            else { ends.append(b); run.append((id, ends.count - 1)) }
            runEnd = max(runEnd == Int.min ? b : runEnd, b)
        }
        close()
        return out
    }
    private let labelW: CGFloat = 52

    var body: some View {
        let timed = items.filter { $0.span != nil }
        let first = min(6, timed.compactMap { $0.span?.0 }.min().map { $0 / 60 } ?? 6)
        let hours = Array(first ..< 24)
        ZStack(alignment: .topLeading) {
            // the hours: the hour's words at 50%, nothing drawn across; an empty hour tapped makes a thing there
            VStack(spacing: 0) {
                ForEach(hours, id: \.self) { h in
                    HStack(alignment: .top, spacing: 0) {
                        Text(String(format: "%02d:00", h)).font(.subheadline.monospacedDigit())
                            .foregroundStyle(Palette.ink.opacity(0.5))
                            .frame(width: labelW, alignment: .leading)
                            .offset(y: -8)
                        // (no line across the hour, 25 Nov: the hour is its number alone)
                        Color.clear.frame(height: 0.5)
                    }
                    .frame(height: Self.hour, alignment: .top)
                    .contentShape(Rectangle())
                    .onTapGesture { Feel.tap(); add(h * 60) }
                    .accessibilityElement()
                    .accessibilityLabel(String(format: "%02d:00, add", h))
                    .accessibilityAddTraits(.isButton)
                }
            }
            // the timed things, each a box from its start to its end; things at the same time SIDE BY SIDE, as Calendar
            // (every box was the whole width, placed by its start only: a 14:00 lunch lay over a 14:00 museum and the
            // museum could not be tapped, critic 17 Dec)
            let lanes = Self.lanes(timed)
            GeometryReader { geo in
            let room = geo.size.width - labelW
            ZStack(alignment: .topLeading) {
            ForEach(timed) { it in
                if let (a, b) = it.span {
                    let y = CGFloat(a - first * 60) / 60 * Self.hour
                    let h = max(30, CGFloat(b - a) / 60 * Self.hour - 2)
                    let lane = lanes[it.id] ?? (0, 1)
                    let w = (room - Self.gap * CGFloat(lane.of - 1)) / CGFloat(lane.of)
                    let fill = it.c.isEmpty ? Palette.white.opacity(0.7) : PlanItemSheet.colour(it.c).opacity(0.85)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(it.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(h > 44 ? 2 : 1)
                        if h > 50, !it.place.isEmpty {
                            Text(it.place).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(width: max(0, w), height: h, alignment: .topLeading)
                    .background(ai ? Color.clear : fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .glassEffect(ai ? Glass.see.tint(Palette.lime.opacity(0.55)) : .identity,
                                 in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onTapGesture { Feel.tap(); open(it) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .padding(.leading, labelW + CGFloat(lane.lane) * (w + Self.gap))
                    .padding(.top, y + 1)
                }
            }
            }
            }
        }
        .frame(height: CGFloat(hours.count) * Self.hour, alignment: .top)
        .padding(.top, 10)
    }
}
