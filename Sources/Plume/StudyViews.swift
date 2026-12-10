import AppKit
import SwiftUI

/// Où l'on révise : un cours, ou le classeur d'une matière pour un type (CM, TD…).
enum StudyScope: Equatable {
    case course(UUID)
    case binder(UUID, String)
}

/// Le site de l'IA ouvert pour faire un quiz ou des cartes.
struct StudyWebTarget: Equatable {
    var site: FreeChat
    var prompt: String
    var quiz: Bool
    var sessions: [UUID]
}

/// Une carte, retrouvée dans son cours.
struct CardRef: Hashable {
    var session: UUID
    var deck: UUID
    var card: UUID
}

/// L'IA choisie (la même que pour la mise en page) : un site avec son compte, ou une IA configurée.
enum StudyEngine {
    static var isWeb: Bool { provider == nil }
    static var site: FreeChat { FreeChat(rawValue: UserDefaults.standard.string(forKey: "ai.freeChat") ?? "") ?? .gemini }
    static var provider: AIProvider? {
        let raw = UserDefaults.standard.string(forKey: "ai.engine") ?? ""
        if raw == "web" { return nil }
        if let p = AIProvider(rawValue: raw), p.isReady { return p }
        return AIProvider.preferred
    }
    static var name: String { provider?.short ?? site.name }
}

/// Dans l'en-tête de l'onglet Réviser : l'IA et « Personnaliser ».
struct StudyBar: View {
    @AppStorage("ai.engine") private var engineRaw = ""
    @AppStorage("ai.freeChat") private var siteRaw = FreeChat.gemini.rawValue
    @State private var personalizing = false

    var body: some View {
        HStack(spacing: 8) {
            ToolMenu(icon: "sparkles", title: StudyEngine.name + (engineRaw.isEmpty ? "" : "")) {
                if !AIProvider.ready.isEmpty {
                    Section("Prêtes") {
                        ForEach(AIProvider.ready) { p in
                            Button((StudyEngine.provider == p ? "✓ " : "") + p.label) { engineRaw = p.rawValue }
                        }
                    }
                }
                Section("Avec ton compte, gratuit ou avec abonnement") {
                    ForEach(FreeChat.allCases) { f in
                        Button((StudyEngine.isWeb && StudyEngine.site == f ? "✓ " : "") + f.name) { engineRaw = "web"; siteRaw = f.rawValue }
                    }
                }
            }
            .help("L'IA qui fait les quiz et les cartes (la même que pour la mise en page)")
            Button { personalizing = true } label: {
                Image(systemName: "slider.horizontal.3").uiFont(12).uiFrame(width: 28, height: 28)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                    .hoverFill(RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .help("Personnaliser les quiz et les flashcards")
        }
        .sheet(isPresented: $personalizing) { StudySheet(tab: "Quiz") }
    }
}

// MARK: - L'onglet Réviser (cours) et la partie Réviser du classeur

struct StudyView: View {
    let scope: StudyScope
    @Binding var web: StudyWebTarget?
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var mode: Mode = .home
    @State private var personalize: String?
    @State private var prefs = StudyProfiles.active().prefs
    @State private var profileName = StudyProfiles.active().name
    @State private var chosen: Set<UUID> = []
    @State private var binderQuizzes: [Quiz] = []
    @State private var quizToDelete: Quiz?

    enum Mode: Equatable {
        case home
        case quiz(UUID, onlyMistakes: Bool)
        case cards([CardRef], title: String)
    }

    private var allSessions: [Session] {
        switch scope {
        case .course(let id): return library.session(id).map { [$0] } ?? []
        case .binder(let s, let k): return Binder.sessions(s, k, library: library)
        }
    }
    /// Les cours qui servent (classeur : ceux de la sélection).
    private var sources: [Session] {
        switch scope {
        case .course: return allSessions
        case .binder: return allSessions.filter { chosen.contains($0.id) }
        }
    }
    /// Les quiz : ceux du cours ; dans le classeur, ceux faits sur plusieurs cours puis ceux de chaque cours choisi.
    /// Le second élément : le cours qui porte le quiz (nil = quiz du classeur).
    private var quizItems: [(Quiz, UUID?)] {
        switch scope {
        case .course: return (allSessions.first?.quizzes ?? []).reversed().map { ($0, allSessions.first?.id) }
        case .binder:
            let own = binderQuizzes.map { ($0, Optional<UUID>.none) }
            let fromCourses = sources.flatMap { s in s.quizzes.map { ($0, Optional(s.id)) } }
            return (own + fromCourses).sorted { $0.0.created > $1.0.created }
        }
    }
    private var quizzes: [Quiz] { quizItems.map(\.0) }
    private func owner(_ q: Quiz) -> UUID? { quizItems.first { $0.0.id == q.id }?.1 }
    private var cardRefs: [(CardRef, Flashcard)] {
        sources.flatMap { s in s.decks.flatMap { d in d.cards.map { (CardRef(session: s.id, deck: d.id, card: $0.id), $0) } } }
    }
    /// Ce que contient la sélection, en quelques mots (repère 1 et bandeau « Tu révises »).
    private var selectionLabel: String {
        switch scope {
        case .course: return Binder.short(allSessions.first?.title ?? "Ce cours")
        case .binder(let s, _): return Binder.label(chosen, subject: s, library: library)
        }
    }
    /// L'étiquette d'un quiz : les cours sur lesquels il porte.
    private func quizLabel(_ q: Quiz) -> String? {
        guard case .binder(let s, _) = scope else { return nil }
        if let c = owner(q), let sess = library.session(c) { return Binder.short(sess.title) }
        return q.courses.map { Binder.label(Set($0), subject: s, library: library) }
    }
    @State private var picking = false
    private var busyKey: String {
        switch scope {
        case .course(let id): return id.uuidString
        case .binder(let s, let k): return s.uuidString + k
        }
    }
    private var busy: Bool { state.studyBusy.contains(busyKey) }
    private var title: String {
        switch scope {
        case .course: return allSessions.first?.title ?? "Cours"
        case .binder(let s, let k): return "\(library.root(of: s)?.name ?? "Matière") – \(k)"
        }
    }

    var body: some View {
        Group {
            switch mode {
            case .home:
                home
            case .quiz(let id, let only):
                if let q = quizzes.first(where: { $0.id == id }) {
                    QuizPlayer(quiz: q, only: only ? Set(q.mistakes) : nil, scopeLabel: quizLabel(q) ?? selectionLabel, showPassage: showPassage) { score, mistakes in
                        saveResult(q.id, score: score, mistakes: mistakes, partial: only)
                    } onQuit: { withAnimation(.easeInOut(duration: 0.2)) { mode = .home } }
                }
            case .cards(let refs, let t):
                CardsPlayer(refs: refs, title: t, scopeLabel: selectionLabel) { withAnimation(.easeInOut(duration: 0.2)) { mode = .home } }
            }
        }
        .onAppear {
            if case .binder(let s, let k) = scope {
                binderQuizzes = BinderStudy.quizzes(s, k)
                chosen = Set(allSessions.map(\.id))
            }
        }
        .onChange(of: state.studyRevision) { _, _ in
            if case .binder(let s, let k) = scope { binderQuizzes = BinderStudy.quizzes(s, k) }
        }
        .sheet(item: Binding(get: { personalize.map { SheetTab(id: $0) } }, set: { personalize = $0?.id }), onDismiss: {
            let p = StudyProfiles.active(); prefs = p.prefs; profileName = p.name
        }) { t in StudySheet(tab: t.id) }
        .confirmationDialog("Supprimer ce quiz ?", isPresented: Binding(get: { quizToDelete != nil }, set: { if !$0 { quizToDelete = nil } })) {
            Button("Supprimer", role: .destructive) { if let q = quizToDelete { deleteQuiz(q) }; quizToDelete = nil }
            Button("Annuler", role: .cancel) { quizToDelete = nil }
        }
    }

    private struct SheetTab: Identifiable { let id: String }

    // MARK: accueil : deux cartes, puis ce qui a déjà été fait

    private var home: some View {
        VStack(alignment: .leading, spacing: 14) {
            if case .course = scope, allSessions.first?.rewrites.isEmpty == true {
                Label("Ce cours n'a pas encore de mise en page IA : le quiz et les cartes seront faits à partir de la transcription.",
                      systemImage: "info.circle")
                    .uiFont(12).foregroundStyle(.secondary)
            }
            createBar
            if busy, let st = state.studyStatus {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(st).uiFont(12.5).foregroundStyle(.secondary) }
            }
            let rows = listRows
            if rows.isEmpty {
                Text(isBinder ? "Rien pour « \(selectionLabel) » : crée un quiz ou des flashcards avec la barre ci-dessus."
                              : "Rien pour l'instant : crée un quiz ou des flashcards avec la barre ci-dessus.")
                    .uiFont(12.5).foregroundStyle(.secondary).uiPadding(.top, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                        if i > 0 { Rectangle().fill(Color.line).frame(height: 1) }
                        r
                    }
                }
                .background(Color.page, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
            }
        }
    }

    // MARK: la barre « Créer » (proposition 142)

    @State private var createQuiz = true
    @AppStorage("ai.engine") private var engineRaw = ""
    @AppStorage("ai.freeChat") private var siteRaw = FreeChat.gemini.rawValue

    private var createBar: some View {
        HStack(spacing: 8) {
            Text("Créer").uiFont(12.5).foregroundStyle(.secondary)
            Segments(options: ["Quiz", "Flashcards"],
                     selection: Binding(get: { createQuiz ? "Quiz" : "Flashcards" }, set: { createQuiz = $0 == "Quiz" }))
            if case .binder(let s, _) = scope {
                // sur quoi : sélections enregistrées et arbre, dans une fenêtre qui s'ouvre sous le bouton
                Button { picking = true } label: {
                    HStack(spacing: 5) {
                        Text("Sur : ").foregroundColor(.secondary) + Text(selectionLabel)
                        Text("(\(sources.count))").foregroundStyle(.secondary)
                        Image(systemName: "chevron.down").uiFont(9, weight: .semibold).foregroundStyle(.secondary)
                    }
                    .uiFont(12.5).lineLimit(1)
                    .uiPadding(.horizontal, 10).uiFrame(height: 28)
                    .background(Color.page, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .uiMaxWidth(230, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .popover(isPresented: $picking, arrowEdge: .bottom) {
                    SelectionPicker(subject: s, chosen: $chosen) { picking = false }
                        .environmentObject(library)
                }
                .help("Choisir les sous-dossiers et les cours à réviser")
            }
            ToolMenu(title: (createQuiz ? prefs.quizAll : prefs.cardsAll) ? "Nombre : tout couvrir"
                     : (createQuiz ? "Nombre : \(prefs.quizCount)" : "Nombre : \(prefs.cardCount)")) {
                Button(((createQuiz ? prefs.quizAll : prefs.cardsAll) ? "✓ " : "") + "Tout couvrir (autant qu'il faut)") { setCount(nil) }
                Divider()
                ForEach(createQuiz ? [5, 10, 15, 20, 30] : [10, 20, 30, 50], id: \.self) { n in
                    Button("\(n)") { setCount(n) }
                }
            }
            .fixedSize()
            ToolMenu(title: "Profil : \(profileName)") {
                ForEach(StudyProfiles.all()) { p in
                    Button((p.name == profileName ? "✓ " : "") + p.name) {
                        StudyProfiles.save(StudyProfiles.all(), active: p.id)
                        prefs = p.prefs; profileName = p.name
                    }
                }
                Divider()
                Button("Personnaliser…") { personalize = createQuiz ? "Quiz" : "Flashcards" }
            }
            .fixedSize()
            Spacer(minLength: 6)
            ToolMenu(icon: "sparkles", title: StudyEngine.name) {
                if !AIProvider.ready.isEmpty {
                    Section("Prêtes") {
                        ForEach(AIProvider.ready) { p in
                            Button((StudyEngine.provider == p ? "✓ " : "") + p.label) { engineRaw = p.rawValue }
                        }
                    }
                }
                Section("Avec ton compte, gratuit ou avec abonnement") {
                    ForEach(FreeChat.allCases) { f in
                        Button((StudyEngine.isWeb && StudyEngine.site == f ? "✓ " : "") + f.name) { engineRaw = "web"; siteRaw = f.rawValue }
                    }
                }
            }
            .fixedSize()
            .help("L'IA qui fait les quiz et les cartes (la même que pour la mise en page)")
            Button { create(quiz: createQuiz) } label: {
                HStack(spacing: 5) { Text("Créer"); Image(systemName: "arrow.right").uiFont(10.5, weight: .bold) }
            }
            .buttonStyle(PrimaryButton(compact: true))
            .fixedSize()
            .disabled(busy || sources.isEmpty)
        }
        .uiPadding(.horizontal, 12)
        .uiPadding(.vertical, 10)
        .background(Color.page, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
    }

    /// nil : tout le cours.
    private func setCount(_ n: Int?) {
        var list = StudyProfiles.all()
        let active = StudyProfiles.active().id
        if let i = list.firstIndex(where: { $0.id == active }) {
            if createQuiz {
                list[i].prefs.quizAll = n == nil
                if let n { list[i].prefs.quizCount = n }
            } else {
                list[i].prefs.cardsAll = n == nil
                if let n { list[i].prefs.cardCount = n }
            }
            StudyProfiles.save(list, active: active)
            prefs = list[i].prefs
        }
    }

    private var isBinder: Bool { if case .binder = scope { return true }; return false }

    // MARK: la liste : cartes, puis quiz

    private var listRows: [AnyView] {
        var out: [AnyView] = []
        if !cardRefs.isEmpty { out.append(AnyView(cardsRow)) }
        out += quizzes.map { AnyView(quizRow($0)) }
        return out
    }

    private func rowShell<A: View>(_ icon: String, _ title: String, _ sub: String, tag: String? = nil, @ViewBuilder actions: () -> A) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).uiFont(14).foregroundStyle(.secondary).uiFrame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title).uiFont(13, weight: .semibold).lineLimit(1)
                    if let tag, !tag.isEmpty {
                        Text(tag).uiFont(11).lineLimit(1)
                            .uiPadding(.horizontal, 7).uiFrame(height: 20)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                Text(sub).uiFont(12).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            actions()
        }
        .uiPadding(.horizontal, 14)
        .uiFrame(height: 54)
    }

    private var cardsRow: some View {
        let all = cardRefs
        let due = all.filter { $0.1.isDue }
        return rowShell("rectangle.on.rectangle.angled", "Flashcards · \(all.count) carte\(all.count > 1 ? "s" : "")",
                        due.isEmpty ? "Rien à revoir aujourd'hui" : "\(due.count) à revoir aujourd'hui",
                        tag: isBinder ? selectionLabel : nil) {
            ToolMenu(title: "Exporter") {
                Button("Pour Anki (.txt)…") { CardExport.anki(all.map(\.1), name: title) }
                Button("PDF / imprimer…") { CardExport.print(all.map(\.1), name: title) }
            }
            .fixedSize()
            Button("Tout revoir") { open(all.map(\.0), title: title) }.buttonStyle(OutlineButton(compact: true))
            Button("Réviser\(due.isEmpty ? "" : " (\(due.count))")") { open(due.map(\.0), title: title) }
                .buttonStyle(PrimaryButton(compact: true)).disabled(due.isEmpty)
        }
    }

    private func quizRow(_ q: Quiz) -> some View {
        rowShell("questionmark.circle", "Quiz · \(q.questions.count) questions",
                 [q.best.map { "Meilleur \($0)/\(q.questions.count)" } ?? "Pas encore fait",
                  q.mistakes.isEmpty ? nil : "\(q.mistakes.count) erreur\(q.mistakes.count > 1 ? "s" : "") à refaire",
                  "\(q.provider) · \(Fmt.dayShort.string(from: q.created))"].compactMap { $0 }.joined(separator: " · "),
                 tag: quizLabel(q)) {
            if !q.mistakes.isEmpty {
                Button("Refaire les erreurs") { withAnimation(.easeInOut(duration: 0.2)) { mode = .quiz(q.id, onlyMistakes: true) } }
                    .buttonStyle(OutlineButton(compact: true))
            }
            if q.best == nil {
                Button("Commencer") { withAnimation(.easeInOut(duration: 0.2)) { mode = .quiz(q.id, onlyMistakes: false) } }
                    .buttonStyle(PrimaryButton(compact: true))
            } else {
                Button("Recommencer") { withAnimation(.easeInOut(duration: 0.2)) { mode = .quiz(q.id, onlyMistakes: false) } }
                    .buttonStyle(OutlineButton(compact: true))
            }
            Button { quizToDelete = q } label: { Image(systemName: "trash").uiFont(11.5).foregroundStyle(.secondary).uiFrame(width: 24, height: 28) }
                .buttonStyle(PressStyle()).help("Supprimer ce quiz")
        }
    }

    // MARK: actions

    private func open(_ refs: [CardRef], title: String) {
        guard !refs.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.2)) { mode = .cards(refs, title: title) }
    }

    private func create(quiz: Bool) {
        let list = sources
        guard !list.isEmpty else { return }
        let text = StudyAI.sources(list)
        let count: Int? = quiz ? (prefs.quizAll ? nil : prefs.quizCount) : (prefs.cardsAll ? nil : prefs.cardCount)
        if StudyEngine.isWeb {
            let ins = quiz ? StudyAI.quizInstruction(prefs, count: count) : StudyAI.cardsInstruction(prefs, count: count)
            let prompt = StudyAI.webPrompt(ins, title: title, text: text)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
            withAnimation(.easeInOut(duration: 0.25)) {
                web = StudyWebTarget(site: StudyEngine.site, prompt: prompt, quiz: quiz, sessions: list.map(\.id))
            }
        } else if let p = StudyEngine.provider {
            state.startStudy(quiz: quiz, sessions: list.map(\.id), binder: binderKey, provider: p, prefs: prefs, key: busyKey, title: title)
        }
    }

    private var binderKey: (UUID, String)? {
        if case .binder(let s, let k) = scope { return (s, k) }
        return nil
    }

    private func saveResult(_ id: UUID, score: Int, mistakes: [UUID], partial: Bool) {
        func update(_ q: inout Quiz) {
            if partial {
                // on a refait les erreurs : celles réussies sortent de la liste
                q.mistakes = q.mistakes.filter { mistakes.contains($0) }
            } else {
                q.best = max(q.best ?? 0, score)
                q.mistakes = mistakes
            }
        }
        if let q = quizzes.first(where: { $0.id == id }), let sid = owner(q) {
            guard var s = library.session(sid), let i = s.quizzes.firstIndex(where: { $0.id == id }) else { return }
            update(&s.quizzes[i]); library.save(s)
        } else if case .binder(let sub, let k) = scope {
            var list = BinderStudy.quizzes(sub, k)
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            update(&list[i]); BinderStudy.save(list, sub, k); binderQuizzes = list
        }
    }

    private func deleteQuiz(_ q: Quiz) {
        if let sid = owner(q) {
            guard var s = library.session(sid) else { return }
            s.quizzes.removeAll { $0.id == q.id }; library.save(s)
        } else if case .binder(let sub, let k) = scope {
            var list = BinderStudy.quizzes(sub, k)
            list.removeAll { $0.id == q.id }; BinderStudy.save(list, sub, k); binderQuizzes = list
        }
    }

    /// « Voir dans le cours » : la mise en page du cours, à l'endroit du passage.
    private func showPassage(_ passage: String) {
        guard case .course(let id) = scope, !passage.isEmpty else { return }
        state.layoutFind = passage
        state.courseTabRequest = 1
        state.go(.course(id))
    }
}

/// Petites pastilles à cocher (séances du classeur).
struct FlowChips: View {
    let items: [(UUID, String)]
    @Binding var selected: Set<UUID>
    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.0) { id, label in
                let on = selected.contains(id)
                Button { if on { selected.remove(id) } else { selected.insert(id) } } label: {
                    Text(label).uiFont(12)
                        .foregroundStyle(on ? Color.page : Color.primary)
                        .uiPadding(.horizontal, 10).uiFrame(height: 26)
                        .background(on ? Color.primary : Color.page, in: Capsule())
                        .overlay(Capsule().stroke(Color.line))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

// MARK: - Le quiz, une question à la fois

struct QuizPlayer: View {
    let quiz: Quiz
    /// Ne refaire que ces questions (les erreurs).
    var only: Set<UUID>?
    /// Ce qu'on révise (bandeau en haut).
    var scopeLabel: String? = nil
    var showPassage: (String) -> Void
    var onFinish: (_ score: Int, _ mistakes: [UUID]) -> Void
    var onQuit: () -> Void

    @State private var index = 0
    @State private var picked: Set<Int> = []
    @State private var typed: [String] = []
    @State private var written = ""
    @State private var checked = false
    @State private var scores: [UUID: Double] = [:]
    @State private var finished = false

    private var list: [QuizQuestion] { only.map { o in quiz.questions.filter { o.contains($0.id) } } ?? quiz.questions }
    private var q: QuizQuestion? { index < list.count ? list[index] : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let scopeLabel { RevisingBanner(label: scopeLabel, detail: only != nil ? "erreurs à refaire" : nil) }
            HStack {
                Text(finished ? "Résultat" : "Question \(index + 1) / \(list.count)" + (q.map { " · " + $0.title } ?? ""))
                    .uiFont(12).foregroundStyle(.secondary)
                Spacer()
                if let q, q.kind == .qcm, q.correct.count > 1, !finished {
                    Text("\(q.correct.count) bonnes réponses").uiFont(12).foregroundStyle(.secondary)
                }
                Button("Quitter le quiz") { onQuit() }.buttonStyle(OutlineButton(compact: true))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.line)
                    Capsule().fill(Color.primary.opacity(0.8))
                        .frame(width: g.size.width * CGFloat(finished ? list.count : index) / CGFloat(max(list.count, 1)))
                }
            }
            .uiFrame(height: 4)
            if finished { result } else if let q { question(q) }
        }
        .uiMaxWidth(640)
        .frame(maxWidth: .infinity)
        .onAppear { reset() }
    }

    private func reset() {
        picked = []; written = ""; checked = false
        typed = Array(repeating: "", count: max(q?.blanks.count ?? 0, 0))
    }

    @ViewBuilder private func question(_ q: QuizQuestion) -> some View {
        switch q.kind {
        case .qcm, .vf:
            Text(q.question).uiFont(16, weight: .bold).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 7) {
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in option(q, i, o) }
            }
        case .trous:
            Text(q.question.replacingOccurrences(of: "___", with: "_____")).uiFont(15).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(0..<q.blanks.count, id: \.self) { i in
                    HStack(spacing: 8) {
                        Text(q.blanks.count > 1 ? "Trou \(i + 1)" : "Réponse").uiFont(12).foregroundStyle(.secondary).uiFrame(width: 60)
                        TextField("", text: Binding(get: { i < typed.count ? typed[i] : "" },
                                                    set: { v in if i < typed.count { typed[i] = v } }))
                            .modifier(FieldBox())
                            .disabled(checked)
                            .onSubmit { if !checked { check(q) } }
                        if checked {
                            let ok = StudyAI.blankOK(i < typed.count ? typed[i] : "", q.blanks[i])
                            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(ok ? .green : .red)
                            if !ok { Text(q.blanks[i]).uiFont(12.5, weight: .semibold) }
                        }
                    }
                }
            }
        case .ouverte, .cas:
            Text(q.question).uiFont(q.kind == .cas ? 14 : 16, weight: q.kind == .cas ? .regular : .bold).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $written)
                .uiFont(13).scrollContentBackground(.hidden)
                .uiPadding(6).uiHeight(q.kind == .cas ? 130 : 80)
                .background(Color.page, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                .disabled(checked)
            if checked {
                Text("Réponse modèle").uiFont(12).foregroundStyle(.secondary)
                Text(q.answer).uiFont(13).fixedSize(horizontal: false, vertical: true)
                    .uiPadding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        if checked { correction(q) }
        HStack(spacing: 8) {
            Spacer()
            if !checked {
                Button((q.kind == .ouverte || q.kind == .cas) ? "Voir la réponse" : "Valider") { check(q) }
                    .buttonStyle(PrimaryButton(compact: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled((q.kind == .qcm || q.kind == .vf) && picked.isEmpty)
            } else if (q.kind == .ouverte || q.kind == .cas) && scores[q.id] == nil {
                Text("Ta réponse :").uiFont(12).foregroundStyle(.secondary)
                Button("À revoir") { scores[q.id] = 0; next() }.buttonStyle(OutlineButton(compact: true))
                Button("À moitié") { scores[q.id] = 0.5; next() }.buttonStyle(OutlineButton(compact: true))
                Button("J'avais bon") { scores[q.id] = 1; next() }.buttonStyle(PrimaryButton(compact: true))
            } else {
                Button(index + 1 < list.count ? "Question suivante →" : "Voir le résultat") { next() }
                    .buttonStyle(PrimaryButton(compact: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .uiPadding(.top, 4)
    }

    private func option(_ q: QuizQuestion, _ i: Int, _ text: String) -> some View {
        let on = picked.contains(i)
        let good = q.correct.contains(i)
        let tint: Color? = checked ? (good ? .green : (on ? .red : nil)) : nil
        return Button {
            guard !checked else { return }
            if q.correct.count > 1 { if on { picked.remove(i) } else { picked.insert(i) } } else { picked = [i] }
        } label: {
            HStack(spacing: 10) {
                Text(text).uiFont(13.5).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if checked && (good || on) {
                    Image(systemName: good ? "checkmark" : "xmark").foregroundStyle(good ? Color.green : Color.red)
                }
            }
            .uiPadding(.horizontal, 12).uiPadding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((tint ?? (on ? Color.primary : Color.clear)).opacity(tint != nil ? 0.1 : (on ? 0.06 : 0)), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(tint ?? (on ? Color.primary.opacity(0.6) : Color.line), lineWidth: on || tint != nil ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private func correction(_ q: QuizQuestion) -> some View {
        let ok = (scores[q.id] ?? 0) >= 1
        let auto = q.kind != .ouverte && q.kind != .cas
        return VStack(alignment: .leading, spacing: 4) {
            if auto { Text(ok ? "Bonne réponse." : "Pas tout à fait.").uiFont(12.5, weight: .bold).foregroundStyle(ok ? .green : .red) }
            if !q.explanation.isEmpty { Text(q.explanation).uiFont(12.5).fixedSize(horizontal: false, vertical: true) }
            if !q.passage.isEmpty {
                Button { showPassage(q.passage) } label: {
                    Text("Voir dans le cours ↗").uiFont(12).underline()
                }
                .buttonStyle(PressStyle())
                .help("« \(q.passage) »")
            }
        }
        .uiPadding(.horizontal, 12).uiPadding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) { Rectangle().fill(auto ? (ok ? Color.green : Color.red) : Color.secondary).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func check(_ q: QuizQuestion) {
        switch q.kind {
        case .qcm, .vf:
            scores[q.id] = Set(q.correct) == picked ? 1 : 0
        case .trous:
            let good = q.blanks.indices.filter { StudyAI.blankOK($0 < typed.count ? typed[$0] : "", q.blanks[$0]) }.count
            scores[q.id] = good == q.blanks.count ? 1 : 0
        case .ouverte, .cas:
            break   // l'étudiant se note après avoir vu la réponse modèle
        }
        withAnimation(.easeInOut(duration: 0.15)) { checked = true }
    }

    private func next() {
        if index + 1 < list.count {
            index += 1
            reset()
        } else {
            finished = true
            let score = Int(list.reduce(0) { $0 + (scores[$1.id] ?? 0) }.rounded(.down))
            onFinish(score, list.filter { (scores[$0.id] ?? 0) < 1 }.map(\.id))
        }
    }

    private var result: some View {
        let total = list.reduce(0.0) { $0 + (scores[$1.id] ?? 0) }
        let wrong = list.filter { (scores[$0.id] ?? 0) < 1 }
        return VStack(alignment: .leading, spacing: 10) {
            Text("\(total.formatted(.number.precision(.fractionLength(0...1)))) / \(list.count)").uiFont(34, weight: .bold)
            Text(wrong.isEmpty ? "Tout est juste." : "\(wrong.count) question\(wrong.count > 1 ? "s" : "") à revoir :")
                .uiFont(13).foregroundStyle(.secondary)
            ForEach(wrong) { q in
                VStack(alignment: .leading, spacing: 2) {
                    Text(q.question).uiFont(12.5, weight: .semibold).lineLimit(2)
                    Text(q.kind == .qcm || q.kind == .vf ? q.correct.map { q.options[$0] }.joined(separator: " · ")
                         : q.kind == .trous ? q.blanks.joined(separator: " · ") : q.answer)
                        .uiFont(12).foregroundStyle(.secondary).lineLimit(3)
                }
                .uiPadding(.vertical, 4)
            }
            HStack {
                Spacer()
                Button("Terminer") { onQuit() }.buttonStyle(PrimaryButton(compact: true)).keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: - Les flashcards

struct CardsPlayer: View {
    let refs: [CardRef]
    let title: String
    var scopeLabel: String? = nil
    var onQuit: () -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var queue: [CardRef] = []
    private var prefs: StudyPrefs { StudyProfiles.active().prefs }
    @State private var flipped = false
    @State private var done = 0

    private func card(_ r: CardRef) -> Flashcard? {
        library.session(r.session)?.decks.first { $0.id == r.deck }?.cards.first { $0.id == r.card }
    }

    var body: some View {
        VStack(spacing: 14) {
            if let scopeLabel { RevisingBanner(label: scopeLabel, detail: "\(refs.count) carte\(refs.count > 1 ? "s" : "")") }
            HStack {
                Text("Flashcards · \(title)").uiFont(12).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text("\(queue.count) à revoir · \(done) faites").uiFont(12).foregroundStyle(.secondary)
                Button("Quitter") { onQuit() }.buttonStyle(OutlineButton(compact: true))
            }
            if let r = queue.first, let c = card(r) {
                Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { flipped.toggle() } } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16).fill(Color.page)
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))
                            .shadow(color: .black.opacity(0.06), radius: 14, y: 6)
                        VStack(spacing: 10) {
                            Text((flipped ? "VERSO" : (c.kind.isEmpty ? "RECTO" : c.kind.uppercased())))
                                .uiFont(10.5, weight: .bold).foregroundStyle(.secondary).tracking(0.6)
                            Text(flipped ? c.back : c.front)
                                .uiFont(flipped ? 15 : 20, weight: flipped ? .regular : .bold)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            if !flipped {
                                Text("Clique ou appuie sur espace pour retourner").uiFont(12).foregroundStyle(.tertiary)
                            }
                        }
                        .uiPadding(28)
                        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                    }
                    .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                    .uiFrame(height: 300)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { g in
                        Button { grade(g) } label: {
                            VStack(spacing: 1) {
                                Text(["À revoir", "Difficile", "Moyen", "Facile"][g]).uiFont(12.5, weight: .semibold)
                                Text(Flashcard.delayText(g, c.nextInterval(g, prefs), prefs)).uiFont(10.5).foregroundStyle(.secondary)
                            }
                            .uiFrame(width: 96, height: 40)
                            .background(g == 2 ? Color.primary.opacity(0.08) : Color.page, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .keyboardShortcut(KeyEquivalent(Character("\(g + 1)")), modifiers: [])
                        .help("Touche \(g + 1)")
                    }
                }
                .disabled(!flipped)
                .opacity(flipped ? 1 : 0.45)
                Text("Sous chaque bouton : quand la carte reviendra. Touches 1 à 4. Les délais se règlent dans Personnaliser › Flashcards.")
                    .uiFont(11.5).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal").uiFont(30).foregroundStyle(.green)
                    Text("Fini pour aujourd'hui.").uiFont(16, weight: .semibold)
                    Text("\(done) carte\(done > 1 ? "s" : "") revue\(done > 1 ? "s" : "").").uiFont(12.5).foregroundStyle(.secondary)
                    Button("Terminer") { onQuit() }.buttonStyle(PrimaryButton(compact: true)).uiPadding(.top, 6)
                }
                .frame(maxWidth: .infinity).uiPadding(.vertical, 60)
            }
        }
        .uiMaxWidth(640)
        .frame(maxWidth: .infinity)
        .onAppear {
            queue = refs.shuffled()
            state.spaceAction = { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { flipped.toggle() } }
        }
        .onDisappear { state.spaceAction = nil }
    }

    private func grade(_ g: Int) {
        guard let r = queue.first, var s = library.session(r.session),
              let d = s.decks.firstIndex(where: { $0.id == r.deck }),
              let i = s.decks[d].cards.firstIndex(where: { $0.id == r.card }) else { queue.removeFirst(); return }
        s.decks[d].cards[i].grade(g, prefs)
        library.save(s)
        withAnimation(.easeInOut(duration: 0.2)) {
            queue.removeFirst()
            if g == 0 { queue.append(r) } else { done += 1 }
            flipped = false
        }
    }
}

// MARK: - Personnaliser (quiz / flashcards), avec des profils

struct StudySheet: View {
    @State var tab: String
    @Environment(\.dismiss) private var dismiss
    @State private var profiles = StudyProfiles.all()
    @State private var selected = StudyProfiles.active().id
    @State private var p = StudyProfiles.active().prefs
    @State private var renaming = false

    private var name: Binding<String> {
        Binding(get: { profiles.first { $0.id == selected }?.name ?? "" },
                set: { v in if let i = profiles.firstIndex(where: { $0.id == selected }) { profiles[i].name = v } })
    }
    private func keep() { if let i = profiles.firstIndex(where: { $0.id == selected }) { profiles[i].prefs = p } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Personnaliser").uiFont(16, weight: .bold)
                Spacer()
                Segments(options: ["Quiz", "Flashcards"], selection: $tab)
                Spacer()
                if renaming {
                    TextField("Nom du profil", text: name).modifier(FieldBox()).uiFrame(width: 160).onSubmit { renaming = false }
                    Button("OK") { renaming = false }.buttonStyle(OutlineButton(compact: true))
                } else {
                    ToolMenu(title: "Profil : " + name.wrappedValue) {
                        ForEach(profiles) { pr in
                            Button((pr.id == selected ? "✓ " : "") + pr.name) { keep(); selected = pr.id; p = pr.prefs }
                        }
                        Divider()
                        Button("Nouveau profil") {
                            keep()
                            let n = StudyProfile(name: "Nouveau profil", prefs: p)
                            profiles.append(n); selected = n.id; renaming = true
                        }
                        Button("Renommer…") { renaming = true }
                        if profiles.count > 1 {
                            Button("Supprimer ce profil", role: .destructive) {
                                profiles.removeAll { $0.id == selected }
                                selected = profiles[0].id; p = profiles[0].prefs
                            }
                        }
                    }
                }
            }
            .uiPadding(.horizontal, 18).uiPadding(.vertical, 12)
            Rectangle().fill(Color.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 10) {
                if tab == "Quiz" { quizRows } else { cardRows }
            }
            .uiPadding(.horizontal, 18).uiPadding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(Color.line).frame(height: 1)
            HStack(spacing: 8) {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(OutlineButton(compact: true)).keyboardShortcut(.cancelAction)
                Button("Enregistrer et utiliser") {
                    keep()
                    StudyProfiles.save(profiles, active: selected)
                    dismiss()
                }
                .buttonStyle(PrimaryButton(compact: true)).keyboardShortcut(.defaultAction)
            }
            .uiPadding(.horizontal, 18).uiPadding(.vertical, 12)
        }
        .uiFrame(width: 760)
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).uiFont(12).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).uiFrame(width: 110)
                .uiPadding(.top, 6)
            content()
            Spacer(minLength: 0)
        }
    }

    /// Pastilles à cocher, qui passent à la ligne ; `extra` : celles ajoutées par l'étudiant (clic droit pour supprimer),
    /// avec « + » pour en ajouter.
    private func chips(_ all: [String], _ on: Binding<[String]>, extra: Binding<[String]>? = nil, addKey: String = "") -> some View {
        WrapLayout(spacing: 6, lineSpacing: 6) {
            ForEach(all + (extra?.wrappedValue ?? []), id: \.self) { c in
                let sel = on.wrappedValue.contains(c)
                let mine = extra?.wrappedValue.contains(c) ?? false
                Button {
                    if sel { on.wrappedValue.removeAll { $0 == c } } else { on.wrappedValue.append(c) }
                } label: {
                    Text(c).uiFont(12).lineLimit(1)
                        .foregroundStyle(sel ? Color.page : Color.primary)
                        .uiPadding(.horizontal, 10).uiFrame(height: 26)
                        .background(sel ? Color.primary : Color.page, in: Capsule())
                        .overlay(Capsule().stroke(Color.line, style: StrokeStyle(lineWidth: 1, dash: mine && !sel ? [3, 2] : [])))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .contextMenu {
                    if mine, let extra {
                        Button("Supprimer « \(c) »", role: .destructive) {
                            extra.wrappedValue.removeAll { $0 == c }
                            on.wrappedValue.removeAll { $0 == c }
                        }
                    }
                }
            }
            if let extra {
                if adding == addKey {
                    TextField("Nouveau…", text: $newChip)
                        .textFieldStyle(.plain).uiFont(12)
                        .uiPadding(.horizontal, 10).uiFrame(width: 150, height: 26)
                        .overlay(Capsule().stroke(Color.primary.opacity(0.5)))
                        .onSubmit {
                            let t = newChip.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty, !(all + extra.wrappedValue).contains(t) {
                                extra.wrappedValue.append(t)
                                on.wrappedValue.append(t)
                            }
                            newChip = ""; adding = nil
                        }
                        .onExitCommand { newChip = ""; adding = nil }
                } else {
                    Button { newChip = ""; adding = addKey } label: {
                        Image(systemName: "plus").uiFont(11, weight: .semibold)
                            .uiFrame(width: 28, height: 26)
                            .overlay(Capsule().stroke(Color.line))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .help("Ajouter le tien")
                }
            }
        }
    }

    @State private var adding: String?
    @State private var newChip = ""

    private func countRow(all: Binding<Bool>, count: Binding<Int>, range: ClosedRange<Int>, unit: String) -> some View {
        row("Nombre") {
            HStack(spacing: 10) {
                Segments(options: ["Tout le cours", "Nombre fixe"],
                         selection: Binding(get: { all.wrappedValue ? "Tout le cours" : "Nombre fixe" },
                                            set: { all.wrappedValue = $0 == "Tout le cours" }))
                if all.wrappedValue {
                    Text("autant de \(unit) qu'il faut pour couvrir tout le cours").uiFont(12).foregroundStyle(.secondary)
                } else {
                    CountField(value: count, range: range)
                }
            }
        }
    }

    private func delay(_ label: String, _ value: Binding<Double>, unit: String, step: Double, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 6) {
            Text(label).uiFont(12)
            HStack(spacing: 0) {
                Button { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) } label: { Text("−").uiFrame(width: 20, height: 26) }
                    .buttonStyle(PressStyle())
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1))) + " " + unit)
                    .font(.system(size: 12).monospacedDigit()).lineLimit(1).uiFrame(width: 50)
                Button { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) } label: { Text("+").uiFrame(width: 20, height: 26) }
                    .buttonStyle(PressStyle())
            }
            .uiFont(13)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
        }
        .fixedSize()
    }

    @ViewBuilder private var quizRows: some View {
        countRow(all: $p.quizAll, count: $p.quizCount, range: 3...60, unit: "questions")
        row("Difficulté") {
            Segments(options: StudyPrefs.levels, selection: Binding(get: { StudyPrefs.levels[min(max(p.difficulty, 0), 2)] },
                                                                     set: { p.difficulty = StudyPrefs.levels.firstIndex(of: $0) ?? 1 }))
        }
        row("Types") {
            chips(QuizQuestion.Kind.allCases.map(\.title),
                  Binding(get: { p.kinds.map(\.title) + p.extraKindsOn },
                          set: { t in
                              p.kinds = QuizQuestion.Kind.allCases.filter { t.contains($0.title) }
                              p.extraKindsOn = t.filter { x in !QuizQuestion.Kind.allCases.contains { $0.title == x } }
                          }),
                  extra: $p.extraKinds, addKey: "kinds")
        }
        row("Cibler") { chips(StudyPrefs.focusChoices, $p.focus, extra: $p.extraFocus, addKey: "focus") }
        row("Consigne") {
            TextField("ex. « des questions comme à l'examen de L2 »", text: $p.quizCustom).modifier(FieldBox())
        }
        Text("Chaque question a sa correction expliquée et un lien vers le passage du cours.")
            .uiFont(11.5).foregroundStyle(.secondary).uiPadding(.leading, 120)
    }

    @ViewBuilder private var cardRows: some View {
        countRow(all: $p.cardsAll, count: $p.cardCount, range: 5...200, unit: "cartes")
        row("Cartes") { chips(StudyPrefs.cardChoices, $p.cardKinds, extra: $p.extraCardKinds, addKey: "cards") }
        row("Recto / verso") { Toggle("Aussi dans l'autre sens (la réponse au recto)", isOn: $p.bothWays).toggleStyle(.checkbox).uiFont(12.5) }
        row("Une carte") {
            Segments(options: ["Courte", "Détaillée"], selection: Binding(get: { p.detailed ? "Détaillée" : "Courte" },
                                                                          set: { p.detailed = $0 == "Détaillée" }))
        }
        row("Consigne") {
            TextField("ex. « toujours citer l'article »", text: $p.cardCustom).modifier(FieldBox())
        }
        row("Espacement") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 14) {
                    delay("À revoir", $p.againMinutes, unit: "min", step: 1, range: 1...60)
                    delay("Difficile", $p.hardDays, unit: "j", step: 1, range: 1...30)
                }
                HStack(spacing: 14) {
                    delay("Moyen", $p.goodDays, unit: "j", step: 1, range: 1...60)
                    delay("Facile", $p.easyDays, unit: "j", step: 1, range: 1...120)
                    delay("puis ×", $p.growth, unit: "", step: 0.5, range: 1.5...5)
                }
                Text("Première fois : ces délais. Ensuite, chaque « Moyen » multiplie l'écart (×\(p.growth.formatted(.number.precision(.fractionLength(0...1))))) ; « Facile » un peu plus ; « À revoir » fait revenir la carte dans la séance.")
                    .uiFont(11).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// « − 15 + »
struct CountField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var body: some View {
        HStack(spacing: 0) {
            Button { value = max(range.lowerBound, value - (value > 20 ? 5 : 1)) } label: { Text("−").uiFrame(width: 24, height: 28) }
                .buttonStyle(PressStyle())
            Text("\(value)").font(.system(size: 12.5).monospacedDigit()).uiFrame(width: 32)
            Button { value = min(range.upperBound, value + (value >= 20 ? 5 : 1)) } label: { Text("+").uiFrame(width: 24, height: 28) }
                .buttonStyle(PressStyle())
        }
        .uiFont(13)
        .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
        .fixedSize()
    }
}

/// Des éléments côte à côte qui passent à la ligne quand la place manque.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxW { y += line + lineSpacing; x = 0; line = 0 }
            x += s.width + spacing
            line = max(line, s.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: proposal.width ?? width, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { y += line + lineSpacing; x = bounds.minX; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            line = max(line, s.height)
        }
    }
}

/// « Tu révises : CM + TD · 104 cartes » en haut du quiz ou des cartes.
struct RevisingBanner: View {
    let label: String
    var detail: String?
    var body: some View {
        HStack(spacing: 6) {
            Text("Tu révises :").foregroundStyle(.secondary)
            Text(label).fontWeight(.semibold).lineLimit(1)
            if let detail { Text("· " + detail).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
        .uiFont(12.5)
        .uiPadding(.horizontal, 12)
        .uiFrame(height: 34)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
    }
}
