import SwiftUI
import FaecherCore

/// How the dates are shown: one day or a week with its hours, or the list of what is due.
enum PlanMode: String, CaseIterable {
    case day, week, list

    var label: String {
        switch self {
        case .day: return "Tag"
        case .week: return "Woche"
        case .list: return "Liste"
        }
    }
}

/// What opens from the plan.
enum PlanSheet: Identifiable {
    case new(day: Date, minute: Int)
    /// With what is due in it.
    case lesson(Lesson, day: Date, due: [UUID])
    case calendarLesson(CalendarLesson, due: [UUID])
    case deadline(Deadline)

    var id: String {
        switch self {
        case .new: return "neu"
        case let .lesson(l, day, _): return "\(l.id)\(day.timeIntervalSince1970)"
        case let .calendarLesson(l, _): return l.id
        case let .deadline(d): return d.id.uuidString
        }
    }
}

/// The timetable: lessons and deadlines at their hour, a day or a week at a time.
struct PlanView: View {
    @Environment(Store.self) private var store
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.dynamicTypeSize) private var textSize
    let mode: PlanMode
    /// Any moment of the day or week on the screen.
    @Binding var date: Date
    let connect: () -> Void
    /// A day of the week on its own.
    let showDay: (Date) -> Void
    let showList: () -> Void
    @State private var sheet: PlanSheet?
    /// Which way the last step went, for the movement.
    @State private var goesForward = true
    @AppStorage("planHinweisZu") private var hintClosed = false
    private var showsHint: Bool { !store.hasTimetable && !hintClosed && !store.isReadOnly }
    @ScaledMetric(relativeTo: .caption) private var leastHour: CGFloat = 58
    /// Room for the hours: on a big screen they share all of it.
    @State private var room: CGFloat = 0

    private var cal: Calendar { store.schedule.calendar }
    private var days: [DayPlan] {
        mode == .day ? [Timetable.day(date, in: store.data, calendar: cal)] : Timetable.week(of: date, in: store.data, now: store.now, calendar: cal)
    }
    private var isCurrent: Bool { mode == .day ? cal.isDate(date, inSameDayAs: store.now) : cal.isDate(date, equalTo: store.now, toGranularity: .weekOfYear) }

    var body: some View {
        let days = self.days, hours = Timetable.hours(days), hour = max(leastHour, min((room - 34) / CGFloat(hours.count), leastHour * 1.6))
        VStack(spacing: 0) {
            if mode == .day, let d = days.first {
                dayPicker
                dayTitle(d)
            } else {
                navigation(days)
                dayNames(days)
            }
            if days.contains(where: { !$0.wholeDay.isEmpty }) { wholeDayRow(days) }
            Rectangle().fill(Palette.rule).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        hourNames(hours, hour)
                        ForEach(days) { d in
                            DayColumn(plan: d, hours: hours, hour: hour, isWide: mode == .day || width == .regular, isOnly: mode == .day, saysEmpty: !showsHint, now: store.now, calendar: cal, open: open, openDue: { sheet = .deadline($0) }) { minute in
                                guard !store.isReadOnly else { return }
                                sheet = .new(day: d.date, minute: Timetable.start(forTap: minute, in: d))
                            }
                            .overlay(alignment: .leading) { columnLine }
                        }
                    }
                    .id(days.first?.date)
                    .transition(calm ? .opacity : .push(from: goesForward ? .trailing : .leading))
                    .padding(.top, 10).padding(.bottom, 24)
                }
                .background { GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { _, h in room = h } } }
                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
                    guard abs(v.translation.width) > 70, abs(v.translation.width) > 2 * abs(v.translation.height) else { return }
                    step(v.translation.width < 0 ? 1 : -1)
                })
                .refreshable { await store.refreshCalendars() }
                .onAppear {
                    // A little below the edge, or the hour's own line is cut in half.
                    proxy.scrollTo(firstHour(days, hours), anchor: UnitPoint(x: 0, y: 0.03))
                    // The launch argument is only set for screenshots.
                    if UserDefaults.standard.string(forKey: "screenshotScene") == "stunde" { sheet = .new(day: date, minute: 14 * 60) }
                }
            }
            if showsHint { hint }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case let .new(day, minute): NewEntryView(day: day, minute: minute)
            case let .lesson(l, day, due): EditLessonView(lesson: l, day: day, due: due)
            case let .calendarLesson(l, due): CalendarLessonView(lesson: l, due: due)
            case let .deadline(d): EditDeadlineView(deadline: d)
            }
        }
    }

    /// Where the day begins; today where the lesson begins that is on or comes next, or the last one in the evening.
    private func firstHour(_ days: [DayPlan], _ hours: Range<Int>) -> Int {
        let blocks = days.flatMap(\.blocks), now = Timetable.minutes(store.now, cal)
        let today = mode == .day && isCurrent ? blocks.filter { $0.end > now }.map(\.start).min() ?? blocks.map(\.start).max() : nil
        return min(max((today ?? blocks.map(\.start).min() ?? 7 * 60) / 60, hours.lowerBound), hours.upperBound - 1)
    }

    private func open(_ b: PlanBlock, on day: Date) {
        switch b.kind {
        case .lesson(let id): sheet = store.data.lessons.first { $0.id == id }.map { .lesson($0, day: day, due: b.due.map(\.id)) }
        case .calendarLesson(let id): sheet = store.data.calendarLessons.first { $0.id == id }.map { .calendarLesson($0, due: b.due.map(\.id)) }
        case .deadline(let id): sheet = store.data.deadlines.first { $0.id == id }.map { .deadline($0) }
        }
    }

    // MARK: Going through the weeks

    private func step(_ n: Int) {
        go(to: cal.date(byAdding: .day, value: mode == .day ? n : 7 * n, to: date) ?? date)
    }

    private func go(to new: Date) {
        goesForward = new >= date
        withAnimation(.snappy) { date = new }
    }

    private func navigation(_ days: [DayPlan]) -> some View {
        HStack(spacing: 0) {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel("Vorige Woche").keyboardShortcut(.leftArrow, modifiers: .command)
            ViewThatFits(in: .horizontal) {
                Text(title(days))
                Text(title(days, short: true))
                Text(title(days, short: true)).minimumScaleFactor(0.6)
            }
            .font(.headline).foregroundStyle(Palette.ink).lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title(days)).accessibilityAddTraits(.isHeader)
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel("Nächste Woche").keyboardShortcut(.rightArrow, modifiers: .command)
            Spacer(minLength: 4)
            reminders
        }
        .padding(.leading, 4)
    }

    /// Right of the title: what is late, or the way back to today.
    @ViewBuilder
    private var reminders: some View {
        let late = store.data.deadlines.filter { store.schedule.isOverdue($0, now: store.now) }.count
        if late > 0, isCurrent {
            Button(action: showList) {
                ViewThatFits(in: .horizontal) {
                    Label("\(late) überfällig", systemImage: "exclamationmark.circle").fixedSize()
                    Label("\(late)", systemImage: "exclamationmark.circle").fixedSize()
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(Palette.alert).lineLimit(1).touchHeight()
            }
            .buttonStyle(.plain).padding(.trailing, 16).accessibilityLabel("\(late) überfällig")
        }
        if !isCurrent { Button("Heute") { go(to: store.now) }
            .font(.subheadline.weight(.semibold)).touchHeight()
            .padding(.trailing, 16)
        }
    }

    // MARK: One day

    /// The days of the week on a card of their own, to choose from. Without it they look like the columns of the week.
    private var dayPicker: some View {
        let arrows = !textSize.isAccessibilitySize
        return HStack(spacing: 0) {
            if arrows {
                Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 40, height: 44) }
                    .accessibilityLabel("Voriger Tag").keyboardShortcut(.leftArrow, modifiers: .command)
            }
            weekStrip
            if arrows {
                Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 40, height: 44) }
                    .accessibilityLabel("Nächster Tag").keyboardShortcut(.rightArrow, modifiers: .command)
            }
        }
        .padding(.vertical, 4)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.rule, lineWidth: 0.5))
        .frame(maxWidth: 560)
        .padding(.horizontal, 12).padding(.top, 8)
    }

    /// "Donnerstag, 10. Dezember", and what it holds.
    private func dayTitle(_ d: DayPlan) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    Text(title([d]))
                    Text(title([d], short: true))
                    Text(title([d], short: true)).minimumScaleFactor(0.6)
                }
                .font(.system(.title2, design: .serif).weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title([d]) + ", " + summary(d)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                reminders
            }
            Text(summary(d)).font(.subheadline).foregroundStyle(Palette.muted)
                .lineLimit(textSize.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.8)
                .padding(.trailing, 16)
                .accessibilityHidden(true)
        }
        .padding(.leading, 16).padding(.top, 8).padding(.bottom, 8)
    }

    /// "Heute · 4 Stunden, 7:45–15:30 · 1 fällig"
    private func summary(_ d: DayPlan) -> String {
        let when = store.schedule.relativeLabel(for: d.date, now: store.now).replacingOccurrences(of: "seit", with: "vor")
        let lessons = d.blocks.filter { $0.isLesson && !$0.isCancelled }
        let due = d.wholeDay.filter { !$0.done }.count + d.blocks.reduce(0) { $0 + $1.due.filter { !$0.done }.count }
        var parts = [when.prefix(1).uppercased() + when.dropFirst()]
        if let first = lessons.map(\.start).min(), let last = lessons.map(\.end).max() {
            parts.append((lessons.count == 1 ? "1 Stunde" : "\(lessons.count) Stunden") + ", \(Timetable.clock(first))–\(Timetable.clock(last))")
        }
        if due > 0 { parts.append(due == 1 ? "1 Termin" : "\(due) Termine") }
        if parts.count == 1 { parts.append("nichts eingetragen") }
        return parts.joined(separator: " · ")
    }

    // MARK: Titles

    private func title(_ days: [DayPlan], short: Bool = false) -> String {
        let de = Locale(identifier: "de_DE")
        guard let first = days.first?.date, let last = days.last?.date else { return "" }
        if mode == .day { return first.formatted((short ? Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated) : .dateTime.weekday(.wide).day().month(.wide)).locale(de)) }
        let sameMonth = cal.component(.month, from: first) == cal.component(.month, from: last)
        let from = sameMonth ? "\(cal.component(.day, from: first))." : first.formatted(.dateTime.day().month(.abbreviated).locale(de))
        if short { return "KW \(Timetable.week(first, cal)) · \(cal.component(.day, from: first)).\(cal.component(.month, from: first))." }
        return from + "–" + last.formatted((sameMonth ? Date.FormatStyle.dateTime.day().month(.wide) : .dateTime.day().month(.abbreviated)).locale(de)) + " · KW \(Timetable.week(first, cal))"
    }

    // MARK: Above the hours

    private static let gutter: CGFloat = 42
    private static func shortDay(_ d: Date, _ cal: Calendar) -> String { ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"][Timetable.weekday(d, cal) - 1] }

    /// The names of the days stand over their columns.
    private func dayNames(_ days: [DayPlan]) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.gutter, height: 1)
            ForEach(days) { d in
                Menu {
                    Button { showDay(d.date) } label: { Label("Tag ansehen", systemImage: "calendar.day.timeline.left") }
                    if days.contains(where: { $0.blocks.contains { $0.isOwnLesson } }), !store.isReadOnly { freeItems(d, days) }
                } label: {
                    DayName(date: d.date, isToday: cal.isDate(d.date, inSameDayAs: store.now), isPicked: false, hasSomething: false, name: Self.shortDay(d.date, cal), day: cal.component(.day, from: d.date))
                        .padding(.top, 4).padding(.bottom, 4)
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .overlay(alignment: .leading) { columnLine }
            }
        }
    }

    /// Between the days of a week, from their names down to the last hour: the columns can be seen when nothing is in them.
    private var columnLine: some View {
        Rectangle().fill(mode == .week ? Palette.muted.opacity(0.35) : Palette.rule).frame(width: mode == .week ? 1 : 0.5)
    }

    /// Holidays and school trips: no lessons on one day or in the whole week. What comes from a calendar says so itself.
    @ViewBuilder
    private func freeItems(_ d: DayPlan, _ days: [DayPlan]) -> some View {
        let today = d.blocks.filter(\.isOwnLesson), week = days.flatMap(\.blocks).filter(\.isOwnLesson)
        Section {
            if !today.isEmpty {
                let isFree = today.allSatisfy(\.isCancelled)
                Button { store.setFree([d.date], !isFree) } label: { Label(isFree ? "Freien Tag aufheben" : "An diesem Tag frei", systemImage: isFree ? "arrow.uturn.backward" : "sun.max") }
            }
            let isFree = week.allSatisfy(\.isCancelled)
            Button { store.setFree(Timetable.days(of: d.date, cal), !isFree) } label: { Label(isFree ? "Freie Woche aufheben" : "Ganze Woche frei", systemImage: isFree ? "arrow.uturn.backward" : "beach.umbrella") }
        }
    }

    private var weekStrip: some View {
        HStack(spacing: 0) {
            ForEach(Timetable.days(of: date, cal), id: \.self) { d in
                Button { go(to: d) } label: {
                    DayName(date: d, isToday: cal.isDate(d, inSameDayAs: store.now), isPicked: cal.isDate(d, inSameDayAs: date),
                            hasSomething: store.data.deadlines.contains { !$0.done && cal.isDate($0.due, inSameDayAs: d) }, name: Self.shortDay(d, cal), day: cal.component(.day, from: d))
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// For the whole day, or due too late for an hour: "bis 23:59".
    private func wholeDayRow(_ days: [DayPlan]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: Self.gutter, height: 1)
            ForEach(days) { d in
                VStack(spacing: 3) {
                    ForEach(d.wholeDay.prefix(mode == .day ? 6 : 3)) { x in
                        Button { sheet = .deadline(x) } label: { DueChip(deadline: x, isWide: mode == .day || width == .regular) }.buttonStyle(.plain)
                    }
                    let rest = d.wholeDay.count - (mode == .day ? 6 : 3)
                    if rest > 0 {
                        Button { if mode == .day { showList() } else { showDay(d.date) } } label: { Text("+ \(rest)").font(.caption2.weight(.semibold)).foregroundStyle(Palette.accent).frame(maxWidth: .infinity, minHeight: 24).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Noch \(rest) Termine")
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 2).padding(.bottom, 6)
                .frame(maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .leading) { if mode == .week { columnLine } }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func hourNames(_ hours: Range<Int>, _ hour: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(hours), id: \.self) { h in
                Text("\(h):00").font(.caption2).monospacedDigit().foregroundStyle(Palette.muted).lineLimit(1).minimumScaleFactor(0.7)
                    .offset(y: -7)
                    .frame(width: Self.gutter - 4, height: hour, alignment: .topTrailing)
                    .id(h)
            }
        }
        .frame(width: Self.gutter, alignment: .leading)
        // The column is as narrow as it is so that the days get the room.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityHidden(true)
    }

    private var hint: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Noch kein Stundenplan").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Text("Tipp auf eine Uhrzeit, um eine Stunde einzutragen. Oder hol ihn dir aus WebUntis oder dem Kalender deiner Uni.")
                    .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Button("Kalender verbinden", action: connect).font(.footnote.weight(.semibold)).touchHeight(32)
            }
            Spacer(minLength: 0)
            Button { withAnimation { hintClosed = true } } label: { Image(systemName: "xmark").font(.footnote).frame(width: 44, height: 44) }
                .foregroundStyle(Palette.muted).accessibilityLabel("Hinweis schließen")
        }
        .padding(.leading, 16).padding(.top, 12).padding(.bottom, 6)
        .background(Palette.card)
        .overlay(alignment: .top) { Rectangle().fill(Palette.rule).frame(height: 0.5) }
    }
}

private extension PlanBlock {
    /// Entered by hand.
    var isOwnLesson: Bool { if case .lesson = kind { return true } else { return false } }
}

/// "Do 10", today in a filled circle.
private struct DayName: View {
    let date: Date
    let isToday: Bool
    let isPicked: Bool
    let hasSomething: Bool
    let name: String
    let day: Int
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 32

    var body: some View {
        VStack(spacing: 2) {
            Text(name).font(.caption.weight(.medium)).foregroundStyle(isToday ? Palette.accent : Palette.muted)
            Text("\(day)").font(.body.weight(isToday || isPicked ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(isPicked || isToday && !isPicked ? (isPicked ? Palette.paper : Palette.accent) : Palette.ink)
                .lineLimit(1).fixedSize()
                .frame(width: min(circle, 46), height: min(circle, 46))
                .background { if isPicked { Circle().fill(isToday ? Palette.accent : Palette.ink) } else if isToday { Circle().stroke(Palette.accent, lineWidth: 1.5) } }
            Circle().fill(hasSomething ? Palette.muted : .clear).frame(width: 4, height: 4)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))) + (isToday ? ", heute" : "") + (hasSomething ? ", etwas fällig" : ""))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// One day: its hours as lines, and what happens in them.
private struct DayColumn: View {
    @Environment(Store.self) private var store
    let plan: DayPlan
    let hours: Range<Int>
    let hour: CGFloat
    let isWide: Bool
    let isOnly: Bool
    /// Not when the hint about a missing timetable says the same below.
    let saysEmpty: Bool
    let now: Date
    let calendar: Calendar
    let open: (PlanBlock, Date) -> Void
    let openDue: (Deadline) -> Void
    let add: (Int) -> Void

    private func y(_ minute: Int) -> CGFloat { CGFloat(minute - hours.lowerBound * 60) / 60 * hour }

    var body: some View {
        let height = CGFloat(hours.count) * hour
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Canvas { c, size in
                    for h in 0...hours.count {
                        let y = CGFloat(h) * hour
                        c.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.7)), with: .color(Palette.rule))
                        if h < hours.count { c.fill(Path(CGRect(x: 0, y: y + hour / 2, width: size.width, height: 0.5)), with: .color(Palette.rule.opacity(0.45))) }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { at in add(hours.lowerBound * 60 + Int(at.y / hour * 60)) }
                .accessibilityElement()
                .accessibilityLabel(plan.blocks.isEmpty ? "Nichts eingetragen" : "Freie Zeit")
                .accessibilityHint("Trägt etwas Neues ein")
                .accessibilityAddTraits(.isButton)
                ForEach(plan.blocks) { b in
                    let one = (g.size.width - 3) / CGFloat(b.columns), top = y(b.start)
                    let tall = max(y(b.end) - top - 2, 18), wide = isWide && one > 120
                    Button { open(b, plan.date) } label: {
                        BlockView(block: b, subject: store.data.subject(b.subjectID), isWide: wide, isBig: isOnly, height: tall)
                    }
                    .buttonStyle(.plain)
                    // What is due in the lesson opens by itself.
                    .overlay(alignment: .bottom) {
                        if b.isLesson, !b.due.isEmpty, tall > 38 {
                            VStack(spacing: 2) {
                                ForEach(b.due.prefix(tall > 84 ? 2 : 1)) { d in
                                    Button { openDue(d) } label: { DueChip(deadline: d, isWide: wide, showsTime: false) }.buttonStyle(.plain)
                                }
                            }
                            .padding(.leading, 7).padding(.trailing, 4).padding(.bottom, 4)
                        }
                    }
                    .frame(width: max(one - 2, 10), height: tall)
                    .offset(x: 2 + CGFloat(b.column) * one, y: top + 1)
                }
                if calendar.isDate(plan.date, inSameDayAs: now) { nowLine }
                if isOnly, saysEmpty, plan.blocks.isEmpty {
                    VStack(spacing: 4) {
                        Text("Hier steht noch nichts").font(.headline).foregroundStyle(Palette.ink)
                        Text("Tipp auf eine Uhrzeit, um eine Stunde oder einen Termin einzutragen.").font(.subheadline).foregroundStyle(Palette.muted)
                    }
                    .multilineTextAlignment(.center)
                    .padding(18)
                    .background(Palette.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .frame(width: g.size.width)
                    .offset(y: hour * 2.2)
                    // A tap goes to the hour behind it.
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(tint)
    }

    /// Today's column, when there are others beside it.
    private var tint: Color { isOnly || !calendar.isDate(plan.date, inSameDayAs: now) ? .clear : Palette.accent.opacity(0.045) }

    private var nowLine: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            let m = Timetable.minutes(store.now, calendar)
            if m >= hours.lowerBound * 60, m < hours.upperBound * 60 {
                HStack(spacing: 0) {
                    Circle().fill(Palette.alert).frame(width: 7, height: 7)
                    Rectangle().fill(Palette.alert).frame(height: 1.5)
                }
                .offset(x: -3.5, y: y(m) - 3.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A lesson in the colour of its subject, or a deadline, which is filled so that it stands out.
private struct BlockView: View {
    let block: PlanBlock
    let subject: Subject?
    /// Room for the whole name.
    let isWide: Bool
    /// One day on its own: everything is said, in larger letters.
    let isBig: Bool
    let height: CGFloat

    private var color: Color { subject == nil ? Palette.muted : Palette.color(subject) }
    private var isOver: Bool { !block.isLesson && block.due.first?.done == true }
    /// "PH UE" where there is no room for "Physik · Übung".
    private var name: String { !isWide && block.isLesson ? subject.map { [$0.short, block.form].filter { !$0.isEmpty }.joined(separator: " ") } ?? block.title : block.title }
    /// Free above the chips of what is due.
    private var room: CGFloat { height - (block.isLesson && !block.due.isEmpty ? height > 84 && block.due.count > 1 ? 46 : 24 : 0) }

    var body: some View {
        HStack(spacing: 0) {
            if block.isLesson { Rectangle().fill(color).frame(width: 3.5) }
            VStack(alignment: .leading, spacing: isBig ? 2 : 1) {
                HStack(spacing: 4) {
                    if !block.isLesson, let d = block.due.first, isWide { Image(systemName: d.done ? "checkmark" : d.kind.symbol).imageScale(.small) }
                    Text(name).font((isBig ? Font.subheadline : .caption).weight(.semibold)).strikethrough(block.isCancelled || isOver)
                }
                .lineLimit(room > 52 ? 2 : 1)
                if room > (isBig ? 38 : 32) {
                    Text(details).font(isBig ? .footnote : .caption2).monospacedDigit().opacity(0.8).lineLimit(1).minimumScaleFactor(0.8)
                }
                if !block.detail.isEmpty, isWide, room > 60 { Text(block.detail).font(isBig ? .footnote : .caption2).opacity(0.8).lineLimit(room > 90 ? 2 : 1) }
            }
            .padding(.horizontal, isWide ? 7 : 4).padding(.vertical, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(block.isLesson ? Palette.ink : Palette.paper)
        .background(block.isLesson ? color.opacity(block.isCancelled ? 0.07 : 0.17) : color.opacity(isOver ? 0.45 : 1))
        .background(Palette.paper)
        .opacity(block.isCancelled ? 0.65 : 1)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
    }

    private var details: String {
        if block.isCancelled { return "entfällt" }
        guard block.isLesson else { return isWide ? block.time : Timetable.clock(block.start) }
        guard isWide else { return block.room.isEmpty ? Timetable.clock(block.start) : block.room }
        return block.time + (block.room.isEmpty ? "" : " · \(block.room)")
    }

    private var spoken: String {
        ([block.title, block.detail.isEmpty ? nil : block.detail, block.time, block.room.isEmpty ? nil : "Raum \(block.room)", block.isCancelled ? "entfällt" : nil].compactMap { $0 }
            + (block.isLesson ? block.due.map(\.spoken) : [block.due.first?.kind.label ?? ""])).joined(separator: ", ")
    }
}

private extension Deadline {
    var spoken: String { title.lowercased().contains(kind.label.lowercased()) ? title : "\(kind.label) \(title)" }
}

/// "Klausur Analysis" in the colour of its subject.
private struct DueChip: View {
    @Environment(Store.self) private var store
    let deadline: Deadline
    let isWide: Bool
    var showsTime = true

    var body: some View {
        let late = showsTime && !deadline.allDay && Timetable.minutes(deadline.due, store.schedule.calendar) > 0
        let overdue = store.schedule.isOverdue(deadline, now: store.now)
        HStack(spacing: 3) {
            Image(systemName: deadline.done ? "checkmark" : overdue ? "exclamationmark.circle.fill" : deadline.kind.symbol).imageScale(.small)
            Text(deadline.title).strikethrough(deadline.done).lineLimit(1)
            if late, isWide {
                Spacer(minLength: 2)
                Text("bis \(Timetable.clock(Timetable.minutes(deadline.due, store.schedule.calendar)))").monospacedDigit().opacity(0.85).fixedSize()
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Palette.paper)
        .padding(.horizontal, 5).padding(.vertical, 2.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(overdue ? Palette.alert : Palette.color(store.data.subject(deadline.subjectID)).opacity(deadline.done ? 0.45 : 1), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .contentShape(Rectangle())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(deadline.spoken + (deadline.done ? ", erledigt" : overdue ? ", überfällig" : ""))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: Entering something

/// A tap on a free hour or on the plus: a lesson that comes back, or something that happens once.
struct NewEntryView: View {
    enum Kind: String { case lesson, deadline }

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let day: Date
    @State private var kind: Kind
    @State private var lesson: Lesson
    @State private var deadline: Deadline
    /// The next one is probably of the same kind, and a lesson as long as the last one.
    @AppStorage("planArt") private var lastKind = Kind.lesson
    @AppStorage("planDauer") private var length = 90

    /// `only`: from the list, where lessons don't show.
    init(day: Date, minute: Int, only: Kind? = nil) {
        self.day = day
        let cal = Schedule.germanCalendar(), length = UserDefaults.standard.object(forKey: "planDauer") as? Int ?? 90
        _kind = State(initialValue: only ?? UserDefaults.standard.string(forKey: "planArt").flatMap(Kind.init) ?? .lesson)
        _lesson = State(initialValue: Lesson(subjectID: nil, weekday: Timetable.weekday(day, cal), start: minute, end: min(minute + length, 24 * 60 - 1)))
        let at = cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
        _deadline = State(initialValue: Deadline(subjectID: nil, title: "", kind: only == nil ? .sonstiges : .abgabe, due: at, end: only == nil ? at.addingTimeInterval(3600) : nil))
    }

    private var canSave: Bool { kind == .lesson ? EditLessonView.isFine(lesson) : !deadline.title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Was", selection: $kind.animation()) {
                        Text("Stunde").tag(Kind.lesson)
                        Text("Termin").tag(Kind.deadline)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                } footer: {
                    Text(kind == .lesson ? "Steht im Stundenplan und kommt wieder." : "Klausur, Abgabe, Zahnarzt: einmal an einem Tag.")
                }
                if kind == .lesson { LessonFields(lesson: $lesson) } else { DeadlineFields(deadline: $deadline) }
            }
            .paperForm()
            .navigationTitle(kind == .lesson ? "Neue Stunde" : "Neuer Termin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Sichern") { save() }.disabled(!canSave) }
            }
        }
        .bigOnPad()
    }

    private func save() {
        lastKind = kind
        if kind == .lesson {
            length = min(max(lesson.end - lesson.start, 15), 300)
            store.upsert(EditLessonView.tidy(lesson))
        } else {
            store.upsert(deadline.tidied)
        }
        dismiss()
    }
}

extension View {
    /// Forms on the same warm paper as everything else.
    func paperForm() -> some View { scrollContentBackground(.hidden).background(Palette.paper) }
}

private func longDay(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))) }

struct EditLessonView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var lesson: Lesson
    let day: Date
    let due: [UUID]
    @State private var isCopy = false
    @State private var isDeleting = false

    static func isFine(_ l: Lesson) -> Bool { l.end > l.start && (l.subjectID != nil || !l.title.trimmingCharacters(in: .whitespaces).isEmpty) && l.from ?? 0 <= l.until ?? Int.max }
    static func tidy(_ l: Lesson) -> Lesson {
        var l = l
        l.title = l.title.trimmingCharacters(in: .whitespacesAndNewlines)
        l.room = l.room.trimmingCharacters(in: .whitespacesAndNewlines)
        return l
    }

    private var number: Int { Timetable.dayNumber(day, store.schedule.calendar) }

    var body: some View {
        NavigationStack {
            Form {
                if !isCopy { DueInLesson(due: due) }
                LessonFields(lesson: $lesson)
                if !isCopy {
                    Section {
                        Toggle("Fällt am \(longDay(day)) aus", isOn: Binding(
                            get: { lesson.skipped.contains(number) },
                            set: { off in
                                lesson.skipped.removeAll { $0 == number }
                                if off { lesson.skipped.append(number) }
                            }))
                    }
                    Section {
                        Button("Auf einen anderen Tag kopieren") {
                            (lesson.id, lesson.skipped, lesson.weekday) = (UUID(), [], lesson.weekday % 5 + 1)
                            withAnimation { isCopy = true }
                        }
                        Button("Stunde löschen", role: .destructive) { isDeleting = true }
                            .confirmationDialog("Stunde löschen?", isPresented: $isDeleting, titleVisibility: .visible) {
                                Button("Nur am \(longDay(day))") {
                                    if var l = store.data.lessons.first(where: { $0.id == lesson.id }) {
                                        l.skipped = l.skipped.filter { $0 != number } + [number]
                                        store.upsert(l)
                                    }
                                    dismiss()
                                }
                                Button("In allen Wochen", role: .destructive) { store.deleteLesson(lesson.id); dismiss() }
                                Button("Abbrechen", role: .cancel) {}
                            }
                    }
                }
            }
            .paperForm()
            .disabled(store.isReadOnly)
            .navigationTitle(isCopy ? "Kopie" : "Stunde")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Sichern") { store.upsert(Self.tidy(lesson)); dismiss() }.disabled(!Self.isFine(lesson) || store.isReadOnly) }
            }
        }
        .bigOnPad()
    }
}

/// The exam or homework that falls into a lesson.
private struct DueInLesson: View {
    @Environment(Store.self) private var store
    let due: [UUID]
    @State private var editing: Deadline?

    var body: some View {
        let items = due.compactMap { id in store.data.deadlines.first { $0.id == id } }
        if !items.isEmpty {
            Section("In dieser Stunde") {
                ForEach(items) { d in DeadlineRow(deadline: d, showSubject: false).contentShape(Rectangle()).onTapGesture { editing = d }.accessibilityAddTraits(.isButton) }
            }
            .sheet(item: $editing) { EditDeadlineView(deadline: $0) }
        }
    }
}

private struct LessonFields: View {
    @Environment(Store.self) private var store
    @Binding var lesson: Lesson

    private var cal: Calendar { store.schedule.calendar }

    var body: some View {
        Section {
            SubjectChips(picked: $lesson.subjectID)
        } header: { Text("Fach") }
        Section {
            TextField(lesson.subjectID == nil ? "Name, z. B. Chor" : "Zusatz, z. B. Übung", text: $lesson.title)
            TextField("Raum", text: $lesson.room).autocorrectionDisabled()
        }
        Section {
            Picker("Tag", selection: $lesson.weekday) {
                ForEach(1...7, id: \.self) { Text(["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"][$0 - 1]).tag($0) }
            }
            // The end moves along, so the length stays.
            DatePicker("Von", selection: time(\.start) { old, new in lesson.end = min(lesson.end + new - old, 24 * 60 - 1) }, displayedComponents: .hourAndMinute)
            DatePicker("Bis", selection: time(\.end) { _, _ in }, displayedComponents: .hourAndMinute)
            Picker("Wie oft", selection: $lesson.weeks) {
                let this = Timetable.rhythm(store.now, cal)
                Text("Jede Woche").tag(Lesson.Weeks.every)
                Text("Alle zwei, ab dieser Woche").tag(this)
                Text("Alle zwei, ab nächster Woche").tag(this == .odd ? Lesson.Weeks.even : .odd)
            }
        } footer: {
            if lesson.end <= lesson.start { Text("Das Ende liegt vor dem Anfang.").foregroundStyle(Palette.alert) }
            else if lesson.weeks != .every { Text("Nächste Male: " + Timetable.next(lesson, from: store.now, calendar: cal).map(longDay).joined(separator: ", dann ") + ".") }
        }
        Section {
            limit("Beginnt erst später", "Ab", \.from, 0)
            limit("Endet irgendwann", "Letzter Tag", \.until, 120)
        } footer: {
            if lesson.from ?? 0 > lesson.until ?? Int.max { Text("Der letzte Tag liegt vor dem ersten.").foregroundStyle(Palette.alert) }
            else { Text("Neuer Plan im Halbjahr oder Semester: Beende die alte Stunde, dann bleibt das Vergangene richtig.") }
        }
        .environment(\.locale, Locale(identifier: "de_DE"))
    }

    /// The first or last day, as 20270212.
    @ViewBuilder
    private func limit(_ title: String, _ label: String, _ path: WritableKeyPath<Lesson, Int?>, _ days: Int) -> some View {
        Toggle(title, isOn: Binding(get: { lesson[keyPath: path] != nil }, set: { on in
            lesson[keyPath: path] = on ? Timetable.dayNumber(cal.date(byAdding: .day, value: days, to: store.now) ?? store.now, cal) : nil
        }))
        if let n = lesson[keyPath: path] {
            DatePicker(label, selection: Binding(get: { cal.date(from: DateComponents(year: n / 10_000, month: n / 100 % 100, day: n % 100)) ?? store.now },
                                                 set: { lesson[keyPath: path] = Timetable.dayNumber($0, cal) }), displayedComponents: .date)
        }
    }

    private func time(_ path: WritableKeyPath<Lesson, Int>, changed: @escaping (Int, Int) -> Void) -> Binding<Date> {
        let day = cal.startOfDay(for: store.now)
        return Binding(get: { cal.date(bySettingHour: lesson[keyPath: path] / 60, minute: lesson[keyPath: path] % 60, second: 0, of: day) ?? day },
                       set: { d in
                           let old = lesson[keyPath: path], new = Timetable.minutes(d, cal)
                           lesson[keyPath: path] = new
                           changed(old, new)
                       })
    }
}

/// All subjects at once: one tap instead of a menu.
private struct SubjectChips: View {
    @Environment(Store.self) private var store
    @Binding var picked: UUID?
    @ScaledMetric(relativeTo: .subheadline) private var least: CGFloat = 118

    var body: some View {
        if store.data.subjects.isEmpty {
            Text("Noch keine Fächer. Gib unten einen Namen ein.").font(.footnote).foregroundStyle(Palette.muted)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(least, 260)), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(store.data.subjects) { s in
                    let isPicked = picked == s.id
                    Button { picked = isPicked ? nil : s.id } label: {
                        Text(s.name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(isPicked ? Palette.paper : Palette.ink)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(isPicked ? Palette.color(s) : Palette.color(s).opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// A lesson from WebUntis or the university: only its subject can be said here.
private struct CalendarLessonView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let lesson: CalendarLesson
    let due: [UUID]

    var body: some View {
        let cal = store.schedule.calendar, subject = store.data.calendarLessons.first { $0.title == lesson.title }?.subjectID
        NavigationStack {
            Form {
                DueInLesson(due: due)
                Section {
                    LabeledContent("Im Kalender", value: lesson.title)
                    LabeledContent("Wann", value: longDay(lesson.start) + ", \(Timetable.clock(Timetable.minutes(lesson.start, cal)))–\(Timetable.clock(Timetable.minutes(lesson.end, cal)))")
                    if !lesson.room.isEmpty { LabeledContent("Raum", value: lesson.room) }
                    if lesson.isCancelled { Text(lesson.isMissing == true ? "Entfällt wohl: Die Stunde steht nicht mehr im Kalender." : "Entfällt").foregroundStyle(Palette.alert) }
                }
                Section {
                    Picker("Fach", selection: Binding(get: { subject }, set: { store.assignLessons(named: lesson.title, to: $0) })) {
                        Text("Ohne Fach").tag(UUID?.none)
                        ForEach(store.data.subjects) { s in Text(s.name).tag(UUID?.some(s.id)) }
                    }
                    .disabled(store.isReadOnly)
                } footer: {
                    Text("Gilt für alle Stunden mit dem Namen „\(lesson.title)“, auch nach dem nächsten Laden. Zeiten und Räume kommen aus dem Kalender und ändern sich dort.")
                }
            }
            .paperForm()
            .navigationTitle(store.data.subject(subject)?.name ?? "Stunde")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Holidays, internship, school trip: no lessons from one day to another.
struct FreeDaysView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var from = Date()
    @State private var to = Date()

    private var days: [Date] {
        let cal = store.schedule.calendar, n = max(cal.dateComponents([.day], from: cal.startOfDay(for: from), to: cal.startOfDay(for: to)).day ?? 0, 0)
        return (0...min(n, 200)).compactMap { cal.date(byAdding: .day, value: $0, to: from) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Erster freier Tag", selection: $from, displayedComponents: .date)
                    DatePicker("Letzter freier Tag", selection: $to, in: from..., displayedComponents: .date)
                } footer: {
                    Text("An diesen Tagen steht bei deinen eingetragenen Stunden „entfällt“. Was aus einem Kalender-Link kommt, sagt selbst, wann frei ist.")
                }
                Section {
                    Button("Unterricht wieder eintragen") { store.setFree(days, false); dismiss() }
                }
            }
            .paperForm()
            .environment(\.locale, Locale(identifier: "de_DE"))
            .navigationTitle("Freie Tage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Frei") { store.setFree(days, true); dismiss() } }
            }
            .onAppear { (from, to) = (store.now, store.now) }
            .onChange(of: from) { _, f in if to < f { to = f } }
        }
        .presentationDetents([.medium, .large])
    }
}
