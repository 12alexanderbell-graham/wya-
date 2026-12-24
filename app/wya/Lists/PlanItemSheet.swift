import SwiftUI

/// A THING IN A PLAN, ITS SHEET. Half the screen, up to full; no title. What it is, all day or from a time to a time,
/// where, a link, a note, and its colour. Every change is kept at once; dragging the sheet down is done.
struct PlanItemSheet: View {
    let planID: String
    let day: Int
    let itemID: String
    @State private var store = ListsStore.shared
    /// back to the plan (25 Nov: a page pushed in on the Lists screen, never Apple's pop-up sheet)
    var close: () -> Void = {}
    /// a new thing (no words yet) starts with the words being typed
    @FocusState private var naming: Bool

    /// the sheet's width, for the colour wheel
    @State private var rowW: CGFloat = 0
    /// the colour under the finger on the wheel (kept when it lifts)
    @State private var live: ColourPick?

    private var item: PlanItem? {
        guard let p = store.book.plans.first(where: { $0.id == planID }), p.days.indices.contains(day) else { return nil }
        return p.days[day].items.first { $0.id == itemID }
    }
    private func change(_ f: @escaping (inout PlanItem) -> Void) {
        ListsStore.shared.change { b in
            guard let pi = b.plans.firstIndex(where: { $0.id == planID }), b.plans[pi].days.indices.contains(day),
                  let ii = b.plans[pi].days[day].items.firstIndex(where: { $0.id == itemID }) else { return }
            f(&b.plans[pi].days[day].items[ii])
            b.plans[pi].sortDay(day)
        }
    }

    var body: some View {
        if let it = item {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LimitedField(text: it.what, max: 120, set: { v in change { $0.what = v } }) { words in
                    TextField("", text: words, prompt: Text("What").foregroundStyle(Palette.ink.opacity(0.5)), axis: .vertical)
                        .accessibilityLabel("What")
                        .font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
                        .focused($naming)
                        .onAppear { if it.what.isEmpty { naming = true } }
                        .roomToType(52)
                    }
                    // ALL DAY, OR FROM A TIME TO A TIME
                    // (two choices, one tap switches, its word at the right: as Settings' Sounds and Map settings'
                    // two-choice rows; iOS's own switch was the one left on any page, 9 Dec)
                    choice("All day", on: it.at == nil) { allDay in
                        change { $0.at = allDay ? nil : "09:00"; if allDay { $0.until = nil } }
                    }
                    if let at = it.at {
                        HStack(spacing: 12) {
                            // (as Calendar: the start moved takes the end with it, the same length; an end at or before
                            // the start is refused, never kept: "14:00 to 10:00" was shown and read as an hour, critic 17 Dec)
                            timeBox(at) { v in
                                Feel.tap()
                                change { p in
                                    let a0 = PlanItem.minutes(p.at) ?? 0, a1 = PlanItem.minutes(v) ?? a0
                                    if let b0 = PlanItem.minutes(p.until) {
                                        // (a thing past midnight keeps its length and stays past midnight)
                                        let len = b0 > a0 ? b0 - a0 : b0 + 24 * 60 - a0
                                        let e = b0 > a0 ? min(23 * 60 + 59, a1 + len) : (a1 + len) % (24 * 60)
                                        p.until = String(format: "%02d:%02d", e / 60, e % 60)
                                    }
                                    p.at = v
                                }
                            }
                            Text("to").font(.body).foregroundStyle(Palette.ink.opacity(0.5))
                            timeBox(it.until ?? Self.plusHour(at), after: PlanItem.minutes(at)) { v in
                                // (said: an end before its start snapped back with a buzz alone, 19 Dec)
                                guard let e = PlanItem.minutes(v), let s0 = PlanItem.minutes(at), e > s0 else { Water.refuse("Ends after it starts"); return }
                                Feel.tap()
                                change { $0.until = v }
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 52)
                    }
                    LimitedField(text: it.place, max: .max, set: { v in change { $0.place = v } }) { words in
                        field("Where", words)
                    }
                    LimitedField(text: it.link, max: .max, set: { v in change { $0.link = v } }) { words in
                        field("Link", words, keyboard: .URL)
                    }
                    LimitedField(text: it.note, max: 300, set: { v in change { $0.note = v } }) { words in
                        field("Note", words, lines: true)
                    }
                    // ITS COLOUR (23 Oct: no pre-made colours, the app's own colour wheel): on or off as All day is,
                    // and when on, any colour on the wheel, kept when the finger lifts
                    choice("Colour", on: !it.c.isEmpty) { on in
                        let first = ColourStore.shared.recent.first ?? ColourPick.from(srgb: Palette.named["lime"] ?? SIMD3(0.83, 0.89, 0.29))
                        withAnimation(Motion.quick) { change { $0.c = on ? ListColours.name(first) : "" } }
                    }
                    if !it.c.isEmpty {
                        ColourPicker(colour: Binding(get: { live ?? ListColours.start(it.c) }, set: { live = $0 }),
                                     suggested: nil, width: max(200, rowW)) { c in
                            live = nil
                            ColourStore.shared.add(c)
                            change { $0.c = ListColours.name(c) }
                        }
                        .padding(.vertical, 8)
                    }
                    // out of the plan (the hour view has no × of its own)
                    Button {
                        Feel.lift()
                        let before = ListsStore.shared.book
                        let name = before.plans.first { $0.id == planID }.flatMap { p in p.days.indices.contains(day) ? p.days[day].items.first { $0.id == itemID }?.named : nil } ?? ""
                        ListsStore.shared.change { b in
                            guard let pi = b.plans.firstIndex(where: { $0.id == planID }), b.plans[pi].days.indices.contains(day) else { return }
                            b.plans[pi].days[day].items.removeAll { $0.id == itemID }
                        }
                        close()
                        ListsStore.shared.offerUndo(ListsStore.removedWords(name), before: before)
                    } label: {
                        // (red, as Remove tier and every Remove in a hold menu: at 50% it read as switched off, critic 19 Dec)
                        Text("Remove").font(.body).foregroundStyle(Palette.red)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowW = $0 }
                .padding(.top, 8)
                .padding(.bottom, 140)
            }
            .keysClear(kept: 140)
            .scrollBlur()
            .scrollIndicators(.hidden)
        }
    }

    static func colour(_ name: String) -> Color { ListColours.shade(name) }

    static func plusHour(_ t: String) -> String {
        let m = min(23 * 60 + 59, (PlanItem.minutes(t) ?? 9 * 60) + 60)
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// a choice of two: its name, and On or Off at 50% at the row's end; a tap anywhere on the row switches it
    private func choice(_ name: String, on: Bool, set: @escaping (Bool) -> Void) -> some View {
        Button {
            Feel.notch()
            set(!on)
        } label: {
            HStack(spacing: 8) {
                Text(name).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 12)
                // (read once, as the row's value: in the label as well, VoiceOver read the value twice)
                Text(on ? "On" : "Off").foregroundStyle(Palette.ink.opacity(0.5)).lineLimit(1)
                    .accessibilityHidden(true)
            }
            .font(.body)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "On" : "Off")
    }

    private func field(_ label: String, _ words: Binding<String>, keyboard: UIKeyboardType = .default, lines: Bool = false) -> some View {
        TextField("", text: words, prompt: Text(label).foregroundStyle(Palette.ink.opacity(0.5)),
                  axis: lines ? .vertical : .horizontal)
            .accessibilityLabel(label)
            .font(.body).foregroundStyle(Palette.ink)
            .keyboardType(keyboard)
            .textInputAutocapitalization(keyboard == .URL ? .never : .sentences)
            // (a place's name and a link as typed, never the keyboard's word: Details' "Rila" came in as "Rola", 19 Dec)
            .autocorrectionDisabled(label == "Where" || keyboard == .URL)
            .roomToType(48)
    }

    /// a time on Apple's own wheel, its words the time; the picker drawn clear over the words (as the plan's dates)
    /// a time in a capsule, Apple's wheels over it; `after`: the end's, its wheels held past the start (they spring back
    /// from an earlier time as iOS's own; refused alone, the wheel stood at 08 under a capsule still saying 10:30)
    private func timeBox(_ t: String, after: Int? = nil, set: @escaping (String) -> Void) -> some View {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let m = PlanItem.minutes(t) ?? 9 * 60
        let day = { (m: Int) in cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date() }
        let d = day(m)
        let range = day(min(23 * 60 + 59, (after ?? -1) + 1)) ... day(23 * 60 + 59)
        return Text(TimeWords.words(t)).font(.body.monospacedDigit()).foregroundStyle(Palette.ink)
            .padding(.horizontal, 16).frame(height: 44)
            .glassEffect(PageGlass.control, in: .capsule)
            .overlay {
                DatePicker("", selection: Binding(get: { d }, set: { nd in
                    let c = cal.dateComponents([.hour, .minute], from: nd)
                    set(String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0))
                }), in: range, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .colorMultiply(.clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(Capsule())
            }
            .fixedSize()
    }
}
