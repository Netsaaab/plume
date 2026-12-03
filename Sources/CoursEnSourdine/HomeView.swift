import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var schedule: ScheduleStore

    @AppStorage(Pref.homeSource) private var source = "mic"
    @AppStorage(Pref.locale) private var localeID = "fr-FR"
    @AppStorage(Pref.mute) private var mute = true
    @AppStorage(Pref.micBoost) private var micBoost = "auto"
    @State private var importing = false
    @State private var targeted = false
    @State private var link = ""
    @State private var apps: [AudioApp] = []
    @State private var appChoice: Int32 = -1
    @State private var locales: [Locale] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                SourcePicker(selection: $source)
                    .padding(.top, 6)
                zone
                    .frame(maxWidth: 680)
                    .frame(height: 230)
                    .padding(.top, 22)
                chips.padding(.top, 10)
                VStack(spacing: 18) {
                    if library.needsCode { CodeCard() }
                    activity
                    nextEvent
                    recents
                }
                .frame(maxWidth: 680)
                .padding(.top, 26)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audiovisualContent, .audio, .movie, .folder],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { state.enqueue(urls) }
        }
        .task {
            refreshApps()
            locales = await Transcriber.supportedLocales()
        }
    }

    // MARK: - Zone principale

    @ViewBuilder private var zone: some View {
        switch source {
        case "app": appZone
        case "link": linkZone
        case "file": fileZone
        default: micZone
        }
    }

    private func zoneBox<C: View>(highlight: Bool = false, @ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(highlight ? Color.accentColor.opacity(0.08) : Color.softer, in: RoundedRectangle(cornerRadius: 18))
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(highlight ? Color.accentColor : Color.primary.opacity(0.22))
            )
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 54, height: 54)
            .background(Color.page, in: Circle())
            .padding(.bottom, 6)
    }

    private var fileZone: some View {
        Button { importing = true } label: {
            zoneBox(highlight: targeted) {
                VStack(spacing: 8) {
                    roundIcon("arrow.up.doc")
                    Text("Dépose un audio, une vidéo ou un dossier ici").font(.system(size: 20, weight: .bold))
                    Text("ou clique pour parcourir tes fichiers").font(.system(size: 14)).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for p in providers {
                _ = p.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in state.enqueue([url]) }
                }
            }
            return true
        }
    }

    private var micZone: some View {
        zoneBox {
            VStack(spacing: 8) {
                roundIcon("mic")
                Text("Écouter la salle avec le micro").font(.system(size: 20, weight: .bold))
                Text("Pour un cours en présentiel. Le texte s'écrit en direct.").font(.system(size: 14)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text("Amplifier le micro").font(.system(size: 13)).foregroundStyle(.secondary)
                    PillPicker(options: MicBoost.choices, selection: $micBoost)
                }
                .padding(.top, 4)
                Button("Démarrer l'écoute") { controller.startMic(options: state.liveOptions(title: "Cours en présentiel")) }
                    .buttonStyle(PrimaryButton())
                    .disabled(controller.isActive)
                    .padding(.top, 4)
            }
        }
    }

    private var appZone: some View {
        zoneBox {
            VStack(spacing: 8) {
                roundIcon("macwindow")
                Text("Écouter une application, sans le son").font(.system(size: 20, weight: .bold))
                HStack(spacing: 8) {
                    Picker("", selection: $appChoice) {
                        Text("Tout le son du Mac").tag(Int32(-1))
                        Divider()
                        ForEach(apps) { a in
                            Text(a.playing ? "\(a.name) · joue du son" : a.name).tag(a.pid)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                    Button { refreshApps() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(OutlineButton(compact: true))
                        .help("Actualiser la liste")
                }
                Toggle("Couper le son de cette application", isOn: $mute).toggleStyle(.checkbox).font(.system(size: 13))
                Button("Démarrer") { startApp() }
                    .buttonStyle(PrimaryButton())
                    .disabled(controller.isActive)
                    .padding(.top, 4)
            }
        }
    }

    private var linkZone: some View {
        zoneBox {
            VStack(spacing: 14) {
                Text("Colle le lien du cours").font(.system(size: 20, weight: .bold))
                HStack(spacing: 8) {
                    TextField("https://… (EPI, Moodle, YouTube…)", text: $link)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(Color.page, in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.line))
                        .onSubmit(go)
                    Button("Transcrire", action: go)
                        .buttonStyle(PrimaryButton())
                        .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || controller.isActive)
                }
                .frame(maxWidth: 560)
                Text("Les cours en différé sont transcrits en quelques minutes. Si le site demande une connexion, il s'ouvre dans le navigateur intégré.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
            .padding(.horizontal, 30)
        }
    }

    private func go() {
        state.transcribeLink(link)
        link = ""
    }

    private func startApp() {
        let target: TapTarget = appChoice == -1 ? .everything : (apps.first { $0.pid == appChoice }.map { .app($0) } ?? .everything)
        let name = appChoice == -1 ? "Cours" : (apps.first { $0.pid == appChoice }?.name ?? "Cours")
        controller.startApp(target, options: state.liveOptions(title: name))
    }

    private func refreshApps() {
        apps = AppCatalog.list()
        if appChoice != -1 && !apps.contains(where: { $0.pid == appChoice }) { appChoice = -1 }
        if appChoice == -1, let playing = apps.first(where: { $0.playing }) { appChoice = playing.pid }
    }

    // MARK: - Pastilles sous la zone

    private var chips: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(locales.isEmpty ? [Locale(identifier: "fr-FR")] : locales, id: \.self) { l in
                    Button(Locale.current.localizedString(forIdentifier: l.identifier) ?? l.identifier) {
                        localeID = l.identifier(.bcp47)
                    }
                }
            } label: {
                Text(Locale.current.localizedString(forIdentifier: localeID)?.capitalized ?? localeID)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .buttonStyle(ChipButton())
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(Capsule().stroke(Color.line))
            if source == "link" {
                Button("Ouvrir le navigateur intégré") { state.go(.browser) }.buttonStyle(ChipButton())
            }
            if !state.queue.isEmpty {
                Text("\(state.queue.count) fichier\(state.queue.count > 1 ? "s" : "") en attente")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.leading, 6)
                Button("Vider") { state.clearQueue() }.buttonStyle(ChipButton())
            }
        }
    }

    // MARK: - Transcription en cours / terminée

    @ViewBuilder private var activity: some View {
        if controller.isActive, let s = controller.session {
            Card {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(statusText).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button("Voir le texte") { state.go(.live) }.buttonStyle(OutlineButton(compact: true))
                    Button("Arrêter") { controller.stop() }.buttonStyle(OutlineButton(compact: true))
                }
                if let p = controller.progress { ProgressView(value: p).tint(.primary) }
                if let w = controller.warning { Text(w).font(.system(size: 12.5)).foregroundStyle(.orange) }
            }
        } else if let id = state.finishedID, library.session(id) != nil {
            FinishedCard(id: id)
        }
    }

    private var statusText: String {
        switch controller.phase {
        case .preparing(let s): return s
        case .finishing: return "Transcription des derniers passages…"
        default: return controller.detail.isEmpty ? "Transcription en cours" : controller.detail
        }
    }

    // MARK: - Prochain cours

    @ViewBuilder private var nextEvent: some View {
        let _ = schedule.revision
        if schedule.isConfigured {
            if let e = schedule.nextEvent() {
                NextEventCard(event: e)
            }
        } else {
            Button { state.go(.settings) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.plus")
                    Text("Relie ton emploi du temps pour ranger tes cours automatiquement")
                }
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Récents

    private var recents: some View {
        let list = library.sessions.sorted { $0.created > $1.created }.prefix(5)
        return VStack(alignment: .leading, spacing: 2) {
            if !list.isEmpty {
                HStack {
                    Text("Récents").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button("Tout voir") { state.go(.courses) }.buttonStyle(.plain).foregroundStyle(.secondary).font(.system(size: 13))
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                ForEach(Array(list)) { s in RecentRow(session: s) }
            }
        }
    }
}

/// Sélecteur de source : fichier, micro, application, lien.
struct SourcePicker: View {
    @Binding var selection: String
    private let items = [("mic", "mic", "Transcription en direct (micro)"), ("file", "folder", "Fichier"),
                         ("app", "macwindow", "Application (Zoom, Teams…)"), ("link", "link", "Lien")]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { item in
                Button { selection = item.0 } label: {
                    Image(systemName: item.1)
                        .font(.system(size: 17))
                        .frame(width: 64, height: 42)
                        .foregroundStyle(selection == item.0 ? Color.primary : Color.secondary)
                        .background(selection == item.0 ? Color.page : Color.clear, in: Capsule())
                        .shadow(color: selection == item.0 ? .black.opacity(0.14) : .clear, radius: 2, y: 1)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(item.2)
                .accessibilityLabel(item.2)
            }
        }
        .padding(4)
        .background(Color.soft, in: Capsule())
        .overlay(Capsule().stroke(Color.line))
    }
}

struct RecentRow: View {
    let session: Session
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    var body: some View {
        let subj = library.root(of: session.subjectID)
        Button { state.go(.course(session.id)) } label: {
            HStack(spacing: 14) {
                SubjectDot(color: subj?.color ?? Color.secondary.opacity(0.5))
                HStack(spacing: 0) {
                    Text(session.title).lineLimit(1)
                    Text(" · \(library.path(of: session.subjectID) ?? "à ranger")").foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if session.status == .running {
                    Text("en cours").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.orange)
                } else {
                    Text(Fmt.long(session.duration)).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Text(Fmt.relativeDay(session.when)).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .frame(width: 80, alignment: .trailing)
            }
            .font(.system(size: 14))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButton())
        .courseMenu(session)
    }
}

struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.soft : Color.clear, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct NextEventCard: View {
    let event: CourseEvent
    @EnvironmentObject var library: LibraryStore
    @State private var reminded = false

    var body: some View {
        let subj = Analyzer.matchSubject(event.title, library.roots)
        HStack(spacing: 14) {
            Image(systemName: "calendar")
                .font(.system(size: 16))
                .foregroundStyle(subj?.color ?? .accentColor)
                .frame(width: 40, height: 40)
                .background((subj?.color ?? .accentColor).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Words.capitalizedFirst(Fmt.relativeDay(event.start))) \(Fmt.hourText(event.start)) · \(event.title)")
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text("D'après ton emploi du temps · la transcription sera rangée dans \(subj?.name ?? event.subjectGuess)")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(reminded ? "Rappel prévu ✓" : "Me le rappeler") {
                Task { reminded = await Reminders.toggle(event) }
            }
            .buttonStyle(OutlineButton(compact: true))
        }
        .padding(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
        .onAppear { reminded = Reminders.isScheduled(event) }
    }
}

/// Carte « Transcription terminée » avec le nom et le rangement proposés.
struct SuggestionCard: View {
    let session: Session
    let suggestion: Suggestion
    var detail = ""
    var onDelete: (() -> Void)? = nil
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var title = ""
    @State private var choice = "none"
    @State private var kind = "CM"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(Color.green, in: Circle())
                Text("Transcription terminée").font(.system(size: 13.5, weight: .semibold))
                Text(detail.isEmpty ? "\(session.sourceName) · \(Fmt.long(session.duration))" : detail)
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let onDelete { DeleteIcon(action: onDelete) }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.softer)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nom proposé").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    TextField("Nom du cours", text: $title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
                }
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Matière").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        SubjectMenu(choice: $choice, proposedNew: suggestion.newSubjectName)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Type").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        KindPicker(kind: $kind)
                    }
                }
                if !suggestion.reasons.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Pourquoi cette proposition").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(suggestion.reasons, id: \.self) { r in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: r.icon).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 16)
                                Text(r.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.softer, in: RoundedRectangle(cornerRadius: 12))
                }
                HStack(spacing: 8) {
                    Button("Ranger dans \(targetName)") { commit() }
                        .buttonStyle(PrimaryButton())
                        .keyboardShortcut(.defaultAction)
                    Button("Ouvrir le cours") {
                        commit()
                        state.finishedID = nil
                        state.go(.course(session.id))
                    }
                    .buttonStyle(OutlineButton())
                    Button {
                        state.askRewrite([session.id], label: title.isEmpty ? session.title : title)
                    } label: { Label("Mise en page IA", systemImage: "sparkles") }
                    .buttonStyle(OutlineButton())
                    Spacer()
                    Button("Plus tard") { state.finishedID = nil }
                        .buttonStyle(.plain).foregroundStyle(.secondary).font(.system(size: 13))
                }
                Label(suggestion.byModel ? "Analysé par l'IA d'Apple, sur ton Mac : rien n'est envoyé sur internet."
                      : (suggestion.note ?? "Analyse sans IA, sur ton Mac (emploi du temps, vocabulaire du cours)."),
                      systemImage: suggestion.byModel ? "sparkles" : "info.circle")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .padding(18)
        }
        .background(Color.page)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.line))
        .shadow(color: .black.opacity(0.08), radius: 16, y: 8)
        .onAppear {
            title = suggestion.title
            kind = suggestion.kind
            choice = state.proposedFolder(suggestion).map { "id:\($0.uuidString)" } ?? suggestion.newSubjectName.map { "new:\($0)" } ?? "none"
        }
        .onChange(of: kind) { old, new in
            // changer de type déplace vers le sous-dossier du type, s'il existe
            let (id, _) = SubjectMenu.parse(choice)
            guard let id, let root = library.root(of: id) else { return }
            let current = library.subject(id)
            if current?.id == root.id || current.map({ Kinds.matches(folder: $0.name, kind: old) }) == true {
                choice = "id:\(library.defaultFolder(root: root.id, kind: new).uuidString)"
            }
        }
    }

    private var targetName: String {
        SubjectMenu.name(for: choice, library: library) ?? "Mes cours"
    }

    private func commit() {
        let (sid, newName) = SubjectMenu.parse(choice)
        state.file(session.id, title: title, subjectID: sid, newSubjectName: newName, kind: kind, suggestion: suggestion)
        // nouvelle matière : rangée dans son sous-dossier du type s'il vient d'être créé
    }
}

/// Choix d'une matière : existante, nouvelle (proposée) ou aucune.
struct SubjectMenu: View {
    @Binding var choice: String
    var proposedNew: String?
    @EnvironmentObject var library: LibraryStore

    static func parse(_ c: String) -> (UUID?, String?) {
        if c.hasPrefix("id:") { return (UUID(uuidString: String(c.dropFirst(3))), nil) }
        if c.hasPrefix("new:") { return (nil, String(c.dropFirst(4))) }
        return (nil, nil)
    }

    @MainActor static func name(for c: String, library: LibraryStore) -> String? {
        let (id, n) = parse(c)
        if let id { return library.path(of: id) }
        return n
    }

    @State private var creating = false
    @State private var newName = ""

    var body: some View {
        let parsed = Self.parse(choice)
        let newName0 = parsed.1
        let subj = library.subject(parsed.0)
        if creating {
            HStack(spacing: 6) {
                TextField("Nom de la nouvelle matière", text: $newName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .padding(.horizontal, 10)
                    .frame(width: 220, height: 32)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.accentColor.opacity(0.6)))
                    .onSubmit(confirmNew)
                Button(action: confirmNew) { Image(systemName: "checkmark") }
                    .buttonStyle(OutlineButton(compact: true))
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button { creating = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        } else {
            Menu {
                FolderMenuItems { choice = "id:\($0.uuidString)" }
                if let p = proposedNew, !library.roots.contains(where: { SubjectDetector.key($0.name) == SubjectDetector.key(p) }) {
                    Divider()
                    Button("Nouvelle matière : \(p)") { choice = "new:\(p)" }
                }
                Divider()
                Button("Créer une nouvelle matière…") {
                    newName = newName0 ?? ""
                    creating = true
                }
                Button("Sans matière") { choice = "none" }
            } label: {
                HStack(spacing: 8) {
                    SubjectDot(color: subj.flatMap { library.color(of: $0.id) }.map { Color(hex: $0) } ?? (newName0 != nil ? .accentColor : .secondary), size: 11, square: true)
                    Text(subj.flatMap { library.path(of: $0.id) } ?? newName0.map { "\($0) (nouvelle)" } ?? "Sans matière")
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(height: 32)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
        }
    }

    private func confirmNew() {
        let n = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        if let existing = library.roots.first(where: { SubjectDetector.key($0.name) == SubjectDetector.key(n) }) {
            choice = "id:\(existing.id.uuidString)"
        } else {
            choice = "new:\(n)"
        }
        creating = false
    }
}

/// Code de chiffrement à saisir sur ce Mac.
struct CodeCard: View {
    @EnvironmentObject var library: LibraryStore
    @State private var code = ""
    @State private var error: String?
    var body: some View {
        Card {
            HStack(spacing: 8) {
                Image(systemName: "lock")
                Text("Tes cours sont chiffrés").font(.system(size: 14, weight: .semibold))
            }
            Text("Entre le code de chiffrement choisi pour tes cours afin de les ouvrir sur ce Mac.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
            HStack {
                SecureField("Code de chiffrement", text: $code).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                Button("Ouvrir mes cours") {
                    do { try library.unlock(code: code); code = "" } catch { self.error = error.localizedDescription }
                }
                .buttonStyle(PrimaryButton())
                .disabled(code.isEmpty)
            }
            if let error { Text(error).font(.system(size: 12.5)).foregroundStyle(.red) }
        }
    }
}


/// Fin de transcription (terminée ou arrêtée) : analyse en cours, proposition de nom et de rangement, ou simple bilan.
struct FinishedCard: View {
    let id: UUID
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var controller: SessionController
    @State private var confirmDelete = false

    var body: some View {
        if let s = library.session(id) {
            Group {
                if s.analyzing {
                    Card {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Transcription terminée").font(.system(size: 14, weight: .semibold))
                                Text(Analyzer.modelAvailable ? "L'IA d'Apple lit le cours sur ce Mac pour lui trouver un nom et une place…" : "Analyse du cours sur ce Mac pour lui trouver un nom et une place…")
                                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            DeleteIcon { confirmDelete = true }
                        }
                    }
                } else if s.needsFiling, let sug = s.suggestion {
                    SuggestionCard(session: s, suggestion: sug, detail: controller.session?.id == id ? controller.detail : "",
                                   onDelete: { confirmDelete = true })
                        .id(s.id)
                } else {
                    Card {
                        HStack {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Transcription terminée : \(s.title)").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                if let path = library.path(of: s.subjectID) {
                                    Text("Rangé dans \(path)").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                } else if s.segments.isEmpty {
                                    Text("Aucun texte n'a été transcrit.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if !s.segments.isEmpty {
                                RewriteButton(ids: [s.id], label: s.title)
                                Button("Ouvrir le cours") {
                                    state.finishedID = nil
                                    state.go(.course(s.id))
                                }
                                .buttonStyle(OutlineButton(compact: true))
                            }
                            DeleteIcon { confirmDelete = true }
                            Button { state.finishedID = nil } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("Fermer")
                        }
                        if let w = controller.warning, controller.session?.id == id {
                            Text(w).font(.system(size: 12.5)).foregroundStyle(.orange)
                        }
                    }
                }
            }
            .confirmationDialog("Supprimer « \(s.title) » ?", isPresented: $confirmDelete) {
                Button("Supprimer le texte et l'audio", role: .destructive) {
                    state.finishedID = nil
                    library.delete(s)
                }
            } message: {
                Text("Cette action est définitive.")
            }
        }
    }
}

/// Petite poubelle rouge.
struct DeleteIcon: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.red)
                .frame(width: 30, height: 30)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help("Supprimer cette transcription")
    }
}
