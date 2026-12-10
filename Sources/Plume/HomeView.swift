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
    @State private var importing = false
    @State private var targeted = false
    @State private var link = ""
    @State private var apps: [AudioApp] = []
    @State private var appChoice: Int32 = -1
    @State private var locales: [Locale] = []
    /// Source ouverte sous les petites cartes (« app » ou « link »).
    @State private var panel: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("Que veux-tu transcrire ?")
                    .uiFont(24, weight: .bold)
                    .uiPadding(.top, 14)
                sources
                    .uiMaxWidth(560)
                    .uiPadding(.top, 18)
                chips.uiPadding(.top, 12)
                VStack(spacing: 18) {
                    if library.needsCode { CodeCard() }
                    activity
                    nextEvent
                    recents
                }
                .uiMaxWidth(680)
                .uiPadding(.top, 26)
            }
            .frame(maxWidth: .infinity)
            .uiPadding(.horizontal, 24)
            .uiPadding(.bottom, 32)
        }
        // un fichier glissé n'importe où sur l'accueil
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for p in providers {
                _ = p.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in state.enqueue([url]) }
                }
            }
            return true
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

    // MARK: - Sources : le micro en grand, puis fichier, visio et lien

    private var sources: some View {
        VStack(spacing: 10) {
            // le micro, l'usage principal
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Écouter la salle avec le micro").uiFont(17, weight: .bold)
                    Text("Pour un cours en présentiel. Le texte s'écrit en direct.").uiFont(13).foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Button("Démarrer") { controller.startMic(options: state.liveOptions(title: "Cours en présentiel")) }
                    .buttonStyle(PrimaryButton())
                    .disabled(controller.isActive)
            }
            .uiPadding(20)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.55), lineWidth: 1))

            HStack(spacing: 10) {
                small("file", "Un fichier", targeted ? "Lâche-le ici" : "Audio ou vidéo, ou glisse-le ici") { importing = true }
                small("app", "Une visio", "Zoom, Teams, Meet…") { toggle("app") }
                small("link", "Un lien", "Vidéo en ligne, différé") { toggle("link") }
            }

            if panel == "app" { appPanel.transition(.opacity.combined(with: .move(edge: .top))) }
            if panel == "link" { linkPanel.transition(.opacity.combined(with: .move(edge: .top))) }
        }
        .animation(.easeInOut(duration: 0.2), value: panel)
    }

    private func toggle(_ p: String) {
        panel = panel == p ? nil : p
        if panel == "app" { refreshApps() }
    }

    private func small(_ id: String, _ title: String, _ sub: String, action: @escaping () -> Void) -> some View {
        let on = panel == id || (id == "file" && targeted)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).uiFont(14, weight: .semibold)
                Text(sub).uiFont(12).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .uiPadding(14)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(on ? Color.primary.opacity(0.55) : Color.line, lineWidth: 1))
            .hoverFill(RoundedRectangle(cornerRadius: 14), 0.03)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private func panelBox<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .uiPadding(16)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
    }

    private var appPanel: some View {
        panelBox {
            Text("Écouter une application, sans le son").uiFont(14, weight: .semibold)
            HStack(spacing: 8) {
                Picker("", selection: $appChoice) {
                    Text("Tout le son du Mac").tag(Int32(-1))
                    Divider()
                    ForEach(apps) { a in
                        Text(a.playing ? "\(a.name) · joue du son" : a.name).tag(a.pid)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Button { refreshApps() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(OutlineButton(compact: true))
                    .help("Actualiser la liste")
                Spacer(minLength: 8)
                Button("Démarrer") { startApp() }
                    .buttonStyle(PrimaryButton(compact: true))
                    .disabled(controller.isActive)
            }
            Toggle("Couper le son de cette application", isOn: $mute).toggleStyle(.checkbox).uiFont(12.5)
        }
    }

    private var linkPanel: some View {
        panelBox {
            HStack(spacing: 8) {
                TextField("Colle le lien du cours : https://… (EPI, Moodle, YouTube…)", text: $link)
                    .textFieldStyle(.plain)
                    .uiFont(13.5)
                    .uiPadding(.horizontal, 12)
                    .uiHeight(34)
                    .background(Color.softer, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                    .onSubmit(go)
                Button("Transcrire", action: go)
                    .buttonStyle(PrimaryButton(compact: true))
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || controller.isActive)
            }
            HStack {
                Text("Transcrit en quelques minutes. Si le site demande une connexion, il s'ouvre dans le navigateur intégré.")
                    .uiFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Ouvrir le navigateur intégré") { state.go(.browser) }.buttonStyle(OutlineButton(compact: true))
            }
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
            .uiPadding(.horizontal, 10)
            .uiHeight(28)
            .overlay(Capsule().stroke(Color.line))
            if !state.queue.isEmpty {
                Text("\(state.queue.count) fichier\(state.queue.count > 1 ? "s" : "") en attente")
                    .uiFont(12.5).foregroundStyle(.secondary).uiPadding(.leading, 6)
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
                        Text(s.title).uiFont(15, weight: .semibold).lineLimit(1)
                        Text(statusText).uiFont(12.5).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    PauseButton()
                    MuteButton()
                    Button("Voir le texte") { state.go(.live) }.buttonStyle(OutlineButton(compact: true))
                    Button("Arrêter") { controller.stop() }.buttonStyle(OutlineButton(compact: true))
                }
                if let p = controller.progress { ProgressView(value: p).tint(.primary) }
                if let w = controller.warning { Text(w).uiFont(12.5).foregroundStyle(.orange) }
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
            Button { state.settingsSection = .calendar; state.go(.settings) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.plus")
                    Text("Relie ton emploi du temps pour ranger tes cours automatiquement")
                }
                .uiFont(13)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(PressStyle())
        }
    }

    // MARK: - Récents

    private var recents: some View {
        let list = library.sessions.sorted { $0.created > $1.created }.prefix(5)
        return VStack(alignment: .leading, spacing: 2) {
            if !list.isEmpty {
                HStack {
                    Text("Récents").uiFont(15, weight: .semibold)
                    Spacer()
                    Button("Tout voir") { state.go(.courses) }.buttonStyle(PressStyle()).foregroundStyle(.secondary).uiFont(13)
                }
                .uiPadding(.horizontal, 12)
                .uiPadding(.bottom, 4)
                ForEach(Array(list)) { s in RecentRow(session: s) }
            }
        }
    }
}

/// Sélecteur de source : fichier, micro, application, lien.
struct SourcePicker: View {
    @Binding var selection: String
    @Namespace private var space
    private let items = [("mic", "mic", "Transcription en direct (micro)"), ("file", "folder", "Fichier"),
                         ("app", "macwindow", "Application (Zoom, Teams…)"), ("link", "link", "Lien")]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { item in
                let on = selection == item.0
                Button { selection = item.0 } label: {
                    Image(systemName: item.1)
                        .uiFont(17)
                        .uiFrame(width: 64, height: 42)
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .background {
                            if on {
                                Capsule().fill(Color.page)
                                    .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "source", in: space)
                            }
                        }
                        .hoverFill(Capsule(), on ? 0 : 0.07)
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .help(item.2)
                .accessibilityLabel(item.2)
            }
        }
        .uiPadding(4)
        .background(Color.soft, in: Capsule())
        .overlay(Capsule().stroke(Color.line))
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: selection)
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
                // la couleur de la matière : le même petit trait que dans Mes cours
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(subj?.color ?? Color.secondary.opacity(0.3))
                    .uiFrame(width: 3, height: 16)
                    .padding(.trailing, -6)
                HStack(spacing: 0) {
                    Text(session.title).lineLimit(1)
                    Text(" · \(library.path(of: session.subjectID) ?? "à ranger")").foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if session.status == .running {
                    Text("en cours").uiFont(12.5, weight: .semibold).foregroundStyle(.orange)
                } else {
                    Text(Fmt.long(session.duration)).uiFont(12.5).foregroundStyle(.secondary)
                }
                Text(Fmt.dayShort.string(from: session.when)).uiFont(12.5).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    .frame(width: 80, alignment: .trailing)
            }
            .uiFont(14)
            .uiPadding(.horizontal, 12)
            .uiPadding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButton())
        .courseMenu(session)
    }
}

struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowBody(label: configuration.label, pressed: configuration.isPressed)
    }
}

/// Ligne de liste : s'éclaire au survol, glisse un peu vers la droite, s'enfonce au clic.
private struct RowBody<L: View>: View {
    let label: L
    let pressed: Bool
    @State private var hover = false
    var body: some View {
        label
            .offset(x: hover ? 3 : 0)
            .background(pressed ? Color.soft : (hover ? Color.primary.opacity(0.045) : Color.clear), in: RoundedRectangle(cornerRadius: 10))
            .scaleEffect(pressed ? 0.99 : 1)
            .onHover { hover = $0 }
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hover)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: pressed)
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
                .uiFont(16)
                .foregroundStyle(subj?.color ?? .accentColor)
                .uiFrame(width: 40, height: 40)
                .background((subj?.color ?? .accentColor).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Words.capitalizedFirst(Fmt.relativeDay(event.start))) \(Fmt.hourText(event.start)) · \(event.title)")
                    .uiFont(14, weight: .semibold).lineLimit(1)
                Text("D'après ton emploi du temps · la transcription sera rangée dans \(subj?.name ?? event.subjectGuess)")
                    .uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(reminded ? "Rappel prévu ✓" : "Me le rappeler") {
                Task { reminded = await Reminders.toggle(event) }
            }
            .buttonStyle(OutlineButton(compact: true))
        }
        .uiPadding(14)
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
    @Environment(\.bareCard) private var bare
    @State private var title = ""
    @State private var choice = "none"
    @State private var kind = "CM"
    @State private var eventChoice: String?           // créneau de l'emploi du temps
    @State private var nearby: [CourseEvent] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").uiFont(11, weight: .heavy).foregroundStyle(.white)
                    .uiFrame(width: 22, height: 22).background(Color.green, in: Circle())
                Text("Transcription terminée").uiFont(13.5, weight: .semibold)
                Text(detail.isEmpty ? "\(session.sourceName) · \(Fmt.long(session.duration))" : detail)
                    .uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let onDelete { DeleteIcon(action: onDelete) }
            }
            .uiPadding(.horizontal, 18)
            .uiPadding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.softer)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nom proposé").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                    TextField("Nom du cours", text: $title)
                        .textFieldStyle(.plain)
                        .uiFont(17, weight: .semibold)
                        .uiPadding(.horizontal, 12)
                        .uiHeight(42)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
                }
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Matière").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                        SubjectMenu(choice: $choice, proposedNew: suggestion.newSubjectName)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Type").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                        KindPicker(kind: $kind)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Créneau de l'emploi du temps").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                    eventMenu
                }
                if !suggestion.reasons.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Pourquoi cette proposition").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                        ForEach(suggestion.reasons, id: \.self) { r in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: r.icon).uiFont(12).foregroundStyle(.secondary).uiFrame(width: 16)
                                Text(r.text).uiFont(13).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .uiPadding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.softer, in: RoundedRectangle(cornerRadius: 12))
                }
                HStack(spacing: 8) {
                    Button("Ranger") { commit() }
                        .buttonStyle(OutlineButton())
                        .keyboardShortcut(.defaultAction)
                        .help("Ranger dans \(targetName)")
                    Button("Ouvrir le cours") {
                        commit()
                        state.finishedID = nil
                        state.go(.course(session.id))
                    }
                    .buttonStyle(OutlineButton())
                    Button {
                        state.askRewrite([session.id], label: title.isEmpty ? session.title : title)
                    } label: { Label { Text("Mise en page IA") } icon: { Image(systemName: "sparkles").foregroundStyle(.purple) } }
                    .buttonStyle(OutlineButton())
                    Spacer()
                    Button("Plus tard") { state.finishedID = nil }
                        .buttonStyle(PressStyle()).foregroundStyle(.secondary).uiFont(13)
                }
                Label(suggestion.byModel ? "Analysé par l'IA d'Apple, sur ton Mac : rien n'est envoyé sur internet."
                      : (suggestion.note ?? "Analyse sans IA, sur ton Mac (emploi du temps, vocabulaire du cours)."),
                      systemImage: suggestion.byModel ? "sparkles" : "info.circle")
                    .uiFont(11.5).foregroundStyle(.secondary)
            }
            .uiPadding(18)
        }
        .background(Color.page)
        .clipShape(RoundedRectangle(cornerRadius: bare ? 0 : 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(bare ? Color.clear : Color.line))
        .shadow(color: .black.opacity(bare ? 0 : 0.08), radius: 16, y: 8)
        .onAppear {
            title = suggestion.title
            kind = suggestion.kind
            choice = state.proposedFolder(suggestion).map { "id:\($0.uuidString)" } ?? suggestion.newSubjectName.map { "new:\($0)" } ?? "none"
            eventChoice = suggestion.eventID ?? session.eventID
            let day = Calendar.current.startOfDay(for: session.when)
            nearby = state.schedule.events(from: day.addingTimeInterval(-6 * 86400), to: day.addingTimeInterval(86400))
                .filter { $0.start <= session.when.addingTimeInterval(3600) }
                .sorted { abs($0.start.timeIntervalSince(session.when)) < abs($1.start.timeIntervalSince(session.when)) }
                .prefix(25).map { $0 }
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

    private var eventMenu: some View {
        let cur = nearby.first { $0.id == eventChoice }
        return Menu {
            Button((eventChoice == nil ? "✓ " : "") + "Aucun créneau") { eventChoice = nil }
            Divider()
            ForEach(nearby) { e in
                Button((e.id == eventChoice ? "✓ " : "") + "\(Fmt.dayShort.string(from: e.start)), \(Fmt.hourText(e.start)) · \(e.title)") { pick(e) }
            }
            if nearby.isEmpty {
                Text("Aucun créneau ces derniers jours")
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "calendar").foregroundStyle(.secondary)
                Text(cur.map { "\(Fmt.dayShort.string(from: $0.start)), \(Fmt.hourText($0.start)) · \($0.title)" } ?? "Aucun créneau")
                    .lineLimit(1)
            }
        }
        .menuStyle(.borderlessButton)
        .uiPadding(.horizontal, 12)
        .uiHeight(32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
    }

    /// Choisir un créneau reprend sa matière et son type.
    private func pick(_ e: CourseEvent) {
        eventChoice = e.id
        if let k = e.kind { kind = k }
        if let subj = Analyzer.matchSubject(e.title, library.roots) {
            choice = "id:\(library.defaultFolder(root: subj.id, kind: e.kind ?? kind).uuidString)"
        }
    }

    private var targetName: String {
        SubjectMenu.name(for: choice, library: library) ?? "Mes cours"
    }

    private func commit() {
        let (sid, newName) = SubjectMenu.parse(choice)
        state.file(session.id, title: title, subjectID: sid, newSubjectName: newName, kind: kind, suggestion: suggestion)
        if let e = nearby.first(where: { $0.id == eventChoice }) {
            state.link(session.id, to: e, takeSubject: false)
        } else if eventChoice == nil {
            state.unlink(session.id)
        }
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
                    .uiFont(13.5)
                    .uiPadding(.horizontal, 10)
                    .uiFrame(width: 220, height: 32)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.accentColor.opacity(0.6)))
                    .onSubmit(confirmNew)
                Button(action: confirmNew) { Image(systemName: "checkmark") }
                    .buttonStyle(OutlineButton(compact: true))
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button { creating = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(PressStyle()).foregroundStyle(.secondary)
            }
        } else {
          HStack(spacing: 6) {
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
            .uiPadding(.horizontal, 12)
            .uiHeight(32)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
            PlusButton(help: "Nouvelle matière") {
                newName = ""
                creating = true
            }
          }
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
                Text("Tes cours sont chiffrés").uiFont(14, weight: .semibold)
            }
            Text("Entre le code de chiffrement choisi pour tes cours afin de les ouvrir sur ce Mac.")
                .uiFont(12.5).foregroundStyle(.secondary)
            HStack {
                SecureField("Code de chiffrement", text: $code).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                Button("Ouvrir mes cours") {
                    do { try library.unlock(code: code); code = "" } catch { self.error = error.localizedDescription }
                }
                .buttonStyle(PrimaryButton())
                .disabled(code.isEmpty)
            }
            if let error { Text(error).uiFont(12.5).foregroundStyle(.red) }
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
                                Text("Transcription terminée").uiFont(14, weight: .semibold)
                                Text(Analyzer.modelAvailable ? "L'IA d'Apple lit le cours sur ce Mac pour lui trouver un nom et une place…" : "Analyse du cours sur ce Mac pour lui trouver un nom et une place…")
                                    .uiFont(12.5).foregroundStyle(.secondary)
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
                                Text("Transcription terminée : \(s.title)").uiFont(14, weight: .semibold).lineLimit(1)
                                if let path = library.path(of: s.subjectID) {
                                    Text("Rangé dans \(path)").uiFont(12.5).foregroundStyle(.secondary)
                                } else if s.segments.isEmpty {
                                    Text("Aucun texte n'a été transcrit.").uiFont(12.5).foregroundStyle(.secondary)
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
                                .buttonStyle(PressStyle()).foregroundStyle(.secondary).help("Fermer")
                        }
                        if let w = controller.warning, controller.session?.id == id {
                            Text(w).uiFont(12.5).foregroundStyle(.orange)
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
                .uiFont(13, weight: .medium)
                .foregroundStyle(.red)
                .uiFrame(width: 28, height: 28)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(PressStyle())
        .help("Supprimer cette transcription")
    }
}
