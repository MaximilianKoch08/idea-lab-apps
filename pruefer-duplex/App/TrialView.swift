import SwiftUI
import PrueferCore

/// Hidden (long press on the version line): does the on-device model understand correct answers in own words?
/// For Max, hence English. Six correct answers hold 18 points; 18 wrong answers must not get credit.
struct TrialView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [OwnWordsTrial.Row] = []
    @State private var verdicts: [OwnWordsTrial.Verdict] = []
    @State private var current: String?
    @State private var work: Task<Void, Never>?
    /// For CI: starts at once and writes the report to Documents.
    var startsWithModel: Bool?
    private let trial = try? OwnWordsTrial()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Own-words test").font(.largeTitle.weight(.bold)).padding(.bottom, 8)
                Text("Six correct answers in plain words hold 18 points. The model has to find at least 14 and must not credit any of the 18 wrong answers. Keywords alone find 2.")
                Text("Model on this iPhone: \(String(describing: AppleFinder.availability))").font(.subheadline.weight(.semibold)).padding(.vertical, 14)
                if let current { HStack(spacing: 10) { ProgressView(); Text("Reading \(current)") }.padding(.bottom, 14) }
                if !rows.isEmpty { summary }
                Button(rows.isEmpty ? "Run with the model" : "Run again") { start(model: true) }.buttonStyle(TableButton())
                    .disabled(current != nil || AppleFinder.availability != .ready)
                Button("Run with keywords only") { start(model: false) }.buttonStyle(TableButton(kind: .outline)).disabled(current != nil).padding(.top, 10)
                if !rows.isEmpty, current == nil {
                    ShareLink("Share the result as text", item: OwnWordsTrial.report(rows, verdicts: verdicts, device: UIDevice.current.systemName + " " + UIDevice.current.systemVersion)).padding(.vertical, 16)
                }
                ForEach(rows) { Rule(); TrialRow(row: $0) }
            }
            .padding(22)
        }
        .foregroundStyle(Side.onCandidate).background(Side.candidate).tint(Side.onCandidate)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .task { if let startsWithModel { start(model: startsWithModel) } }
        .onDisappear { work?.cancel() }
    }

    private var summary: some View {
        let s = OwnWordsTrial.summary(rows)
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(s.hits) of \(OwnWordsTrial.total)").font(.system(size: 64, weight: .semibold, design: .serif)).monospacedDigit()
            Text(current != nil ? "Running" : s.passed ? "Passed" : "Not passed").font(.title3.weight(.bold)).foregroundStyle(s.passed || current != nil ? Side.onCandidate : Side.warning)
            Text("Wrong answers credited: \(s.wrongCredits). Quotes rejected: \(s.rejected). Errors: \(s.errors). Slowest answer: \(s.slowest, format: .number.precision(.fractionLength(1))) s")
            if !verdicts.isEmpty { Text("Errors judged right: \(verdicts.filter(\.isRight).count) of \(verdicts.count)") }
        }
        .padding(.bottom, 18)
    }

    private func start(model: Bool) {
        guard let trial else { return }
        rows = []; verdicts = []
        let finder = model ? AppleFinder.make() : nil
        work = Task {
            for i in trial.items {
                if Task.isCancelled { break }
                current = i.id
                rows.append(await trial.run(i, finder: finder))
            }
            if let finder, !Task.isCancelled { current = "eight error checks"; verdicts = await OwnWordsTrial.judge(with: finder) }
            current = nil
            #if DEBUG
            if startsWithModel == true {
                let text = "availability: \(AppleFinder.availability)\n" + OwnWordsTrial.report(rows, verdicts: verdicts, device: "simulator")
                try? text.write(to: URL.documentsDirectory.appending(path: "trialmodel.txt"), atomically: true, encoding: .utf8)
            }
            #endif
        }
    }
}

private struct TrialRow: View {
    let row: OwnWordsTrial.Row
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.item.topic + (row.item.isControl ? " (wrong answer)" : "")).font(.headline)
            Text(row.item.text).font(.subheadline).foregroundStyle(Side.onCandidateDim)
            if let e = row.error { Text("Error: \(e)").foregroundStyle(Side.warning) }
            ForEach(row.hits, id: \.id) { Text("Found: \(name($0.id)). Quote: \($0.quote)") }
            ForEach(row.missed) { Text("Missed: \($0.text)").foregroundStyle(Side.warning) }
            ForEach(row.extra, id: \.id) { Text("Credited but not expected: \(name($0.id)). Quote: \($0.quote)").foregroundStyle(Side.warning) }
            ForEach(Array(row.rejected.enumerated()), id: \.offset) { Text("Rejected, quote missing, empty or not confirmed: \($1.quote)") }
        }
        .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
    }
    private func name(_ id: String) -> String { row.item.question.punkte.first { $0.id == id }?.text ?? id }
}
