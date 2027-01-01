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
    case lesson(Lesson, day: Date)
    case calendarLesson(CalendarLesson)
    case deadline(Deadline)

    var id: String {
        switch self {
        case .new: return "neu"
        case let .lesson(l, day): return "\(l.id)\(day.timeIntervalSince1970)"
        case let .calendarLesson(l): return l.id
        case let .deadline(d): return d.id.uuidString
        }
    }
}

/// The timetable: lessons and deadlines at their hour, a day or a week at a time.
struct PlanView: View {
    @Environment(Store.self) private var store
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var calm
    let mode: PlanMode
    /// Any moment of the day or week on the screen.
    @Binding var date: Date
    let connect: () -> Void
    /// A day of the week on its own.
    let showDay: (Date) -> Void
    @State private var sheet: PlanSheet?
    /// Which way the last step went, for the movement.
    @State private var goesForward = true
    @AppStorage("plan.hinweis.zu") private var hintClosed = false
    @ScaledMetric(relativeTo: .caption) private var leastHour: CGFloat = 58
    /// Room for the hours: on a big screen they share all of it.
    @State private var room: CGFloat = 0

    private var cal: Calendar { store.schedule.calendar }
    private var days: [DayPlan] {
        mode == .day ? [Timetable.day(date, in: store.data, calendar: cal)] : Timetable.week(of: date, in: store.data, now: store.now, calendar: cal)
    }
    private var isCurrent: Bool { mode == .day ? cal.isDate(date, inSameDayAs: store.now) : cal.isDate(date, equalTo: store.now, toGranularity: .weekOfYear) }
    private var hasLessons: Bool { !store.data.lessons.isEmpty || !store.data.calendarLessons.isEmpty }

    var body: some View {
        let days = self.days, hours = Timetable.hours(days), hour = max(leastHour, min((room - 34) / CGFloat(hours.count), leastHour * 1.6))
        VStack(spacing: 0) {
            navigation(days)
            if mode == .day { weekStrip } else { dayNames(days) }
            if days.contains(where: { !$0.wholeDay.isEmpty }) { wholeDayRow(days) }
            Rectangle().fill(Palette.rule).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        hourNames(hours, hour)
                        ForEach(days) { d in
                            DayColumn(plan: d, hours: hours, hour: hour, isWide: mode == .day || width == .regular, isOnly: mode == .day, now: store.now, calendar: cal, open: open) { minute in
                                guard !store.isReadOnly else { return }
                                sheet = .new(day: d.date, minute: Timetable.start(forTap: minute, in: d))
                            }
                            .overlay(alignment: .leading) { Rectangle().fill(Palette.rule).frame(width: 0.5) }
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
                .onAppear {
                    proxy.scrollTo(firstHour(days, hours), anchor: .top)
                    // The launch argument is only set for screenshots.
                    if UserDefaults.standard.string(forKey: "screenshotScene") == "stunde" { sheet = .new(day: date, minute: 14 * 60) }
                }
            }
            if !hasLessons, !hintClosed, !store.isReadOnly { hint }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case let .new(day, minute): NewEntryView(day: day, minute: minute)
            case let .lesson(l, day): EditLessonView(lesson: l, day: day)
            case let .calendarLesson(l): CalendarLessonView(lesson: l)
            case let .deadline(d): EditDeadlineView(deadline: d)
            }
        }
    }

    /// Where the day begins, or the hour that is now when that is further down.
    private func firstHour(_ days: [DayPlan], _ hours: Range<Int>) -> Int {
        let first = days.flatMap(\.blocks).map { $0.start / 60 }.min() ?? 7
        return min(max(isCurrent && mode == .day ? max(first, cal.component(.hour, from: store.now) - 3) : first, hours.lowerBound), hours.upperBound - 1)
    }

    private func open(_ b: PlanBlock, on day: Date) {
        switch b.kind {
        case .lesson(let id): sheet = store.data.lessons.first { $0.id == id }.map { .lesson($0, day: day) }
        case .calendarLesson(let id): sheet = store.data.calendarLessons.first { $0.id == id }.map { .calendarLesson($0) }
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
                .accessibilityLabel(mode == .day ? "Voriger Tag" : "Vorige Woche").keyboardShortcut(.leftArrow, modifiers: .command)
            Text(title(days)).font(.headline).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.75)
                .frame(minWidth: 150)
                .accessibilityAddTraits(.isHeader)
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel(mode == .day ? "Nächster Tag" : "Nächste Woche").keyboardShortcut(.rightArrow, modifiers: .command)
            Spacer(minLength: 4)
            Button("Heute") { go(to: store.now) }
                .font(.subheadline.weight(.semibold)).touchHeight()
                .opacity(isCurrent ? 0 : 1).disabled(isCurrent).accessibilityHidden(isCurrent)
                .padding(.trailing, 16)
        }
        .padding(.leading, 4)
    }

    private func title(_ days: [DayPlan]) -> String {
        let de = Locale(identifier: "de_DE")
        guard let first = days.first?.date, let last = days.last?.date else { return "" }
        if mode == .day { return first.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(de)) }
        let sameMonth = cal.component(.month, from: first) == cal.component(.month, from: last)
        let from = sameMonth ? "\(cal.component(.day, from: first))." : first.formatted(.dateTime.day().month(.abbreviated).locale(de))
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
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
            }
        }
        .padding(.bottom, 4)
    }

    /// Holidays and school trips: no lessons on one day or in the whole week. What comes from a calendar says so itself.
    @ViewBuilder
    private func freeItems(_ d: DayPlan, _ days: [DayPlan]) -> some View {
        let today = d.blocks.filter(\.isOwnLesson), week = days.flatMap(\.blocks).filter(\.isOwnLesson)
        Section {
            if !today.isEmpty {
                let isFree = today.allSatisfy(\.isCancelled)
                Button { store.setFree([d.date], !isFree) } label: { Label(isFree ? "Unterricht findet statt" : "An diesem Tag frei", systemImage: isFree ? "arrow.uturn.backward" : "sun.max") }
            }
            let isFree = week.allSatisfy(\.isCancelled)
            Button { store.setFree(Timetable.days(of: d.date, cal), !isFree) } label: { Label(isFree ? "Unterricht in der ganzen Woche" : "Ganze Woche frei", systemImage: isFree ? "arrow.uturn.backward" : "beach.umbrella") }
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
        .padding(.horizontal, 8).padding(.bottom, 4)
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
                    if rest > 0 { Text("+ \(rest)").font(.caption2).foregroundStyle(Palette.muted) }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 2)
            }
        }
        .padding(.bottom, 6)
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

    var body: some View {
        VStack(spacing: 2) {
            Text(name).font(.caption.weight(.medium)).foregroundStyle(isToday ? Palette.accent : Palette.muted)
            Text("\(day)").font(.body.weight(isToday || isPicked ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(isPicked || isToday && !isPicked ? (isPicked ? Palette.paper : Palette.accent) : Palette.ink)
                .frame(minWidth: 32, minHeight: 32)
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
    let now: Date
    let calendar: Calendar
    let open: (PlanBlock, Date) -> Void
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
                    Button { open(b, plan.date) } label: {
                        BlockView(block: b, subject: store.data.subject(b.subjectID), isWide: isWide && b.columns == 1, height: max(y(b.end) - top - 2, 18))
                    }
                    .buttonStyle(.plain)
                    .frame(width: max(one - 2, 10), height: max(y(b.end) - top - 2, 18))
                    .offset(x: 2 + CGFloat(b.column) * one, y: top + 1)
                }
                if calendar.isDate(plan.date, inSameDayAs: now) { nowLine }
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
    let height: CGFloat

    private var color: Color { subject == nil ? Palette.muted : Palette.color(subject) }
    private var isOver: Bool { !block.isLesson && block.due.first?.done == true }
    private var name: String { !isWide && block.isLesson ? subject?.short ?? block.title : block.title }

    var body: some View {
        HStack(spacing: 0) {
            if block.isLesson { Rectangle().fill(color).frame(width: 3.5) }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if !block.isLesson, let d = block.due.first, isWide { Image(systemName: d.done ? "checkmark" : d.kind.symbol).imageScale(.small) }
                    Text(name).font(.caption.weight(.semibold)).strikethrough(block.isCancelled || isOver)
                }
                .lineLimit(height > 52 && block.due.isEmpty || !block.isLesson && height > 40 ? 2 : 1)
                if !block.detail.isEmpty, isWide, height > 62 { Text(block.detail).font(.caption2).lineLimit(height > 90 ? 2 : 1) }
                if height > 34 {
                    Text(details).font(.caption2).monospacedDigit().opacity(0.8).lineLimit(1).minimumScaleFactor(0.8)
                }
                if block.isLesson, height > 30 {
                    ForEach(block.due.prefix(height > 84 ? 2 : 1)) { d in DueChip(deadline: d, isWide: isWide, showsTime: false).padding(.top, 2) }
                }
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
        ([block.title, block.detail.isEmpty ? nil : block.detail, block.time, block.room.isEmpty ? nil : "Raum \(block.room)", block.isCancelled ? "entfällt" : nil].compactMap { $0 } + (block.isLesson ? block.due.map(\.spoken) : [block.due.first?.kind.label ?? ""]))
            .joined(separator: ", ")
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
        HStack(spacing: 3) {
            Image(systemName: deadline.done ? "checkmark" : deadline.kind.symbol).imageScale(.small)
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
        .background(Palette.color(store.data.subject(deadline.subjectID)).opacity(deadline.done ? 0.45 : 1), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .contentShape(Rectangle())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(deadline.spoken + (deadline.done ? ", erledigt" : ""))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: Entering something

/// A tap on a free hour: a lesson that comes back every week, or something that happens once.
private struct NewEntryView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let day: Date
    @State private var isLesson = true
    @State private var lesson: Lesson
    @State private var deadline: Deadline
    /// The next lesson is as long as the last one.
    @AppStorage("plan.dauer") private var length = 90

    init(day: Date, minute: Int) {
        self.day = day
        let cal = Schedule.germanCalendar(), length = UserDefaults.standard.object(forKey: "plan.dauer") as? Int ?? 90
        _lesson = State(initialValue: Lesson(subjectID: nil, weekday: Timetable.weekday(day, cal), start: minute, end: min(minute + length, 24 * 60 - 1)))
        let at = cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
        _deadline = State(initialValue: Deadline(subjectID: nil, title: "", kind: .sonstiges, due: at, end: at.addingTimeInterval(3600)))
    }

    private var canSave: Bool { isLesson ? EditLessonView.isFine(lesson) : !deadline.title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Was", selection: $isLesson.animation()) {
                        Text("Jede Woche").tag(true)
                        Text("Einmal").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                if isLesson { LessonFields(lesson: $lesson) } else { DeadlineFields(deadline: $deadline) }
            }
            .navigationTitle(isLesson ? "Neue Stunde" : "Neuer Termin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Sichern") { save() }.disabled(!canSave) }
            }
        }
        .bigOnPad()
    }

    private func save() {
        if isLesson {
            length = min(max(lesson.end - lesson.start, 15), 300)
            store.upsert(EditLessonView.tidy(lesson))
        } else {
            store.upsert(deadline.tidied)
        }
        dismiss()
    }
}

struct EditLessonView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var lesson: Lesson
    let day: Date

    static func isFine(_ l: Lesson) -> Bool { l.end > l.start && (l.subjectID != nil || !l.title.trimmingCharacters(in: .whitespaces).isEmpty) }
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
                LessonFields(lesson: $lesson)
                Section {
                    Toggle("Fällt am \(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE")))) aus", isOn: Binding(
                        get: { lesson.skipped.contains(number) },
                        set: { off in
                            lesson.skipped.removeAll { $0 == number }
                            if off { lesson.skipped.append(number) }
                        }))
                }
                Section {
                    Button("Stunde löschen", role: .destructive) { store.deleteLesson(lesson.id); dismiss() }
                } footer: { Text("Löscht sie aus allen Wochen.") }
            }
            .disabled(store.isReadOnly)
            .navigationTitle("Stunde")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Sichern") { store.upsert(Self.tidy(lesson)); dismiss() }.disabled(!Self.isFine(lesson) || store.isReadOnly) }
            }
        }
        .bigOnPad()
    }
}

private struct LessonFields: View {
    @Environment(Store.self) private var store
    @Binding var lesson: Lesson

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
            Picker("Rhythmus", selection: $lesson.weeks) { ForEach(Lesson.Weeks.allCases, id: \.self) { Text($0.label).tag($0) } }
        } footer: {
            if lesson.end <= lesson.start { Text("Das Ende liegt vor dem Anfang.").foregroundStyle(Palette.alert) }
            else if lesson.weeks != .every { Text("Gerade oder ungerade nach der Kalenderwoche, die oben in der Woche steht.") }
        }
        .environment(\.locale, Locale(identifier: "de_DE"))
    }

    private func time(_ path: WritableKeyPath<Lesson, Int>, changed: @escaping (Int, Int) -> Void) -> Binding<Date> {
        let cal = Schedule.germanCalendar(), day = cal.startOfDay(for: store.now)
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

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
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
        .overlay { if store.data.subjects.isEmpty { Text("Noch keine Fächer. Gib unten einen Namen ein.").font(.footnote).foregroundStyle(Palette.muted) } }
    }
}

/// A lesson from WebUntis or the university: only its subject can be said here.
private struct CalendarLessonView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let lesson: CalendarLesson

    var body: some View {
        let cal = store.schedule.calendar
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Im Kalender", value: lesson.title)
                    LabeledContent("Wann", value: lesson.start.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))) + ", \(Timetable.clock(Timetable.minutes(lesson.start, cal)))–\(Timetable.clock(Timetable.minutes(lesson.end, cal)))")
                    if !lesson.room.isEmpty { LabeledContent("Raum", value: lesson.room) }
                    if lesson.isCancelled { Text("Entfällt").foregroundStyle(Palette.alert) }
                }
                Section {
                    Picker("Fach", selection: Binding(get: { store.data.calendarLessons.first { $0.title == lesson.title }?.subjectID }, set: { store.assignLessons(named: lesson.title, to: $0) })) {
                        Text("Ohne Fach").tag(UUID?.none)
                        ForEach(store.data.subjects) { s in Text(s.name).tag(UUID?.some(s.id)) }
                    }
                    .disabled(store.isReadOnly)
                } footer: {
                    Text("Gilt für alle Stunden mit dem Namen „\(lesson.title)“, auch nach dem nächsten Laden. Zeiten und Räume kommen aus dem Kalender und ändern sich dort.")
                }
            }
            .navigationTitle(store.data.subject(store.data.calendarLessons.first { $0.title == lesson.title }?.subjectID)?.name ?? "Stunde")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
