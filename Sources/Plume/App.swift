import AVFoundation
import AppKit
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

enum Page: Hashable {
    case home, courses, calendar, settings, browser, live, revise
    case course(UUID)
    case archive(String)
    case ai(AIWindowPayload)
    /// Classeur d'une matière pour un type de cours (CM, TD…).
    case binder(UUID, String)

    var label: String {
        switch self {
        case .home: return "Transcrire"
        case .courses: return "Mes cours"
        case .calendar: return "Emploi du temps"
        case .revise: return "Réviser"
        case .settings: return "Réglages"
        case .browser: return "Navigateur"
        case .live: return "Transcription"
        case .course: return "Cours"
        case .archive(let y): return "Année \(y)"
        case .ai: return "Mise au propre"
        case .binder: return "Classeur"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    let library: LibraryStore
    let controller: SessionController
    let browser: BrowserModel
    let updater = Updater()
    /// Thème des réglages à ouvrir (depuis un autre écran).
    @Published var settingsSection: SettingsSection?
    /// Menu rapide des réglages (sous la roue), ouvert dans la fenêtre.
    @Published var quickSettings = false
    let schedule: ScheduleStore

    @Published var page: Page = .home
    @Published private(set) var history: [Page] = []
    @Published var forwardStack: [Page] = []
    @Published private(set) var queue: [URL] = []
    /// Cours qui vient d'être transcrit (carte de fin sur l'accueil, ou fenêtre ailleurs).
    @Published var finishedID: UUID?
    /// La carte de fin s'ouvre en fenêtre quand on n'est pas sur l'accueil (arrêt depuis le direct, le navigateur…).
    @Published var finishSheet = false
    @Published var editingSubject: Subject?
    /// Lien ouvert dans le navigateur : la transcription démarre dès que la vidéo joue.
    @Published var autoTranscribe = false
    @Published var notice: String?
    /// Le bouton du message (« Ne pas suivre »…), pour ce message-là seulement.
    @Published var noticeAction: NoticeAction?
    /// Mot recherché depuis « Mes cours », surligné dans le cours ouvert.
    @Published var findText = ""
    /// Matières trouvées dans l'emploi du temps, à proposer (fenêtre de création).
    @Published var detected: [DetectedSubject]?
    /// Cours à mettre en page par une IA (fenêtre de choix).
    @Published var rewriteTarget: RewriteTarget?
    /// Onglet à ouvrir dans la page du cours (1 : mise en page IA).
    @Published var courseTabRequest: Int?
    @Published private(set) var rewriteStatus: String?
    @Published private(set) var rewritingIDs: Set<UUID> = []
    /// Quiz ou cartes en cours de fabrication (clé : le cours, ou la matière + le type pour un classeur).
    @Published private(set) var studyBusy: Set<String> = []
    @Published var studyStatus: String?
    /// Change quand un quiz de classeur est enregistré (les vues le relisent).
    @Published private(set) var studyRevision = 0
    /// Passage à montrer dans la mise en page (« Voir dans le cours » d'un quiz).
    @Published var layoutFind: String?
    /// Ce que fait la touche espace à la place de lecture / pause (retourner une flashcard).
    var spaceAction: (() -> Void)?

    private var pendingEvent: CourseEvent?
    private var resignedAt: Date?
    private var observers: [NSObjectProtocol] = []

    init() {
        Pref.registerDefaults()
        TextScroll.install()
        if Demo.isOn { try? FileManager.default.removeItem(at: LibraryStore.localRootURL) }
        let lib = LibraryStore()
        library = lib
        controller = SessionController(library: lib)
        browser = BrowserModel()
        updater.start()
        schedule = ScheduleStore()
        controller.onFinished = { [weak self] s in self?.finished(s) }

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resignedAt = Date() }
        })
        observers.append(nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        })
        if Demo.isOn { Demo.seed(self) }
        SwipeNav.install(self)
        NotificationCenter.default.addObserver(forName: .openRevisionSettings, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openSettings(.revision) }
        }
        Task { await schedule.sync() }
        Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.schedule.sync() }
        }
        // les documents suivis : relus quand leur fichier change
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.checkDocuments() }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkDocuments() }
        }
    }

    private func becameActive() {
        resignedAt = nil
        if !controller.isActive { library.reloadIfShared() }
        checkDocuments()
    }

    // MARK: - Navigation

    var backLabel: String { history.last?.label ?? "Transcrire" }
    var forwardLabel: String { forwardStack.last?.label ?? "" }

    func go(_ p: Page) {
        guard p != page else { return }
        history.append(page)
        if history.count > 5 { history.removeFirst(history.count - 5) }   // 5 retours en arrière au plus
        forwardStack = []
        page = p
    }

    /// Un nouveau clic sur le menu où l'on est déjà : chaque page revient à son début.
    @Published var reselectTick = 0
    var reselectedTab: Page?

    /// Les réglages, ouverts sur une partie.
    func openSettings(_ section: SettingsSection) {
        settingsSection = section
        go(.settings)
    }

    /// Une matière ouverte dans Mes cours : le retour revient d'abord à la liste (ou au dossier parent).
    private var openFolder: String { UserDefaults.standard.string(forKey: "courses.open") ?? "" }
    var canGoBack: Bool { !history.isEmpty || (page == .courses && !openFolder.isEmpty) }

    /// Retour à la page précédente ; arrivé à l'accueil, l'historique repart de zéro.
    func back() {
        if page == .courses, !openFolder.isEmpty {
            let parent = UUID(uuidString: openFolder).flatMap { library.subject($0)?.parentID }
            UserDefaults.standard.set(parent?.uuidString ?? "", forKey: "courses.open")
            return
        }
        guard let prev = history.popLast() else { return }
        forwardStack.append(page)
        page = prev
        if page == .home { history = [] }
    }

    /// Page suivante (après un retour).
    func forward() {
        guard let next = forwardStack.popLast() else { return }
        history.append(page)
        if history.count > 5 { history.removeFirst(history.count - 5) }
        page = next
    }

    /// Accueil : l'historique repart de zéro (le bouton Retour n'a plus rien à remonter).
    func home() {
        guard page != .home else { return }
        history = []
        forwardStack = []
        page = .home
    }

    // MARK: - Lancer une transcription

    /// Écoute en direct : si un cours de l'emploi du temps a lieu maintenant, on le relie tout de suite.
    func liveOptions(title: String) -> CaptureOptions {
        var o = options(title: title)
        if let e = schedule.event(covering: Date().addingTimeInterval(-60), duration: 120) {
            o.eventID = e.id
            o.title = "\(e.title) · \(Fmt.dayShort.string(from: Date()))"
        }
        return o
    }

    func options(title: String = "", subjectID: UUID? = nil, eventID: String? = nil, recordedAt: Date? = nil) -> CaptureOptions {
        let d = UserDefaults.standard
        return CaptureOptions(title: title, subjectID: subjectID, eventID: eventID, recordedAt: recordedAt,
                              localeID: d.string(forKey: Pref.locale) ?? "fr-FR",
                              record: true, mute: d.bool(forKey: Pref.mute))
    }

    /// Fichiers ou dossiers déposés : transcrits l'un après l'autre.
    func enqueue(_ urls: [URL], event: CourseEvent? = nil) {
        // les documents (PDF, Word…) sont importés, pas transcrits
        let docs = urls.filter(DocReader.canRead)
        if !docs.isEmpty { importDocuments(docs, into: nil) }
        let files = Self.expand(urls.filter { !DocReader.canRead($0) })
        if files.isEmpty && !docs.isEmpty { return }
        guard !files.isEmpty else {
            notice = "Aucun fichier audio ou vidéo trouvé."
            return
        }
        if let event { pendingEvent = event }
        queue.append(contentsOf: files)
        startNext()
    }

    func clearQueue() { queue.removeAll() }

    private func startNext() {
        guard !controller.isActive, !queue.isEmpty else { return }
        let url = queue.removeFirst()
        let ev = pendingEvent
        pendingEvent = nil
        Task {
            let date = await Self.recordingDate(url)
            let opts = options(title: url.deletingPathExtension().lastPathComponent, eventID: ev?.id, recordedAt: ev?.start ?? date)
            controller.startFile(url, startAt: 0, options: opts)
        }
    }

    static func expand(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        let fm = FileManager.default
        func isMedia(_ u: URL) -> Bool {
            guard let t = UTType(filenameExtension: u.pathExtension.lowercased()) else { return false }
            return t.conforms(to: .audiovisualContent) || t.conforms(to: .audio) || t.conforms(to: .movie)
        }
        for u in urls {
            _ = u.startAccessingSecurityScopedResource()
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let items = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?
                    .compactMap { $0 as? URL }.filter(isMedia) ?? []
                out += items.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            } else if isMedia(u) {
                out.append(u)
            }
        }
        return out
    }

    /// Date d'enregistrement inscrite dans le fichier (dictaphone, caméra…), si elle existe.
    static func recordingDate(_ url: URL) async -> Date? {
        let asset = AVURLAsset(url: url)
        if let item = try? await asset.load(.creationDate), let d = try? await item.load(.dateValue) { return d }
        return nil
    }

    /// Lien collé : fichier ou flux → téléchargé directement ; page de cours → navigateur intégré.
    func transcribeLink(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host != nil else {
            notice = "Cette adresse n'est pas valide."
            return
        }
        let path = url.path.lowercased()
        let mediaExt = ["mp4", "m4a", "mp3", "mov", "m4v", "aac", "wav"]
        if path.hasSuffix(".m3u8") || mediaExt.contains(url.pathExtension.lowercased()) {
            let src: MediaSource = path.hasSuffix(".m3u8") ? .hls(url) : .file(url)
            let fetcher = Fetcher(cookies: [], userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15", referer: nil)
            controller.startFetch(src, fetcher: fetcher, startAt: 0, options: options(title: url.deletingPathExtension().lastPathComponent)) { [weak self] why in
                guard let self else { return }
                self.notice = "Téléchargement direct impossible (\(why)). Le lien s'ouvre dans le navigateur intégré."
                self.openInBrowser(url)
            }
        } else {
            openInBrowser(url)
        }
    }

    private func openInBrowser(_ url: URL) {
        browser.address = url.absoluteString
        browser.go()
        autoTranscribe = true
        go(.browser)
    }

    // MARK: - Fin de transcription : analyse et rangement

    private func finished(_ s: Session) {
        if let a = s.audioFile { library.storeAudio(a) }
        finishedID = s.id
        finishSheet = page != .home
        analyze(s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startNext() }
    }

    /// Renomme le cours et propose où le ranger (jamais rangé sans ta confirmation).
    func analyze(_ s0: Session, force: Bool = false) {
        guard var s = library.session(s0.id) else { return }
        if s.wordCount < 20 {
            if s.subjectID == nil {
                s.needsFiling = true
                library.save(s)
            }
            return
        }
        var event: CourseEvent?
        // l'emploi du temps oriente la proposition (matière, type) ; le rangement attend toujours ta confirmation
        if let eid = s.eventID { event = schedule.event(id: eid, around: s.when) }
        if event == nil, let r = s.recordedAt { event = schedule.event(covering: r, duration: s.duration) }
        s.analyzing = true
        library.save(s)
        // l'analyse raisonne par matière : chaque cours compte pour la matière qui contient son dossier
        let subjects = library.roots
        let others = library.sessions.map { x -> Session in
            var o = x
            o.subjectID = library.root(of: x.subjectID)?.id
            return o
        }
        let snapshot = s
        Task {
            let sug = await Analyzer.suggest(for: snapshot, subjects: subjects, others: others, event: event)
            guard var cur = library.session(snapshot.id) else { return }
            cur.analyzing = false
            // le nom est changé tout de suite ; le rangement attend ta confirmation
            if !sug.title.isEmpty { cur.title = sug.title }
            if cur.kind == nil { cur.kind = sug.kind }
            cur.suggestion = sug
            cur.needsFiling = true
            library.save(cur)
        }
    }

    /// Range un cours : nom, matière (créée si besoin), type.
    func file(_ id: UUID, title: String, subjectID: UUID?, newSubjectName: String?, kind: String, suggestion: Suggestion?) {
        guard var s = library.session(id) else { return }
        var sid = subjectID
        if sid == nil, let n = newSubjectName?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty {
            sid = library.addSubject(name: n).id
        }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { s.title = t }
        s.subjectID = sid
        s.kind = kind
        if !kind.isEmpty { Kinds.add(kind) }
        if let sug = suggestion {
            if let e = sug.eventID { s.eventID = e }
            if !sug.themes.isEmpty { s.themes = sug.themes }
        }
        s.needsFiling = sid == nil
        s.suggestion = nil
        library.save(s)
        if controller.session?.id == id { controller.session = s }
        if finishedID == id { finishedID = nil }
    }

    /// Rattache un cours à un créneau de l'emploi du temps ; il prend la matière et le type du créneau.
    func link(_ id: UUID, to e: CourseEvent, takeSubject: Bool = true) {
        guard var s = library.session(id) else { return }
        for var other in library.sessions where other.eventID == e.id && other.id != id {
            other.eventID = nil
            library.save(other)
        }
        s.eventID = e.id
        if s.recordedAt == nil { s.recordedAt = e.start }
        if takeSubject {
            if let k = e.kind {
                s.kind = k
                Kinds.add(k)
            }
            if let subj = Analyzer.matchSubject(e.title, library.roots) {
                s.subjectID = library.defaultFolder(root: subj.id, kind: s.kind)
                s.needsFiling = false
                s.suggestion = nil
            }
        }
        library.save(s)
        if controller.session?.id == id { controller.session = s }
    }

    func unlink(_ id: UUID) {
        guard var s = library.session(id) else { return }
        s.eventID = nil
        library.save(s)
    }

    func accept(_ s: Session) {
        guard let sug = s.suggestion else { return }
        file(s.id, title: sug.title, subjectID: sug.subjectID.map { library.defaultFolder(root: $0, kind: sug.kind) },
             newSubjectName: sug.newSubjectName, kind: sug.kind, suggestion: sug)
    }

    /// Dossier proposé pour un cours : le sous-dossier du type dans la matière proposée.
    func proposedFolder(_ sug: Suggestion) -> UUID? {
        sug.subjectID.map { library.defaultFolder(root: $0, kind: sug.kind) }
    }

    func move(_ id: UUID, to subject: UUID?) {
        guard var s = library.session(id) else { return }
        s.subjectID = subject
        s.needsFiling = subject == nil
        if subject != nil { s.suggestion = nil }
        library.save(s)
        if finishedID == id, subject != nil { finishedID = nil }
    }

    func setKind(_ id: UUID, _ kind: String) {
        guard var s = library.session(id) else { return }
        s.kind = kind
        library.save(s)
    }

    // MARK: - Mise en page par une IA

    /// Mode démonstration : une mise en page en cours, pour vérifier la barre du haut.
    func demoBusy() { rewriteStatus = "Mise au propre · IA d'Apple · partie 4/12" }

    func askRewrite(_ ids: [UUID], label: String) {
        let list = ids.filter { library.session($0)?.segments.isEmpty == false }
        guard !list.isEmpty else {
            notice = "Rien à mettre en page : aucun texte transcrit."
            return
        }
        if list.count == 1, let id = list.first {
            courseTabRequest = 1
            go(.course(id))
        } else {
            go(.ai(AIWindowPayload(ids: list)))
        }
    }

    /// Cours précédent du même dossier, déjà mis au propre, et son plan (les titres de sa mise en page).
    func previousLayout(for id: UUID) -> (title: String, plan: String)? {
        guard let s = library.session(id), let folder = s.subjectID else { return nil }
        let prev = library.laidOutCourses(in: folder).filter { $0.id != id && $0.when < s.when }.last
        guard let p = prev, let r = p.rewrites.last else { return nil }
        let heads = r.text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("#") || $0.range(of: #"^(?:[IVX]+|[A-Z]|\d+)[.)] "#, options: .regularExpression) != nil }
            .prefix(40)
        guard !heads.isEmpty else { return nil }
        return (p.title, heads.joined(separator: "\n"))
    }

    func startRewrite(_ ids: [UUID], style: AIStyle, custom: String, provider: AIProvider, continuePlan: Bool = false) {
        rewritingIDs.formUnion(ids)
        Task {
            var done = 0
            for (n, id) in ids.enumerated() {
                guard let s = library.session(id), !s.segments.isEmpty else { continue }
                let prefix = ids.count > 1 ? "Mise au propre \(n + 1)/\(ids.count)" : "Mise au propre"
                rewriteStatus = "\(prefix) · \(provider.short)…"
                do {
                    let previous = continuePlan ? previousLayout(for: id)?.plan : nil
                    let text = try await Rewriter.run(text: s.isDocument ? s.documentMarkdown : s.segments.map(\.text).joined(separator: " "), title: s.title,
                                                      style: style, custom: custom, provider: provider,
                                                      previousPlan: previous) { [weak self] step in
                        Task { @MainActor in self?.rewriteStatus = "\(prefix) · \(provider.short) · \(step)" }
                    }
                    if var cur = library.session(id) {
                        cur.rewrites.append(Rewrite(style: style, prompt: style == .custom ? custom : nil, provider: provider.short,
                                                    model: provider == .apple ? "" : provider.model, text: text))
                        library.save(cur)
                        done += 1
                    }
                } catch {
                    notice = "Mise au propre impossible : \(error.localizedDescription)"
                    rewritingIDs.subtract(ids)
                    rewriteStatus = nil
                    return
                }
                rewritingIDs.remove(id)
            }
            rewriteStatus = nil
            if done > 0 {
                notice = done == 1 ? "Mise au propre terminée : copie-la et colle-la à la suite de ton cours." : "\(done) cours mis au propre."
            }
        }
    }

    /// Quiz ou cartes demandés à l'IA configurée.
    func startStudy(quiz: Bool, sessions ids: [UUID], binder: (UUID, String)?, provider: AIProvider, prefs: StudyPrefs, key: String, title: String) {
        let list = ids.compactMap { library.session($0) }
        guard !list.isEmpty else { return }
        studyBusy.insert(key)
        studyStatus = (quiz ? "Quiz" : "Flashcards") + " · \(provider.short)…"
        Task {
            do {
                let r = try await StudyAI.generate(quiz: quiz, prefs: prefs, title: title, text: StudyAI.sources(list), provider: provider) { [weak self] step in
                    Task { @MainActor in self?.studyStatus = (quiz ? "Quiz" : "Flashcards") + " · \(provider.short) · \(step)" }
                }
                keepStudy(quiz: quiz, questions: r.questions, cards: r.cards, sessions: ids, binder: binder, provider: provider.short)
            } catch {
                notice = (quiz ? "Quiz" : "Cartes") + " impossible\(quiz ? "" : "s") : \(error.localizedDescription)"
            }
            studyBusy.remove(key)
            studyStatus = nil
        }
    }

    /// Réponse d'un site d'IA (copiée) : un quiz ou des cartes. Renvoie un message d'erreur, ou nil si c'est enregistré.
    func saveStudyWeb(quiz: Bool, text: String, sessions ids: [UUID], binder: (UUID, String)?, site: FreeChat, bothWays: Bool) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix(String(StudyAI.system.prefix(40))) {
            return "C'est encore la consigne copiée par Plume. Colle-la dans \(site.name), attends la réponse, copie-la, puis réessaie."
        }
        let qs = quiz ? StudyAI.parseQuiz(t) : []
        let cs = quiz ? [] : StudyAI.parseCards(t, bothWays: bothWays)
        if qs.isEmpty && cs.isEmpty {
            return "Je ne trouve pas \(quiz ? "le quiz" : "les cartes") dans le presse-papiers. Dans \(site.name), clique sur « Copier » sous la réponse (ou sous le bloc de code), puis réessaie."
        }
        keepStudy(quiz: quiz, questions: qs, cards: cs, sessions: ids, binder: binder, provider: site.name)
        return nil
    }

    private func keepStudy(quiz: Bool, questions: [QuizQuestion], cards: [Flashcard], sessions ids: [UUID], binder: (UUID, String)?, provider: String) {
        if quiz {
            var q = Quiz(provider: provider, title: "", questions: questions)
            if binder != nil { q.courses = ids }
            if let (sub, k) = binder {
                var list = BinderStudy.quizzes(sub, k)
                list.append(q)
                BinderStudy.save(list, sub, k)
                studyRevision += 1
            } else if let id = ids.first, var s = library.session(id) {
                s.quizzes.append(q)
                library.save(s)
            }
            notice = "Quiz prêt : \(questions.count) questions."
        } else {
            // chaque carte va dans le cours d'où elle vient (classeur : plusieurs cours à la fois)
            var byCourse: [UUID: [Flashcard]] = [:]
            for var c in cards {
                let i = (c.source ?? 1) - 1
                let id = i >= 0 && i < ids.count ? ids[i] : ids.first
                c.source = nil
                if let id { byCourse[id, default: []].append(c) }
            }
            for (id, list) in byCourse {
                guard var s = library.session(id) else { continue }
                s.decks.append(Deck(provider: provider, cards: list))
                library.save(s)
            }
            notice = "\(cards.count) flashcards prêtes."
        }
    }

    /// Réponse rapportée depuis le compte gratuit d'une IA en ligne. Renvoie un message d'erreur, ou nil si c'est enregistré.
    func saveWebResult(_ id: UUID, choice: String, custom: String, site: FreeChat, text: String) -> String? {
        guard var s = library.session(id) else { return "Cours introuvable." }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count < 40 {
            return "Le presse-papiers ne contient pas la réponse. Dans \(site.name), clique sur « Copier » sous la réponse, puis réessaie."
        }
        if t.hasPrefix(String(AIClient.system.prefix(40))) {
            return "C'est encore le cours copié par Plume. Colle-le dans \(site.name), attends la réponse, copie-la, puis réessaie."
        }
        let style = AIStyle(rawValue: choice).map { $0 == .structured ? .detailed : $0 } ?? .detailed
        s.rewrites.append(Rewrite(style: style, prompt: style == .custom ? custom : nil, provider: site.name, model: "", text: t))
        notice = "Réponse gardée dans Plume."
        library.save(s)
        return nil
    }

    // MARK: - Matières tirées de l'emploi du temps

    func detectSubjects() -> [DetectedSubject] {
        let now = Date()
        let events = schedule.events(from: now.addingTimeInterval(-120 * 86400), to: now.addingTimeInterval(160 * 86400))
        return SubjectDetector.detect(events, existing: library.roots)
    }

    /// Propose de créer les matières trouvées dans l'emploi du temps.
    func offerSubjectImport(quiet: Bool = true) {
        let d = detectSubjects()
        if !d.isEmpty { detected = d }
        else if !quiet { notice = "Aucune nouvelle matière trouvée dans ton emploi du temps." }
    }

    @discardableResult
    func createSubjects(_ list: [DetectedSubject], folderKinds: [String] = []) -> Int {
        var n = 0
        for d in list where d.selected && !d.name.trimmingCharacters(in: .whitespaces).isEmpty {
            let existed = library.roots.contains { SubjectDetector.key($0.name) == SubjectDetector.key(d.name) }
            var s = library.addSubject(name: d.name, semester: d.semester)
            if !existed {
                s.colorHex = d.colorHex
                s.icon = Self.guessIcon(d.name)
                library.saveSubject(s)
                n += 1
            }
            for k in d.kinds { Kinds.add(k) }
            if !folderKinds.isEmpty { library.addKindFolders(folderKinds, in: [s.id]) }
        }
        detected = nil
        if n > 0 {
            notice = n == 1 ? "1 matière créée." : "\(n) matières créées."
            // les cours en attente de rangement sont réanalysés avec les nouvelles matières
            for s in library.sessions where s.needsFiling && !s.analyzing { analyze(s, force: true) }
        }
        return n
    }

    static func guessIcon(_ name: String) -> String {
        let n = Words.norm(name)
        let table: [(String, [String])] = [
            ("text.bubble", ["anglais", "english", "langue", "espagnol", "allemand", "italien", "chinois", "arabe", "russe"]),
            ("eurosign.circle", ["fiscal", "financ", "econom", "compta", "gestion", "banc", "monnaie", "budget"]),
            ("globe.europe.africa", ["international", "europe", "union europeenne", "geo", "monde", "relations"]),
            ("book.closed", ["histoire", "historique", "philosophie", "lettres", "litterature", "culture"]),
            ("pencil.and.outline", ["methodo", "redaction", "expression", "ecrit", "dissertation"]),
            ("building.2", ["societe", "entreprise", "commercial", "affaires", "travail", "social"]),
            ("building.columns", ["droit", "juridique", "justice", "penal", "civil", "constitution", "administratif", "institution", "public"]),
        ]
        for (icon, words) in table where words.contains(where: { n.contains($0) }) { return icon }
        return "book.closed"
    }

    /// Cours à ranger dans la matière en cours de création (menus « Nouvelle matière… »).
    @Published var assignNewSubjectTo: UUID?

    /// Nouveau dossier : une matière (sans parent) ou un sous-dossier de `parent`.
    func newSubject(for course: UUID? = nil, parent: UUID? = nil) {
        assignNewSubjectTo = course
        if let parent {
            var s = Subject(name: "", colorHex: library.color(of: parent) ?? "#3b82f6", icon: "folder",
                            semester: library.root(of: parent)?.semester ?? "S1")
            s.parentID = parent
            editingSubject = s
            return
        }
        let used = Set(library.roots.map(\.colorHex))
        var s = Subject(name: "", colorHex: Subject.palette.first { !used.contains($0) } ?? Subject.palette[library.subjects.count % Subject.palette.count])
        s.semester = library.roots.last?.semester ?? "S1"
        editingSubject = s
    }

    static func applyTheme(_ value: String) {
        switch value {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

struct PlumeApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("Plume") {
            RootView()
                .environmentObject(state)
                .environmentObject(state.library)
                .environmentObject(state.controller)
                .environmentObject(state.browser)
                .environmentObject(state.updater)
                .environmentObject(state.schedule)
                .frame(minWidth: 940, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Transcrire") { state.home() }.keyboardShortcut("n")
                Button("Mes cours") { state.go(.courses) }.keyboardShortcut("1")
                Button("Emploi du temps") { state.go(.calendar) }.keyboardShortcut("2")
                Button("Réviser") { state.go(.revise) }.keyboardShortcut("3")
                Button("Navigateur intégré") { state.go(.browser) }.keyboardShortcut("b", modifiers: [.command, .shift])
                Divider()
                Button("Importer un document…") {
                    // dans la matière ouverte de Mes cours, sinon dans « À ranger »
                    let open = UserDefaults.standard.string(forKey: "courses.open") ?? ""
                    state.pickDocuments(into: state.page == .courses ? UUID(uuidString: open) : nil)
                }
                .keyboardShortcut("i")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Réglages…") { state.go(.settings) }.keyboardShortcut(",")
            }
        }
    }
}

/// « 1:02:03 », « 45:00 », « 45 » (minutes), « 1h30 », « 90 min » → secondes
enum TimeParse {
    static func seconds(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if s.isEmpty { return nil }
        if let r = s.range(of: #"^(\d+)\s*h\s*(\d+)?\s*(?:m(?:in)?)?\s*(\d+)?"#, options: .regularExpression) {
            let nums = s[r].split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
            return (nums.first ?? 0) * 3600 + (nums.count > 1 ? nums[1] * 60 : 0) + (nums.count > 2 ? nums[2] : 0)
        }
        if s.range(of: #"^\d+\s*m"#, options: .regularExpression) != nil {
            let nums = s.split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
            return (nums.first ?? 0) * 60 + (nums.count > 1 ? nums[1] : 0)
        }
        let parts = s.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        let p = parts.map { $0! }
        switch p.count {
        case 1: return p[0] * 60
        case 2: return p[0] * 60 + p[1]
        default: return p[0] * 3600 + p[1] * 60 + p[2]
        }
    }
}


struct RewriteTarget: Identifiable {
    let id = UUID()
    let sessionIDs: [UUID]
    let label: String
}

extension Notification.Name {
    /// « Ouvrir » dans Personnaliser : Réglages › Révision.
    static let openRevisionSettings = Notification.Name("plume.openRevisionSettings")
}
