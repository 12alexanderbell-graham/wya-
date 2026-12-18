import SwiftUI

/// A DATED PLAN AS ITS CALENDAR:
/// the plan's months, a week to a row from the phone's first day, each day its number; the plan's days under one black shape, its weeks
/// melted together, their numbers white, a day with something planned in semibold. A plan day tapped opens that day hour by hour; a day
/// before or after the plan tapped makes the plan reach to it. The month before and after the plan are there by name, a
/// tap opening them, so there is always a day to reach to.
struct PlanMonths: View {
    let plan: Plan
    let open: (Int) -> Void
    let reach: (String) -> Void

    /// the months either side of the plan opened (folded to their names until tapped)
    @State private var opened: Set<String> = []

    var body: some View {
        let months = Self.months(plan)
        VStack(alignment: .leading, spacing: 22) {
            ForEach(months, id: \.self) { m in month(m) }
        }
        .padding(.top, 12)
    }

    /// first-of-month keys from the month before the plan to the month after
    static func months(_ p: Plan) -> [String] {
        guard let a = PlanDates.date(p.start), let b = PlanDates.date(p.end) else { return [] }
        let cal = PlanDates.cal
        var c = cal.dateComponents([.year, .month], from: a)
        c.day = 1
        guard var m = cal.date(from: c), let last0 = cal.date(from: { var x = cal.dateComponents([.year, .month], from: b); x.day = 1; return x }()) else { return [] }
        m = cal.date(byAdding: .month, value: -1, to: m) ?? m
        let last = cal.date(byAdding: .month, value: 1, to: last0) ?? last0
        var out: [String] = []
        while m <= last, out.count < 14 {
            out.append(PlanDates.key(m))
            m = cal.date(byAdding: .month, value: 1, to: m) ?? last.addingTimeInterval(1)
        }
        return out
    }

    // THE PLAN'S DAYS AS ONE BAND: a week at a time, the plan's days in it under one black capsule, as the
    // app's own chosen chips are black capsules; white numbers on it, a day with something planned in semibold (no bar
    // under it). The month before and after the plan are their names only (50% ink) until tapped
    private func month(_ first: String) -> some View {
        let cal = PlanDates.cal
        let d = PlanDates.date(first) ?? Date()
        let n = cal.range(of: .day, in: .month, for: d)?.count ?? 30
        // (the phone's first day of the week first: Week)
        let lead = Week.column(cal.component(.weekday, from: d))
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "LLLL yyyy"
        let last = PlanDates.key(first, n - 1)
        let outside = last < plan.start || first > plan.end
        let shown = !outside || opened.contains(first)
        // the month's cells, a week to a row (nil before the 1st and after the last)
        let cells: [Int?] = Array(repeating: nil, count: lead) + (0 ..< n).map { Optional($0) }
        let weeks = stride(from: 0, to: cells.count, by: 7).map { i in
            (0 ..< 7).map { j in i + j < cells.count ? cells[i + j] : nil }
        }
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                guard outside else { return }
                Feel.tap()
                withAnimation(Motion.quick) { if opened.contains(first) { opened.remove(first) } else { opened.insert(first) } }
            } label: {
                // (a folded month's name carries the app's chevron, as a date picker's month does, turning down as it
                // opens: its bare name read as a heading with its days lost)
                HStack(spacing: 6) {
                    Text(f.string(from: d)).font(.body.weight(.semibold))
                    if outside {
                        Icon5(key: "forward", ink: Palette.ink.opacity(0.5), size: 13)
                            .rotationEffect(.degrees(shown ? 90 : 0))
                    }
                }
                    .foregroundStyle(outside ? Palette.ink.opacity(0.5) : Palette.ink)
                    .frame(minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(outside)
            .accessibilityHint(outside ? (shown ? "Folds the month" : "Opens the month to reach a day in it") : "")
            // A FOLDED MONTH OPENS AS A DRAWER (26 Nov: nothing fades): its days slide down out from under its name, cut at
            // the name's foot, and back up under it; the cut is only top and bottom, so a trip's band still runs off the
            // screen's sides
            VStack(spacing: 0) {
            if shown {
                // (the week's letters over its columns, as every calendar in the app shows them: the plan's had none,
                // so which day a number fell on had to be counted from the month's first, 11 Dec)
                VStack(spacing: 6) {
                WeekLetters().frame(height: 20)
                VStack(spacing: 6) {
                    ForEach(weeks.indices, id: \.self) { w in week(weeks[w], first: first) }
                }
                // THE PLAN'S DAYS ARE ONE SHAPE (25 Nov): its weeks melt into each other where they meet, one black
                // form for the whole trip, not a capsule a week
                .background(alignment: .topLeading) {
                    GeometryReader { g in
                        let cw = g.size.width / 7, gx = g.frame(in: .global).minX
                        let rects: [CGRect] = weeks.indices.compactMap { w in
                            let keys = weeks[w].map { i in i.map { PlanDates.key(first, $0) } }
                            let inPlan = keys.map { k in k.map { $0 >= plan.start && $0 <= plan.end } ?? false }
                            guard let lo = inPlan.firstIndex(of: true), let hi = inPlan.lastIndex(of: true),
                                  let kLo = keys[lo], let kHi = keys[hi] else { return nil }
                            // A TRIP RUNNING ON PAST THE WEEK'S OR THE MONTH'S EDGE runs off the screen's edge and comes back
                            // in on the next row, never a capsule stopping short (26 Nov;
                            // as the visit calendar's)
                            let openL = keys[..<lo].allSatisfy { $0 == nil } && kLo > plan.start
                            let openR = keys[(hi + 1)...].allSatisfy { $0 == nil } && kHi < plan.end
                            let x0 = openL ? -gx - 40 : CGFloat(lo) * cw + 2
                            let x1 = openR ? Screen.width - gx + 40 : CGFloat(hi + 1) * cw - 2
                            return CGRect(x: x0, y: CGFloat(w) * 46, width: x1 - x0, height: 40)
                        }
                        DayGoo(rects: DayGoo.meet(rects, gap: 6), soft: 5, corner: 20, ink: Palette.ink)
                    }
                }
                // (the black shape moves with its numbers as one piece: while a month above opened, December's band
                // trailed its 10 by a row's height and caught up after, 11 Dec film)
                .geometryGroup()
                }
                .transition(.move(edge: .top))
            }
            }
            .mask { Rectangle().padding(.horizontal, -400) }
        }
    }

    /// one week: every day a tap (the plan's days are drawn under the month as one shape)
    private func week(_ days: [Int?], first: String) -> some View {
        HStack(spacing: 0) {
            ForEach(0 ..< 7, id: \.self) { j in
                if let i = days[j] { day(PlanDates.key(first, i), number: i + 1) }
                else { Color.clear.frame(maxWidth: .infinity).frame(height: 40) }
            }
        }
    }

    private func day(_ k: String, number: Int) -> some View {
        let inPlan = k >= plan.start && k <= plan.end
        let i = inPlan ? PlanDates.length(plan.start, k) - 1 : -1
        let planned = inPlan && plan.days.indices.contains(i) && !plan.days[i].items.isEmpty
        return Button {
            Feel.tap()
            if inPlan { open(i) } else { reach(k) }
        } label: {
            Text("\(number)").font(.body.monospacedDigit().weight(planned ? .semibold : .regular))
                .foregroundStyle(inPlan ? Palette.white : Palette.ink.opacity(0.5))
                // (white the frame the black lands under it: faded with the reach, the days stood ink on black, an
                // empty band, for four frames, 11 Dec film)
                .animation(nil, value: inPlan)
                .frame(maxWidth: .infinity).frame(height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(WhenWords.day(k))
        // (a day of the plan, drawn black, is said to be one: selected, as a calendar's chosen days are)
        .accessibilityAddTraits(inPlan ? .isSelected : [])
        .accessibilityHint(inPlan ? "Opens the day hour by hour" : "Makes the plan reach to this day")
    }
}
