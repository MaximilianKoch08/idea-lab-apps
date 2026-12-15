import SwiftUI
import UIKit
import VereinsprotokollCore

/// The protocol as it will be printed, with what is still missing above it, and the PDF to share.
struct ProtocolView: View {
    @Environment(Store.self) private var store
    let meetingID: UUID
    @Binding var path: [Route]

    @State private var pdfURL: URL?
    @State private var pdfProblem: String?
    @State private var copied = false

    var body: some View {
        if let m = store.meeting(meetingID) {
            content(m)
        } else {
            Text("Diese Versammlung gibt es nicht mehr.")
                .foregroundStyle(Palette.muted)
        }
    }

    private func content(_ m: Meeting) -> some View {
        let doc = MinutesRenderer.render(m)
        let hints = Pruefung.hinweise(m)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if hints.isEmpty {
                    Label("Alle Angaben sind da. Ausdrucken, lesen, unterschreiben.", systemImage: "checkmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(Palette.accent)
                } else {
                    hintsBox(hints, m)
                }
                if let pdfProblem {
                    Text(pdfProblem).font(.footnote).foregroundStyle(Palette.warning)
                }
                ProtocolSheet(doc: doc)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .readableColumn(720)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Protokoll")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.string = doc.plainText
                        copied = true
                    } label: {
                        Label("Als Text kopieren", systemImage: "doc.on.doc")
                    }
                } label: {
                    Label("Mehr", systemImage: "ellipsis.circle")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if let pdfURL {
                    ShareLink(item: pdfURL, preview: SharePreview(doc.title)) {
                        Label("PDF teilen", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .task(id: doc) {
            makePDF(doc, m)
        }
        .alert("Text kopiert", isPresented: $copied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Sie können das Protokoll jetzt in eine E-Mail oder ein Textdokument einfügen.")
        }
    }

    private func makePDF(_ doc: ProtocolDocument, _ m: Meeting) {
        let footer = "\(m.kind.protocolTitle) vom \(GermanFormat.shortDate(m.date))"
        do {
            pdfURL = try ProtocolPDF.write(doc, footer: footer)
            pdfProblem = nil
        } catch {
            pdfURL = nil
            pdfProblem = "Das PDF ließ sich nicht erstellen (\(error.localizedDescription))."
        }
    }

    private func hintsBox(_ hints: [Pruefhinweis], _ m: Meeting) -> some View {
        let missing = hints.filter { $0.schwere == .fehlt }
        let check = hints.filter { $0.schwere == .pruefen }
        return VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Vor dem Unterschreiben")
            if !missing.isEmpty {
                Text(missing.count == 1 ? "1 Angabe fehlt" : "\(missing.count) Angaben fehlen")
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                ForEach(missing) { hint in hintRow(hint, m, symbol: "circle") }
            }
            if !check.isEmpty {
                Text("Bitte prüfen")
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                    .padding(.top, missing.isEmpty ? 0 : 6)
                ForEach(check) { hint in hintRow(hint, m, symbol: "exclamationmark.circle") }
            }
            Text("Sie können das PDF trotzdem teilen, etwa als Entwurf für den Vorstand.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func hintRow(_ hint: Pruefhinweis, _ m: Meeting, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol)
                    .font(.footnote)
                    .foregroundStyle(hint.schwere == .fehlt ? Palette.muted : Palette.warning)
                Text(hint.text)
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hint.id == "ende", let end = m.suggestedEnde {
                Button("\(end.text) eintragen") {
                    store.edit(m.id, immediately: true) { $0.ende = end }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.leading, 22)
            } else if let item = hint.itemID {
                Button("Zu TOP \(m.item(item)?.number ?? 0)") {
                    path.append(.review(meeting: m.id, item: item))
                }
                .font(.subheadline)
                .padding(.leading, 22)
            }
        }
    }
}

/// The protocol as a sheet of paper: left-aligned, serif, the way it is printed.
struct ProtocolSheet: View {
    let doc: ProtocolDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(doc.blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.sheet)
        .overlay(Rectangle().stroke(Palette.sheetEdge, lineWidth: 0.5))
    }

    @ViewBuilder
    private func blockView(_ block: ProtocolBlock) -> some View {
        switch block {
        case .title(let t):
            Eyebrow(text: t)
                .padding(.bottom, 4)
        case .subtitle(let t):
            Text(t)
                .font(Typo.documentTitle)
                .foregroundStyle(Palette.ink)
                .padding(.bottom, 12)
            Rectangle().fill(Palette.ink).frame(height: 0.8)
                .padding(.bottom, 12)
        case .facts(let facts):
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(facts, id: \.label) { f in
                    GridRow {
                        Text(f.label)
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                        Text(f.value)
                            .font(Typo.document)
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.bottom, 14)
        case .heading(let h):
            VStack(alignment: .leading, spacing: 4) {
                Text(h.uppercased())
                    .font(.caption.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(Palette.ink)
                Rectangle().fill(Palette.rule).frame(height: 0.5)
            }
            .padding(.top, 12)
            .padding(.bottom, 8)
        case .agendaList(let items):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(items, id: \.self) { Text($0).font(Typo.document).foregroundStyle(Palette.ink) }
            }
            .padding(.bottom, 8)
        case .topHeading(let n, let title):
            Text("TOP \(n)  \(title)")
                .font(Typo.documentHeading)
                .foregroundStyle(Palette.ink)
                .padding(.top, 10)
                .padding(.bottom, 4)
        case .paragraph(let p):
            Text(p)
                .font(Typo.document)
                .foregroundStyle(Palette.ink)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
        case .resolution(let r):
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(Palette.muted).frame(width: 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.kindLabel.uppercased())
                        .font(.caption2.weight(.semibold))
                        .tracking(0.6)
                        .foregroundStyle(Palette.muted)
                    Text(r.antrag)
                        .font(Typo.document)
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(r.voteLine)
                        .font(Typo.document.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(r.extraLines, id: \.self) { line in
                        Text(line).font(.footnote.italic()).foregroundStyle(Palette.muted)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 10)
        case .closing(let c):
            Text(c)
                .font(Typo.document)
                .foregroundStyle(Palette.ink)
                .padding(.top, 8)
        case .signatures(let sigs):
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    ForEach(sigs, id: \.role) { signature($0).frame(minWidth: 200) }
                }
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(sigs, id: \.role) { signature($0) }
                }
            }
            .padding(.top, 40)
        }
    }

    private func signature(_ s: ProtocolSignature) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Rectangle().fill(Palette.ink).frame(height: 0.6)
            Text("Ort, Datum, Unterschrift").font(.caption2).foregroundStyle(Palette.muted)
            Text(s.role).font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
            if !s.name.isEmpty { Text(s.name).font(.footnote).foregroundStyle(Palette.ink) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
