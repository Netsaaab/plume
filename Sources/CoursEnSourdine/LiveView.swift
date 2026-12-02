import SwiftUI

struct LiveView: View {
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(20)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(controller.session?.segments ?? []) { seg in
                            SegmentLine(stamp: Fmt.stamp(seg), text: AttributedString(seg.text))
                                .id(seg.id)
                        }
                        if !controller.volatileText.isEmpty {
                            SegmentLine(stamp: "…", text: AttributedString(controller.volatileText)).foregroundStyle(.secondary).id("volatile")
                        }
                        if (controller.session?.segments.isEmpty ?? true) && controller.volatileText.isEmpty {
                            Text(controller.phase == .running ? "Le texte s'affichera ici dès que le cours parle." : "")
                                .foregroundStyle(.secondary)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(20)
                    .textSelection(.enabled)
                }
                .onChange(of: controller.session?.segments.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: controller.volatileText) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .navigationTitle(controller.session?.title ?? "Transcription")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(controller.session?.title ?? "Aucune transcription").font(.title2.weight(.semibold))
                    Text(statusText).foregroundStyle(.secondary)
                }
                Spacer()
                switch controller.phase {
                case .running, .preparing(_):
                    Button("Arrêter") { controller.stop() }.controlSize(.large).keyboardShortcut(".", modifiers: .command)
                case .done:
                    if let id = controller.session?.id {
                        Button("Ouvrir dans la bibliothèque") { state.route = .session(id) }.buttonStyle(.borderedProminent)
                    }
                default:
                    EmptyView()
                }
            }
            if let p = controller.progress { ProgressView(value: p) }
            if let w = controller.warning {
                Label(w, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
            }
        }
    }

    private var statusText: String {
        switch controller.phase {
        case .idle: return "Lance une transcription depuis « Nouvelle transcription » ou le navigateur."
        case .preparing(let s): return s
        case .running: return controller.detail.isEmpty ? "Transcription en cours" : controller.detail
        case .finishing: return "Transcription des derniers passages…"
        case .done:
            let words = controller.session?.wordCount ?? 0
            return "\(controller.detail.isEmpty ? "" : controller.detail + " ")Terminé · \(words) mots"
        }
    }
}

struct SegmentLine: View {
    let stamp: String
    let text: AttributedString
    var current = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(stamp)
                .font(.caption.monospacedDigit())
                .foregroundStyle(current ? Color.orange : Color.secondary)
                .frame(width: 64, alignment: .leading)
            Text(text)
                .font(.system(size: 15))
                .lineSpacing(3)
                .frame(maxWidth: 720, alignment: .leading)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(current ? Color.orange.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }
}
