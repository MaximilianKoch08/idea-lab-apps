import SwiftUI
import WohnflaecheCore

/// One room: the plan with its measurements, then line by line how much of it counts.
struct RoomDetailView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let flatID: UUID
    let roomID: UUID
    @State private var editing = false
    @State private var confirmDelete = false

    private var room: Room? { store.flat(flatID)?.rooms.first { $0.id == roomID } }

    var body: some View {
        Group {
            if let room {
                content(room)
            } else {
                Text("Diesen Raum gibt es nicht mehr.")
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.paper)
            }
        }
        .sheet(isPresented: $editing) {
            if let room { RoomEditor(flatID: flatID, room: room, isNew: false) }
        }
        .confirmationDialog("Raum löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                store.deleteRoom(roomID, in: flatID)
                dismiss()
            }
        }
    }

    private func content(_ room: Room) -> some View {
        let r = WoFlV.evaluate(room, method: store.flat(flatID)?.method ?? .woflv)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(room.kind.label) · \(room.source == .scan ? "gescannt" : "von Hand gemessen")")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Format.number(r.counted))
                        .font(Typo.figure(48))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                    Text("m²").font(Typo.figure(22)).foregroundStyle(Palette.muted)
                    Spacer()
                    Text("zählt \(Format.share(r.share))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(r.share < 0.999 ? Palette.accent : Palette.muted)
                }
                .padding(.top, 8)

                Card {
                    VStack(alignment: .center, spacing: 10) {
                        // Centred and capped, so on iPad the plan does not hug the left edge of a wide card.
                        FloorSketch(shape: room.shape, slopes: room.slopes, centered: true)
                            .frame(maxWidth: 520)
                            .frame(height: 260)
                        if !room.slopes.isEmpty { SlopeLegend() }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(12)
                }
                .padding(.top, 16)

                SectionHeader(title: "So wird gerechnet")
                Card {
                    ForEach(Array(r.lines.enumerated()), id: \.offset) { _, line in
                        lineRow(line)
                        Divider().padding(.leading, 14)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text("Angerechnet").fontWeight(.semibold)
                        Spacer()
                        Text(Format.area(r.counted)).fontWeight(.semibold).monospacedDigit()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }

                if let h = room.ceilingHeight {
                    Text("Raumhöhe \(Format.length(h))\(room.source == .scan ? " (gescannt)" : "").")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .padding(.top, 12)
                }
                if room.source == .scan {
                    Text("Der Scan misst auf etwa 2 % genau. Dachschrägen erkennt er nicht: die trägst du unter „Bearbeiten“ ein.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .background(Palette.paper)
        .navigationTitle(room.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Bearbeiten") { editing = true }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Raum löschen", role: .destructive) { confirmDelete = true }
            }
        }
    }

    private func lineRow(_ line: BreakdownLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.label)
                    .foregroundStyle(line.applied ? Palette.ink : Palette.muted)
                if let d = line.detail {
                    Text(d).font(.caption).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 8)
            Text(line.applied ? (line.label == "Grundfläche" ? Format.area(line.amount) : Format.signedArea(line.amount)) : "–")
                .monospacedDigit()
                .foregroundStyle(line.applied ? Palette.ink : Palette.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
