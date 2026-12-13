import AppKit
import SwiftUI

// MARK: - Ce qu'on révise : un paquet de cartes ou un quiz, retrouvé là où il est rangé

/// Un paquet ou un quiz, avec l'endroit où il est enregistré.
struct ReviseItem: Identifiable, Hashable {
    enum Kind { case deck, quiz }
    let id: UUID
    let kind: Kind
    /// La matière (dossier racine).
    let subject: UUID
    /// Le cours qui porte le paquet ou le quiz (nil : quiz rangé dans le classeur de la matière).
    let session: UUID?
    /// Quiz du classeur : le fichier où il est rangé.
    let binderKind: String?
    var deck: Deck?
    var quiz: Quiz?
    let created: Date
    let title: String
    let tag: String

    var due: Int { deck?.cards.filter(\.isDue).count ?? 0 }
    var mistakes: Int { quiz?.mistakes.count ?? 0 }
    /// Ce qui presse : cartes à revoir ou erreurs à refaire.
    var urgent: Int { kind == .deck ? due : mistakes }
    /// Les cours d'où viennent les cartes ou les questions.
    var courses: [UUID] {
        if let c = deck?.courses ?? quiz?.courses, !c.isEmpty { return c }
        return session.map { [$0] } ?? []
    }
}

enum Revise {
    /// Tout ce qu'il y a à réviser dans une matière : les paquets et les quiz de ses cours, puis les quiz de son classeur.
    @MainActor static func items(_ root: Subject, library: LibraryStore) -> [ReviseItem] {
        var out: [ReviseItem] = []
        for s in Binder.sessions(root.id, library: library) {
            let folder = s.subjectID.flatMap { $0 == root.id ? nil : library.subject($0)?.name }
            for d in s.decks where !d.cards.isEmpty {
                let tag = d.courses.map { Binder.label(Set($0), subject: root.id, library: library) }
                    ?? [folder, Binder.short(s.title)].compactMap { $0 }.joined(separator: " · ")
                out.append(ReviseItem(id: d.id, kind: .deck, subject: root.id, session: s.id, binderKind: nil, deck: d, quiz: nil,
                                      created: d.created, title: d.title ?? s.title, tag: tag))
            }
            for q in s.quizzes {
                out.append(ReviseItem(id: q.id, kind: .quiz, subject: root.id, session: s.id, binderKind: nil, deck: nil, quiz: q,
                                      created: q.created, title: quizTitle(q),
                                      tag: [folder, Binder.short(s.title)].compactMap { $0 }.joined(separator: " · ")))
            }
        }
        for (k, list) in BinderStudy.all(root.id) {
            for q in list {
                out.append(ReviseItem(id: q.id, kind: .quiz, subject: root.id, session: nil, binderKind: k, deck: nil, quiz: q,
                                      created: q.created, title: quizTitle(q),
                                      tag: q.courses.map { Binder.label(Set($0), subject: root.id, library: library) } ?? "Plusieurs cours"))
            }
        }
        return out
    }

    static func quizTitle(_ q: Quiz) -> String {
        q.title.isEmpty ? "Quiz · \(q.questions.count) question\(q.questions.count > 1 ? "s" : "")" : q.title
    }

    /// Clé pour repérer les doublons : minuscules, sans accents ni ponctuation, espaces réduits.
    static func key(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        let kept = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// Les cartes de plusieurs paquets, sans doublon (même recto) : on garde la plus avancée.
    static func mergedCards(_ decks: [Deck]) -> (cards: [Flashcard], removed: Int) {
        var order: [String] = []
        var best: [String: Flashcard] = [:]
        var total = 0
        for d in decks.sorted(by: { $0.created < $1.created }) {
            for c in d.cards {
                total += 1
                let k = key(c.front)
                if let old = best[k] {
                    if (c.interval, c.reviews) > (old.interval, old.reviews) { best[k] = c }
                } else {
                    best[k] = c
                    order.append(k)
                }
            }
        }
        let cards = order.compactMap { best[$0] }
        return (cards, total - cards.count)
    }

    /// Les questions de plusieurs quiz, sans doublon (même question).
    static func mergedQuestions(_ quizzes: [Quiz]) -> (questions: [QuizQuestion], mistakes: [UUID], removed: Int) {
        var seen = Set<String>()
        var out: [QuizQuestion] = []
        var total = 0
        for q in quizzes.sorted(by: { $0.created < $1.created }) {
            for item in q.questions {
                total += 1
                if seen.insert(key(item.question)).inserted { out.append(item) }
            }
        }
        let ids = Set(out.map(\.id))
        let mistakes = quizzes.flatMap(\.mistakes).filter(ids.contains)
        return (out, Array(Set(mistakes)), total - out.count)
    }
}

// MARK: - La page Réviser (proposition 194)

struct ReviseView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    enum Mode: Equatable {
        case home
        case quiz(UUID, onlyMistakes: Bool)
        case catchUp(Quiz, [UUID])
        case cards([CardRef], title: String, label: String)
    }

    @State private var mode: Mode = .home
    @State private var refresh = 0
    @AppStorage("revise.filter") private var filter = 0          // 0 tout, 1 cartes, 2 quiz
    @AppStorage("revise.sort") private var sort = 0              // 0 à réviser d'abord, 1 plus récents, 2 alphabétique
    @AppStorage("revise.collapsed") private var collapsedRaw = ""
    /// Matières masquées dans la liste (filtre « Matières »).
    @AppStorage("revise.hidden") private var hiddenRaw = ""
    private var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
    @State private var selecting = false
    @State private var picked: Set<UUID> = []
    @State private var merging = false
    @State private var confirmDelete = false
    @State private var web: StudyWebTarget?

    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }
    private func toggleFold(_ id: UUID) {
        var c = collapsed
        if c.contains(id.uuidString) { c.remove(id.uuidString) } else { c.insert(id.uuidString) }
        collapsedRaw = c.sorted().joined(separator: ",")
    }

    /// Toutes les matières qui ont quelque chose à réviser, dans l'ordre de Mes cours.
    private var groups: [(Subject, [ReviseItem])] {
        _ = refresh
        return library.roots.map { ($0, Revise.items($0, library: library)) }.filter { !$0.1.isEmpty }
    }
    /// Les matières affichées dans la liste (les tuiles du haut comptent tout).
    private var shownGroups: [(Subject, [ReviseItem])] { groups.filter { !hidden.contains($0.0.id.uuidString) } }
    private var everything: [ReviseItem] { groups.flatMap(\.1) }
    private func find(_ id: UUID) -> ReviseItem? { everything.first { $0.id == id } }

    private func shown(_ list: [ReviseItem]) -> [ReviseItem] {
        let f = list.filter { filter == 0 || (filter == 1 ? $0.kind == .deck : $0.kind == .quiz) }
        switch sort {
        case 1: return f.sorted { $0.created > $1.created }
        case 2: return f.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        default: return f.sorted { ($0.urgent, $0.created) > ($1.urgent, $1.created) }
        }
    }

    var body: some View {
        Group {
            switch mode {
            case .home:
                if let w = web {
                    webPane(w)
                } else {
                    ScrollView { home.uiMaxWidth(720).uiPadding(.horizontal, 24).uiPadding(.top, 18).uiPadding(.bottom, 90).frame(maxWidth: .infinity) }
                        .overlay(alignment: .bottom) { if selecting { selectionBar.uiPadding(.bottom, 22) } }
                }
            case .quiz(let id, let only):
                if let it = find(id), let q = it.quiz {
                    player {
                        QuizPlayer(quiz: q, only: only ? Set(q.mistakes) : nil, scopeLabel: it.tag, showPassage: { passage(it, $0) }) { score, missed in
                            saveQuiz(it) { quiz in
                                if only { quiz.mistakes = quiz.mistakes.filter { m in missed.contains(m) } } else { quiz.best = max(quiz.best ?? 0, score); quiz.mistakes = missed }
                            }
                        } onQuit: { back() }
                    }
                }
            case .catchUp(let q, let ids):
                player {
                    QuizPlayer(quiz: q, only: nil, scopeLabel: "Erreurs de \(ids.count) quiz", showPassage: { _ in }) { _, missed in
                        for it in ids.compactMap(find) { saveQuiz(it) { quiz in quiz.mistakes = quiz.mistakes.filter { m in missed.contains(m) } } }
                    } onQuit: { back() }
                }
            case .cards(let refs, let t, let label):
                player { CardsPlayer(refs: refs, title: t, scopeLabel: label) { back() } }
            }
        }
        .onChange(of: state.studyRevision) { _, _ in refresh += 1 }
        .onChange(of: state.reselectTick) { _, _ in
            guard state.reselectedTab == .revise else { return }
            withAnimation(.easeInOut(duration: 0.2)) { mode = .home; web = nil; selecting = false; picked = [] }
        }
        .sheet(isPresented: $merging) {
            MergeSheet(items: picked.compactMap(find)) { name, keep in
                merge(picked.compactMap(find), name: name, keepOld: keep)
                picked = []; selecting = false
            }
            .environmentObject(library)
        }
        .confirmationDialog("Supprimer \(picked.count) élément\(picked.count > 1 ? "s" : "") ?", isPresented: $confirmDelete) {
            Button("Supprimer", role: .destructive) { remove(picked.compactMap(find)); picked = []; selecting = false }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Les paquets et quiz cochés seront supprimés, avec leur progression.") }
    }

    private func player<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        ScrollView { v().uiPadding(.horizontal, 24).uiPadding(.vertical, 22).frame(maxWidth: .infinity) }
    }
    private func back() { refresh += 1; withAnimation(.easeInOut(duration: 0.2)) { mode = .home } }

    // MARK: accueil

    private var home: some View {
        let all = everything
        let decks = all.filter { $0.kind == .deck }, quizzes = all.filter { $0.kind == .quiz }
        let due = decks.reduce(0) { $0 + $1.due }
        let dueDecks = decks.filter { $0.due > 0 }.count
        let errors = quizzes.reduce(0) { $0 + $1.mistakes }
        let errQuizzes = quizzes.filter { $0.mistakes > 0 }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Réviser").uiFont(26, weight: .bold)
                    Text("\(groups.count) matière\(groups.count > 1 ? "s" : "") · \(decks.count) paquet\(decks.count > 1 ? "s" : "") de cartes · \(quizzes.count) quiz")
                        .uiFont(12.5).foregroundStyle(.secondary)
                }
                Spacer()
                if selecting {
                    Button("Terminer") { selecting = false; picked = [] }.buttonStyle(PrimaryButton(compact: true))
                } else {
                    if !all.isEmpty {
                        Button("Sélectionner") { selecting = true }.buttonStyle(OutlineButton(compact: true))
                            .help("Cocher des paquets ou des quiz pour les fusionner ou les supprimer")
                    }
                    Button { state.openSettings(.revision) } label: { Image(systemName: "gearshape").uiFont(12.5) }
                        .buttonStyle(OutlineButton(compact: true))
                        .help("Réglages de révision : espacement, recto / verso, tes ajouts")
                    ReviseCreateBar(web: $web)
                }
            }
            if state.studyBusy.contains("revise") {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(state.studyStatus ?? "Création en cours…").uiFont(12.5).foregroundStyle(.secondary)
                }
                .uiPadding(.top, 12)
            }
            HStack(spacing: 12) {
                ReviseTile(kind: .deck, number: due, caption: "carte\(due > 1 ? "s" : "") à revoir aujourd'hui",
                           detail: due == 0 ? "rien à revoir" : "dans \(dueDecks) paquet\(dueDecks > 1 ? "s" : "")",
                           count: "\(decks.count) paquet\(decks.count > 1 ? "s" : "")",
                           action: due == 0 ? nil : ("Réviser (\(due))", { openDue(decks) }))
                ReviseTile(kind: .quiz, number: errors, caption: "erreur\(errors > 1 ? "s" : "") à refaire",
                           detail: errors == 0 ? "aucune erreur en attente" : "dans \(errQuizzes) quiz, en un seul rattrapage",
                           count: "\(quizzes.count) quiz",
                           action: errors == 0 ? nil : ("Refaire les erreurs (\(errors))", { startCatchUp(quizzes) }))
            }
            .uiPadding(.top, 16)
            listHeader.uiPadding(.top, 18)
            if all.isEmpty {
                Text("Rien à réviser pour l'instant : crée un quiz ou des flashcards avec « ＋ Créer… ».")
                    .uiFont(12.5).foregroundStyle(.secondary).uiPadding(.top, 10)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(shownGroups.enumerated()), id: \.element.0.id) { i, g in
                        groupView(g.0, g.1, first: i == 0)
                    }
                }
                .background(Color.page, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
                .uiPadding(.top, 8)
            }
        }
    }

    private var listHeader: some View {
        HStack(spacing: 8) {
            let gs = groups
            let visible = gs.filter { !hidden.contains($0.0.id.uuidString) }
            ToolMenu(icon: "line.3.horizontal.decrease",
                     title: visible.count == gs.count ? "Toutes les matières" : visible.count == 1 ? visible[0].0.name : "\(visible.count) matières sur \(gs.count)") {
                Button("Toutes les matières") { hiddenRaw = "" }
                Divider()
                ForEach(gs, id: \.0.id) { g in
                    let on = !hidden.contains(g.0.id.uuidString)
                    Button((on ? "✓ " : "    ") + g.0.name) {
                        var h = hidden
                        if on { h.insert(g.0.id.uuidString) } else { h.remove(g.0.id.uuidString) }
                        // au moins une matière reste affichée
                        if h.count < gs.count { hiddenRaw = h.sorted().joined(separator: ",") }
                    }
                }
                Divider()
                ForEach(gs, id: \.0.id) { g in
                    Button("Seulement \(g.0.name)") { hiddenRaw = gs.filter { $0.0.id != g.0.id }.map { $0.0.id.uuidString }.joined(separator: ",") }
                }
            }
            .help("Choisir les matières à afficher")
            Spacer(minLength: 8)
            Segments(options: ["Tout", "Cartes", "Quiz"],
                     selection: Binding(get: { ["Tout", "Cartes", "Quiz"][filter] }, set: { filter = ["Tout", "Cartes", "Quiz"].firstIndex(of: $0) ?? 0 }))
            ToolMenu(icon: "arrow.up.arrow.down", title: ["À réviser d'abord", "Plus récents", "A → Z"][sort]) {
                Button((sort == 0 ? "✓ " : "") + "À réviser d'abord") { sort = 0 }
                Button((sort == 1 ? "✓ " : "") + "Plus récents d'abord") { sort = 1 }
                Button((sort == 2 ? "✓ " : "") + "Ordre alphabétique") { sort = 2 }
            }
            .fixedSize()
            let allFolded = shownGroups.allSatisfy { collapsed.contains($0.0.id.uuidString) }
            Button(allFolded ? "Tout déplier" : "Tout replier") {
                collapsedRaw = allFolded ? "" : groups.map { $0.0.id.uuidString }.joined(separator: ",")
            }
            .buttonStyle(OutlineButton(compact: true))
        }
    }

    @ViewBuilder private func groupView(_ root: Subject, _ items: [ReviseItem], first: Bool) -> some View {
        let folded = collapsed.contains(root.id.uuidString)
        let decks = items.filter { $0.kind == .deck }.count, quizzes = items.filter { $0.kind == .quiz }.count
        let due = items.reduce(0) { $0 + $1.due }
        if !first { Rectangle().fill(Color.line).frame(height: 1) }
        Button { withAnimation(.easeInOut(duration: 0.18)) { toggleFold(root.id) } } label: {
            HStack(spacing: 10) {
                Image(systemName: folded ? "chevron.right" : "chevron.down").uiFont(9.5, weight: .bold).foregroundStyle(.secondary).uiFrame(width: 12)
                Circle().fill(root.color).uiFrame(width: 8, height: 8)
                Text(root.name).uiFont(13, weight: .semibold).lineLimit(1)
                Spacer(minLength: 6)
                Text([decks > 0 ? "\(decks) paquet\(decks > 1 ? "s" : "")" : nil, quizzes > 0 ? "\(quizzes) quiz" : nil].compactMap { $0 }.joined(separator: " · "))
                    .uiFont(11.5).foregroundStyle(.secondary)
                if due > 0 {
                    Text("\(due) à revoir").uiFont(11, weight: .semibold).foregroundStyle(ReviseTile.cardInk)
                        .uiPadding(.horizontal, 6).uiPadding(.vertical, 1)
                        .background(ReviseTile.cardBg, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .uiPadding(.horizontal, 14)
            .uiFrame(height: 40)
            .background(Color.primary.opacity(0.025))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        if !folded {
            let list = shown(items)
            if list.isEmpty {
                Rectangle().fill(Color.line).frame(height: 1)
                Text(filter == 1 ? "Pas de flashcards dans cette matière." : "Pas de quiz dans cette matière.")
                    .uiFont(12).foregroundStyle(.secondary).uiPadding(.horizontal, 14).uiFrame(height: 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(list) { it in
                Rectangle().fill(Color.line).frame(height: 1)
                row(it)
            }
        }
    }

    private func row(_ it: ReviseItem) -> some View {
        let on = picked.contains(it.id)
        return HStack(spacing: 12) {
            if selecting { ReviseCheck(on: on) }
            ReviseKindTag(kind: it.kind)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(it.title).uiFont(13, weight: .semibold).lineLimit(1)
                    if !it.tag.isEmpty {
                        Text(it.tag).uiFont(11).lineLimit(1)
                            .uiPadding(.horizontal, 7).uiFrame(height: 20)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                Text(subtitle(it)).uiFont(12).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !selecting { actions(it) }
        }
        .uiPadding(.horizontal, 14)
        .uiFrame(height: 54)
        .background(on ? Color.primary.opacity(0.05) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            guard selecting else { return }
            if on { picked.remove(it.id) } else { picked.insert(it.id) }
        }
        .contextMenu {
            if it.kind == .deck, let d = it.deck {
                Button("Exporter pour Anki (.txt)…") { CardExport.anki(d.cards, name: it.title) }
                Button("Exporter en PDF / imprimer…") { CardExport.print(d.cards, name: it.title) }
                Divider()
            }
            Button("Supprimer", role: .destructive) { picked = [it.id]; confirmDelete = true }
        }
    }

    private func subtitle(_ it: ReviseItem) -> String {
        if let d = it.deck {
            let n = d.cards.count
            return "\(n) carte\(n > 1 ? "s" : "") · " + (it.due > 0 ? "\(it.due) à revoir aujourd'hui" : "rien à revoir aujourd'hui")
        }
        guard let q = it.quiz else { return "" }
        return [q.best.map { "Meilleur \($0)/\(q.questions.count)" } ?? "Pas encore fait",
                q.mistakes.isEmpty ? nil : "\(q.mistakes.count) erreur\(q.mistakes.count > 1 ? "s" : "") à refaire",
                Fmt.dayShort.string(from: q.created)].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private func actions(_ it: ReviseItem) -> some View {
        if let d = it.deck, let s = it.session {
            let refs = d.cards.map { CardRef(session: s, deck: d.id, card: $0.id) }
            let due = d.cards.filter(\.isDue).map { CardRef(session: s, deck: d.id, card: $0.id) }
            if due.isEmpty {
                Button("Tout revoir") { open(refs, it) }.buttonStyle(OutlineButton(compact: true))
            } else {
                Button("Réviser (\(due.count))") { open(due, it) }.buttonStyle(PrimaryButton(compact: true))
            }
        } else if let q = it.quiz {
            if !q.mistakes.isEmpty {
                Button("Refaire les erreurs") { go(.quiz(it.id, onlyMistakes: true)) }.buttonStyle(OutlineButton(compact: true))
            }
            if q.best == nil {
                Button("Commencer") { go(.quiz(it.id, onlyMistakes: false)) }.buttonStyle(PrimaryButton(compact: true))
            } else {
                Button("Recommencer") { go(.quiz(it.id, onlyMistakes: false)) }.buttonStyle(OutlineButton(compact: true))
            }
        }
    }

    private var selectionBar: some View {
        let items = picked.compactMap(find)
        let kinds = Set(items.map(\.kind))
        let cards = items.compactMap(\.deck).reduce(0) { $0 + $1.cards.count }
        let canMerge = items.count >= 2 && kinds.count == 1
        return HStack(spacing: 10) {
            Text(items.isEmpty ? "Rien de coché" : "\(items.count) \(kinds == [.quiz] ? "quiz" : (kinds == [.deck] ? "paquet\(items.count > 1 ? "s" : "")" : "éléments")) coché\(items.count > 1 ? "s" : "")")
                .uiFont(13, weight: .semibold)
            if cards > 0 { Text("\(cards) cartes").uiFont(12.5).foregroundStyle(.white.opacity(0.6)) }
            Spacer(minLength: 10)
            Button { merging = true } label: { Label("Fusionner", systemImage: "arrow.triangle.merge").uiFont(12.5, weight: .semibold) }
                .buttonStyle(BarButton(strong: true)).disabled(!canMerge)
                .help(kinds.count > 1 ? "On fusionne des paquets entre eux, ou des quiz entre eux" : "Coche au moins deux paquets, ou deux quiz")
            Button("Supprimer") { confirmDelete = true }.buttonStyle(BarButton()).disabled(items.isEmpty)
            Button("Annuler") { picked = []; selecting = false }.buttonStyle(BarButton(plain: true))
        }
        .foregroundStyle(.white)
        .uiPadding(.leading, 16).uiPadding(.trailing, 8).uiPadding(.vertical, 8)
        .uiFrame(width: 480)
        .background(Color(hex: "#16181d"), in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }

    // MARK: actions

    private func go(_ m: Mode) { withAnimation(.easeInOut(duration: 0.2)) { mode = m } }

    private func open(_ refs: [CardRef], _ it: ReviseItem) {
        guard !refs.isEmpty else { return }
        go(.cards(refs, title: it.title, label: it.tag.isEmpty ? it.title : it.tag))
    }

    private func openDue(_ decks: [ReviseItem]) {
        let refs = decks.flatMap { it -> [CardRef] in
            guard let d = it.deck, let s = it.session else { return [] }
            return d.cards.filter(\.isDue).map { CardRef(session: s, deck: d.id, card: $0.id) }
        }
        let n = Set(decks.filter { $0.due > 0 }.map(\.subject)).count
        go(.cards(refs, title: "Cartes du jour", label: n == 1 ? (library.subject(decks.first { $0.due > 0 }?.subject)?.name ?? "Cartes du jour") : "\(n) matières"))
    }

    /// Un quiz de rattrapage : toutes les questions ratées, de tous les quiz.
    private func startCatchUp(_ quizzes: [ReviseItem]) {
        let withErrors = quizzes.filter { $0.mistakes > 0 }
        let qs = withErrors.compactMap(\.quiz).flatMap { q in q.questions.filter { q.mistakes.contains($0.id) } }
        guard !qs.isEmpty else { return }
        go(.catchUp(Quiz(provider: "", title: "Rattrapage", questions: qs), withErrors.map(\.id)))
    }

    /// « Voir dans le cours » depuis un quiz : la mise en page du cours, à l'endroit du passage.
    private func passage(_ it: ReviseItem, _ text: String) {
        guard let id = it.courses.first, !text.isEmpty else { return }
        state.layoutFind = text
        state.courseTabRequest = 1
        state.go(.course(id))
    }

    /// Modifie un quiz là où il est rangé (dans son cours, ou dans le classeur de la matière).
    private func saveQuiz(_ it: ReviseItem, _ change: (inout Quiz) -> Void) {
        if let sid = it.session {
            guard var s = library.session(sid), let i = s.quizzes.firstIndex(where: { $0.id == it.id }) else { return }
            change(&s.quizzes[i]); library.save(s)
        } else if let k = it.binderKind {
            var list = BinderStudy.quizzes(it.subject, k)
            guard let i = list.firstIndex(where: { $0.id == it.id }) else { return }
            change(&list[i]); BinderStudy.save(list, it.subject, k)
        }
        refresh += 1
    }

    /// Retire des paquets et des quiz de là où ils sont rangés (un cours n'est lu et enregistré qu'une fois).
    private func remove(_ items: [ReviseItem]) {
        var sessions: [UUID: Session] = [:]
        for it in items {
            if let sid = it.session {
                guard var s = sessions[sid] ?? library.session(sid) else { continue }
                if it.kind == .deck { s.decks.removeAll { $0.id == it.id } } else { s.quizzes.removeAll { $0.id == it.id } }
                sessions[sid] = s
            } else if let k = it.binderKind {
                var list = BinderStudy.quizzes(it.subject, k)
                list.removeAll { $0.id == it.id }
                BinderStudy.save(list, it.subject, k)
            }
        }
        for s in sessions.values { library.save(s) }
        refresh += 1
    }

    private func merge(_ items: [ReviseItem], name: String, keepOld: Bool) {
        guard items.count >= 2, let first = items.first else { return }
        let courses = Array(NSOrderedSet(array: items.flatMap(\.courses)).compactMap { $0 as? UUID })
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if first.kind == .deck {
            let decks = items.compactMap(\.deck)
            var deck = Deck(provider: "Fusion", cards: Revise.mergedCards(decks).cards)
            deck.title = title.isEmpty ? nil : title
            deck.courses = courses
            // rangé dans le plus récent des cours d'origine
            let host = items.compactMap { $0.session.flatMap(library.session) }.max { $0.when < $1.when }
            if !keepOld { remove(items) }
            guard let hid = host?.id, var h = library.session(hid) else { return }
            h.decks.append(deck)
            library.save(h)
            state.notice = "Paquet fusionné : \(deck.cards.count) cartes."
        } else {
            let quizzes = items.compactMap(\.quiz)
            let m = Revise.mergedQuestions(quizzes)
            var q = Quiz(provider: "Fusion", title: title, questions: m.questions)
            q.mistakes = m.mistakes
            let sameCourse = Set(items.map { $0.session?.uuidString ?? "-" }).count == 1 ? first.session : nil
            if !keepOld { remove(items) }
            if let sid = sameCourse, var s = library.session(sid) {
                s.quizzes.append(q); library.save(s)
            } else {
                q.courses = courses
                var list = BinderStudy.quizzes(first.subject, "")
                list.append(q)
                BinderStudy.save(list, first.subject, "")
            }
            state.notice = "Quiz fusionné : \(q.questions.count) questions."
        }
        refresh += 1
    }

    // MARK: le site de l'IA (quiz ou cartes faits avec son compte)

    private func webPane(_ w: StudyWebTarget) -> some View {
        let subject = w.sessions.first.flatMap { library.session($0) }.flatMap { library.root(of: $0.subjectID)?.id }
        return AIWebPane(site: w.site, prompt: w.prompt, sessionID: nil, topInset: 10, onKeep: { text in
            state.saveStudyWeb(quiz: w.quiz, text: text, sessions: w.sessions,
                               binder: w.sessions.count > 1 ? subject.map { ($0, "") } : nil, site: w.site,
                               bothWays: StudyProfiles.active().prefs.bothWays)
        }) {
            refresh += 1
            withAnimation(.easeInOut(duration: 0.25)) { web = nil }
        }
        .background(Color.page)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
        .uiMaxWidth(900)
        .uiPadding(.horizontal, 24)
        .uiPadding(.top, 10)
        .uiPadding(.bottom, 18)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - La barre « Créer » : sur quoi (matière, puis sous-dossiers et cours), l'IA, le profil

struct ReviseCreateBar: View {
    @Binding var web: StudyWebTarget?
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var createQuiz = false
    @State private var subject: UUID?
    @State private var chosen: Set<UUID> = []
    @State private var picking = false
    @State private var personalize: String?
    @State private var prefs = StudyProfiles.active().prefs
    @State private var profileName = StudyProfiles.active().name
    @AppStorage("ai.engine") private var engineRaw = ""
    @AppStorage("ai.freeChat") private var siteRaw = FreeChat.gemini.rawValue

    private let busyKey = "revise"
    private var busy: Bool { state.studyBusy.contains(busyKey) }
    private var sources: [Session] {
        guard let s = subject else { return [] }
        return Binder.sessions(s, library: library).filter { chosen.contains($0.id) }
    }
    private var label: String {
        guard let s = subject else { return "choisir" }
        let name = library.subject(s)?.name ?? "Matière"
        return chosen.isEmpty ? name : "\(name) · \(Binder.label(chosen, subject: s, library: library))"
    }

    @State private var open = false
    @State private var choosing = false
    @Environment(\.uiScale) private var uiScale

    var body: some View {
        Button { choosing = false; open = true } label: {
            HStack(spacing: 5) { Image(systemName: "plus").uiFont(11, weight: .bold); Text("Créer…") }
        }
        .buttonStyle(PrimaryButton(compact: true))
        .fixedSize()
        .help("Créer un quiz ou des flashcards")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Group { if choosing { picker } else { panel } }
                .uiFrame(width: 380)
                .opaquePopover()
        }
        .onAppear {
            pickDefault()
            if Demo.page == "create" { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { open = true } }
        }
        .sheet(item: Binding(get: { personalize.map { ReviseSheetTab(id: $0) } }, set: { personalize = $0?.id }), onDismiss: {
            let p = StudyProfiles.active(); prefs = p.prefs; profileName = p.name
        }) { t in StudySheet(tab: t.id) }
    }

    /// La petite fenêtre (proposition 205) : le type, sur quoi, le profil, l'IA.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Créer").uiFont(14, weight: .bold)
            // proposition 227 : deux tuiles plates, puis trois lignes identiques (icône, mot, choix)
            HStack(spacing: 8) {
                kindTile(.deck)
                kindTile(.quiz)
            }
            .uiPadding(.top, 10).uiPadding(.bottom, 6)
            Button { withAnimation(.easeInOut(duration: 0.15)) { choosing = true } } label: {
                panelRow("Sur", label + (sources.isEmpty ? "" : " (\(sources.count) cours)"), icon: "scope", chevron: "chevron.right")
            }
            .buttonStyle(PressStyle())
            ProfileRow(label: "Profil", value: profileName, icon: "slider.horizontal.3",
                       settingsHelp: "Réglages de ce profil", newHelp: "Nouveau profil", lineBelow: true,
                       onSettings: { personalize = createQuiz ? "Quiz" : "Flashcards"; open = false },
                       onNew: {
                           var list = StudyProfiles.rawAll()
                           let n = StudyProfile(name: "Nouveau profil", prefs: StudyProfiles.rawActive().prefs)
                           list.append(n)
                           StudyProfiles.save(list, active: n.id)
                           prefs = StudyProfiles.active().prefs; profileName = n.name
                           personalize = createQuiz ? "Quiz" : "Flashcards"; open = false
                       }) {
                ForEach(StudyProfiles.all()) { p in
                    Button((p.name == profileName ? "✓ " : "") + p.name) {
                        StudyProfiles.save(StudyProfiles.all(), active: p.id)
                        prefs = p.prefs; profileName = p.name
                    }
                }
            }
            Menu {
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
            } label: { panelRow("IA", StudyEngine.name, icon: "sparkles", chevron: "chevron.up.chevron.down") }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
            .help("L'IA qui fait les quiz et les cartes (la même que pour la mise au propre)")
            Button { open = false; create() } label: {
                HStack(spacing: 5) {
                    Text(createQuiz ? "Créer un quiz" : "Créer des flashcards")
                    Image(systemName: "arrow.right").uiFont(10.5, weight: .bold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButton())
            .keyboardShortcut(.defaultAction)
            .disabled(busy || sources.isEmpty)
            .uiPadding(.top, 14)
        }
        .uiPadding(14)
    }

    /// Flashcards (vert) ou Quiz (indigo), comme les tuiles de la page.
    private func kindTile(_ kind: ReviseItem.Kind) -> some View {
        let on = (kind == .quiz) == createQuiz
        let ink = kind == .deck ? ReviseTile.cardInk : ReviseTile.quizInk
        return Button { createQuiz = kind == .quiz } label: {
            HStack(spacing: 9) {
                ReviseKindIcon(kind: kind)
                Text(kind == .deck ? "Flashcards" : "Quiz").uiFont(13, weight: .semibold)
                    .foregroundStyle(on ? ink : Color.primary)
                Spacer(minLength: 0)
            }
            .uiPadding(.horizontal, 11)
            .uiFrame(height: 46)
            .frame(maxWidth: .infinity)
            .background(on ? (kind == .deck ? ReviseTile.cardBg : ReviseTile.quizBg) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? ink : Color.line, lineWidth: on ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(PressStyle())
    }

    private func panelRow(_ k: String, _ v: String, icon: String, chevron: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).uiFont(11.5).foregroundStyle(.secondary).frame(width: 18 * uiScale)
            Text(k).uiFont(12).foregroundStyle(.secondary).frame(width: 52 * uiScale, alignment: .leading)
            Text(v).uiFont(13).foregroundStyle(.primary).lineLimit(1)
            Spacer(minLength: 6)
            Image(systemName: chevron).uiFont(9.5, weight: .semibold).foregroundStyle(.tertiary)
        }
        .uiFrame(height: 34)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
        .contentShape(Rectangle())
    }

    /// Sur quoi : la matière, puis les sous-dossiers et les cours (dans la même fenêtre).
    private var picker: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { withAnimation(.easeInOut(duration: 0.15)) { choosing = false } } label: {
                    HStack(spacing: 3) { Image(systemName: "chevron.left").uiFont(10, weight: .semibold); Text("Créer") }
                        .uiFont(12.5).foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                Spacer()
                Text("Matière").uiFont(12).foregroundStyle(.secondary)
                ToolMenu(title: library.subject(subject)?.name ?? "Choisir") {
                    ForEach(library.roots) { r in
                        Button((r.id == subject ? "✓ " : "") + r.name) {
                            subject = r.id
                            chosen = Set(Binder.sessions(r.id, library: library).suffix(1).map(\.id))
                        }
                    }
                }
                .fixedSize()
            }
            .uiPadding(.horizontal, 12).uiPadding(.top, 12)
            if let s = subject {
                SelectionPicker(subject: s, chosen: $chosen) { withAnimation(.easeInOut(duration: 0.15)) { choosing = false } }
                    .environmentObject(library)
                    .id(s)
            }
        }
    }

    /// Par défaut : le dernier cours enregistré (on révise souvent le cours qu'on vient d'avoir).
    private func pickDefault() {
        guard subject == nil else { return }
        let last = library.sessions.filter { !$0.needsFiling && $0.subjectID != nil }.max { $0.when < $1.when }
        if let l = last, let r = library.root(of: l.subjectID) {
            subject = r.id
            chosen = [l.id]
        } else if let r = library.roots.first {
            subject = r.id
        }
    }

    private func create() {
        let list = sources
        guard !list.isEmpty, let subj = subject else { return }
        let quiz = createQuiz
        let title = list.count == 1 ? list[0].title : "\(library.subject(subj)?.name ?? "Matière") · \(Binder.label(chosen, subject: subj, library: library))"
        let count: Int? = quiz ? (prefs.quizAll ? nil : prefs.quizCount) : (prefs.cardsAll ? nil : prefs.cardCount)
        if StudyEngine.isWeb {
            let ins = quiz ? StudyAI.quizInstruction(prefs, count: count) : StudyAI.cardsInstruction(prefs, count: count)
            let prompt = StudyAI.webPrompt(ins, title: title, text: StudyAI.sources(list))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
            withAnimation(.easeInOut(duration: 0.25)) {
                web = StudyWebTarget(site: StudyEngine.site, prompt: prompt, quiz: quiz, sessions: list.map(\.id))
            }
        } else if let p = StudyEngine.provider {
            state.startStudy(quiz: quiz, sessions: list.map(\.id), binder: list.count > 1 ? (subj, "") : nil,
                             provider: p, prefs: prefs, key: busyKey, title: title)
        }
    }
}

private struct ReviseSheetTab: Identifiable { let id: String }

// MARK: - Petits éléments

/// Les tuiles du haut : vert pour les cartes, indigo pour les quiz (propositions 179 et 187).
struct ReviseTile: View {
    static let cardInk = Color(hex: "#047857"), cardBg = Color(hex: "#047857").opacity(0.10)
    static let quizInk = Color(hex: "#4338ca"), quizBg = Color(hex: "#4338ca").opacity(0.09)
    let kind: ReviseItem.Kind
    let number: Int
    let caption: String
    let detail: String
    let count: String
    let action: (String, () -> Void)?

    var body: some View {
        let ink = kind == .deck ? Self.cardInk : Self.quizInk
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ReviseKindIcon(kind: kind)
                Text(kind == .deck ? "Flashcards" : "Quiz").uiFont(13.5, weight: .semibold)
                Spacer()
                Text(count).uiFont(11.5).foregroundStyle(.secondary)
            }
            Text("\(number)").uiFont(26, weight: .heavy).foregroundStyle(ink).uiPadding(.top, 10)
            Text(caption).uiFont(12)
            Text(detail).uiFont(11.5).foregroundStyle(.secondary).uiPadding(.top, 1)
            Group {
                if let act = action {
                    Button(act.0, action: act.1).buttonStyle(PrimaryButton(compact: true))
                } else {
                    Text("Tout est à jour").uiFont(12).foregroundStyle(.secondary).uiFrame(height: 28)
                }
            }
            .uiPadding(.top, 10)
        }
        .uiPadding(.horizontal, 16).uiPadding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(kind == .deck ? Self.cardBg : Self.quizBg, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ReviseKindIcon: View {
    let kind: ReviseItem.Kind
    var body: some View {
        Image(systemName: kind == .deck ? "rectangle.on.rectangle.angled" : "questionmark")
            .uiFont(11.5, weight: .bold)
            .foregroundStyle(kind == .deck ? ReviseTile.cardInk : ReviseTile.quizInk)
            .uiFrame(width: 26, height: 26)
            .background(kind == .deck ? ReviseTile.cardBg : ReviseTile.quizBg, in: RoundedRectangle(cornerRadius: 7))
    }
}

/// L'étiquette CARTES / QUIZ en tête de ligne.
struct ReviseKindTag: View {
    let kind: ReviseItem.Kind
    @Environment(\.uiScale) private var uiScale
    var body: some View {
        Text(kind == .deck ? "CARTES" : "QUIZ")
            .uiFont(10, weight: .bold).tracking(0.4)
            .foregroundStyle(kind == .deck ? ReviseTile.cardInk : ReviseTile.quizInk)
            .uiPadding(.horizontal, 7).uiFrame(height: 20)
            .background(kind == .deck ? ReviseTile.cardBg : ReviseTile.quizBg, in: RoundedRectangle(cornerRadius: 5))
            .fixedSize()
            .frame(width: 66 * uiScale, alignment: .leading)
    }
}

struct ReviseCheck: View {
    let on: Bool
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(on ? Color.primary : Color.clear)
            RoundedRectangle(cornerRadius: 4).stroke(on ? Color.primary : Color.secondary.opacity(0.5), lineWidth: 1.3)
            if on { Image(systemName: "checkmark").uiFont(8.5, weight: .bold).foregroundStyle(Color.page) }
        }
        .uiFrame(width: 14, height: 14)
    }
}

/// Boutons de la barre noire de sélection.
struct BarButton: ButtonStyle {
    var strong = false
    var plain = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uiFont(12.5, weight: strong ? .semibold : .regular)
            .foregroundStyle(strong ? Color(hex: "#16181d") : Color.white.opacity(plain ? 0.6 : 1))
            .uiPadding(.horizontal, 12).uiFrame(height: 28)
            .background(strong ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(plain || strong ? Color.clear : Color.white.opacity(0.22)))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .contentShape(Rectangle())
    }
}

// MARK: - La fenêtre « Fusionner » (proposition 189 bis)

struct MergeSheet: View {
    let items: [ReviseItem]
    var onMerge: (_ name: String, _ keepOld: Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var keepOld = false

    var body: some View {
        let isDeck = items.first?.kind == .deck
        let total = isDeck ? items.compactMap(\.deck).reduce(0) { $0 + $1.cards.count } : items.compactMap(\.quiz).reduce(0) { $0 + $1.questions.count }
        let removed = isDeck ? Revise.mergedCards(items.compactMap(\.deck)).removed : Revise.mergedQuestions(items.compactMap(\.quiz)).removed
        let unit = isDeck ? "carte" : "question"
        VStack(alignment: .leading, spacing: 0) {
            Text("Fusionner \(items.count) \(isDeck ? "paquets" : "quiz")").uiFont(16, weight: .bold)
            Text(items.map(\.title).joined(separator: " + ")).uiFont(12.5).foregroundStyle(.secondary).lineLimit(2).uiPadding(.top, 4)
            Text(isDeck ? "Nom du paquet" : "Nom du quiz").uiFont(12).foregroundStyle(.secondary).uiPadding(.top, 14).uiPadding(.bottom, 4)
            TextField(defaultName, text: $name).modifier(FieldBox())
            VStack(alignment: .leading, spacing: 5) {
                Label("\(total - removed) \(unit)\(total - removed > 1 ? "s" : "")" + (removed > 0 ? " (\(total) moins \(removed) doublon\(removed > 1 ? "s" : ""))" : ""),
                      systemImage: "checkmark")
                if isDeck {
                    Label("Chaque carte garde son niveau et sa date de révision", systemImage: "checkmark")
                    Label("Un doublon (même question) garde la carte la plus avancée", systemImage: "checkmark")
                } else {
                    Label("Les erreurs à refaire sont gardées", systemImage: "checkmark")
                }
            }
            .uiFont(12.5)
            .uiPadding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .uiPadding(.top, 14)
            Toggle(isOn: $keepOld) { Text("Garder aussi les anciens \(isDeck ? "paquets" : "quiz")").uiFont(13) }
                .toggleStyle(.checkbox)
                .uiPadding(.top, 12)
            Text(keepOld ? "Le nouveau \(isDeck ? "paquet" : "quiz") s'ajoute ; les anciens restent à côté."
                         : "Décoché : les \(isDeck ? "paquets" : "quiz") d'origine sont remplacés par le \(isDeck ? "paquet" : "quiz") fusionné.")
                .uiFont(11.5).foregroundStyle(.secondary).uiPadding(.leading, 20).uiPadding(.top, 2)
            HStack(spacing: 8) {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(OutlineButton(compact: true)).keyboardShortcut(.cancelAction)
                Button("Fusionner") {
                    onMerge(name.trimmingCharacters(in: .whitespaces).isEmpty ? defaultName : name, keepOld)
                    dismiss()
                }
                .buttonStyle(PrimaryButton(compact: true)).keyboardShortcut(.defaultAction)
            }
            .uiPadding(.top, 18)
        }
        .uiPadding(22)
        .uiFrame(width: 460)
    }

    private var defaultName: String {
        let titles = items.map { Binder.short($0.title) }
        return titles.count <= 3 ? titles.joined(separator: " + ") : "\(titles[0]) + \(titles.count - 1) autres"
    }
}
