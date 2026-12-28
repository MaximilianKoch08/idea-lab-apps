import AVFoundation
import SwiftUI
import PrueferCore

/// The table. Above the edge the examiner, below it the candidate.
struct ExamView: View {
    @Bindable var model: ExamModel
    /// For pictures: shows the state as it is, nothing runs.
    var frozen = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsFacts = false
    @FocusState private var typing: Bool

    private var share: CGFloat {
        if reduceMotion || typeSize.isAccessibilitySize { return typing ? 0.4 : model.phase == .paused ? 0.36 : typeSize.isAccessibilitySize ? 0.56 : 0.5 }
        switch model.phase {
        case .listening: return typing ? 0.42 : 0.4
        case .considering: return 0.48
        case .paused: return 0.42
        case .examiner where model.cutIn: return 0.7
        default: return 0.6
        }
    }
    private var ground: Color { model.cutIn ? Side.cut : Side.examiner }

    var body: some View {
        if model.phase == .over {
            NavigationStack { ResultView(exam: model.saved, close: { dismiss() }) }.tint(Side.onCandidate)
        } else {
            GeometryReader { g in
                VStack(spacing: 0) {
                    examiner.frame(height: g.size.height * share)
                    VoiceEdge(level: model.phase == .listening && model.mode == .speak ? model.level : 0, color: ground).background(Side.candidate)
                    candidate.frame(maxHeight: .infinity).background(Side.candidate).clipped()
                }
            }
            .background { VStack(spacing: 0) { ground; Side.candidate }.ignoresSafeArea() }
            .sheet(isPresented: $showsFacts) {
                ScrollView { FactsText(examCase: model.examCase).padding(22).padding(.top, 12) }
                    .foregroundStyle(Side.onCandidate).presentationBackground(Side.candidate).presentationDetents([.medium, .large])
            }
            .onAppear { if !frozen { model.start() } else if model.mode == .type { typing = true } }
            .onDisappear { model.leave(); keepAwake(false) }
            // Nobody touches the screen while speaking. Without this the phone locks in the middle of an answer.
            .onChange(of: model.phase, initial: true) { _, p in keepAwake(p != .paused && p != .over) }
            .onChange(of: scenePhase) { _, p in if p == .background { model.pause() } }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { n in
                if n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue { model.pause() }
            }
            .onChange(of: model.phase) { _, p in typing = p == .listening && model.mode == .type }
        }
    }

    private func keepAwake(_ on: Bool) { UIApplication.shared.isIdleTimerDisabled = on && !frozen }

    // MARK: The examiner's side

    private var examiner: some View {
        VStack(alignment: .leading, spacing: 0) {
            // With the keyboard up there is only room for the question.
            if !typing { Panel(seats: model.examCase.sitze, speaker: model.examCase.sprecher) }
            HStack {
                Text(model.cutIn ? "Unterbrechung, Frage \(model.questionNumber)" : "Frage \(model.questionNumber)").font(.subheadline.weight(.semibold))
                Spacer()
                if typing { Button { model.switchMode() } label: { Image(systemName: "mic.fill").frame(width: 44, height: 44) }.accessibilityLabel("Sprechen") }
                Button { showsFacts = true } label: { Image(systemName: "doc.text").frame(width: 44, height: 44) }.accessibilityLabel("Sachverhalt lesen")
                Button { model.pause() } label: { Image(systemName: "pause.fill").frame(width: 44, height: 44) }.accessibilityLabel("Prüfung anhalten")
            }
            .foregroundStyle(Side.onExaminer).padding(.top, 4)
            // Labels, not content: the room belongs to the question.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            Spacer(minLength: 4)
            // The whole question has to be readable at once: as large as fits, never cut without a sign that there is more.
            ViewThatFits(in: .vertical) {
                line(model.phase == .listening ? .title3 : model.cutIn && !typeSize.isAccessibilitySize ? .largeTitle : .title)
                line(.title3)
                line(.body)
                line(.body).dynamicTypeSize(...DynamicTypeSize.accessibility2)
                line(.body).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                ScrollView { line(.body).dynamicTypeSize(...DynamicTypeSize.accessibility1) }
                    .defaultScrollAnchor(typeSize.isAccessibilitySize ? .top : .bottom).scrollIndicators(.visible).scrollIndicatorsFlash(onAppear: true)
            }
            .accessibilityLabel("Prüfer: " + model.line)
        }
        .padding(.horizontal, 22).padding(.bottom, 16)
        .background(ground)
    }

    private func line(_ style: Font.TextStyle) -> some View {
        Text(model.line).font(.examiner(style)).fontWeight(.medium)
            .foregroundStyle(Side.onExaminer).frame(maxWidth: .infinity, alignment: .leading)
            .contentTransition(.opacity).textSelection(.enabled)
    }

    // MARK: The candidate's side

    private var candidate: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let n = model.notice { Text(n).font(.footnote).foregroundStyle(Side.onCandidateDim) }
            switch model.phase {
            case .paused: ScrollView { paused }.scrollBounceBehavior(.basedOnSize).dynamicTypeSize(...DynamicTypeSize.accessibility2)
            case .listening where model.mode == .type: typed
            default: words
            }
            Spacer(minLength: 0)
            if model.phase != .paused { controls }
        }
        .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 10)
        .foregroundStyle(Side.onCandidate)
    }

    @ViewBuilder private var words: some View {
        if model.phase == .examiner, let cut = model.cutOff {
            // The sentence ends where the examiner came in.
            Text(tail(of: cut) + " –").font(.title3).fixedSize(horizontal: false, vertical: true)
               .accessibilityLabel("Sie wurden unterbrochen bei: " + cut)
        } else if model.phase == .preparing {
            ProgressView().tint(Side.onCandidate)
        } else {
            // Starts right below the edge; a long answer scrolls with the newest words in view.
            let said = Text(shown).font(.title3).foregroundStyle(model.heard.isEmpty ? Side.onCandidateDim : Side.onCandidate)
                .frame(maxWidth: .infinity, alignment: .leading)
            ViewThatFits(in: .vertical) {
                said
                ScrollView { said }.defaultScrollAnchor(.bottom)
            }
        }
    }
    private func tail(of cut: String) -> String {
        let words = cut.split(separator: " "), keep = typeSize.isAccessibilitySize ? 5 : 14
        return (words.count > keep ? "… " : "") + words.suffix(keep).joined(separator: " ")
    }
    private var shown: String {
        switch model.phase {
        case .listening: model.heard.isEmpty ? "Sie haben das Wort." : model.heard
        case .considering: model.mode == .type || model.heard.isEmpty ? "Der Prüfer denkt nach." : model.heard
        default: "Der Prüfer spricht."
        }
    }

    private var typed: some View {
        TextField("Ihre Antwort", text: $model.draft, prompt: Text("Sie haben das Wort.").foregroundStyle(Side.onCandidateDim), axis: .vertical)
            .font(.title3).focused($typing).lineLimit(1...4).tint(Side.warning)
    }

    private var paused: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let p = model.problem {
                Text(p == .nobodyThere ? "Sind Sie noch da?" : "Ich verstehe Sie nicht.").font(.title2.weight(.bold))
                Text(p.text + " Der Prüfer wiederholt seine Frage.").font(.body)
                Button("Noch einmal versuchen") { model.resume() }.buttonStyle(TableButton())
                Button("Tippen") { model.typeInstead() }.buttonStyle(TableButton(kind: .outline))
            } else {
                Text("Die Prüfung ruht.").font(.title2.weight(.bold))
                Text("Ihr Stand ist gespeichert. Beim Fortsetzen wiederholt der Prüfer seine letzte Frage.").font(.body)
                Button("Fortsetzen") { model.resume() }.buttonStyle(TableButton())
            }
            Button("Prüfungsraum verlassen") { model.leave(); dismiss() }.buttonStyle(TableButton(kind: .outline))
        }
    }

    @ViewBuilder private var controls: some View {
        Group {
            switch model.phase {
            case .examiner: Button("Gleich antworten") { model.skipVoice() }.buttonStyle(TableButton(kind: .outline))
            case .listening where typing:
                HStack(spacing: 10) { dontKnow; done }
            case .listening:
                done
                HStack(spacing: 10) { dontKnow; switchMode }
            default: EmptyView()
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
    private var done: some View {
        Button("Fertig") { model.finishAnswer() }.buttonStyle(TableButton()).disabled(model.mode == .type && model.draft.isEmpty)
    }
    private var dontKnow: some View { Button("Weiß ich nicht") { model.giveUp() }.buttonStyle(TableButton(kind: .outline)) }
    private var switchMode: some View {
        let speaks = model.mode == .speak
        return Button { model.switchMode() } label: {
            if typeSize.isAccessibilitySize { Image(systemName: speaks ? "keyboard" : "mic.fill") }
            else { Label(speaks ? "Tippen" : "Sprechen", systemImage: speaks ? "keyboard" : "mic.fill") }
        }
        .buttonStyle(TableButton(kind: .outline)).accessibilityLabel(speaks ? "Tippen" : "Sprechen")
    }
}

/// Who sits at the table. Only one of them speaks in this version.
struct Panel: View {
    let seats: [String]
    let speaker: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        if typeSize.isAccessibilitySize {
            Text(seats[speaker]).font(.caption.weight(.bold)).foregroundStyle(Side.onExaminer)
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(seats.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 6) {
                        Rectangle().frame(height: i == speaker ? 4 : 1)
                        Text(seats[i]).font(.caption.weight(i == speaker ? .bold : .regular)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(i == speaker ? Side.onExaminer : Side.onExaminerDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityElement().accessibilityLabel("Es prüft: \(seats[speaker])")
        }
    }
}

/// The edge of the table moves with the candidate's voice, so one can see that it is being heard.
struct VoiceEdge: View {
    let level: Float
    let color: Color
    var body: some View {
        Canvas { c, size in
            let n = 48, w = size.width / CGFloat(n)
            for i in 0..<n {
                // Louder in the middle, uneven like speech, but steady from frame to frame.
                let x = Double(i) / Double(n - 1)
                let uneven: Double = 0.55 + 0.45 * abs(sin(Double(i) * 2.4))
                let loud: Double = sin(x * .pi) * uneven * Double(level)
                let bar = CGRect(x: CGFloat(i) * w, y: 0, width: w + 0.5, height: 2 + (size.height - 2) * CGFloat(loud))
                c.fill(Path(bar), with: .color(color))
            }
        }
        .frame(height: 26).animation(.linear(duration: 0.2), value: level).accessibilityHidden(true)
    }
}
