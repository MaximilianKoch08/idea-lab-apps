import SwiftUI
import VereinsprotokollCore

/// The screen on the table during the meeting: big, calm, one main button ("Nächster TOP").
struct RecordingView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let meetingID: UUID

    @State private var recorder = Recorder()
    @State private var currentIndex = 0
    @State private var confirmStop = false
    @State private var starting = false

    var body: some View {
        if let m = store.meeting(meetingID) {
            content(m)
                .navigationTitle(m.kind.isBoardMeeting ? "Sitzung aufnehmen" : "Versammlung aufnehmen")
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(recorder.isActive)
                .toolbar {
                    if recorder.isActive {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Beenden") { confirmStop = true }
                        }
                    }
                }
                .confirmationDialog("Aufnahme beenden?", isPresented: $confirmStop, titleVisibility: .visible) {
                    Button("Aufnahme beenden") { finish() }
                    Button("Weiter aufnehmen", role: .cancel) {}
                } message: {
                    Text("Danach erstellen Sie die Abschrift. Eine beendete Aufnahme lässt sich nicht fortsetzen.")
                }
                .onAppear {
                    if let demo = store.demoRecording, !recorder.isDemo {
                        recorder.showDemo(elapsed: demo.elapsed)
                        currentIndex = demo.index
                    }
                }
        }
    }

    private func content(_ m: Meeting) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                statusBlock
                if m.agenda.indices.contains(currentIndex) {
                    currentTop(m)
                }
                controls(m)
                if let notice = recorder.notice {
                    Text(notice)
                        .font(.callout)
                        .foregroundStyle(Palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(recorder.state == .idle
                     ? "Sagen Sie vor dem Start an, dass aufgenommen wird, und fragen Sie, ob alle einverstanden sind. Wenn jemand widerspricht, nehmen Sie nicht auf. Legen Sie das iPhone mitten auf den Tisch. Die Aufnahme bleibt auf diesem iPhone."
                     : "Der Bildschirm bleibt an. Sie können das iPhone trotzdem sperren, die Aufnahme läuft weiter. Sie bleibt auf diesem iPhone.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .readableColumn(620)
        }
    }

    // MARK: Parts

    private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(recorder.state == .recording ? Palette.recording : Palette.muted)
                    .frame(width: 10, height: 10)
                Text(statusText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(recorder.state == .recording ? Palette.recording : Palette.muted)
            }
            Text(GermanFormat.elapsed(recorder.elapsed))
                .font(.system(size: 56, weight: .light, design: .rounded).monospacedDigit())
                .foregroundStyle(Palette.ink)
                .accessibilityLabel("Aufnahmedauer \(GermanFormat.duration(recorder.elapsed))")
            LevelBar(level: recorder.level)
                .frame(height: 4)
                .opacity(recorder.state == .recording ? 1 : 0.3)
        }
    }

    private var statusText: String {
        switch recorder.state {
        case .idle: return "Bereit"
        case .recording: return "Aufnahme läuft"
        case .paused: return "Pausiert"
        case .finished: return "Beendet"
        }
    }

    private func currentTop(_ m: Meeting) -> some View {
        let item = m.agenda[currentIndex]
        let next = m.agenda.indices.contains(currentIndex + 1) ? m.agenda[currentIndex + 1] : nil
        return VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Jetzt: TOP \(item.number) von \(m.agenda.count)")
            Text(item.title)
                .font(.system(.title, design: .serif).weight(.semibold))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let next {
                Text("Danach: TOP \(next.number) \(next.title)")
                    .font(.callout)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Das ist der letzte Punkt der Tagesordnung.")
                    .font(.callout)
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.sheet, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.rule, lineWidth: 0.5))
    }

    @ViewBuilder
    private func controls(_ m: Meeting) -> some View {
        switch recorder.state {
        case .idle:
            Button {
                Task { await begin(m) }
            } label: {
                Label("Aufnahme starten", systemImage: "mic.fill")
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            .disabled(starting || m.agenda.isEmpty)
        case .recording, .paused:
            let hasNext = currentIndex + 1 < m.agenda.count
            Button {
                nextTop(m)
            } label: {
                VStack(spacing: 2) {
                    Text(hasNext ? "Nächster TOP" : "Letzter TOP erreicht")
                        .font(.title3.weight(.semibold))
                    if hasNext {
                        Text("weiter mit TOP \(m.agenda[currentIndex + 1].number)")
                            .font(.footnote)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 72)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!hasNext)

            HStack(spacing: 12) {
                Button {
                    recorder.state == .recording ? recorder.pause() : recorder.resume()
                } label: {
                    Label(recorder.state == .recording ? "Pause" : "Weiter",
                          systemImage: recorder.state == .recording ? "pause.fill" : "record.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)

                Button {
                    confirmStop = true
                } label: {
                    Label("Beenden", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(Palette.recording)
            }

            if currentIndex > 0 {
                Button("Zu früh getippt? Zurück zu TOP \(m.agenda[currentIndex - 1].number)") { undoTop(m) }
                    .font(.footnote)
            }
        case .finished:
            VStack(alignment: .leading, spacing: 10) {
                Text("Aufnahme gespeichert: \(GermanFormat.duration(recorder.elapsed)).")
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                Button {
                    dismiss()
                } label: {
                    Text("Zur Versammlung")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: Actions

    private func begin(_ m: Meeting) async {
        guard let first = m.agenda.first else { return }
        starting = true
        defer { starting = false }
        let fileName = Store.newRecordingFileName(for: m, now: store.now)
        Store.prepareRecordingsFolder()
        guard await recorder.start(url: Store.recordingURL(fileName)) else { return }
        currentIndex = 0
        let startedAt = store.now
        let meetingID = m.id
        recorder.onResumeAfterInterruption = { [store] at, paused in
            // Note the gap, and mark the current TOP again so the transcript after the gap lands right.
            store.edit(meetingID, immediately: true) { meeting in
                meeting.recording?.gaps.append(RecordingGap(atSeconds: at, pausedSeconds: paused))
                if let current = meeting.recording?.markers.last?.itemID {
                    meeting.recording?.markers.append(AgendaMarker(itemID: current, seconds: at))
                }
            }
        }
        store.edit(m.id, immediately: true) { meeting in
            // The previous recording is only deleted once this one has been stopped properly (see finish()).
            var previous: String? = nil
            if let old = meeting.recording, !old.audioDeleted, old.fileName != fileName {
                previous = old.replacesFileName ?? old.fileName
                if let older = old.replacesFileName, older != old.fileName {
                    // An earlier attempt that never finished: the oldest complete recording is kept.
                    try? FileManager.default.removeItem(at: Store.recordingURL(old.fileName))
                }
            }
            meeting.recording = RecordingInfo(fileName: fileName, startedAt: startedAt, duration: nil,
                                              markers: [AgendaMarker(itemID: first.id, seconds: 0)],
                                              replacesFileName: previous)
            // The protocol needs the real start time.
            meeting.beginn = Clock.time(of: startedAt)
            meeting.transcriptionState = .keine
        }
    }

    private func nextTop(_ m: Meeting) {
        guard currentIndex + 1 < m.agenda.count else { return }
        currentIndex += 1
        let marker = AgendaMarker(itemID: m.agenda[currentIndex].id, seconds: recorder.currentTime)
        if recorder.isDemo { return }
        // Saved at once: if the phone dies, the markers so far are kept.
        store.edit(m.id, immediately: true) { $0.recording?.markers.append(marker) }
    }

    private func undoTop(_ m: Meeting) {
        guard currentIndex > 0 else { return }
        currentIndex -= 1
        if recorder.isDemo { return }
        store.edit(m.id, immediately: true) { meeting in
            if let count = meeting.recording?.markers.count, count > 1 { meeting.recording?.markers.removeLast() }
        }
    }

    private func finish() {
        let duration = recorder.stop()
        if recorder.isDemo { return }
        guard duration > 0 else { return }
        var replaced: String?
        store.edit(meetingID, immediately: true) { meeting in
            meeting.recording?.duration = duration
            replaced = meeting.recording?.replacesFileName
            meeting.recording?.replacesFileName = nil
        }
        if let replaced { try? FileManager.default.removeItem(at: Store.recordingURL(replaced)) }
    }
}

/// A thin, calm level bar: shows that the microphone hears the room, without jumping around.
struct LevelBar: View {
    let level: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.rule)
                Capsule().fill(Palette.accent)
                    .frame(width: max(4, geo.size.width * level))
                    .animation(.easeOut(duration: 0.25), value: level)
            }
        }
        .accessibilityHidden(true)
    }
}
