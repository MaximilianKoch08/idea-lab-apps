import Accessibility
import SwiftUI
import FaecherCore

struct OverviewView: View {
    /// The grade badge leads to the Fächer tab, where the average is broken down by subject.
    let openSubjects: () -> Void
    @Environment(Store.self) private var store
    /// The chat over all subjects, begun here with a question or opened again from "Verlauf".
    @State private var chat: ChatStart?
    @State private var showHistory = false
    @State private var reopens = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showImport = false
    @State private var showAddSubject = false
    /// Keeps the start page open while subjects are being picked from it.
    @State private var settingUp = false
    @State private var feedSnapshot: [FeedItem] = []
    @State private var editingDeadline: Deadline?

    private struct ChatStart: Hashable { var id = UUID(); var question: String? }

    /// `showsChat`: for screenshots.
    init(openSubjects: @escaping () -> Void, showsChat: Bool = false) {
        self.openSubjects = openSubjects
        _chat = State(initialValue: showsChat ? ChatStart() : nil)
    }

    private var dateTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEE, d. MMMM"
        return f.string(from: store.now)
    }

    private var nextExam: Deadline? {
        store.data.deadlines
            .filter { !$0.done && ($0.kind == .klausur || $0.kind == .test) && $0.due > store.now }
            .min { $0.due < $1.due }
    }

    private var openThisWeek: Int {
        store.data.deadlines.filter {
            let b = store.schedule.bucket(for: $0, now: store.now)
            return !$0.done && (b == .today || b == .tomorrow || b == .thisWeek)
        }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(dateTitle)
                        .font(.system(.largeTitle, design: .serif).weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7) // "Donnerstag, 10. Dezember" on one line on an iPhone
                        .padding(.top, 8)
                    if store.data.subjects.isEmpty || settingUp {
                        StartCard(showAddSubject: $showAddSubject, showImport: $showImport, settingUp: $settingUp)
                            .padding(.top, 20)
                    } else {
                        // Once, for both widths: what is typed stays when the iPad's window gets narrow.
                        askField
                        summary.padding(.top, 18)
                        MoodleNotice()
                        GradeBadge(open: openSubjects)
                        if wide {
                            HStack(alignment: .top, spacing: 28) {
                                VStack(alignment: .leading, spacing: 0) { feed }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                UpcomingColumn(open: { editingDeadline = $0 })
                                    .frame(width: 340, alignment: .leading)
                            }
                        } else {
                            feed
                        }
                    }
                }
                .padding(.horizontal, wide ? 32 : 20)
                .padding(.bottom, 32)
                .frame(maxWidth: wide ? 1080 : 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.paper)
            .navigationDestination(item: $chat) { start in
                ChatView(subject: .everything, first: start.question)
                    .background(Palette.paper)
                    .navigationTitle("Alle Fächer")
                    .navigationBarTitleDisplayMode(.inline)
                    // The tabs would lie where the title is, and the keyboard needs the room.
                    .toolbar(.hidden, for: .tabBar)
            }
            .sheet(isPresented: $showHistory, onDismiss: { if reopens { (reopens, chat) = (false, ChatStart()) } }) {
                HistoryView(subject: .everything, file: nil) { reopens = true }
            }
            .safeAreaInset(edge: .bottom) {
                if let ticked = store.tickedOff { UndoBar(deadline: ticked) }
            }
            .animation(.snappy, value: store.tickedOff?.id)
            .sheet(item: $editingDeadline) { EditDeadlineView(deadline: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showImport = true } label: {
                        // Not a Label: iOS 26 toolbars drop its title and leave a bare icon.
                        HStack(spacing: 6) {
                            Image(systemName: "calendar.badge.plus")
                            Text(store.data.calendarURL == nil && store.data.secondCalendarURL == nil ? "Kalender verbinden" : "Kalender")
                        }
                        .font(.subheadline.weight(.medium))
                    }
                }
            }
            .sheet(isPresented: $showImport) { ImportView() }
            .sheet(isPresented: $showAddSubject) { AddSubjectView() }
            .onAppear { feedSnapshot = store.feed }
            .onDisappear { if store.fixedNow == nil, chat == nil { store.markFeedSeen() } }
            .onChange(of: store.data) { feedSnapshot = store.feed }
        }
    }

    private var askField: some View {
        AskField(openHistory: store.conversations(for: Subject.everything.id).isEmpty ? nil : { showHistory = true }, openRunning: store.isAskingEverything ? { chat = ChatStart() } : nil) { question in
            // What is asked here is something new. What was asked before is behind the clock.
            store.newChat(for: Subject.everything.id)
            chat = ChatStart(question: question)
        }
        .padding(.top, 14)
    }

    private func open(_ item: FeedItem) {
        if let id = item.deadlineID { editingDeadline = store.data.deadlines.first { $0.id == id } }
        if let day = item.lessonDay { store.requestedDay = day }
        if let id = item.noteID, let n = store.note(id) { store.open(n) }
        else if item.kind == .noteAdded { store.requestedFiles = item.subjectID }
    }

    /// iPad: feed on the left, the coming two weeks on the right, instead of one narrow centred column.
    private var wide: Bool { sizeClass == .regular && !store.data.subjects.isEmpty }

    /// One line of text, so it wraps as a sentence instead of as two squeezed columns.
    private var summary: some View {
        var line = openThisWeek == 1 ? "1 Termin diese Woche" : "\(openThisWeek) Termine diese Woche"
        if let e = nextExam {
            let parts = [e.kind.label, store.data.subject(e.subjectID)?.name, store.schedule.relativeLabel(for: e.due, now: store.now)]
            line += " · " + parts.compactMap { $0 }.joined(separator: " ")
        }
        return Text(line)
            .font(.subheadline)
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var feed: some View {
        let overdue = feedSnapshot.filter { $0.kind == .overdue }
        let soon = feedSnapshot.filter { $0.kind == .dueSoon }
        let fresh = feedSnapshot.filter { $0.kind == .imported || $0.kind == .noteAdded }

        if !overdue.isEmpty {
            SectionHeader(title: "Überfällig", tint: Palette.alert)
            FeedCard(items: overdue, open: open)
        }
        let cancelled = feedSnapshot.filter { $0.kind == .cancelled }
        if !cancelled.isEmpty {
            SectionHeader(title: "Neu: fällt aus")
            FeedCard(items: cancelled, open: open)
        }
        NextLessons()
        SectionHeader(title: "Die nächsten 3 Tage")
        if soon.isEmpty {
            Text("Nichts fällig in den nächsten 3 Tagen.")
                .font(.subheadline).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            FeedCard(items: soon, open: open)
        }
        if !fresh.isEmpty {
            SectionHeader(title: "Neu", trailing: store.data.lastImport.map { "Kalender: " + timeLabel($0) })
            FeedCard(items: fresh, open: open)
        }
    }

    private func timeLabel(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = Calendar.current.isDate(d, inSameDayAs: store.now) ? "'heute' HH:mm" : "dd.MM. HH:mm"
        return f.string(from: d)
    }
}

/// The big question field of the start page, for everything at once. In a subject and beside a file there is one for those.
private struct AskField: View {
    @Environment(Store.self) private var store
    /// nil: nothing was asked yet.
    let openHistory: (() -> Void)?
    /// An answer is being written in a chat of this page.
    let openRunning: (() -> Void)?
    let ask: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var question: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Frag etwas zu deinen Fächern", text: $draft, axis: .vertical)
                .font(.title3)
                .lineLimit(2...8)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
                .foregroundStyle(Palette.ink)
            HStack(spacing: 12) {
                if let openRunning {
                    Button(action: openRunning) { Label("Antwort wird geschrieben. Ansehen", systemImage: "ellipsis.bubble").font(.subheadline).touchHeight() }
                } else if store.isAsking {
                    Text("In einem anderen Chat wird noch geantwortet.").font(.footnote).foregroundStyle(Palette.muted)
                } else if let openHistory {
                    Button(action: openHistory) { Label("Verlauf", systemImage: "clock.arrow.circlepath").font(.subheadline).touchHeight() }
                }
                Spacer(minLength: 0)
                Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 36)).touchHeight() }
                    .disabled(question.isEmpty || store.isAsking)
                    .accessibilityLabel("Senden")
            }
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.top, 16).padding(.bottom, 6)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(focused ? Palette.accent : Palette.rule, lineWidth: focused ? 1.5 : 1))
        // All of it, not only the line of text.
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { focused = true }
    }

    private func send() {
        guard !question.isEmpty, !store.isAsking else { return }
        let q = question
        (draft, focused) = ("", false)
        ask(q)
    }
}

/// "Jetzt Physik bis 11:10 · Ph 2", "Morgen ab 7:45: …": what comes next in the timetable. Not there without one.
private struct NextLessons: View {
    @Environment(Store.self) private var store

    private var next: (title: String, lessons: [PlanBlock])? {
        guard store.hasTimetable else { return nil }
        let cal = store.schedule.calendar, minute = Timetable.minutes(store.now, cal)
        for n in 0..<4 {
            guard let day = cal.date(byAdding: .day, value: n, to: store.now) else { continue }
            let all = Timetable.day(day, in: store.data, calendar: cal).blocks.filter { $0.isLesson && (n > 0 || $0.end > minute) }.sorted { $0.start < $1.start }
            guard !all.isEmpty else { continue }
            let name = day.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "de_DE")))
            return (n == 0 ? "Heute noch" : n == 1 ? "Morgen" : name, all)
        }
        return nil
    }

    var body: some View {
        if let next {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: next.title, trailing: next.lessons.first { !$0.isCancelled }.map { "ab \(Timetable.clock($0.start))" })
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(next.lessons) { b in
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 2).fill(Palette.color(store.data.subject(b.subjectID))).frame(width: 4, height: 22)
                            Text(b.time).monospacedDigit().foregroundStyle(Palette.muted)
                            Text(b.title).fontWeight(.medium).strikethrough(b.isCancelled).foregroundStyle(b.isCancelled ? Palette.muted : Palette.ink).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(b.isCancelled ? "entfällt" : b.room).foregroundStyle(b.isCancelled ? Palette.alert : Palette.muted).lineLimit(1)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 5)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

/// "Schnitt Q1  9,8 Punkte": the current Halbjahr at a glance. Not there until the first grade is entered.
private struct GradeBadge: View {
    @Environment(Store.self) private var store
    let open: () -> Void

    var body: some View {
        if let halbjahr = GradeBook.currentHalbjahr(store.data),
           let average = GradeBook.overall(store.data, halbjahr: halbjahr) {
            let name = store.data.halbjahrScheme.label(halbjahr)
            let points = GradeScale.format(average.exact)
            Button(action: open) {
                HStack(spacing: 6) {
                    Text("Schnitt \(name)").foregroundStyle(Palette.muted)
                    Text("\(points) Punkte").fontWeight(.semibold).monospacedDigit().foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Palette.muted)
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Palette.card, in: Capsule())
                .overlay(Capsule().stroke(Palette.rule))
                .padding(.vertical, 6) // a finger-sized target around the small capsule
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Schnitt \(name): \(points) Punkte")
            .accessibilityHint("Zeigt deine Fächer")
        }
    }
}

/// Right column on iPad: what is open after the next 3 days (those are in the feed), by week, then a count of the rest.
private struct UpcomingColumn: View {
    @Environment(Store.self) private var store
    let open: (Deadline) -> Void

    var body: some View {
        let afterFeed = store.data.deadlines.filter { store.schedule.dayDistance(from: store.now, to: $0.due) > 3 }
        let groups = store.schedule.grouped(afterFeed, now: store.now)
            .filter { $0.0 != .overdue }
        let near = groups.filter { $0.0 != .later }
        let laterCount = groups.first { $0.0 == .later }?.1.count ?? 0

        VStack(alignment: .leading, spacing: 0) {
            if near.isEmpty {
                SectionHeader(title: "Danach")
                Text("In den zwei Wochen danach ist nichts offen.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 4)
            }
            ForEach(near.map { $0.0 }, id: \.self) { bucket in
                let items = near.first { $0.0 == bucket }?.1 ?? []
                SectionHeader(title: bucket.title, trailing: "\(items.count)")
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, d in
                        if index > 0 { Divider().overlay(Palette.rule).padding(.leading, 48) }
                        AgendaRow(deadline: d) { open(d) }
                    }
                }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if laterCount > 0 {
                Text(laterCount == 1 ? "Danach noch 1 Termin" : "Danach noch \(laterCount) Termine")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 4)
                    .padding(.top, 12)
            }
        }
    }
}

private struct AgendaRow: View {
    @Environment(Store.self) private var store
    let deadline: Deadline
    let open: () -> Void

    var body: some View {
        let subject = store.data.subject(deadline.subjectID)
        HStack(alignment: .top, spacing: 0) {
            Button(action: open) { label(subject) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("\(deadline.title), \(subject?.name ?? "Ohne Fach"), \(deadline.kind.label), \(store.schedule.shortDate(deadline))")
                .accessibilityHint("Öffnet den Termin")
            TickButton(deadline: deadline)
        }
    }

    private func label(_ subject: Subject?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            SubjectTag(subject: subject, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(deadline.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(deadline.kind.label) · \(store.schedule.shortDate(deadline))")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

private struct FeedCard: View {
    @Environment(Store.self) private var store
    let items: [FeedItem]
    let open: (FeedItem) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().overlay(Palette.rule).padding(.leading, 56) }
                FeedRow(item: item, subject: store.data.subject(item.subjectID),
                        deadline: item.deadlineID.flatMap { id in store.data.deadlines.first { $0.id == id } }) { open(item) }
            }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct FeedRow: View {
    let item: FeedItem
    let subject: Subject?
    let deadline: Deadline?
    let open: () -> Void

    private var icon: String? {
        switch item.kind {
        case .imported: return "arrow.down.circle"
        case .noteAdded: return "note.text"
        case .cancelled: return "calendar.badge.minus"
        default: return nil
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Button(action: open) { label }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("\(item.title), \(item.detail)")
                .accessibilityHint(item.kind == .cancelled ? "Zeigt den Tag im Stundenplan" : deadline == nil ? "Öffnet die Datei" : "Öffnet den Termin")
            if let deadline { TickButton(deadline: deadline) }
        }
    }

    private var label: some View {
        HStack(alignment: .top, spacing: 12) {
            SubjectTag(subject: subject)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body.weight([.overdue, .dueSoon, .cancelled].contains(item.kind) ? .medium : .regular))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    if let icon { Image(systemName: icon).imageScale(.small) }
                    Text(item.detail)
                }
                .font(.footnote)
                .foregroundStyle(item.kind == .overdue ? Palette.alert : Palette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// The circle at the end of a row: one tap ticks the deadline off, `UndoBar` takes it back.
private struct TickButton: View {
    @Environment(Store.self) private var store
    let deadline: Deadline

    var body: some View {
        Button { store.tickOffFromOverview(deadline) } label: {
            Image(systemName: "circle")
                .font(.title3)
                .foregroundStyle(Palette.color(store.data.subject(deadline.subjectID)))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(deadline.title) als erledigt markieren")
    }
}

private struct UndoBar: View {
    @Environment(Store.self) private var store
    let deadline: Deadline

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.muted)
            Text("Erledigt: \(deadline.title)")
                .font(.subheadline)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Rückgängig") { store.undoTickOff() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .accessibilityLabel("Rückgängig: \(deadline.title) wieder offen")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.rule))
        .frame(maxWidth: 520)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .task(id: deadline.id) {
            AccessibilityNotification.Announcement("Erledigt. Rückgängig ist unten möglich.").post()
            // Screenshots keep it. Everyone else gets 8 seconds, with VoiceOver half a minute.
            guard store.fixedNow == nil else { return }
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 30 : 8))
            if !Task.isCancelled { store.dismissTickOff(deadline.id) }
        }
    }
}

/// First launch: pick your subjects right here, one tap each, then connect the calendar.
/// No numbered steps: the page itself is the first step.
private struct StartCard: View {
    @Environment(Store.self) private var store
    @Binding var showAddSubject: Bool
    @Binding var showImport: Bool
    @Binding var settingUp: Bool

    /// Common Oberstufe subjects. Long German forms are matched by the calendar import anyway (Mathe ↔ Mathematik).
    static let common = ["Mathe", "Deutsch", "Englisch", "Französisch", "Spanisch", "Latein", "Biologie", "Chemie",
                         "Physik", "Informatik", "Geschichte", "Politik", "Erdkunde", "Wirtschaft", "Religion",
                         "Ethik", "Philosophie", "Kunst", "Musik", "Sport"]

    private func existing(_ name: String) -> Subject? {
        store.data.subjects.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func toggle(_ name: String) {
        settingUp = true
        if let s = existing(name) {
            // Only undo a fresh pick: a subject that already has dates or notes stays.
            guard store.deadlines(for: s.id).isEmpty, store.notes(for: s.id).isEmpty else { return }
            store.removeSubject(s.id)
        } else {
            store.addSubject(name: name, aliases: [])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Welche Fächer hast du?")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.ink)
            Text("Tipp an, was du belegst. Jedes Fach bekommt seine Dateien, Noten und Fragen.")
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            FlowLayout(spacing: 8) {
                ForEach(Self.common, id: \.self) { name in
                    let picked = existing(name) != nil
                    Button { toggle(name) } label: {
                        HStack(spacing: 5) {
                            if picked { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                            Text(name)
                        }
                        .font(.subheadline.weight(picked ? .semibold : .regular))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(picked ? Palette.paper : Palette.ink)
                        .background(picked ? Palette.accent : Palette.paper, in: Capsule())
                        .overlay(Capsule().stroke(picked ? Color.clear : Palette.rule))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(picked ? .isSelected : [])
                }
                Button { showAddSubject = true } label: {
                    Label("Anderes", systemImage: "plus")
                        .font(.subheadline)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .overlay(Capsule().stroke(Palette.rule, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.accent)
            }
            .padding(.top, 16)

            Rectangle().fill(Palette.rule).frame(height: 0.5).padding(.top, 18).padding(.bottom, 12)
            StartLandRow()
            Rectangle().fill(Palette.rule).frame(height: 0.5).padding(.top, 12).padding(.bottom, 18)

            Button { showImport = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "calendar.badge.plus").foregroundStyle(Palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Moodle oder WebUntis verbinden").font(.headline).foregroundStyle(Palette.ink)
                        Text("Dateien, Abgaben, Klausuren und dein Stundenplan kommen dann von allein.")
                            .font(.subheadline).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack {
                if store.data.subjects.isEmpty {
                    Button("Erst mal ein Beispiel ansehen") { store.loadSample() }
                        .font(.subheadline)
                } else {
                    Text(store.data.subjects.count == 1 ? "1 Fach angelegt" : "\(store.data.subjects.count) Fächer angelegt")
                        .font(.subheadline).foregroundStyle(Palette.muted)
                    Spacer()
                    Button("Fertig") { settingUp = false }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
            .padding(.top, 20)
        }
        .padding(18)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// The Bundesland, asked where the subjects are picked: it names the Halbjahre in the grades. Optional.
private struct StartLandRow: View {
    @Environment(Store.self) private var store

    var body: some View {
        let selection = Binding<Bundesland?>(get: { store.data.bundesland }, set: { store.setBundesland($0) })
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Bundesland").font(.headline).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Picker("Bundesland", selection: selection) {
                    Text("Auswählen").tag(Bundesland?.none)
                    ForEach(Bundesland.allCases) { land in
                        Text(land.name).tag(Bundesland?.some(land))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Palette.accent)
                .padding(.trailing, -12) // the menu's own inset, so its arrows line up with the chevron below
            }
            Text(Bundesland.startHint(store.data.bundesland))
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
