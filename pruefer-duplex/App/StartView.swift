import SwiftUI
import PrueferCore

struct StartView: View {
    @Environment(ExamStore.self) private var store
    @State private var showsTrial = false
    var availability = AppleFinder.availability

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Nehmen Sie Platz.").font(.examiner(.largeTitle)).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                        Text("Eine mündliche Prüfung, laut und im Gespräch. Wird Ihre Antwort falsch, gefährlich oder zu lang, fällt Ihnen der Prüfer ins Wort.")
                            .font(.examiner(.title3)).foregroundStyle(Side.onExaminer)
                        Text(UnderstandingText.examiner(availability) + " Keine Juristin und kein Arzt hat die Fälle geprüft.")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Side.onExaminerDim)
                            .padding(.top, 6)
                    }
                    .foregroundStyle(Side.onExaminer)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22).padding(.top, 44).padding(.bottom, 30)
                    .background(alignment: .bottom) { Side.examiner.padding(.top, -900) }

                    VStack(spacing: 0) {
                        ForEach(store.running) { RunningRow(exam: $0) }
                        SectionTitle("Welche Prüfung?")
                        ForEach(store.cases, id: \.id) { c in
                            Rule()
                            NavigationLink(value: c.id) { CaseRow(examCase: c) }.buttonStyle(.plain)
                        }
                        Rule()
                        if !store.finished.isEmpty {
                            SectionTitle("Abgelegt")
                            ForEach(store.finished) { e in
                                Rule()
                                NavigationLink(value: e) { FinishedRow(exam: e) }.buttonStyle(.plain)
                                    .contextMenu { Button("Löschen", role: .destructive) { store.delete(e) } }
                            }
                            Rule()
                        }
                        Text("Alles bleibt auf diesem iPhone. Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                            .font(.footnote).foregroundStyle(Side.onCandidateDim)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 28)
                            .contentShape(Rectangle())
                            // Hidden: the own-words test for the on-device model.
                            .onLongPressGesture(minimumDuration: 1.5) { showsTrial = true }
                    }
                    .padding(.horizontal, 22)
                }
            }
            .background(Side.candidate)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                if let c = store.cases.first(where: { $0.id == id }) { CaseView(examCase: c) }
            }
            .navigationDestination(for: SavedExam.self) { e in
                if e.state.ended { ResultView(exam: e) } else if let c = store.cases.first(where: { $0.id == e.caseID }) { CaseView(examCase: c, running: e) }
            }
            .sheet(isPresented: $showsTrial) { NavigationStack { TrialView() } }
        }
        .tint(Side.onCandidate)
    }
}

private struct CaseRow: View {
    let examCase: ExamCase
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(examCase.fach).font(.subheadline.weight(.semibold)).foregroundStyle(Side.onCandidateDim)
                Text(examCase.titel).font(.title2.weight(.bold))
                Text(examCase.pruefung).font(.subheadline).foregroundStyle(Side.onCandidateDim)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.right").font(.title3.weight(.semibold)).accessibilityHidden(true)
        }
        .foregroundStyle(Side.onCandidate).padding(.vertical, 18).contentShape(Rectangle())
    }
}

private struct RunningRow: View {
    let exam: SavedExam
    var body: some View {
        NavigationLink(value: exam) {
            HStack {
                Text("Prüfung fortsetzen: Frage \(exam.state.finished.count + 1)").font(.body.weight(.semibold))
                Spacer()
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }
            .foregroundStyle(Side.candidate).padding(16).background(Side.onCandidate)
        }
        .buttonStyle(.plain).padding(.top, 20)
    }
}

private struct FinishedRow: View {
    let exam: SavedExam
    var body: some View {
        if let engine = exam.engine {
            let g = engine.result().grade
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.examCase.titel).font(.body.weight(.semibold))
                    Text(exam.started, format: .dateTime.day().month(.wide).hour().minute()).font(.subheadline).foregroundStyle(Side.onCandidateDim)
                }
                Spacer()
                Text(engine.examCase.skala == .jura18 ? "\(g.value) P." : g.label).font(.title3.weight(.bold)).monospacedDigit()
            }
            .foregroundStyle(Side.onCandidate).padding(.vertical, 14).contentShape(Rectangle())
        }
    }
}
