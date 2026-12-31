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
        c.timeoutIntervalForRequest = 150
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

    func spent(_ dollars: Double, answer: Bool) {
        guard dollars > 0 || answer else { return }
        cloud.spending.add(dollars, answer: answer, now: Date())
        cloud.save()
    }

    /// Turned on: pages that were read by the system are read again.
    func setReadsHandwriting(_ on: Bool) {
        cloud.readsHandwriting = on
        cloud.save()
        guard on, !isReadOnly else { return }
        for n in data.notes where n.isReadByAssistant {
            editNotebook(n.id, byStudent: false) { b in for i in b.pages.indices where !b.pages[i].handwriting.isEmpty { b.pages[i].needsReading = true } }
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

    func strongTutor(_ m: (model: CloudModel, key: String), history: [ChatMessage]) -> CloudTutor {
        CloudTutor(model: m.model, key: m.key, transport: NetworkTransport(), history: history, subjects: data.subjects,
                   picture: { [weak self] id, page in await self?.pageImage(id, page) },
                   onStep: { [weak self] s in Task { @MainActor in self?.answerStep = s } },
                   onCost: { [weak self] c in Task { @MainActor in self?.spent(c, answer: true) } })
    }
}

/// "Stärkeres Modell" in the answer settings: model, key, limit and handwriting.
struct StrongModelSection: View {
    @Environment(Store.self) private var store
    @State private var picked: CloudModel?
    @State private var key = ""
    @State private var isChecking = false
    @State private var problem: String?

    private var hasKey: Bool { picked.map { store.cloud.model == $0 } ?? false }

    var body: some View {
        Section {
            Picker("Modell", selection: $picked) {
                Text("Aus").tag(CloudModel?.none)
                ForEach(CloudModel.allCases) { Text($0.name).tag(Optional($0)) }
            }
            if let picked, !hasKey {
                SecureField("API-Schlüssel von \(picked.company)", text: $key)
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
            Text(picked.map { "Mit deinem eigenen Schlüssel. Zu jeder Frage gehen die Namen der freigegebenen Dateien und die Seiten, die das Modell öffnet, an \($0.company). Gesperrte Dateien nie. Der Schlüssel bleibt im Schlüsselbund dieses Geräts." }
                 ?? "Antwortet viel besser als Apple Intelligence und liest auch Zeichnungen und Handschrift. Du brauchst einen eigenen API-Schlüssel, und jede Antwort kostet etwas.")
        }
        .onAppear { picked = store.cloud.model }
        .onChange(of: picked) { _, m in
            key = ""; problem = nil
            guard store.cloud.model != m else { return }
            // Back to one whose key is here already.
            store.cloud.model = m.flatMap { KeyStore.key($0) == nil ? nil : $0 }
            store.cloud.save()
        }
        if hasKey, let picked {
            Section {
                Picker("Höchstens im Monat", selection: Binding(get: { store.cloud.limit }, set: { store.cloud.limit = $0; store.cloud.save() })) {
                    ForEach([2.0, 5, 10, 20], id: \.self) { Text("\(Int($0)) $").tag($0) }
                }
                Toggle("Handschrift damit lesen", isOn: Binding(get: { store.cloud.readsHandwriting }, set: { store.setReadsHandwriting($0) }))
                Button("Schlüssel löschen", role: .destructive) {
                    KeyStore.save(nil, for: picked)
                    store.cloud.model = nil
                    store.cloud.save()
                    self.picked = nil
                }
            } footer: {
                let s = store.cloud.spending.thisMonth(Date())
                Text("Diesen Monat: \(s.answers == 1 ? "1 Antwort" : "\(s.answers) Antworten"), etwa \(s.dollars.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "de_DE")))) $ (hier gezählt, die Rechnung kommt von \(picked.company)). Mit „Handschrift damit lesen“ geht jede handgeschriebene Seite nach dem Schreiben einmal dorthin. Dann findet die Suche sie besser.")
            }
        }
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
