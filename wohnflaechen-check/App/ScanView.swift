import SwiftUI
import WohnflaecheCore
#if canImport(RoomPlan)
import RoomPlan
import simd
#endif

/// What a scan gives the room editor: the floor outline in metres and the measured ceiling height.
struct ScanResult {
    let polygon: [Point]
    let ceilingHeight: Double?
}

enum ScanSupport {
    /// True only on devices with LiDAR (RoomPlan). The simulator and older iPhones get manual entry only.
    static var isAvailable: Bool {
        #if canImport(RoomPlan)
        return RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }
}

#if canImport(RoomPlan)

enum ScanConverter {
    /// Floor outline from the scanned floor's corners (iOS 17); if there are none, from the walls seen from above.
    static func result(from captured: CapturedRoom) -> ScanResult {
        var polygon: [Point] = []
        let floors = captured.floors.map { floor -> [Point] in
            let corners = floor.polygonCorners.map { (Double($0.x), Double($0.y), Double($0.z)) }
            return PolygonMath.cleaned(PolygonMath.planar(corners))
        }
        if let best = floors.max(by: { PolygonMath.area($0) < PolygonMath.area($1) }) {
            polygon = best
        }
        if PolygonMath.area(polygon) < 0.5 {
            let segments: [(Point, Point)] = captured.walls.map { wall in
                let t = wall.transform
                let centre = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
                let along = SIMD3<Float>(t.columns.0.x, t.columns.0.y, t.columns.0.z)
                let half = wall.dimensions.x / 2
                let a = centre - along * half
                let b = centre + along * half
                return (Point(Double(a.x), Double(a.z)), Point(Double(b.x), Double(b.z)))
            }
            polygon = PolygonMath.fromSegments(segments)
        }
        // The highest wall, not the median: in an attic the low knee walls would otherwise halve the room.
        // The room editor asks to check a scanned height below 2 m.
        let height: Double? = captured.walls.map { Double($0.dimensions.y) }.max().map { Format.round($0) }
        return ScanResult(polygon: polygon.count >= 3 ? PolygonMath.aligned(polygon) : [], ceilingHeight: height)
    }
}

/// Owns the RoomPlan capture view and forwards the processed room.
@MainActor
final class ScanController: NSObject, RoomCaptureViewDelegate {
    private var roomView: RoomCaptureView?
    var onFinish: ((CapturedRoom?) -> Void)?

    nonisolated override init() {
        super.init()
    }

    nonisolated required init?(coder: NSCoder) {
        super.init()
    }

    nonisolated func encode(with coder: NSCoder) {}

    func makeView() -> RoomCaptureView {
        if let roomView { return roomView }
        let view = RoomCaptureView(frame: .zero)
        view.delegate = self
        roomView = view
        return view
    }

    func start() {
        makeView().captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    func stop() {
        roomView?.captureSession.stop()
    }

    nonisolated func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        true
    }

    nonisolated func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        let room: CapturedRoom? = error == nil ? processedResult : nil
        Task { @MainActor [weak self] in
            self?.onFinish?(room)
        }
    }
}

private struct RoomCaptureContainer: UIViewRepresentable {
    let controller: ScanController

    func makeUIView(context: Context) -> RoomCaptureView { controller.makeView() }
    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}

/// Full-screen scan of one room. "Fertig" ends the scan; RoomPlan then shows the model and hands it over.
struct ScanView: View {
    let onDone: (ScanResult?) -> Void
    @State private var controller = ScanController()
    @State private var processing = false
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .top) {
            RoomCaptureContainer(controller: controller)
                .ignoresSafeArea()
            HStack {
                Button("Abbrechen") {
                    controller.onFinish = nil
                    controller.stop()
                    onDone(nil)
                }
                Spacer()
                if processing {
                    ProgressView().tint(.white)
                } else {
                    Button("Fertig") {
                        processing = true
                        controller.stop()
                    }
                    .fontWeight(.semibold)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.black.opacity(0.45))
        }
        .overlay(alignment: .bottom) {
            Text(failed ? "Der Scan hat keinen Grundriss ergeben. Versuch es noch einmal oder miss von Hand."
                        : "Langsam an allen Wänden entlang filmen, Ecken und Boden im Bild behalten.")
                .font(.footnote)
                .foregroundStyle(.white)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.45))
        }
        .onAppear {
            controller.onFinish = { captured in
                guard let captured else {
                    failed = true
                    processing = false
                    return
                }
                let result = ScanConverter.result(from: captured)
                if result.polygon.count < 3 {
                    failed = true
                    processing = false
                } else {
                    onDone(result)
                }
            }
            controller.start()
        }
    }
}

#endif
