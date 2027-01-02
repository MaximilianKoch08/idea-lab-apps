import Foundation
import Security
import SwiftUI
import FaecherCore

/// The student's own API keys. Only in this device's keychain: not in the app's file, not in a backup for another device.
enum KeyStore {
    private static func query(_ m: CloudModel) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "de.maxkoch.faecher.ki", kSecAttrAccount as String: m.rawValue]
    }

    static func key(_ m: CloudModel) -> String? {
        var q = query(m), out: CFTypeRef?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func save(_ key: String?, for m: CloudModel) -> Bool {
        SecItemDelete(query(m) as CFDictionary)
        guard let key, !key.isEmpty else { return true }
        var q = query(m)
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

struct NetworkTransport: CloudTransport {
    /// Nothing of it is written to the disk.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        // Not sent bit by bit: a hard question can take minutes until the first letter.
        c.timeoutIntervalForRequest = 280
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    func send(_ request: CloudRequest) async throws -> (data: Data, status: Int) {
        var r = URLRequest(url: request.url)
        r.httpMethod = "POST"
        request.headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        r.httpBody = request.body
        do {
            let (data, response) = try await Self.session.data(for: r)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch let e as URLError where e.code == .timedOut { throw CloudProblem.busy }
    }
}

/// Which strong model is used, with what limit. Kept beside the app's file, because it belongs to this device.
struct CloudChoice: Equatable {
    var model: CloudModel?
    /// Dollars a month, counted here from what each answer reports.
    var limit: Double = 5
    /// Pages written by hand are read by it too.
    var readsHandwriting = false
    var spending = CloudSpending()

    static func load() -> CloudChoice {
        let d = UserDefaults.standard
        var c = CloudChoice()
        c.model = d.string(forKey: "ki.modell").flatMap(CloudModel.init).flatMap { KeyStore.key($0) == nil ? nil : $0 }
        if let l = d.object(forKey: "ki.limit") as? Double, l > 0 { c.limit = l }
        c.readsHandwriting = d.bool(forKey: "ki.handschrift")
        if let raw = d.data(forKey: "ki.ausgaben"), let s = try? JSONDecoder().decode(CloudSpending.self, from: raw) { c.spending = s }
        return c
    }

    func save() {
        let d = UserDefaults.standard
        d.set(model?.rawValue, forKey: "ki.modell")
        d.set(limit, forKey: "ki.limit")
        d.set(readsHandwriting, forKey: "ki.handschrift")
        d.set(try? JSONEncoder().encode(spending), forKey: "ki.ausgaben")
    }
}

extension Store {
    /// The model that may answer right now, with its key.
    var strongModel: (model: CloudModel, key: String)? {
        guard case let .cloud(m) = answerMode, let key = KeyStore.key(m) else { return nil }
        return (m, key)
    }

    func spent(_ dollars: Double, reading: Bool = false) {
        guard dollars > 0 else { return }
        cloud.spending.add(dollars, reading: reading, now: Date())
        cloud.save()
    }

    /// Pages with writing on them that the strong model may read.
    var writtenPages: Int {
        data.notes.filter(\.isReadByAssistant).reduce(0) { sum, n in sum + (n.notebook?.pages.filter { ink.weight(page: $0.id, note: n.id) > 0 }.count ?? 0) }
    }

    /// Turned on: every page with writing on it is read again, also where the device recognised nothing.
    func setReadsHandwriting(_ on: Bool) {
        cloud.readsHandwriting = on
        cloud.save()
        guard on, !isReadOnly else { return }
        for n in data.notes where n.isReadByAssistant {
            editNotebook(n.id, byStudent: false) { b in for i in b.pages.indices where ink.weight(page: b.pages[i].id, note: n.id) > 0 { b.pages[i].wantsBetterReading = true } }
        }
        readPendingPages()
    }

    /// How a page looks, with print, pictures and writing: big enough to read small letters.
    func pageImage(_ id: UUID, _ number: Int) async -> PageImage? {
        guard let pages = note(id)?.notebook?.pages, pages.indices.contains(number - 1) else { return nil }
        let page = pages[number - 1]
        let image = await PageRenderer.image(page, note: id, ink: ink, width: page.width, scale: 1240 / page.width, printScale: 1240 / page.width)
        return image.jpegData(compressionQuality: 0.75).map(PageImage.init)
    }

    func strongTutor(_ m: (model: CloudModel, key: String), history: [ChatMessage], subjects: [Subject], isEverythingAllowed: Bool, open: OpenFile? = nil, timetable: [String] = []) -> CloudTutor {
        CloudTutor(model: m.model, key: m.key, transport: NetworkTransport(), history: history, isEverythingAllowed: isEverythingAllowed, subjects: subjects, open: open, timetable: timetable,
                   picture: { [weak self] id, page in await self?.pageImage(id, page) },
                   onStep: { [weak self] s in Task { @MainActor in self?.answerStep = s } },
                   onCost: { [weak self] c in Task { @MainActor in self?.spent(c) } })
    }
}

/// "Stärkeres Modell" in the answer settings: model, key, limit and handwriting.
struct StrongModelSection: View {
    @Environment(Store.self) private var store
    @State private var picked: CloudModel?
    @State private var key = ""
    @State private var isChecking = false
    @State private var problem: String?
    @State private var isAskingToRead = false

    private var isOn: Bool { picked != nil && store.cloud.model == picked }

    var body: some View {
        Section {
            Picker("Modell", selection: $picked) {
                Text("Aus").tag(CloudModel?.none)
                ForEach(CloudModel.allCases) { Text($0.name).tag(Optional($0)) }
            }
            if let picked, !isOn {
                Link(destination: picked.keyPage) { Label("Schlüssel bei \(picked.company) anlegen", systemImage: "arrow.up.forward.square") }
                SecureField("API-Schlüssel hier einfügen", text: $key)
                    .textContentType(.password).autocorrectionDisabled().textInputAutocapitalization(.never)
                Button { Task { await check(picked) } } label: {
                    HStack { Text("Prüfen und einschalten"); if isChecking { Spacer(); ProgressView() } }
                }
                .disabled(key.trimmingCharacters(in: .whitespaces).count < 8 || isChecking)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(Palette.alert) }
        } header: {
            Text("Stärkeres Modell")
        } footer: {
            Text(explanation)
        }
        .onAppear { picked = store.cloud.model }
        .onChange(of: picked) { _, m in choose(m) }
        if isOn, let picked { options(picked) }
    }

    private var explanation: String {
        guard let picked else {
            return "Antwortet viel besser als Apple Intelligence und versteht auch Zeichnungen und Handschrift. Du brauchst einen eigenen API-Schlüssel mit Guthaben, jede Antwort kostet etwas."
        }
        var s = "An \(picked.company) gehen: deine Frage, der Chat davor, die Namen der freigegebenen Dateien und jede davon, die das Modell öffnet. Neben einer offenen Datei geht sie gleich ganz mit, die aufgeschlagene Seite auch als Bild, im Chat eines Fachs die zuletzt geänderten. Dazu deine offenen Termine und der Stundenplan der nächsten Tage. Verbindest du Moodle, auch die Namen deiner Kurse. Gesperrte Dateien nicht, auch keine Antworten daraus. Der Schlüssel bleibt im Schlüsselbund dieses Geräts."
        if !isOn, let now = store.cloud.model { s += " Bis dahin antwortet weiter \(now.name)." }
        return s
    }

    @ViewBuilder
    private func options(_ m: CloudModel) -> some View {
        Section {
            Picker("Höchstens im Monat", selection: Binding(get: { store.cloud.limit }, set: { store.cloud.limit = $0; store.cloud.save() })) {
                ForEach([2.0, 5, 10, 20], id: \.self) { Text("\(Int($0)) $").tag($0) }
            }
            Toggle("Handschrift damit lesen", isOn: Binding(get: { store.cloud.readsHandwriting }, set: { on in
                if on { isAskingToRead = true } else { store.setReadsHandwriting(false) }
            }))
            .alert("Handschrift mit \(m.name) lesen?", isPresented: $isAskingToRead) {
                Button("Einschalten") { store.setReadsHandwriting(true) }
                Button("Abbrechen", role: .cancel) {}
            } message: { Text(readingCosts(m)) }
            Button("Schlüssel löschen", role: .destructive) {
                KeyStore.save(nil, for: m)
                store.cloud.model = nil
                store.cloud.save()
                picked = nil
            }
        } footer: {
            let s = store.cloud.spending.thisMonth(Date())
            Text("Diesen Monat: \(s.answers == 1 ? "1 Antwort" : "\(s.answers) Antworten"), zusammen etwa \(dollars(s.dollars)) $. Das zählt die App selbst, die genaue Rechnung kommt von \(m.company). Handschrift bekommt höchstens die Hälfte des Limits.")
        }
    }

    private func readingCosts(_ m: CloudModel) -> String {
        let n = store.writtenPages
        return "Dann findet die Suche sie viel besser. Handgeschriebene Seiten gehen als Bild an \(m.company): "
            + (n == 0 ? "" : "jetzt \(n == 1 ? "1 Seite" : "\(n) Seiten") für etwa \(dollars(max(Double(n) * m.pageCost, 0.01))) $, ")
            + "später jede Seite, die du änderst und verlässt."
    }

    private func dollars(_ d: Double) -> String { d.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "de_DE"))) }

    /// Looking at another model does not switch off the one that works.
    private func choose(_ m: CloudModel?) {
        (key, problem) = ("", nil)
        guard store.cloud.model != m, m == nil || KeyStore.key(m!) != nil else { return }
        store.cloud.model = m
        store.cloud.save()
    }

    private func check(_ m: CloudModel) async {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        isChecking = true
        problem = nil
        let p = await CloudReader.check(model: m, key: k, transport: NetworkTransport())
        isChecking = false
        if let p { problem = p == .wrongKey ? "Der Schlüssel wird nicht angenommen. Hast du ihn ganz kopiert?" : p.text; return }
        guard KeyStore.save(k, for: m) else { problem = "Der Schlüssel ließ sich nicht sichern."; return }
        key = ""
        store.cloud.model = m
        store.cloud.save()
    }
}
