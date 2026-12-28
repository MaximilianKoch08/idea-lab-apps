import SwiftUI
import PrueferCore

struct ResultView: View {
    let exam: SavedExam
    var close: (() -> Void)?
    @Environment(ExamStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var asksDelete = false
    /// The bar is forced dark for light text; its colour must still be the one of the header below it.
    private var bar: Color { Color(uiColor: UIColor(Side.examiner).resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))) }

    var body: some View {
        if let engine = exam.engine { content(engine.examCase, engine.result()) }
        else { Text("Diese Prüfung lässt sich nicht mehr öffnen.") }
    }

    private func content(_ c: ExamCase, _ r: ExamResult) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .lastTextBaseline, spacing: 14) {
                        Text("\(r.grade.value)").font(.system(size: 112, weight: .semibold, design: .serif)).monospacedDigit()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.grade.level).font(.examiner(.title)).fontWeight(.semibold)
                            Text(c.skala == .jura18 ? "von 18 Punkten" : "auf der Skala 1 bis 5").font(.subheadline).foregroundStyle(Side.onExaminerDim)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    GradeScale(scale: c.skala, value: r.grade.value)
                    Text(r.grade.passed ? "Bestanden." : "Nicht bestanden.").font(.headline)
                    Text((exam.readByModel > 0 ? "Übungsnote einer KI." : "Übungsnote eines Programms.") + " Die Umrechnung in Punkte ist unsere eigene, keine amtliche.").font(.footnote).foregroundStyle(Side.onExaminerDim)
                }
                .foregroundStyle(Side.onExaminer).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.bottom, 24)
                .background { Side.examiner.padding(.top, -900) }

                VStack(alignment: .leading, spacing: 0) {
                    if exam.keywordsOnly > 0 {
                        Text(exam.readByModel == 0
                             ? "Der Prüfer hat nur nach Fachbegriffen gesucht. Was Sie richtig, aber in eigenen Worten gesagt haben, fehlt hier vielleicht."
                             : "\(exam.keywordsOnly) von \(exam.keywordsOnly + exam.readByModel) Antworten wurden nur nach Fachbegriffen bewertet.")
                            .font(.subheadline).padding(.top, 20)
                    }
                    if !r.weakSpots.isEmpty {
                        SectionTitle("Was Sie Punkte gekostet hat")
                        ForEach(Array(r.weakSpots.prefix(5).enumerated()), id: \.offset) { i, s in Rule(); WeakRow(number: i + 1, spot: s) }
                        if r.weakSpots.count > 5 {
                            Rule()
                            DisclosureGroup("\(r.weakSpots.count - 5) weitere") {
                                ForEach(Array(r.weakSpots.dropFirst(5).enumerated()), id: \.offset) { i, s in WeakRow(number: i + 6, spot: s) }
                            }
                            .padding(.vertical, 14)
                        }
                        Rule()
                    }
                    SectionTitle("Frage für Frage")
                    ForEach(r.sheets, id: \.questionID) { Rule(); SheetRow(sheet: $0, examCase: c) }
                    Rule()
                    SectionTitle("Protokoll")
                    Transcript(state: exam.state)
                    Button("Prüfung löschen", role: .destructive) { asksDelete = true }.buttonStyle(TableButton(kind: .outline)).padding(.vertical, 32)
                }
                .padding(.horizontal, 22).foregroundStyle(Side.onCandidate)
            }
        }
        .background(Side.candidate)
        .toolbarBackground(bar, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar).toolbarColorScheme(.dark, for: .navigationBar)
        .navigationTitle(c.titel).navigationBarTitleDisplayMode(.inline)
        .toolbar { if let close { ToolbarItem(placement: .confirmationAction) { Button("Fertig", action: close) } } }
        .confirmationDialog("Note und Protokoll löschen?", isPresented: $asksDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { store.delete(exam); if let close { close() } else { dismiss() } }
        }
    }
}

/// The whole official scale, with the steps where the word changes.
private struct GradeScale: View {
    let scale: ExamCase.Scale
    let value: Int
    var body: some View {
        let all = scale == .jura18 ? Array(0...18) : Array(1...5)
        let marked = scale == .jura18 ? [0, 4, 7, 10, 13, 16, 18] : all
        let passed: (Int) -> Bool = { scale == .jura18 ? $0 >= 4 : $0 <= 4 }
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(all, id: \.self) { n in
                VStack(spacing: 5) {
                    Rectangle().fill(n == value ? Side.onExaminer : Side.onExaminerDim.opacity(passed(n) ? 0.6 : 0.28)).frame(height: n == value ? 34 : 12)
                    Text(marked.contains(n) || n == value ? "\(n)" : " ").font(.caption2.weight(n == value ? .bold : .regular)).monospacedDigit().fixedSize()
                        .foregroundStyle(n == value ? Side.onExaminer : Side.onExaminerDim)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityHidden(true)
    }
}

private struct WeakRow: View {
    let number: Int
    let spot: WeakSpot
    private var kind: String {
        switch spot.kind {
        case .dangerous: "Gefährlich"
        case .wrongNorm: "Falsche Norm"
        case .wrong: "Falsch"
        case .missing: "Nicht genannt"
        case .onlyWithHelp: "Erst auf Nachfrage"
        case .rambling: "Abgeschweift"
        case .noThesis: "Kein Obersatz"
        }
    }
    private var severe: Bool { [.dangerous, .wrong, .wrongNorm].contains(spot.kind) }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(number)").font(.examiner(.title2)).monospacedDigit().frame(minWidth: 20, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(spot.text).font(.body.weight(.semibold))
                Text("\(Text(kind).foregroundStyle(severe ? Side.warning : Side.onCandidateDim).fontWeight(.semibold)), \(spot.topic)")
                    .font(.subheadline).foregroundStyle(Side.onCandidateDim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).accessibilityElement(children: .combine)
    }
}

private struct SheetRow: View {
    let sheet: ExamResult.Sheet
    let examCase: ExamCase
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 14) {
                list("Genannt", sheet.named); list("Erst auf Nachfrage", sheet.withHelp); list("Nicht genannt", sheet.missing)
                VStack(alignment: .leading, spacing: 4) {
                    Text("So könnte es klingen").font(.subheadline.weight(.semibold)).foregroundStyle(Side.onCandidateDim)
                    Text(sheet.modelAnswer).font(.examiner(.body))
                }
                ForEach(sheet.sources.compactMap { examCase.quellen[$0] }, id: \.url) { s in
                    if let url = URL(string: s.url) { Link(destination: url) { Text(s.label + (s.geprueft ? "" : " (nicht abgeglichen)")).underline().multilineTextAlignment(.leading) }.font(.footnote) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(sheet.topic).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer()
                Text(sheet.share, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(Side.onCandidateDim)
            }
        }
        .padding(.vertical, 14).tint(Side.onCandidate)
    }
    @ViewBuilder private func list(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Side.onCandidateDim)
                ForEach(items, id: \.self) { Text($0) }
            }
        }
    }
}

private struct Transcript: View {
    let state: ExamState
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(state.finished.flatMap(\.turns).enumerated()), id: \.offset) { _, t in
                VStack(alignment: .leading, spacing: 6) {
                    Text(t.examiner).font(.examiner(.body)).fontWeight(.semibold)
                    Text(t.candidate.isEmpty ? "(keine Antwort)" : t.candidate).foregroundStyle(Side.onCandidateDim).padding(.leading, 14)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }
}
