import SwiftUI
import WohnflaecheCore

struct FlatView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let flatID: UUID
    @State private var editingFlat = false
    @State private var editingRoom: Room?
    @State private var scanning = false
    @State private var confirmDelete = false

    var body: some View {
        Group {
            if let flat = store.flat(flatID) {
                content(flat)
            } else {
                Text("Diese Wohnung gibt es nicht mehr.")
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.paper)
            }
        }
        .sheet(isPresented: $editingFlat) {
            if let flat = store.flat(flatID) { FlatEditor(flat: flat) }
        }
        .sheet(item: $editingRoom) { room in
            RoomEditor(flatID: flatID, room: room, isNew: !(store.flat(flatID)?.rooms.contains(where: { $0.id == room.id }) ?? false))
        }
        #if canImport(RoomPlan)
        .fullScreenCover(isPresented: $scanning) {
            ScanView { result in
                scanning = false
                guard let result else { return }
                let number = (store.flat(flatID)?.rooms.count ?? 0) + 1
                // Let the cover close before the editor sheet opens.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    editingRoom = Room(name: "Raum \(number)", kind: .wohnraum, shape: .polygon(result.polygon),
                                       source: .scan, ceilingHeight: result.ceilingHeight)
                }
            }
        }
        #endif
        .confirmationDialog("Wohnung löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Wohnung und alle Räume löschen", role: .destructive) {
                store.deleteFlat(flatID)
                dismiss()
            }
        } message: {
            Text("Das lässt sich nicht rückgängig machen.")
        }
    }

    private func content(_ flat: Flat) -> some View {
        let r = WoFlV.evaluate(flat)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(flat, r)
                if let c = r.contractArea, !flat.rooms.isEmpty {
                    MeasureBar(result: r, contract: c)
                        .frame(height: 64)
                        .padding(.top, 18)
                }
                verdict(flat, r)

                SectionHeader(title: "Räume", trailing: flat.rooms.isEmpty ? nil : "angerechnet")
                if flat.rooms.isEmpty {
                    Text("Noch keine Räume. Fang mit dem größten an.")
                        .font(.callout)
                        .foregroundStyle(Palette.muted)
                        .padding(.bottom, 10)
                } else {
                    Card {
                        ForEach(Array(flat.rooms.enumerated()), id: \.element.id) { i, room in
                            let rr = r.rooms[i]
                            NavigationLink(value: Route.room(flat: flat.id, room: room.id)) {
                                RoomRow(room: room, result: rr)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Bearbeiten") { editingRoom = room }
                                Button("Löschen", role: .destructive) { store.deleteRoom(room.id, in: flat.id) }
                            }
                            if room.id != flat.rooms.last?.id {
                                Divider().padding(.leading, 76)
                            }
                        }
                    }
                }
                addButtons(flat)

                if !flat.rooms.isEmpty {
                    NavigationLink(value: Route.report(flat.id)) {
                        HStack {
                            Image(systemName: "doc.text")
                            Text("Bericht als PDF").fontWeight(.semibold)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.muted)
                        }
                        .padding(16)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.rule, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.accent)
                    .padding(.top, 24)
                }

                Text("Keine Rechtsberatung. Die Berechnung folgt der Wohnflächenverordnung und ersetzt kein Aufmaß durch Sachverständige.")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 20)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .background(Palette.paper)
        .navigationTitle(flat.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Name, Adresse, Vertrag, Berechnung") { editingFlat = true }
                    Button("Wohnung löschen", role: .destructive) { confirmDelete = true }
                } label: {
                    Label("Mehr", systemImage: "ellipsis.circle")
                }
            }
        }
    }

    private func header(_ flat: Flat, _ r: FlatResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !flat.address.isEmpty {
                Text(flat.address).font(.subheadline).foregroundStyle(Palette.muted)
            }
            Text("Wohnfläche nach \(r.method.short)")
                .font(.caption.weight(.semibold))
                .tracking(0.9)
                .textCase(.uppercase)
                .foregroundStyle(Palette.muted)
                .padding(.top, 14)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.number(r.total))
                    .font(Typo.figure(56))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                Text("m²").font(Typo.figure(26)).foregroundStyle(Palette.muted)
            }
            if !flat.rooms.isEmpty {
                Text("\(Format.number(r.low)) bis \(Format.area(r.high)) mit Messgenauigkeit (±\(Format.area(r.tolerance)))")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                if let other = Wording.otherMethodLine(r) {
                    // Tapping opens the flat sheet, where the method is picked.
                    Button {
                        editingFlat = true
                    } label: {
                        Text(other + " Ändern ›")
                            .font(.footnote)
                            .foregroundStyle(Palette.accent)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            Button {
                editingFlat = true
            } label: {
                HStack(spacing: 6) {
                    Text("Laut Mietvertrag")
                        .foregroundStyle(Palette.muted)
                    Text(r.contractArea.map { Format.area($0) } ?? "eintragen")
                        .foregroundStyle(r.contractArea == nil ? Palette.accent : Palette.ink)
                        .monospacedDigit()
                    if let d = r.difference, let p = r.percent {
                        Text("· \(Format.signedArea(d)) (\(Format.signedPercent(p)))")
                            .foregroundStyle(r.verdict.isWarning ? Palette.warning : Palette.muted)
                            .monospacedDigit()
                    }
                }
                .font(.subheadline)
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
        }
    }

    @ViewBuilder
    private func verdict(_ flat: Flat, _ r: FlatResult) -> some View {
        if !flat.rooms.isEmpty && r.verdict != .noContract {
            HStack(alignment: .top, spacing: 12) {
                Rectangle()
                    .fill(r.verdict.isWarning ? Palette.warning : Palette.accent)
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 6) {
                    Text(r.verdict.title)
                        .font(Typo.heading)
                        .foregroundStyle(r.verdict.isWarning ? Palette.warning : Palette.ink)
                    if let o = r.overpayment {
                        OverpaymentBox(overpayment: o)
                            .padding(.vertical, 4)
                    } else if r.verdict == .moreThanTenPercentSmaller && flat.coldRent == nil {
                        Button("Kaltmiete eintragen: Wie viel zu viel gezahlt?") { editingFlat = true }
                            .font(.callout.weight(.semibold))
                            .padding(.vertical, 2)
                    }
                    Text(r.verdict.explanation(r))
                        .font(.callout)
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 20)
        }
    }

    private func addButtons(_ flat: Flat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if ScanSupport.isAvailable {
                    Button {
                        scanning = true
                    } label: {
                        Label("Raum scannen", systemImage: "viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button {
                    editingRoom = Room(name: "", kind: .wohnraum,
                                       shape: .rectangles([RectPiece(length: 0, width: 0)]), source: .manual)
                } label: {
                    Label(ScanSupport.isAvailable ? "Von Hand" : "Raum von Hand messen", systemImage: "ruler")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            if !ScanSupport.isAvailable {
                Text("Scannen geht nur auf iPhones und iPads mit LiDAR (iPhone Pro ab 12, iPad Pro ab 2020). Hier misst du von Hand; gerechnet wird genauso.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 14)
    }
}

/// Possibly overpaid Kaltmiete, conservative figure first. Information, not a claim.
private struct OverpaymentBox: View {
    let overpayment: Overpayment

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Möglicherweise zu viel gezahlte Kaltmiete")
                .font(.caption.weight(.semibold))
                .tracking(0.6)
                .textCase(.uppercase)
                .foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("mindestens").foregroundStyle(Palette.muted)
                Text(Format.euro(overpayment.monthlyConservative))
                    .font(Typo.figure(28))
                    .monospacedDigit()
                    .foregroundStyle(Palette.warning)
                Text("im Monat").foregroundStyle(Palette.muted)
            }
            .font(.callout)
            Text(details)
                .font(.footnote)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(Overpayment.caveat)
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.rule, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        let o = overpayment
        return "Bis zu \(Format.euro(o.threeYearsConservative, decimals: 0)) für die letzten drei Jahre. Gerechnet mit "
            + "\(Format.euro(o.coldRent)) Kaltmiete und der Obergrenze der Messgenauigkeit; mit der gemessenen Fläche "
            + "wären es \(Format.euro(o.monthlyMeasured)) im Monat."
    }
}

private struct RoomRow: View {
    let room: Room
    let result: RoomResult

    var body: some View {
        HStack(spacing: 14) {
            FloorSketch(shape: room.shape, slopes: room.slopes, showLabels: false, lineWidth: 1)
                .frame(width: 46, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(room.name)
                    .font(.body)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                Text("\(room.kind.label) · \(room.source.label)")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.area(result.counted))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(result.counted == 0 ? Palette.muted : Palette.ink)
                Text(Format.share(result.share))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(result.share < 0.999 ? Palette.accent : Palette.muted)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// A ruler showing the measured range against the contract figure and its 10 % line.
private struct MeasureBar: View {
    let result: FlatResult
    let contract: Double

    var body: some View {
        GeometryReader { geo in
            let lo = min(result.low, contract * 0.88) - 1
            let hi = max(result.high, contract) + 1.5
            let w = geo.size.width
            let x: (Double) -> CGFloat = { v in CGFloat((v - lo) / (hi - lo)) * w }
            let lineY: CGFloat = 26
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Palette.rule).frame(width: w, height: 1).offset(y: lineY)
                // Measured range.
                Rectangle()
                    .fill((result.verdict.isWarning ? Palette.warning : Palette.accent).opacity(0.22))
                    .frame(width: max(2, x(result.high) - x(result.low)), height: 12)
                    .offset(x: x(result.low), y: lineY - 6)
                Rectangle()
                    .fill(result.verdict.isWarning ? Palette.warning : Palette.accent)
                    .frame(width: 2, height: 20)
                    .offset(x: x(result.total) - 1, y: lineY - 10)
                Text("gemessen")
                    .font(.caption2)
                    .foregroundStyle(result.verdict.isWarning ? Palette.warning : Palette.accent)
                    .fixedSize()
                    .offset(x: x(result.total) - 24, y: 0)
                // Contract and the 10 % line.
                tick(at: x(contract), label: "Vertrag", lineY: lineY, dashed: false)
                tick(at: x(contract * 0.9), label: "−10 %", lineY: lineY, dashed: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gemessen \(Format.area(result.total)), Vertrag \(Format.area(contract))")
    }

    private func tick(at xPos: CGFloat, label: String, lineY: CGFloat, dashed: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: xPos, y: lineY - 8))
                p.addLine(to: CGPoint(x: xPos, y: lineY + 8))
            }
            .stroke(Palette.ink, style: StrokeStyle(lineWidth: 1, dash: dashed ? [2, 2] : []))
            Text(label)
                .font(.caption2)
                .foregroundStyle(Palette.muted)
                .fixedSize()
                .offset(x: xPos - 14, y: lineY + 12)
        }
    }
}
