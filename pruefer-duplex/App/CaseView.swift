import SwiftUI
import PrueferCore

/// The facts, read in peace before the exam starts.
struct CaseView: View {
    let examCase: ExamCase
    var running: SavedExam?
    @Environment(ExamStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mode") private var mode = ExamModel.Mode.speak.rawValue
    @State private var model: ExamModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(examCase.titel).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader).padding(.bottom, 16)
                FactsText(examCase: examCase)
                SectionTitle("Wie möchten Sie antworten?")
                Choice(title: "Sprechen", detail: "Der Prüfer hört zu und kann Sie jederzeit unterbrechen.", on: mode == "speak") { mode = "speak" }
                Choice(title: "Tippen", detail: "Leise, zum Beispiel in der Bibliothek. Der Prüfer spricht trotzdem.", on: mode == "type") { mode = "type" }
                Rule()
                SectionTitle("Was der Prüfer versteht")
                Text(UnderstandingText.status(AppleFinder.availability)).font(.body)
                Text(examCase.herkunft + " " + examCase.fachpruefung).font(.footnote).foregroundStyle(Side.onCandidateDim).padding(.top, 18)
            }
            .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 24)
        }
        .foregroundStyle(Side.onCandidate)
        .background(Side.candidate)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(running == nil ? "Prüfung beginnen" : "Fortsetzen", action: begin).buttonStyle(TableButton(kind: .onDark))
                .padding(.horizontal, 22).padding(.vertical, 14).background(Side.examiner.ignoresSafeArea())
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let running { Button("Verwerfen", role: .destructive) { store.delete(running); dismiss() } } }
        .fullScreenCover(item: $model) { m in ExamView(model: m) }
    }

    private func begin() {
        guard let engine = try? ExamEngine(examCase) else { return }
        let saved = running.flatMap { r in store.exams.first { $0 == r } } ?? SavedExam(caseID: examCase.id, state: engine.state)
        model = ExamModel(saved: saved, mode: .init(rawValue: mode) ?? .speak, store: store)
    }
}

extension ExamModel: Identifiable { nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) } }

struct FactsText: View {
    let examCase: ExamCase
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { ForEach(examCase.sachverhalt, id: \.self) { Text($0) } }
            .font(.body).lineSpacing(4).textSelection(.enabled)
    }
}

private struct Choice: View {
    let title, detail: String
    let on: Bool
    let pick: () -> Void
    var body: some View {
        Button(action: pick) {
            HStack(alignment: .top, spacing: 14) {
                Rectangle().fill(on ? Side.onCandidate : Side.rule).frame(width: on ? 6 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title3.weight(on ? .bold : .regular))
                    Text(detail).font(.subheadline).foregroundStyle(Side.onCandidateDim)
                }
                .padding(.vertical, 12)
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
        .overlay(alignment: .top) { Rule() }
    }
}

enum UnderstandingText {
    static let keywords = "Auf diesem iPhone sucht der Prüfer nur nach Fachbegriffen und Normen. Richtige Antworten in eigenen Worten kann er übersehen. Nennen Sie deshalb die Begriffe."
    /// Start screen: which examiner this phone has.
    static func examiner(_ a: AppleFinder.Availability) -> String {
        a == .ready
            ? "Hier prüft eine KI, keine echte Person: Das Sprachmodell dieses iPhones liest Ihre Antworten mit."
            : "Hier prüft ein Programm, keine echte Person. Auf diesem iPhone läuft es ohne KI-Modell und achtet nur auf Fachbegriffe und Normen."
    }
    static func status(_ a: AppleFinder.Availability) -> String {
        switch a {
        case .ready: "Das Sprachmodell dieses iPhones liest Ihre Antworten mit, auch in eigenen Worten. Es kann sich irren, deshalb zählen nur Punkte, die es mit Ihren Worten belegen kann."
        case .switchedOff: keywords + " Mit eingeschalteter Apple Intelligence liest zusätzlich ein Sprachmodell mit."
        case .downloading: keywords + " Das Sprachmodell wird von iOS noch geladen."
        default: keywords
        }
    }
}
