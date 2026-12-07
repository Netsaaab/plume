import SwiftUI

struct BrowserView: View {
    @EnvironmentObject var browser: BrowserModel
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var state: AppState

    @AppStorage(Pref.browserSpeed) private var speed = 0.0 // 0 = le plus rapide (téléchargement)
    @State private var startMode = 0 // 0 début, 1 position actuelle, 2 moment précis
    @State private var startText = ""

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
            .uiPadding(.horizontal, 10)
            .uiPadding(.vertical, 7)
            Divider()
            ZStack {
                WebViewHost(webView: browser.webView)
                if browser.address.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "safari").uiFont(40).foregroundStyle(.secondary)
                        Text("Tape l'adresse de ta plateforme de cours ci-dessus.").font(.headline)
                        Text("Tu restes connecté d'une fois sur l'autre.").foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            bar
                .uiPadding(.horizontal, 14)
                .uiPadding(.vertical, 10)
                .background(.bar)
        }
        .onReceive(browser.$media) { m in
            // lien collé sur l'accueil : on démarre dès que la vidéo joue
            guard state.autoTranscribe, !controller.isActive, m.count > 0, !m.paused, Date().timeIntervalSince(m.at) < 3 else { return }
            state.autoTranscribe = false
            start()
        }
    }

    @ViewBuilder private var bar: some View {
        if running {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Circle().fill(controller.phase == .running ? Color.green : Color.orange).uiFrame(width: 8, height: 8)
                    Text(statusText).lineLimit(1)
                    Spacer()
                    if controller.phase == .running || isPreparing {
                        MuteButton()
                        Button("Voir le texte") { state.go(.live) }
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
                        Text("Le plus rapide (téléchargement)").tag(0.0)
                        Text("Direct (×1)").tag(1.0)
                        Text("×2").tag(2.0)
                        Text("×3").tag(3.0)
                        Text("×4").tag(4.0)
                    }
                    .uiFrame(width: 270)
                    Picker("Départ", selection: $startMode) {
                        Text("Au début").tag(0)
                        Text("Position actuelle").tag(1)
                        Text("À un moment…").tag(2)
                    }
                    .uiFrame(width: 200)
                    if startMode == 2 {
                        TextField("0:45:00", text: $startText).uiFrame(width: 80)
                    }
                    Spacer()
                    Button(action: start) {
                        Label(speed == 0 ? "Transcrire au plus vite" : speed > 1 ? "Transcrire en accéléré" : "Transcrire", systemImage: "waveform")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.isActive)
                }
                if controller.isActive {
                    Text("Une autre transcription est en cours.").font(.caption).foregroundStyle(.secondary)
                } else if state.autoTranscribe {
                    Text("Lance la vidéo du cours : la transcription démarrera toute seule.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var isPreparing: Bool { if case .preparing = controller.phase { return true } else { return false } }

    private func start() {
        var opts = state.options(title: browser.pageTitle)
        opts.record = true
        opts.mute = true
        let at: Double? = startMode == 0 ? 0 : startMode == 2 ? (TimeParse.seconds(startText) ?? 0) : nil
        guard speed == 0 else {
            controller.startBrowser(browser, speed: speed, startAt: at, options: opts)
            return
        }
        // Le plus rapide : on télécharge le son de la vidéo, sinon lecture accélérée ×4
        let playback = { (why: String) in
            controller.startBrowser(browser, speed: 4, startAt: at, options: opts)
            controller.warning = why
        }
        guard let source = browser.bestSource else {
            playback("Cette vidéo ne peut pas être téléchargée (aucune source trouvée) : lecture accélérée ×4 à la place.")
            return
        }
        let startAt = at ?? browser.media.pos
        Task {
            let fetcher = await browser.makeFetcher()
            controller.startFetch(source, fetcher: fetcher, startAt: startAt, options: opts) { why in
                playback("Téléchargement impossible (\(why)) : lecture accélérée ×4 à la place.")
            }
        }
    }

    private var mediaText: String {
        let m = browser.media
        guard m.count > 0, Date().timeIntervalSince(m.at) < 5 else {
            return "Aucune vidéo détectée pour l'instant : ouvre le cours et lance la lecture."
        }
        let dl = browser.bestSource.map { " · téléchargeable (\($0.label))" } ?? ""
        return (m.dur > 0 ? "Vidéo détectée : \(Fmt.time(m.pos)) / \(Fmt.time(m.dur))" : "Vidéo détectée (direct)") + dl
    }

    private var statusText: String {
        switch controller.phase {
        case .preparing(let s): return s
        case .finishing: return "Transcription des derniers passages…"
        default: return controller.detail.isEmpty ? "Transcription en cours" : controller.detail
        }
    }
}
