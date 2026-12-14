import SwiftUI
import WohnflaecheCore

enum Route: Hashable {
    case flat(UUID)
    case room(flat: UUID, room: UUID)
    case report(UUID)
}

struct HomeView: View {
    @Environment(Store.self) private var store
    @Binding var path: [Route]
    @State private var newFlat = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if store.data.flats.isEmpty {
                    FirstLaunchCard(path: $path)
                        .padding(.top, 8)
                } else {
                    SectionHeader(title: store.data.flats.count == 1 ? "1 Wohnung" : "\(store.data.flats.count) Wohnungen")
                    VStack(spacing: 10) {
                        ForEach(store.data.flats) { flat in
                            NavigationLink(value: Route.flat(flat.id)) {
                                FlatRow(flat: flat)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.paper)
        .navigationTitle("Wohnungen")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if !store.data.flats.isEmpty && !store.isSample {
                    Button { newFlat = true } label: { Label("Wohnung anlegen", systemImage: "plus") }
                }
            }
        }
        .sheet(isPresented: $newFlat) {
            FlatEditor(flat: nil) { id in path.append(.flat(id)) }
        }
    }
}

private struct FlatRow: View {
    let flat: Flat

    var body: some View {
        let r = WoFlV.evaluate(flat)
        Card {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(flat.name)
                        .font(Typo.heading)
                        .foregroundStyle(Palette.ink)
                    if !flat.address.isEmpty {
                        Text(flat.address).font(.subheadline).foregroundStyle(Palette.muted)
                    }
                    Text(summary(r))
                        .font(.footnote)
                        .foregroundStyle(r.verdict.isWarning ? Palette.warning : Palette.muted)
                        .padding(.top, 4)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.area(r.total))
                        .font(Typo.figure(22))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                    if let c = r.contractArea {
                        Text("Vertrag \(Format.area(c))").font(.caption).foregroundStyle(Palette.muted)
                    }
                }
            }
            .padding(16)
        }
    }

    private func summary(_ r: FlatResult) -> String {
        let rooms = flat.rooms.count == 1 ? "1 Raum" : "\(flat.rooms.count) Räume"
        if flat.rooms.isEmpty { return "Noch keine Räume gemessen" }
        if r.verdict == .noContract { return rooms }
        return "\(rooms) · \(r.verdict.title)"
    }
}

/// First launch: one question and one field, straight from the contract to the first room.
private struct FirstLaunchCard: View {
    @Environment(Store.self) private var store
    @Binding var path: [Route]
    @State private var contractText = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlanIllustration()
                .frame(height: 150)
                .padding(.bottom, 20)

            Text("Wie groß ist deine Wohnung wirklich?")
                .font(Typo.title)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Unter Dachschrägen, auf dem Balkon und neben dem Schornstein zählt weniger, als viele Mietverträge "
                + "angeben. Miete, Mieterhöhung und Nebenkosten hängen an der echten Fläche.")
                .font(.callout)
                .foregroundStyle(Palette.muted)
                .padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Im Mietvertrag steht")
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        TextField("78", text: $contractText)
                            .font(Typo.figure(34))
                            .keyboardType(.decimalPad)
                            .focused($focused)
                            .frame(maxWidth: 140)
                        Text("m²").font(Typo.figure(22)).foregroundStyle(Palette.muted)
                        Spacer()
                    }
                    Divider()
                    Button {
                        let id = store.addFlat(name: "Meine Wohnung", contractArea: Format.parse(contractText))
                        focused = false
                        path.append(.flat(id))
                    } label: {
                        Text("Nachmessen")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text(ScanSupport.isAvailable
                         ? "Dein Gerät hat LiDAR: Räume werden gescannt, Dachschrägen trägst du nach."
                         : "Dieses Gerät hat keinen LiDAR-Scanner. Du misst mit Zollstock oder Laser, die App rechnet nach WoFlV.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .padding(.top, 22)

            Button("Erst ein Beispiel ansehen") { store.loadSample() }
                .font(.subheadline)
                .padding(.top, 18)

            Text("Alles bleibt auf diesem Gerät. Kein Konto, keine Cloud.")
                .font(.caption)
                .foregroundStyle(Palette.muted)
                .padding(.top, 28)
        }
    }
}

/// A small attic plan: two rooms, a slope strip and a balcony, drawn like a pencil sketch.
private struct PlanIllustration: View {
    var body: some View {
        Canvas { ctx, size in
            let h = size.height - 8
            let w = min(size.width, h * 1.9)
            let x0: CGFloat = 1, y0: CGFloat = 4
            let main = CGRect(x: x0, y: y0, width: w * 0.78, height: h)
            let slope = CGRect(x: x0, y: y0, width: w * 0.42, height: h * 0.26)
            let slopeLow = CGRect(x: x0, y: y0, width: w * 0.42, height: h * 0.1)
            ctx.fill(Path(main), with: .color(Palette.card))
            ctx.fill(Path(slope), with: .color(Palette.slope))
            ctx.fill(Path(slopeLow), with: .color(Palette.slopeLow))
            var walls = Path()
            walls.addRect(main)
            walls.move(to: CGPoint(x: x0 + w * 0.42, y: y0))
            walls.addLine(to: CGPoint(x: x0 + w * 0.42, y: y0 + h * 0.62))
            walls.move(to: CGPoint(x: x0 + w * 0.42, y: y0 + h * 0.78))
            walls.addLine(to: CGPoint(x: x0 + w * 0.42, y: y0 + h))
            ctx.stroke(walls, with: .color(Palette.ink), lineWidth: 1.4)
            let chimney = CGRect(x: x0 + w * 0.62, y: y0 + 1, width: w * 0.05, height: h * 0.09)
            ctx.fill(Path(chimney), with: .color(Palette.ink))
            let balcony = CGRect(x: x0 + w * 0.78, y: y0 + h * 0.35, width: w * 0.2, height: h * 0.5)
            ctx.stroke(Path(balcony), with: .color(Palette.muted),
                       style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ctx.draw(Text("< 2 m").font(.system(size: 10)).foregroundStyle(Palette.muted),
                     at: CGPoint(x: x0 + w * 0.21, y: y0 + h * 0.18))
            ctx.draw(Text("25 %").font(.system(size: 10)).foregroundStyle(Palette.muted),
                     at: CGPoint(x: x0 + w * 0.88, y: y0 + h * 0.6))
        }
        .accessibilityHidden(true)
    }
}

/// Create a flat or change its name, address and contract area.
struct FlatEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let flat: Flat?
    var onCreate: (UUID) -> Void = { _ in }
    @State private var name: String
    @State private var address: String
    @State private var contract: Double?
    @State private var coldRent: Double?
    @State private var method: AreaMethod

    init(flat: Flat?, onCreate: @escaping (UUID) -> Void = { _ in }) {
        self.flat = flat
        self.onCreate = onCreate
        _name = State(initialValue: flat?.name ?? "")
        _address = State(initialValue: flat?.address ?? "")
        _contract = State(initialValue: flat?.contractArea)
        _coldRent = State(initialValue: flat?.coldRent)
        _method = State(initialValue: flat?.method ?? .woflv)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, z. B. Altbau Südstadt", text: $name)
                    TextField("Adresse (für den Bericht)", text: $address)
                }
                Section {
                    NumberField("Wohnfläche laut Vertrag", optional: $contract, unit: "m²")
                } footer: {
                    Text("Steht meist in § 1 des Mietvertrags. Leer lassen, wenn dort keine Fläche steht.")
                }
                Section {
                    NumberField("Kaltmiete im Monat", optional: $coldRent, unit: "€")
                } footer: {
                    Text("Miete ohne Nebenkosten. Freiwillig: Ist die Wohnung mehr als 10 % kleiner als im Vertrag, "
                        + "zeigt die App, wie viel Miete möglicherweise zu viel gezahlt wurde.")
                }
                Section {
                    Picker("Berechnung nach", selection: $method) {
                        ForEach(AreaMethod.allCases) { Text($0.pickerLabel).tag($0) }
                    }
                } footer: {
                    Text(Wording.methodFooter)
                }
            }
            .navigationTitle(flat == nil ? "Neue Wohnung" : "Wohnung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        if var f = flat {
                            f.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? f.name : name.trimmingCharacters(in: .whitespaces)
                            f.address = address.trimmingCharacters(in: .whitespaces)
                            f.contractArea = contract
                            f.coldRent = coldRent
                            f.method = method
                            store.updateFlat(f)
                            dismiss()
                        } else {
                            let id = store.addFlat(name: name, address: address.trimmingCharacters(in: .whitespaces),
                                                   contractArea: contract, coldRent: coldRent, method: method)
                            dismiss()
                            onCreate(id)
                        }
                    }
                }
            }
        }
    }
}
