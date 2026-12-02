import SwiftUI
import UniformTypeIdentifiers

struct NewSessionView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var library: LibraryStore

    @AppStorage("source") private var sourceRaw = SourceKind.app.rawValue
    @AppStorage("locale") private var localeID = "fr-FR"
    @AppStorage("record") private var record = true
    @AppStorage("mute") private var mute = true
    @State private var apps: [AudioApp] = []
    @State private var appChoice: Int32 = -1 // -1 = tout le son du Mac
    @State private var title = ""
    @State private var folder = ""
    @State private var fileURL: URL?
    @State private var fileStart = ""
    @State private var importing = false
    @State private var locales: [Locale] = []

    private var source: SourceKind { SourceKind(rawValue: sourceRaw) ?? .app }

    var body: some View {
        Form {
            Section {
                Picker("Source", selection: $sourceRaw) {
                    ForEach(SourceKind.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } header: {
                Text("D'où vient le cours ?").font(.title3.weight(.semibold))
            }

            Section {
                switch source {
                case .app:
                    HStack {
                        Picker("Application", selection: $appChoice) {
                            Text("Tout le son du Mac").tag(Int32(-1))
                            Divider()
                            ForEach(apps) { a in
                                Text(a.playing ? "\(a.name)  ·  joue du son" : a.name).tag(a.pid)
                            }
                        }
                        Button { refreshApps() } label: { Image(systemName: "arrow.clockwise") }
                            .help("Actualiser la liste")
                    }
                    Toggle("Couper le son de cette application pendant la transcription", isOn: $mute)
                    Text("Zoom, Teams, Firefox, Chrome, Safari… L'application est écoutée directement, même si sa fenêtre est cachée. Le texte s'écrit en direct.")
                        .font(.callout).foregroundStyle(.secondary)
                case .browser:
                    Text("Ouvre ton cours dans le navigateur intégré (EPI, Moodle, YouTube…), lance la vidéo, puis utilise la barre en bas du navigateur. Les vidéos enregistrées peuvent être lues jusqu'à 4 fois plus vite, en silence.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Ouvrir le navigateur") { state.route = .browser }
                case .mic:
                    Text("Pour un cours en présentiel : le micro du Mac écoute la salle.")
                        .font(.callout).foregroundStyle(.secondary)
                case .file:
                    HStack {
                        Text(fileURL?.lastPathComponent ?? "Aucun fichier choisi").foregroundStyle(fileURL == nil ? .secondary : .primary).lineLimit(1)
                        Spacer()
                        Button("Choisir un fichier…") { importing = true }
                    }
                    TextField("Commencer à (ex. 0:45:00, facultatif)", text: $fileStart)
                    Text("Audio ou vidéo (m4a, mp3, wav, mp4, mov…). Un fichier est transcrit bien plus vite que sa durée : quelques minutes pour un cours de 3 h.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            Section("Rangement et réglages") {
                TextField("Titre", text: $title, prompt: Text(defaultTitle))
                FolderField(folder: $folder)
                Picker("Langue du cours", selection: $localeID) {
                    if locales.isEmpty { Text("Français").tag("fr-FR") }
                    ForEach(locales, id: \.self) { l in
                        Text(Locale.current.localizedString(forIdentifier: l.identifier) ?? l.identifier).tag(l.identifier(.bcp47))
                    }
                }
                if source != .file && source != .browser {
                    Toggle("Enregistrer l'audio (pour réécouter avec le texte)", isOn: $record)
                }
            }

            if source != .browser {
                Section {
                    HStack {
                        Spacer()
                        Button(action: start) {
                            Label(source == .file ? "Transcrire le fichier" : "Démarrer la transcription", systemImage: "waveform")
                                .frame(minWidth: 220)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(controller.isActive || (source == .file && fileURL == nil))
                    }
                    if controller.isActive {
                        Text("Une transcription est déjà en cours.").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Nouvelle transcription")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie, .audiovisualContent]) { result in
            if case .success(let url) = result {
                _ = url.startAccessingSecurityScopedResource()
                fileURL = url
            }
        }
        .task {
            refreshApps()
            locales = await Transcriber.supportedLocales()
        }
    }

    private var defaultTitle: String {
        switch source {
        case .app: return appChoice == -1 ? "Cours" : (apps.first { $0.pid == appChoice }?.name ?? "Cours")
        case .file: return fileURL?.deletingPathExtension().lastPathComponent ?? "Cours"
        case .mic: return "Cours en présentiel"
        case .browser: return "Cours"
        }
    }

    private func refreshApps() {
        apps = AppCatalog.list()
        if appChoice != -1 && !apps.contains(where: { $0.pid == appChoice }) { appChoice = -1 }
        if appChoice == -1, let playing = apps.first(where: { $0.playing }) { appChoice = playing.pid }
    }

    private func start() {
        let opts = CaptureOptions(title: title.isEmpty ? defaultTitle : title, folder: folder,
                                  localeID: localeID, record: record, mute: mute)
        switch source {
        case .app:
            let target: TapTarget = appChoice == -1 ? .everything : (apps.first { $0.pid == appChoice }.map { .app($0) } ?? .everything)
            controller.startApp(target, options: opts)
        case .mic:
            controller.startMic(options: opts)
        case .file:
            if let u = fileURL { controller.startFile(u, startAt: TimeParse.seconds(fileStart) ?? 0, options: opts) }
        case .browser:
            state.route = .browser
        }
        title = ""
    }
}
