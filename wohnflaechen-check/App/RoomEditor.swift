import SwiftUI
import WohnflaecheCore

/// Text field for a measurement in German notation ("4,80"). Keeps what the user types and reports the parsed value.
struct NumberField: View {
    let title: String
    @Binding var value: Double?
    var unit: String
    @State private var text: String

    init(_ title: String, optional value: Binding<Double?>, unit: String = "m") {
        self.title = title
        self._value = value
        self.unit = unit
        self._text = State(initialValue: value.wrappedValue.map { Format.number($0) } ?? "")
    }

    init(_ title: String, value: Binding<Double>, unit: String = "m") {
        self.init(title, optional: Binding<Double?>(get: { value.wrappedValue }, set: { value.wrappedValue = $0 ?? 0 }),
                  unit: unit)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            TextField("0,00", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(maxWidth: 96)
            Text(unit)
                .foregroundStyle(Palette.muted)
                .frame(width: 24, alignment: .leading)
        }
        .onChange(of: text) { _, newText in value = Format.parse(newText) }
    }
}

/// Add or edit a room. A scanned room keeps its outline; a measured one is a list of rectangles.
struct RoomEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let flatID: UUID
    let isNew: Bool
    @State private var draft: Room
    /// Ceiling height as the scan delivered it; the editor asks to check it when it is below 2 m.
    private let scannedHeight: Double?
    /// Set while the "convert to a rectangle" dialog is open: the note with the area change.
    @State private var boxNote: String?

    init(flatID: UUID, room: Room, isNew: Bool) {
        self.flatID = flatID
        self.isNew = isNew
        _draft = State(initialValue: room)
        scannedHeight = room.source == .scan ? room.ceilingHeight : nil
    }

    /// The flat's rules (WoFlV or II. BV), so the live result matches the flat page.
    private var method: AreaMethod { store.flat(flatID)?.method ?? .woflv }

    private var result: RoomResult { WoFlV.evaluate(draft, method: method) }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && draft.shape.area > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, z. B. Kinderzimmer", text: $draft.name)
                        .onChange(of: draft.name) { _, name in
                            if isNew, draft.kind == .wohnraum { draft.kind = RoomKind.guess(from: name) }
                        }
                    Picker("Art", selection: $draft.kind) {
                        ForEach(RoomKind.Group.allCases, id: \.self) { group in
                            Section(group.label) {
                                ForEach(group.kinds) { kind in Text(kind.label).tag(kind) }
                            }
                        }
                    }
                    // "Hochwertig" only matters under the WoFlV; the II. BV counts half either way.
                    if draft.kind.group == .aussen && method == .woflv {
                        Toggle("Hochwertig ausgeführt", isOn: $draft.highQualityOutdoor)
                    }
                } footer: {
                    Text(kindFooter)
                }

                floorSection
                heightSection
                deductionSection
                nicheSection

                Section {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Angerechnet")
                        Spacer()
                        Text(Format.area(result.counted))
                            .font(Typo.figure(22))
                            .monospacedDigit()
                        Text(Format.share(result.share))
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                            .frame(minWidth: 40, alignment: .trailing)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .confirmationDialog("Als Rechteck von Hand messen?",
                                isPresented: Binding(get: { boxNote != nil }, set: { if !$0 { boxNote = nil } }),
                                titleVisibility: .visible) {
                Button("In Rechteck umwandeln") {
                    if case .polygon(let pts) = draft.shape {
                        useRectangles([PolygonMath.boundingRectangle(pts)])
                    }
                    boxNote = nil
                }
                Button("Gescannten Umriss behalten", role: .cancel) { boxNote = nil }
            } message: {
                Text(boxNote ?? "")
            }
            .navigationTitle(isNew ? "Neuer Raum" : draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
                        store.upsertRoom(draft, in: flatID)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    private var kindFooter: String {
        switch draft.kind.group {
        case .innen: return "Zählt voll, soweit die Decke mindestens 2 m hoch ist."
        case .geschlossen where method == .zweiteBV:
            return "Nach II. BV zählt ein Wintergarten oder Schwimmbad immer zur Hälfte."
        case .aussen where method == .zweiteBV:
            return "Nach II. BV zählt die Fläche bis zur Hälfte; die App rechnet mit der Hälfte, wie es üblich ist."
        case .geschlossen:
            return draft.kind.factor(highQualityOutdoor: false) < 1 ? "Nicht beheizbar: zählt zur Hälfte." : "Beheizbar: zählt voll."
        case .aussen:
            return draft.highQualityOutdoor
                ? "Zählt zur Hälfte. Das ist die Obergrenze der WoFlV, etwa bei großer, geschützter Fläche in guter Lage."
                : "Zählt in der Regel zu einem Viertel."
        case .zubehoer:
            return method == .woflv ? "Gehört nicht zur Wohnfläche (§ 2 Abs. 3 WoFlV) und zählt mit 0 %."
                : "Gehört nicht zur Wohnfläche (§ 42 Abs. 4 II. BV) und zählt mit 0 %."
        }
    }

    // MARK: Floor

    @ViewBuilder
    private var floorSection: some View {
        switch draft.shape {
        case .polygon(let pts):
            Section("Grundfläche") {
                FloorSketch(shape: draft.shape, slopes: draft.slopes, centered: true)
                    .frame(height: 200)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                LabeledContent {
                    Text("\(Format.area(PolygonMath.area(pts))), \(pts.count) Ecken")
                } label: {
                    Text(draft.source == .scan ? "Gescannt" : "Umriss")
                }
                Button("Stattdessen von Hand messen") {
                    if let piece = PolygonMath.rectangle(from: pts) {
                        // A real rectangle: same area, nothing to ask.
                        useRectangles([piece])
                    } else {
                        // The bounding box would be bigger than the room: say by how much first.
                        boxNote = Wording.rectangleConversion(from: pts)
                    }
                }
            }
        case .rectangles:
            Section {
                ForEach(rectangleBindings, id: \.wrappedValue.id) { piece in
                    VStack(spacing: 6) {
                        NumberField("Länge", value: piece.length)
                        NumberField("Breite", value: piece.width)
                    }
                }
                .onDelete { idx in
                    guard case .rectangles(var pieces) = draft.shape, pieces.count > 1 else { return }
                    pieces.remove(atOffsets: idx)
                    draft.shape = .rectangles(pieces)
                }
                Button("Weiteres Rechteck (L-Form)") {
                    guard case .rectangles(var pieces) = draft.shape else { return }
                    pieces.append(RectPiece(length: 0, width: 0))
                    draft.shape = .rectangles(pieces)
                }
            } header: {
                Text("Grundfläche")
            } footer: {
                Text("Von Wand zu Wand messen, über den Fußleisten. Für einen Raum mit Ecke zwei Rechtecke eintragen.")
            }
        }
    }

    private func useRectangles(_ pieces: [RectPiece]) {
        draft.shape = .rectangles(pieces)
        draft.source = .manual
    }

    /// Bindings into the rectangles of the draft's shape.
    private var rectangleBindings: [Binding<RectPiece>] {
        guard case .rectangles(let pieces) = draft.shape else { return [] }
        return pieces.indices.map { i in
            Binding<RectPiece>(
                get: {
                    guard case .rectangles(let p) = draft.shape, i < p.count else { return RectPiece(length: 0, width: 0) }
                    return p[i]
                },
                set: { newValue in
                    guard case .rectangles(var p) = draft.shape, i < p.count else { return }
                    p[i] = newValue
                    draft.shape = .rectangles(p)
                })
        }
    }

    // MARK: Height

    private var heightSection: some View {
        Section {
            NumberField("Raumhöhe", optional: $draft.ceilingHeight)
            if let scanned = scannedHeight, draft.ceilingHeight == scanned, let hint = Wording.lowScannedHeight(scanned) {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach($draft.slopes) { $slope in
                VStack(spacing: 6) {
                    NumberField("Wandlänge", value: $slope.wallLength)
                    NumberField("Tiefe unter 2 m Höhe", value: $slope.depthUnder2m)
                    NumberField("davon unter 1 m", value: $slope.depthUnder1m)
                }
            }
            .onDelete { draft.slopes.remove(atOffsets: $0) }
            Button("Dachschräge hinzufügen") {
                let width = draft.shape.boundingSize.width
                draft.slopes.append(Slope(wallLength: Format.round(width), depthUnder2m: 0, depthUnder1m: 0))
            }
        } header: {
            Text("Höhe und Dachschräge")
        } footer: {
            Text("Dachschräge: an der Wand unter der Schräge die Länge messen. Dann vom Boden dieser Wand in den Raum "
                + "hinein: bis wohin ist die Decke niedriger als 2 m, und bis wohin niedriger als 1 m? Ab 2 m zählt "
                + "voll, 1 bis 2 m zur Hälfte, darunter gar nicht.")
        }
    }

    // MARK: Deductions and niches

    private var deductionSection: some View {
        Section {
            ForEach($draft.deductions) { $d in
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Was", selection: $d.kind) {
                        ForEach(Deduction.Kind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    NumberField("Grundfläche", value: $d.area, unit: "m²")
                    if d.kind == .treppe {
                        Stepper("Stufen: \(d.steps)", value: $d.steps, in: 0...40)
                    } else if d.kind != .sonstiges {
                        NumberField("Höhe (leer = bis zur Decke)", optional: $d.height)
                    }
                    if let reason = WoFlV.reasonNotDeducted(d, method: method, roomHeight: draft.ceilingHeight) {
                        Text("Wird nicht abgezogen: \(reason).")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .onDelete { draft.deductions.remove(atOffsets: $0) }
            Button("Schornstein, Pfeiler oder Treppe") {
                draft.deductions.append(Deduction(kind: .schornstein, area: 0))
            }
        } header: {
            Text("Abzüge")
        } footer: {
            Text(method == .woflv
                ? "Abgezogen werden Schornsteine, Pfeiler und Vormauerungen über 1,50 m Höhe und über 0,1 m² sowie "
                    + "Treppen mit mehr als drei Stufen."
                : "Nach II. BV abgezogen werden Schornsteine, Pfeiler und Mauervorsprünge, die bis zur Decke gehen "
                    + "und über 0,1 m² haben, sowie Treppen mit mehr als drei Stufen. Unter einer Schräge: Höhe leer lassen.")
        }
    }

    private var nicheSection: some View {
        Section {
            ForEach($draft.niches) { $n in
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Art", selection: $n.kind) {
                        ForEach(Niche.Kind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    NumberField("Breite", value: $n.width)
                    NumberField("Tiefe", value: $n.depth)
                    Toggle("Reicht bis zum Boden", isOn: $n.reachesFloor)
                    if let reason = WoFlV.reasonNicheNotCounted(n) {
                        Text("Zählt nicht: \(reason).")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .onDelete { draft.niches.remove(atOffsets: $0) }
            Button("Nische hinzufügen") {
                draft.niches.append(Niche(kind: .fenster, width: 0, depth: 0, reachesFloor: true))
            }
        } header: {
            Text("Nischen")
        } footer: {
            Text("Bodentiefe Fenster- und Wandnischen, die tiefer als 13 cm sind, zählen zur Fläche. Türnischen nicht.")
        }
    }
}
