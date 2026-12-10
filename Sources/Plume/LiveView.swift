import SwiftUI

struct LiveView: View {
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.uiPadding(20)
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
                        Color.clear.uiHeight(1).id("bottom")
                    }
                    .uiPadding(20)
                    .textSelection(.enabled)
                }
                .onChange(of: controller.session?.segments.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: controller.volatileText) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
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
                    PauseButton(compact: false)
                    MuteButton(compact: false)
                    Button("Arrêter") { controller.stop() }.buttonStyle(OutlineButton()).keyboardShortcut(".", modifiers: .command)
                case .done:
                    if let id = controller.session?.id {
                        Button("Ouvrir le cours") { state.go(.course(id)) }.buttonStyle(PrimaryButton())
                    }
                default:
                    EmptyView()
                }
            }
            if let p = controller.progress { ProgressView(value: p) }
            if controller.session?.source == .mic, controller.phase == .running, controller.micGain > 1.05 {
                Label("Son du micro faible : amplifié ×\(String(format: "%.1f", controller.micGain).replacingOccurrences(of: ".", with: ","))",
                      systemImage: "mic.badge.plus")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let w = controller.warning {
                Label(w, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
            }
        }
    }

    private var statusText: String {
        switch controller.phase {
        case .idle: return "Lance une transcription depuis l'accueil."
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
                .foregroundStyle(current ? Color.primary : Color.secondary)
                .frame(width: 64, alignment: .leading)
            Text(text)
                .uiFont(15)
                .lineSpacing(3)
                .uiMaxWidth(720, alignment: .leading)
        }
        .uiPadding(.vertical, 4)
        .uiPadding(.horizontal, 8)
        .background(current ? Color.soft : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }
}


/// Mettre en pause la transcription (pause du cours) et la reprendre.
struct PauseButton: View {
    @EnvironmentObject var controller: SessionController
    var compact = true
    var body: some View {
        if controller.canPause || controller.paused {
            Button { controller.togglePause() } label: {
                Label(controller.paused ? "Reprendre" : "Pause", systemImage: controller.paused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(OutlineButton(compact: compact))
            .help(controller.paused ? "Reprendre la transcription" : "Pause du cours : rien n'est enregistré ni transcrit jusqu'à la reprise")
        }
    }
}

/// Couper / réactiver le son de ce qu'on transcrit (visio, vidéo), sans arrêter la transcription.
struct MuteButton: View {
    @EnvironmentObject var controller: SessionController
    var compact = true
    var body: some View {
        if controller.canMute {
            Button { controller.toggleMute() } label: {
                Label(controller.muted ? "Réactiver le son" : "Couper le son",
                      systemImage: controller.muted ? "speaker.wave.2" : "speaker.slash")
            }
            .buttonStyle(OutlineButton(compact: compact))
            .help(controller.muted ? "Tu entendras de nouveau le son ; la transcription continue." : "Le son est coupé pour toi ; la transcription continue.")
        }
    }
}
