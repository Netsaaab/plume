import AppKit
import Foundation

// MARK: - Quiz et flashcards faits par l'IA à partir de la mise en page d'un cours

/// Une question de quiz.
struct QuizQuestion: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case qcm, vf, trous, ouverte, cas
        var title: String {
            switch self {
            case .qcm: return "QCM"
            case .vf: return "Vrai / faux"
            case .trous: return "Texte à trous"
            case .ouverte: return "Question ouverte"
            case .cas: return "Mini-cas pratique"
            }
        }
    }
    var id = UUID()
    var kind: Kind
    var question: String
    /// QCM : les choix ; vrai/faux : « Vrai », « Faux ».
    var options: [String] = []
    /// Indices des bonnes réponses (QCM, vrai/faux).
    var correct: [Int] = []
    /// Texte à trous : la réponse de chaque « ___ ».
    var blanks: [String] = []
    /// Question ouverte, cas pratique : la réponse modèle.
    var answer = ""
    var explanation = ""
    /// Quelques mots du cours, pour retrouver le passage.
    var passage = ""
    /// Type ajouté par l'étudiant (« Commentaire d'arrêt »…), rédigé comme une question ouverte.
    var label: String?

    var title: String { label.flatMap { $0.isEmpty ? nil : $0 } ?? kind.title }
}

struct Quiz: Codable, Identifiable, Hashable {
    var id = UUID()
    var created = Date()
    var provider = ""
    var title = ""
    var questions: [QuizQuestion]
    /// Meilleur score (bonnes réponses).
    var best: Int?
    /// Questions ratées la dernière fois, à refaire.
    var mistakes: [UUID] = []
    /// Classeur : les cours sur lesquels porte le quiz.
    var courses: [UUID]?
}

/// Une flashcard, avec son calendrier de révision.
struct Flashcard: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind = ""
    var front: String
    var back: String
    /// Prochaine révision.
    var due = Date.distantPast
    /// Écart en jours avant la suivante (0 : encore jamais sue).
    var interval: Double = 0
    var reviews = 0
    /// Pendant la fabrication seulement : le n° du cours d'où vient la carte (classeur).
    var source: Int?

    var isDue: Bool { due <= Date() }

    /// Le prochain écart (en jours ; 0 = dans la séance) pour « À revoir » (0), « Difficile » (1), « Moyen » (2), « Facile » (3).
    func nextInterval(_ g: Int, _ p: StudyPrefs) -> Double {
        switch g {
        case 0: return 0
        case 1: return max(p.hardDays, interval * 1.2)
        case 2: return interval < p.goodDays ? p.goodDays : interval * p.growth
        default: return interval < p.easyDays ? p.easyDays : interval * p.growth * 1.3
        }
    }

    mutating func grade(_ g: Int, _ p: StudyPrefs) {
        reviews += 1
        interval = nextInterval(g, p)
        due = Date().addingTimeInterval(g == 0 ? p.againMinutes * 60 : interval * 86400)
    }

    /// « 10 min », « 1 j », « 2 sem. », « 3 mois »
    static func delayText(_ g: Int, _ days: Double, _ p: StudyPrefs) -> String {
        if g == 0 { return "\(Int(p.againMinutes)) min" }
        if days < 1.5 { return "1 j" }
        if days < 14 { return "\(Int(days.rounded())) j" }
        if days < 60 { return "\(Int((days / 7).rounded())) sem." }
        return "\(Int((days / 30).rounded())) mois"
    }
}

struct Deck: Codable, Identifiable, Hashable {
    var id = UUID()
    var created = Date()
    var provider = ""
    var cards: [Flashcard]
    /// Nom donné à un paquet fusionné.
    var title: String?
    /// Paquet fusionné : les cours d'où viennent ses cartes.
    var courses: [UUID]?
}

// MARK: - Réglages (« Personnaliser ») et profils

struct StudyPrefs: Codable, Equatable {
    // quiz
    var quizCount = 15
    var difficulty = 1                       // 0 facile, 1 moyen, 2 difficile
    var kinds: [QuizQuestion.Kind] = [.qcm, .vf, .trous, .ouverte]
    var focus: [String] = ["Définitions", "Arrêts", "Articles"]
    var quizCustom = ""
    /// Assez de questions pour couvrir tout le cours (au lieu d'un nombre fixe).
    var quizAll = true
    /// Types de questions ajoutés par l'étudiant (disponibles) et ceux choisis.
    var extraKinds: [String] = []
    var extraKindsOn: [String] = []
    /// Ciblages ajoutés par l'étudiant.
    var extraFocus: [String] = []
    // flashcards
    var cardsAll = true
    var extraCardKinds: [String] = []
    // révision espacée : délais réglables
    var againMinutes: Double = 1
    var hardDays: Double = 1
    var goodDays: Double = 3
    var easyDays: Double = 7
    var growth: Double = 2.5
    var cardCount = 20
    var cardKinds: [String] = ["Notion → définition", "Arrêt → solution et portée", "Article → contenu"]
    var bothWays = false
    var detailed = false
    var cardCustom = ""

    static let focusChoices = ["Définitions", "Arrêts", "Articles", "Dates", "Auteurs", "Exemples", "Exceptions"]
    static let cardChoices = ["Notion → définition", "Arrêt → solution et portée", "Article → contenu", "Date → événement", "Auteur → thèse",
                              "Question → réponse"]
    static let levels = ["Facile", "Moyen", "Difficile"]

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StudyPrefs()
        quizCount = (try? c.decodeIfPresent(Int.self, forKey: .quizCount)) ?? d.quizCount
        difficulty = (try? c.decodeIfPresent(Int.self, forKey: .difficulty)) ?? d.difficulty
        kinds = (try? c.decodeIfPresent([QuizQuestion.Kind].self, forKey: .kinds)) ?? d.kinds
        focus = (try? c.decodeIfPresent([String].self, forKey: .focus)) ?? d.focus
        quizCustom = (try? c.decodeIfPresent(String.self, forKey: .quizCustom)) ?? ""
        cardCount = (try? c.decodeIfPresent(Int.self, forKey: .cardCount)) ?? d.cardCount
        cardKinds = (try? c.decodeIfPresent([String].self, forKey: .cardKinds)) ?? d.cardKinds
        bothWays = (try? c.decodeIfPresent(Bool.self, forKey: .bothWays)) ?? false
        detailed = (try? c.decodeIfPresent(Bool.self, forKey: .detailed)) ?? false
        cardCustom = (try? c.decodeIfPresent(String.self, forKey: .cardCustom)) ?? ""
        quizAll = (try? c.decodeIfPresent(Bool.self, forKey: .quizAll)) ?? true
        cardsAll = (try? c.decodeIfPresent(Bool.self, forKey: .cardsAll)) ?? true
        extraKinds = (try? c.decodeIfPresent([String].self, forKey: .extraKinds)) ?? []
        extraKindsOn = (try? c.decodeIfPresent([String].self, forKey: .extraKindsOn)) ?? []
        extraFocus = (try? c.decodeIfPresent([String].self, forKey: .extraFocus)) ?? []
        extraCardKinds = (try? c.decodeIfPresent([String].self, forKey: .extraCardKinds)) ?? []
        againMinutes = (try? c.decodeIfPresent(Double.self, forKey: .againMinutes)) ?? 1
        hardDays = (try? c.decodeIfPresent(Double.self, forKey: .hardDays)) ?? 1
        goodDays = (try? c.decodeIfPresent(Double.self, forKey: .goodDays)) ?? 3
        easyDays = (try? c.decodeIfPresent(Double.self, forKey: .easyDays)) ?? 7
        growth = (try? c.decodeIfPresent(Double.self, forKey: .growth)) ?? 2.5
    }
}

struct StudyProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var prefs: StudyPrefs
}

/// Réglages de révision communs à tous les profils (Réglages › Révision) : espacement, recto / verso, tes ajouts.
struct RevisionSettings: Codable, Equatable {
    var rhythm = "normal"                      // partiel, normal, long, perso
    var againMinutes: Double = 1
    var hardDays: Double = 1
    var goodDays: Double = 3
    var easyDays: Double = 7
    var growth: Double = 2.5
    var bothWays = false
    var extraKinds: [String] = []
    var extraFocus: [String] = []
    var extraCardKinds: [String] = []

    static let rhythms: [(String, String)] = [("partiel", "Avant un partiel"), ("normal", "Normal"), ("long", "Long terme"), ("perso", "Perso")]
    /// À revoir (min), Difficile, Moyen, Facile (jours), multiplicateur.
    static func preset(_ r: String) -> (Double, Double, Double, Double, Double)? {
        switch r {
        case "partiel": return (1, 1, 2, 4, 2)
        case "normal": return (1, 1, 3, 7, 2.5)
        case "long": return (10, 2, 5, 14, 3)
        default: return nil
        }
    }
    mutating func apply(_ r: String) {
        rhythm = r
        if let p = Self.preset(r) { (againMinutes, hardDays, goodDays, easyDays, growth) = p }
    }

    private static let key = "revision.settings"
    static func load() -> RevisionSettings {
        if let d = UserDefaults.standard.data(forKey: key), let r = try? JSONDecoder().decode(RevisionSettings.self, from: d) { return r }
        // la première fois : ce qui était réglé dans le profil actif
        let p = StudyProfiles.rawActive().prefs
        var r = RevisionSettings()
        r.againMinutes = p.againMinutes; r.hardDays = p.hardDays; r.goodDays = p.goodDays; r.easyDays = p.easyDays; r.growth = p.growth
        r.rhythm = rhythms.first { item in
            guard let v = preset(item.0) else { return false }
            return v == (p.againMinutes, p.hardDays, p.goodDays, p.easyDays, p.growth)
        }?.0 ?? "perso"
        r.bothWays = p.bothWays
        let all = StudyProfiles.rawAll()
        r.extraKinds = Array(NSOrderedSet(array: all.flatMap(\.prefs.extraKinds))) as? [String] ?? []
        r.extraFocus = Array(NSOrderedSet(array: all.flatMap(\.prefs.extraFocus))) as? [String] ?? []
        r.extraCardKinds = Array(NSOrderedSet(array: all.flatMap(\.prefs.extraCardKinds))) as? [String] ?? []
        r.save()
        return r
    }
    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) }
    }
    /// Un profil, avec les réglages communs par-dessus.
    func overlay(_ p: StudyPrefs) -> StudyPrefs {
        var q = p
        q.againMinutes = againMinutes; q.hardDays = hardDays; q.goodDays = goodDays; q.easyDays = easyDays; q.growth = growth
        q.bothWays = bothWays
        q.extraKinds = extraKinds; q.extraFocus = extraFocus; q.extraCardKinds = extraCardKinds
        q.extraKindsOn = q.extraKindsOn.filter(extraKinds.contains)
        return q
    }
    /// Ce qu'on a ajouté ou retiré dans « Personnaliser » (les pastilles « + ») vaut pour tous les profils.
    static func absorbExtras(_ p: StudyPrefs) {
        var r = load()
        guard r.extraKinds != p.extraKinds || r.extraFocus != p.extraFocus || r.extraCardKinds != p.extraCardKinds else { return }
        r.extraKinds = p.extraKinds; r.extraFocus = p.extraFocus; r.extraCardKinds = p.extraCardKinds
        r.save()
    }
}

enum StudyProfiles {
    private static let listKey = "study.profiles", activeKey = "study.active"

    static func all() -> [StudyProfile] {
        let g = RevisionSettings.load()
        return rawAll().map { var p = $0; p.prefs = g.overlay(p.prefs); return p }
    }
    static func rawAll() -> [StudyProfile] {
        if let s = UserDefaults.standard.string(forKey: listKey), let d = s.data(using: .utf8),
           let list = try? JSONDecoder().decode([StudyProfile].self, from: d), !list.isEmpty { return list }
        var quick = StudyPrefs(); quick.quizCount = 8; quick.kinds = [.qcm, .vf]; quick.cardCount = 12
        return [StudyProfile(name: "Partiels", prefs: StudyPrefs()), StudyProfile(name: "Révision rapide", prefs: quick)]
    }
    static func rawActive() -> StudyProfile {
        let list = rawAll()
        return list.first { $0.id == activeID } ?? list[0]
    }
    static var activeID: UUID? { UserDefaults.standard.string(forKey: activeKey).flatMap(UUID.init(uuidString:)) }
    static func active() -> StudyProfile {
        let list = all()
        return list.first { $0.id == activeID } ?? list[0]
    }
    static func save(_ list: [StudyProfile], active: UUID) {
        if let d = try? JSONEncoder().encode(list), let s = String(data: d, encoding: .utf8) {
            UserDefaults.standard.set(s, forKey: listKey)
        }
        UserDefaults.standard.set(active.uuidString, forKey: activeKey)
    }
}

// MARK: - Consignes envoyées à l'IA, lecture de sa réponse

enum StudyAI {
    static let system = """
    Tu prépares des exercices de révision pour un étudiant à partir de son cours (déjà mis en page). \
    Tu réponds en français, uniquement avec du JSON valide, sans texte autour ni explication. Tu n'inventes rien qui ne soit pas dans le cours.
    """

    static func quizInstruction(_ p: StudyPrefs, count: Int?) -> String {
        let kinds = ((p.kinds.isEmpty && p.extraKindsOn.isEmpty ? [.qcm] : p.kinds).map(\.title) + p.extraKindsOn).joined(separator: ", ")
        var lines = [
            (count.map { "Fais un quiz de exactement \($0) questions" }
                ?? "Fais un quiz qui couvre TOUT le cours : autant de questions qu'il faut pour que chaque notion, règle, définition, arrêt ou article important soit interrogé au moins une fois")
                + ", difficulté : \(StudyPrefs.levels[min(max(p.difficulty, 0), 2)].lowercased()).",
            "Types de questions, à répartir : \(kinds).",
        ]
        if !p.extraKindsOn.isEmpty {
            lines.append("Pour \(p.extraKindsOn.map { "« \($0) »" }.joined(separator: ", ")) : type \"autre\", avec \"label\" (le nom du type), la question et une réponse modèle dans \"answer\".")
        }
        if !p.focus.isEmpty { lines.append("Vise surtout : \(p.focus.joined(separator: ", ").lowercased()).") }
        let c = p.quizCustom.trimmingCharacters(in: .whitespacesAndNewlines)
        if !c.isEmpty { lines.append("Consigne de l'étudiant : \(c)") }
        lines.append("""
        Chaque question a une correction courte qui explique la réponse, et un « passage » : quelques mots recopiés tels quels du cours, pour retrouver l'endroit.
        Forme attendue :
        {"questions":[
         {"type":"qcm","question":"…","options":["…","…","…","…"],"correct":[0],"explanation":"…","passage":"…"},
         {"type":"vf","question":"affirmation à juger","correct":[0],"explanation":"…","passage":"…"},
         {"type":"trous","question":"phrase du cours avec ___ à la place de chaque mot manquant","blanks":["mot 1"],"explanation":"…","passage":"…"},
         {"type":"ouverte","question":"…","answer":"réponse modèle en 2 ou 3 phrases","explanation":"…","passage":"…"},
         {"type":"cas","question":"énoncé court d'un cas, puis la question","answer":"solution modèle","explanation":"…","passage":"…"},
         {"type":"autre","label":"nom du type","question":"…","answer":"réponse modèle","explanation":"…","passage":"…"}
        ]}
        Pour « vf », correct vaut [0] si c'est vrai, [1] si c'est faux. Pour « qcm », correct liste les numéros (à partir de 0) de toutes les bonnes réponses.
        """)
        return lines.joined(separator: "\n")
    }

    static func cardsInstruction(_ p: StudyPrefs, count: Int?) -> String {
        var lines = [
            (count.map { "Fais exactement \($0) flashcards" }
                ?? "Fais des flashcards qui couvrent TOUT le cours : autant qu'il faut pour que chaque notion importante ait sa carte")
                + " : une notion par carte, une question courte au recto, la réponse au verso.",
            "Types de cartes, à répartir : \((p.cardKinds.isEmpty ? ["Question → réponse"] : p.cardKinds).joined(separator: ", ")).",
            p.detailed ? "Le verso peut être détaillé (3 ou 4 lignes)." : "Le verso est court (une ou deux lignes).",
        ]
        let c = p.cardCustom.trimmingCharacters(in: .whitespacesAndNewlines)
        if !c.isEmpty { lines.append("Consigne de l'étudiant : \(c)") }
        lines.append("""
        Forme attendue :
        {"cards":[{"type":"Arrêt → solution et portée","front":"…","back":"…","source":1}]}
        Si le texte contient plusieurs cours (=== Séance n : … ===), « source » est le numéro n du cours d'où vient la carte ; sinon mets 1.
        """)
        return lines.joined(separator: "\n")
    }

    /// Le texte à envoyer : la mise en page du cours (ou sa transcription s'il n'en a pas).
    static func source(_ s: Session) -> String {
        s.rewrites.last?.text ?? (s.isDocument ? s.documentMarkdown : s.fullText)
    }

    static func sources(_ list: [Session]) -> String {
        if list.count == 1 { return source(list[0]) }
        return list.enumerated().map { i, s in "=== Séance \(i + 1) : \(s.title) ===\n\(source(s))" }.joined(separator: "\n\n")
    }

    /// Ce qui est collé dans le site de l'IA.
    static func webPrompt(_ instruction: String, title: String, text: String) -> String {
        "\(system)\n\n\(instruction)\n\nCours « \(title) » :\n\(text)"
    }

    // lecture de la réponse

    private static func json(_ text: String) -> [String: Any]? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
        let slice = String(text[a...b])
        if let d = slice.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return o }
        // guillemets typographiques collés depuis un site
        let fixed = slice.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
        if let d = fixed.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return o }
        return nil
    }

    private static func str(_ v: Any?) -> String { (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private static func ints(_ v: Any?) -> [Int] {
        if let a = v as? [Int] { return a }
        if let a = v as? [Any] { return a.compactMap { ($0 as? Int) ?? Int(str($0)) } }
        if let i = v as? Int { return [i] }
        return []
    }

    static func parseQuiz(_ text: String) -> [QuizQuestion] {
        guard let o = json(text), let list = (o["questions"] ?? o["quiz"]) as? [[String: Any]] else { return [] }
        return list.compactMap { q in
            let raw = str(q["type"]).lowercased()
            let kind: QuizQuestion.Kind = raw.hasPrefix("q") ? .qcm : raw.hasPrefix("v") ? .vf : raw.hasPrefix("t") ? .trous
                : raw.hasPrefix("c") ? .cas : .ouverte
            var item = QuizQuestion(kind: kind, question: str(q["question"]))
            let label = str(q["label"])
            if raw == "autre", !label.isEmpty { item.label = label }
            guard !item.question.isEmpty else { return nil }
            item.explanation = str(q["explanation"] ?? q["correction"])
            item.passage = str(q["passage"])
            switch kind {
            case .qcm:
                item.options = (q["options"] as? [Any])?.map(str).filter { !$0.isEmpty } ?? []
                item.correct = ints(q["correct"]).filter { $0 >= 0 && $0 < item.options.count }
                guard item.options.count >= 2, !item.correct.isEmpty else { return nil }
            case .vf:
                item.options = ["Vrai", "Faux"]
                var c = ints(q["correct"])
                if c.isEmpty, let b = q["correct"] as? Bool { c = [b ? 0 : 1] }
                if c.isEmpty { let s = str(q["correct"]).lowercased(); c = [s.hasPrefix("v") || s == "true" ? 0 : 1] }
                item.correct = [c[0] == 0 ? 0 : 1]
            case .trous:
                item.blanks = (q["blanks"] as? [Any])?.map(str) ?? [str(q["answer"])]
                if !item.question.contains("___") { item.question += " ___" }
                let holes = item.question.components(separatedBy: "___").count - 1
                guard holes > 0, !item.blanks.isEmpty else { return nil }
                while item.blanks.count < holes { item.blanks.append("") }
            case .ouverte, .cas:
                item.answer = str(q["answer"])
                guard !item.answer.isEmpty else { return nil }
            }
            return item
        }
    }

    static func parseCards(_ text: String, bothWays: Bool) -> [Flashcard] {
        guard let o = json(text), let list = (o["cards"] ?? o["flashcards"]) as? [[String: Any]] else { return [] }
        var out: [Flashcard] = list.compactMap { c in
            let f = str(c["front"] ?? c["recto"]), b = str(c["back"] ?? c["verso"])
            guard !f.isEmpty, !b.isEmpty else { return nil }
            var card = Flashcard(kind: str(c["type"]), front: f, back: b)
            card.source = (c["source"] as? Int) ?? Int(str(c["source"]))
            return card
        }
        if bothWays {
            out += out.filter { $0.back.count < 160 }.map {
                var r = Flashcard(kind: "Réponse → question", front: $0.back, back: $0.front); r.source = $0.source; return r
            }
        }
        return out
    }

    /// Le texte découpé pour l'IA d'Apple (petite mémoire) ; les autres lisent tout d'un coup.
    static func chunks(_ text: String, provider: AIProvider) -> [String] {
        let size = provider == .apple ? 3200 : provider.chunkSize
        guard text.count > size else { return [text] }
        var out: [String] = [], cur = ""
        for p in text.components(separatedBy: "\n") {
            if cur.count + p.count > size, !cur.isEmpty { out.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : "\n") + p
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Demande à l'IA configurée (pas le site) : un quiz ou des cartes.
    static func generate(quiz: Bool, prefs: StudyPrefs, title: String, text: String, provider: AIProvider,
                         progress: @escaping (String) -> Void) async throws -> (questions: [QuizQuestion], cards: [Flashcard]) {
        let all = quiz ? prefs.quizAll : prefs.cardsAll
        let total = all ? Int.max : (quiz ? prefs.quizCount : prefs.cardCount)
        let parts = chunks(text, provider: provider)
        var qs: [QuizQuestion] = [], cs: [Flashcard] = []
        for (i, part) in parts.enumerated() {
            let have = quiz ? qs.count : cs.count
            let left = total - have
            if left <= 0 { break }
            let n: Int? = all ? nil : max(1, Int((Double(left) / Double(parts.count - i)).rounded(.up)))
            if parts.count > 1 { progress("partie \(i + 1)/\(parts.count)") }
            let ins = quiz ? quizInstruction(prefs, count: n) : cardsInstruction(prefs, count: n)
            let reply = try await AIClient.complete(provider, system: system, user: "\(ins)\n\nCours « \(title) » :\n\(part)", maxTokens: 16000)
            if quiz { qs += parseQuiz(reply) } else { cs += parseCards(reply, bothWays: false) }
        }
        if quiz && qs.isEmpty || !quiz && cs.isEmpty { throw AIError.badFormat }
        if !quiz && prefs.bothWays {
            cs += cs.filter { $0.back.count < 160 }.map {
                var r = Flashcard(kind: "Réponse → question", front: $0.back, back: $0.front); r.source = $0.source; return r
            }
        }
        return (all ? qs : Array(qs.prefix(total)), cs)
    }

    // corrections

    static func norm(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr"))
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: "  ", with: " ")
    }

    static func blankOK(_ typed: String, _ expected: String) -> Bool {
        let t = norm(typed), e = norm(expected)
        guard !t.isEmpty else { return false }
        if t == e { return true }
        // « art. 2004 » pour « 2004 », « l'abus » pour « abus » : on accepte si l'un contient l'autre et que c'est assez long
        return e.count >= 3 && (t.contains(e) || (t.count >= 3 && e.contains(t) && t.count * 2 >= e.count))
    }
}

// MARK: - Quiz des classeurs (plusieurs séances)

enum BinderStudy {
    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Plume/Classeurs", isDirectory: true)
    }
    private static func file(_ subject: UUID, _ kind: String) -> URL {
        let safe = kind.replacingOccurrences(of: "/", with: "-")
        return folder.appendingPathComponent("\(subject.uuidString)-\(safe).json")
    }
    static func quizzes(_ subject: UUID, _ kind: String) -> [Quiz] {
        guard let d = try? Data(contentsOf: file(subject, kind)) else { return [] }
        return (try? JSONDecoder().decode([Quiz].self, from: d)) ?? []
    }
    /// Tous les quiz rangés dans le classeur d'une matière (y compris ceux des anciens types : CM, TD…), par fichier.
    static func all(_ subject: UUID) -> [(String, [Quiz])] {
        let prefix = subject.uuidString + "-"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }.sorted().compactMap { n in
            let kind = String(n.dropFirst(prefix.count).dropLast(5))
            let list = quizzes(subject, kind)
            return list.isEmpty ? nil : (kind, list)
        }
    }
    static func save(_ list: [Quiz], _ subject: UUID, _ kind: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: file(subject, kind), options: .atomic) }
    }
}

// MARK: - Exports des cartes

enum CardExport {
    /// Fichier texte que Anki importe (Fichier › Importer) : recto, tabulation, verso.
    static func anki(_ cards: [Flashcard], name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name) – flashcards.txt".replacingOccurrences(of: "/", with: "-")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: "<br>") }
        let text = "#separator:tab\n#html:true\n" + cards.map { clean($0.front) + "\t" + clean($0.back) }.joined(separator: "\n")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Les cartes à imprimer (ou à enregistrer en PDF depuis la fenêtre d'impression).
    static func print(_ cards: [Flashcard], name: String) {
        let doc = NSMutableAttributedString()
        let title = NSMutableParagraphStyle(); title.paragraphSpacing = 12
        doc.append(NSAttributedString(string: "\(name) — flashcards\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 16), .paragraphStyle: title]))
        let ps = NSMutableParagraphStyle(); ps.paragraphSpacing = 4
        let sep = NSMutableParagraphStyle(); sep.paragraphSpacing = 10
        for (i, c) in cards.enumerated() {
            doc.append(NSAttributedString(string: "\(i + 1). \(c.front)\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 11.5), .paragraphStyle: ps]))
            doc.append(NSAttributedString(string: c.back + "\n", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.darkGray, .paragraphStyle: sep]))
        }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.topMargin = 40; info.bottomMargin = 40; info.leftMargin = 48; info.rightMargin = 48
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        tv.textStorage?.setAttributedString(doc)
        tv.sizeToFit()
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.jobTitle = "\(name) – flashcards"
        op.run()
    }
}
