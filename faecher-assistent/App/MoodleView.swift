import SwiftUI
import FaecherCore

/// Connect Moodle: log in on its own page, say which course is which subject, and the files come by themselves.
struct MoodleView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var login: LoginPage?
    @State private var problem: String?
    @State private var isDisconnecting = false

    private struct LoginPage: Identifiable { let id = UUID(); let root: String }

    var body: some View {
        NavigationStack {
            Group {
                if store.isFindingCourses { finding } else if let link = store.moodle { connected(link) } else { start }
            }
            .background(Palette.paper)
            .navigationTitle("Moodle")
            .navigationBarTitleDisplayMode(.inline)
            // "Fertig" above courses that still wait for "laden" would read like a yes.
            .toolbar {
                if store.moodle?.isSetUp == true { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
                else { ToolbarItem(placement: .cancellationAction) { Button(store.moodle == nil ? "Schließen" : "Später") { dismiss() } } }
            }
        }
        .onDisappear { store.sawNewCourses() }
        .sheet(item: $login) { page in
            MoodleLoginView(root: page.root) { found in
                login = nil
                guard let found else { return }
                Task { problem = await store.moodleLoggedIn(found) }
            }
        }
        .onAppear { if address.isEmpty { address = store.data.moodle?.host ?? "" } }
    }

    private var finding: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Deine Kurse werden gelesen und deinen Fächern zugeordnet …").font(.subheadline).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Before

    private var start: some View {
        Form {
            Section {
                TextField("z. B. moodle.deine-schule.de", text: $address)
                    .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(logIn)
                    .accessibilityIdentifier("moodleadresse")
                Button("Anmelden", action: logIn).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || store.isReadOnly || store.isSample)
                if let problem { Text(problem).font(.footnote).foregroundStyle(Palette.alert) }
            } header: {
                Text("Adresse deines Moodle")
            } footer: {
                VStack(alignment: .leading, spacing: 10) {
                    Text("An der TU München reicht „TUM“. Sonst nimm die Adresse aus der Zeile oben im Browser.")
                    if store.isSample { Text("Im Beispiel geht das nicht. Beende es zuerst.").foregroundStyle(Palette.alert) }
                }
            }
            Section("So geht es") {
                point("person.badge.key", "Du meldest dich auf der Seite deiner Schule oder Uni an, mit Passwort und, wenn sie ihn will, dem Code. Ein Passkey geht hier nicht. Dein Passwort bekommt die App nicht, sie merkt sich nur die Anmeldung, auf diesem Gerät.")
                point("books.vertical", "Zu jedem Kurs schlägt die App eines deiner Fächer vor. Du kannst es ändern.")
                point("arrow.down.doc", "Skripte, Blätter und Folien kommen in die Dateien des Fachs, Abgaben in die Termine. Neues holt die App von selbst, solange Moodle dich angemeldet lässt.")
                if let strong = store.strongModel { point("sparkles", "Sagt ein Kursname nichts, fragt die App \(strong.model.name), zu welchem Fach er passt. Es bekommt nur die Namen der Kurse und Fächer.") }
                point("hand.raised", "Die Unterlagen gehören deinen Lehrenden: nur für dich, nicht zum Weitergeben.")
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        Label { Text(text).font(.subheadline).foregroundStyle(Palette.ink) } icon: { Image(systemName: symbol).foregroundStyle(Palette.accent) }
            .listRowBackground(Palette.card)
    }

    private func logIn() {
        guard !store.isReadOnly, !store.isSample else { return }
        guard let root = MoodleClient.root(from: address) else { problem = "Das ist keine Adresse. Sie sieht etwa so aus: moodle.deine-schule.de"; return }
        problem = nil
        login = LoginPage(root: root)
    }

    // MARK: After

    private func connected(_ link: MoodleLink) -> some View {
        let running = link.courses.filter { $0.isRunning || $0.subjectID != nil }, older = link.courses.filter { !$0.isRunning && $0.subjectID == nil }
        return List {
            if link.isSetUp || link.needsLogin { status(link) }
            Section {
                ForEach(running) { CourseRow(course: $0) }
                if store.isSuggesting {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Die KI sieht sich die übrigen Kurse an …").font(.footnote).foregroundStyle(Palette.muted) }
                }
                if running.isEmpty { Text("In diesem Halbjahr bist du in keinem Kurs.").font(.subheadline).foregroundStyle(Palette.muted) }
            } header: {
                Text("Welcher Kurs gehört zu welchem Fach?")
            } footer: {
                Text(link.isSetUp ? "Wählst du ein anderes Fach, ziehen die Dateien des Kurses mit um." : "Schau kurz drüber: Die Fächer sind ein Vorschlag. Infos und Fachschaften lässt du am besten weg.")
            }
            .listRowBackground(Palette.card)
            if !older.isEmpty {
                Section {
                    DisclosureGroup("Andere Kurse (\(older.count))") { ForEach(older) { CourseRow(course: $0) } }
                }
                .listRowBackground(Palette.card)
            }
            let left = link.files.filter { $0.state != .taken && link.course($0.course)?.subjectID != nil }
            if !left.isEmpty {
                Section {
                    NavigationLink { LeftOutView(files: left) } label: {
                        HStack { Text("Nicht geladen"); Spacer(); Text("\(left.count)").foregroundStyle(Palette.muted).monospacedDigit() }
                    }
                } footer: { Text("Videos, Links, Archive und sehr große Dateien bleiben in Moodle.") }
                    .listRowBackground(Palette.card)
            }
            Section {
                Button("Moodle trennen", role: .destructive) { isDisconnecting = true }
                    .disabled(store.isReadOnly)
                    .confirmationDialog("Moodle trennen?", isPresented: $isDisconnecting, titleVisibility: .visible) {
                        Button("Trennen", role: .destructive) { store.disconnectMoodle(withDates: false) }
                        if store.hasMoodleDates { Button("Trennen, auch ohne Termine", role: .destructive) { store.disconnectMoodle(withDates: true) } }
                        Button("Abbrechen", role: .cancel) {}
                    } message: {
                        Text("Die geladenen Dateien bleiben. Neue kommen nicht mehr, und die App vergisst deine Anmeldung." + (store.hasMoodleDates ? " Abgaben kommen über einen eigenen Link weiter, außer du nimmst sie mit heraus." : ""))
                    }
            } footer: {
                Text("\(link.host). Moodle zählt das Laden als Aufruf der Seiten, wie im Browser.")
            }
            .listRowBackground(Palette.card)
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { if !link.isSetUp { begin(link) } }
    }

    private func begin(_ link: MoodleLink) -> some View {
        let n = link.loaded.count
        return Button { store.setUpMoodle() } label: {
            Text(n == 0 ? "Wähl für mindestens einen Kurs ein Fach" : n == 1 ? "Dateien aus 1 Kurs laden" : "Dateien aus \(n) Kursen laden").fontWeight(.semibold).foregroundStyle(n == 0 ? Palette.muted : Palette.paper).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(n == 0)
        .frame(maxWidth: 520)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func status(_ link: MoodleLink) -> some View {
        Section {
            if link.needsLogin {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Moodle hat dich abgemeldet").font(.headline).foregroundStyle(Palette.ink)
                    Text("Das macht es nach einigen Stunden von selbst. Was geladen ist, bleibt da.").font(.subheadline).foregroundStyle(Palette.muted)
                }
                Button("Neu anmelden") { login = LoginPage(root: link.root) }.fontWeight(.semibold)
            } else if let p = store.moodleProgress {
                VStack(alignment: .leading, spacing: 8) {
                    if p.total > 0 { ProgressView(value: Double(p.done), total: Double(p.total)) } else { ProgressView().frame(maxWidth: .infinity, alignment: .leading) }
                    Text(p.course.isEmpty ? "Moodle wird gefragt …" : p.course).font(.subheadline).foregroundStyle(Palette.ink).lineLimit(1)
                    Text("Du kannst schon weiterarbeiten. Unterbrichst du, geht es später dort weiter.").font(.footnote).foregroundStyle(Palette.muted)
                }
                .accessibilityElement(children: .combine)
                Button("Anhalten") { store.pauseMoodle() }
            } else {
                if link.unfinished != nil { Text("Noch nicht alles geladen").font(.headline).foregroundStyle(Palette.ink) }
                Button(link.unfinished != nil ? "Weiter laden" : "Jetzt nach Neuem schauen") { store.loadMoodle() }
            }
            if let m = store.moodleMessage, !link.needsLogin { Text(m).font(.subheadline).foregroundStyle(Palette.ink) }
            if let problem { Text(problem).font(.footnote).foregroundStyle(Palette.alert) }
        } footer: {
            if let last = link.lastSync, !link.needsLogin {
                Text("Zuletzt \(AutoRefresh.agoLabel(last, now: store.now, schedule: store.schedule)). Von selbst schaut die App etwa alle 6 Stunden nach, wenn du sie öffnest, im WLAN und solange Moodle dich angemeldet lässt.")
            }
        }
        .listRowBackground(Palette.card)
    }
}

/// A course, and the menu with the subject its files go to.
private struct CourseRow: View {
    @Environment(Store.self) private var store
    let course: MoodleCourse

    private var subject: Subject? { store.data.subject(course.subjectID) }

    var body: some View {
        let files = store.moodleFiles(course.id)
        VStack(alignment: .leading, spacing: 2) {
            Text(course.name).font(.subheadline.weight(.medium)).foregroundStyle(subject == nil ? Palette.muted : Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Menu {
                    Picker("Fach", selection: Binding(get: { course.subjectID }, set: { store.assignCourse(course.id, to: $0) })) {
                        ForEach(store.data.subjects) { Text($0.name).tag(UUID?.some($0.id)) }
                        Text("Nicht laden").tag(UUID?.none)
                    }
                    Button { store.newSubject(for: course.id) } label: { Label("Neues Fach „\(course.plainName)“", systemImage: "plus") }
                } label: {
                    HStack(spacing: 8) {
                        if let subject { SubjectTag(subject: subject, size: 24) }
                        Text(subject?.name ?? "Nicht laden").font(.body).multilineTextAlignment(.leading).lineLimit(2)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(subject == nil ? Palette.muted : Palette.accent)
                    .touchHeight()
                }
                .disabled(store.isReadOnly)
                .accessibilityLabel("Fach für \(course.name): \(subject?.name ?? "nicht laden")")
                Spacer(minLength: 4)
                if files > 0 { Text(files == 1 ? "1 Datei" : "\(files) Dateien").font(.footnote).foregroundStyle(Palette.muted).monospacedDigit() }
                else if let s = store.data.subject(course.suggested), subject == nil {
                    Button("Zu \(s.name)") { store.assignCourse(course.id, to: s.id) }.buttonStyle(.bordered).controlSize(.small).lineLimit(1).accessibilityLabel("\(course.name) zu \(s.name)")
                } else if course.isNew == true { Text("Neu").font(.footnote.weight(.semibold)).foregroundStyle(Palette.accent) }
                else if course.hint == .model { Text("Von der KI vorgeschlagen").font(.footnote).foregroundStyle(Palette.muted) }
            }
        }
        .padding(.top, 6)
    }
}

/// What stayed in Moodle, and why.
private struct LeftOutView: View {
    @Environment(Store.self) private var store
    let files: [MoodleFile]

    var body: some View {
        List {
            group("Zu groß", .tooBig, "Über \(MoodleKind.maxSize / 1_000_000) MB.")
            group("Ging nicht", .failed, "Die App versucht es beim nächsten Mal wieder.")
            group("Links und Bücher", .link, "Sie öffnen sich im Browser. Dort musst du vielleicht noch angemeldet sein.")
            group("Videos, Archive und anderes", .otherKind, "Damit kann die App nichts anfangen.")
        }
        .scrollContentBackground(.hidden)
        .background(Palette.paper)
        .navigationTitle("Nicht geladen")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func group(_ title: String, _ state: MoodleFile.State, _ why: String) -> some View {
        let these = files.filter { $0.state == state }
        if !these.isEmpty {
            Section {
                ForEach(these) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        if state == .link, let u = URL(string: f.url) { Link(f.name, destination: u).font(.subheadline) }
                        else { Text(f.name).font(.subheadline).foregroundStyle(Palette.ink) }
                        Text(store.data.moodle?.course(f.course)?.name ?? "").font(.caption).foregroundStyle(Palette.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: { Text(title) } footer: { Text(why) }
                .listRowBackground(Palette.card)
        }
    }
}

/// Above the subjects: whether files come from Moodle, and what it is doing.
struct MoodleRow: View {
    @Environment(Store.self) private var store

    var body: some View {
        Button { store.showsMoodle = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.doc").foregroundStyle(Palette.accent).frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Moodle").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    Text(line).font(.footnote).foregroundStyle(store.moodle?.needsLogin == true ? Palette.alert : Palette.muted).lineLimit(2)
                }
                Spacer(minLength: 4)
                if store.moodleProgress != nil { ProgressView().controlSize(.small) }
                else { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted.opacity(0.6)).accessibilityHidden(true) }
            }
            .touchHeight()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var line: String {
        guard let link = store.moodle else { return "Skripte und Blätter von selbst in deine Fächer" }
        if link.needsLogin { return "Abgemeldet. Tipp hier, um dich neu anzumelden." }
        if let p = store.moodleProgress { return p.total > 0 ? "Lädt … \(p.done) von \(p.total)" : "Schaut nach Neuem …" }
        if !link.isSetUp { return "Noch nicht fertig: Kurse zuordnen" }
        if !link.new.isEmpty { return link.new.count == 1 ? "1 neuer Kurs: Gehört er zu einem Fach?" : "\(link.new.count) neue Kurse: Zu welchen Fächern?" }
        if link.unfinished != nil { return "Noch nicht alles geladen" }
        if let m = store.moodleMessage { return m }
        return link.lastSync.map { "Zuletzt \(AutoRefresh.agoLabel($0, now: store.now, schedule: store.schedule))" } ?? "Verbunden"
    }
}

/// On the overview, only when the login has ended.
struct MoodleNotice: View {
    @Environment(Store.self) private var store

    var body: some View {
        if store.moodle?.needsLogin == true {
            Button { store.showsMoodle = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.badge.key").foregroundStyle(Palette.accent)
                    Text("Moodle hat dich abgemeldet. Neu anmelden").font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .touchHeight()
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
    }
}

// MARK: The login page
