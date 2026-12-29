import QuickLook
import SwiftUI
import FaecherCore

/// A stored original (Word, PowerPoint and the like), shown with Apple's own viewer.
struct FilePreview: View {
    @Environment(Store.self) private var store
    let noteID: UUID
    @State private var url: URL?
    @State private var missing = false
    @State private var showText = false
    @State private var isSharing = false

    var body: some View {
        let note = store.note(noteID)
        NavigationStack {
            Group {
                if let url {
                    QuickLookView(url: url).ignoresSafeArea(.container, edges: .bottom)
                } else if missing {
                    ContentUnavailableView("Die Datei lässt sich gerade nicht öffnen", systemImage: "doc.questionmark")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.paper)
            .navigationTitle(note?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { DeskCloseButton() }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showText = true } label: { Image(systemName: "text.viewfinder") }
                        .accessibilityLabel("Das liest der Assistent")
                    if url != nil {
                        Button { isSharing = true } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Teilen")
                    }
                    DeskSplitButton()
                }
            }
        }
        .sheet(isPresented: $showText) { FileTextView(note: note) }
        .sheet(isPresented: $isSharing) { if let url { ShareSheet(url: url).presentationDetents([.medium, .large]) } }
        .task {
            guard let note, let name = note.fileName else { missing = true; return }
            url = store.ink.temporaryCopy(of: name, note: noteID, title: note.title)
            missing = url == nil
        }
    }
}

private struct FileTextView: View {
    @Environment(\.dismiss) private var dismiss
    let note: Note?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    let text = note?.body ?? ""
                    Text(text.isEmpty ? "Aus dieser Datei kann die App keinen Text lesen. Sichere sie in ihrer App als PDF und füg das PDF hinzu, dann geht es."
                                      : (note?.isReadByAssistant == false ? "Diese Datei ist für den Assistenten gesperrt. Nur die Suche nutzt den Text." : "Daraus antwortet der Assistent, wenn du in „Fragen“ etwas fragst.")
                                        + " Bilder und Formeln in der Datei sind nicht dabei.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                    Text(text).textSelection(.enabled).foregroundStyle(Palette.ink)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.card)
            .navigationTitle("Das liest der Assistent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}

private struct QuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let vc = QLPreviewController()
        vc.dataSource = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: QLPreviewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}
