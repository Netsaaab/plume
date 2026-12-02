import SwiftUI

struct BrowserView: View {
    @EnvironmentObject var browser: BrowserModel
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var state: AppState

    @AppStorage("speed") private var speed = 4.0
    @AppStorage("locale") private var localeID = "fr-FR"
    @State private var startMode = 0 // 0 début, 1 position actuelle, 2 moment précis
    @State private var startText = ""
    @State private var folder = ""
    @State private var title = ""

    private var running: Bool { controller.isActive && controller.session?.source == .browser }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { browser.webView.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!browser.canGoBack)
                Button { browser.webView.goForward() } label: { Image(systemName: "chevron.right") }.disabled(!browser.canGoForward)
                Button { browser.webView.reload() } label: { Image(systemName: browser.loading ? "xmark" : "arrow.clockwise") }
                TextField("Adresse du cours (ex. cours.univ-paris1.fr)", text: $browser.address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { browser.go() }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            Divider()
            ZStack {
                WebViewHost(webView: browser.webView)
                if browser.address.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "safari").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("Tape l'adresse de ta plateforme de cours ci-dessus.").font(.headline)
                        Text("Tu restes connecté d'une fois sur l'autre.").foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            bar
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.bar)
        }
        .navigationTitle(browser.pageTitle.isEmpty ? "Navigateur" : browser.pageTitle)
    }

    @ViewBuilder private var bar: some View {
        if running {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Circle().fill(controller.phase == .running ? Color.green : Color.orange).frame(width: 8, height: 8)
                    Text(statusText).lineLimit(1)
                    Spacer()
                    if controller.phase == .running {
                        Button("Voir le texte") { state.route = .live }
                        Button("Arrêter") { controller.stop() }.keyboardShortcut(".", modifiers: .command)
                    }
                }
                if let p = controller.progress { ProgressView(value: p) }
                if let last = controller.session?.segments.last?.text ?? (controller.volatileText.isEmpty ? nil : controller.volatileText) {
                    Text(controller.volatileText.isEmpty ? last : controller.volatileText)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                if let w = controller.warning { Text(w).font(.callout).foregroundStyle(.orange) }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: browser.media.count > 0 ? "play.rectangle" : "play.slash").foregroundStyle(.secondary)
                    Text(mediaText).foregroundStyle(.secondary).lineLimit(1)
                }
                .font(.callout)
                HStack(spacing: 12) {
                    Picker("Vitesse", selection: $speed) {
                        Text("Direct (×1)").tag(1.0)
                        Text("×2").tag(2.0)
                        Text("×3").tag(3.0)
                        Text("×4").tag(4.0)
                    }
                    .frame(width: 170)
                    Picker("Départ", selection: $startMode) {
                        Text("Au début").tag(0)
                        Text("Position actuelle").tag(1)
                        Text("À un moment…").tag(2)
                    }
                    .frame(width: 200)
                    if startMode == 2 {
                        TextField("0:45:00", text: $startText).frame(width: 80)
                    }
                    FolderField(folder: $folder).frame(maxWidth: 240)
                    Spacer()
                    Button {
                        let opts = CaptureOptions(title: title.isEmpty ? browser.pageTitle : title, folder: folder,
                                                  localeID: localeID, record: true, mute: true)
                        let at: Double? = startMode == 0 ? 0 : startMode == 2 ? (TimeParse.seconds(startText) ?? 0) : nil
                        controller.startBrowser(browser, speed: speed, startAt: at, options: opts)
                    } label: {
                        Label(speed > 1 ? "Transcrire en accéléré" : "Transcrire", systemImage: "waveform")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.isActive)
                }
                if controller.isActive {
                    Text("Une autre transcription est en cours.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var mediaText: String {
        let m = browser.media
        guard m.count > 0, Date().timeIntervalSince(m.at) < 5 else {
            return "Aucune vidéo détectée pour l'instant : ouvre le cours et lance la lecture."
        }
        return m.dur > 0 ? "Vidéo détectée : \(Fmt.time(m.pos)) / \(Fmt.time(m.dur))" : "Vidéo détectée (direct)"
    }

    private var statusText: String {
        switch controller.phase {
        case .preparing(let s): return s
        case .finishing: return "Transcription des derniers passages…"
        default: return controller.detail.isEmpty ? "Transcription en cours" : controller.detail
        }
    }
}
