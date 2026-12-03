import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Fiches de révision et quiz tirés d'un cours.

struct Flashcard: Codable, Identifiable, Hashable {
    var id = UUID()
    var front: String
    var back: String
    var known: Bool?         // nil : pas encore vue ; true : sue ; false : à revoir
}

struct QuizQuestion: Codable, Identifiable, Hashable {
    var id = UUID()
    var question: String
    var choices: [String]
    var answer: Int          // indice de la bonne réponse
    var explanation: String
}

enum StudyKind: String, Codable, CaseIterable, Identifiable {
    case cards, quiz
    var id: String { rawValue }
    var title: String { self == .cards ? "Fiches de révision" : "Quiz" }
    var subtitle: String {
        self == .cards ? "Question au recto, réponse au verso : pour apprendre les notions clés."
                       : "Questions à choix multiples avec la correction : pour vérifier ce que tu sais."
    }
    var icon: String { self == .cards ? "rectangle.on.rectangle.angled" : "checklist" }
}

struct StudySet: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: StudyKind
    var provider: String
    var created = Date()
    var cards: [Flashcard] = []
    var quiz: [QuizQuestion] = []
    var bestScore: Int?       // meilleur score au quiz

    var count: Int { kind == .cards ? cards.count : quiz.count }
    var label: String {
        "\(kind.title) · \(count) \(kind == .cards ? "fiche" : "question")\(count > 1 ? "s" : "") · \(provider) · \(Fmt.dayShort.string(from: created))"
    }
}

enum StudyMaker {
    /// Nombre d'éléments visé selon la longueur du cours.
    static func target(_ kind: StudyKind, length: Int) -> Int {
        let base = length / (kind == .cards ? 3500 : 5500)
        return kind == .cards ? min(40, max(10, base)) : min(25, max(8, base))
    }

    static func instruction(_ kind: StudyKind, count: Int) -> String {
        switch kind {
        case .cards:
            return """
            Prépare \(count) fiches de révision sur les notions importantes de ce cours : définitions, règles, conditions, \
            distinctions, exemples et références (articles, arrêts, auteurs, dates). Recto : une question courte et précise. \
            Verso : la réponse, en une à trois phrases. Couvre tout le cours, sans doublons. N'invente rien.
            """
        case .quiz:
            return """
            Prépare \(count) questions de quiz à choix multiples sur les notions importantes de ce cours, de difficulté variée. \
            Chaque question a une seule bonne réponse et trois mauvaises réponses plausibles, avec une courte explication. \
            Couvre tout le cours, sans doublons. N'invente rien.
            """
        }
    }

    static func format(_ kind: StudyKind) -> String {
        switch kind {
        case .cards:
            return """
            Réponds uniquement avec du JSON, sans autre texte, sous cette forme :
            [{"recto": "question", "verso": "réponse"}]
            """
        case .quiz:
            return """
            Réponds uniquement avec du JSON, sans autre texte, sous cette forme :
            [{"question": "…", "bonne": "bonne réponse", "mauvaises": ["…", "…", "…"], "explication": "…"}]
            """
        }
    }

    static let system = """
    Tu prépares du matériel de révision pour un étudiant à partir de son cours (transcription automatique, qui peut contenir \
    des erreurs de reconnaissance vocale). Tu réponds en français.
    """

    /// Consigne complète à coller dans une IA en ligne (compte gratuit dans le navigateur).
    static func webPrompt(_ kind: StudyKind, text: String, title: String) -> String {
        """
        \(system)

        \(instruction(kind, count: target(kind, length: text.count)))

        \(format(kind))

        Titre du cours : \(title)

        Transcription du cours :
        \(text)
        """
    }

    static func make(_ kind: StudyKind, text: String, title: String, provider: AIProvider,
                     progress: @escaping @Sendable (String) -> Void) async throws -> StudySet {
        let total = target(kind, length: text.count)
        var deck = StudySet(kind: kind, provider: provider.short)
        if text.count <= provider.chunkSize {
            progress("rédaction")
            let raw = try await ask(kind, count: total, material: "Transcription du cours :\n\(text)", title: title, provider: provider)
            deck.cards = raw.0
            deck.quiz = raw.1
        } else {
            let notes = try await Digest.notes(text: text, title: title, provider: provider, detail: .medium, progress: progress)
            let groups = Digest.batches(notes.map { ($0.topic.isEmpty ? "" : "## \($0.topic)\n") + $0.text }, limit: provider.noteBudget)
            for (i, g) in groups.enumerated() {
                try Task.checkCancellation()
                progress("\(kind == .cards ? "fiches" : "questions") \(i + 1)/\(groups.count)")
                let share = max(3, Int((Double(total) / Double(groups.count)).rounded(.up)))
                do {
                    let r = try await ask(kind, count: share, material: "Notes prises pendant le cours :\n\(g)", title: title, provider: provider)
                    deck.cards += r.0
                    deck.quiz += r.1
                } catch {
                    if deck.count == 0 && i == groups.count - 1 { throw error }
                }
            }
        }
        deck.cards = dedupe(deck.cards, key: \.front)
        deck.quiz = dedupe(deck.quiz, key: \.question)
        if deck.count == 0 { throw AIError.empty }
        return deck
    }

    private static func ask(_ kind: StudyKind, count: Int, material: String, title: String,
                            provider: AIProvider) async throws -> ([Flashcard], [QuizQuestion]) {
        let prompt = "\(instruction(kind, count: count))\n\nTitre du cours : \(title)\n\n\(material)"
        if provider == .apple {
            #if canImport(FoundationModels)
            switch kind {
            case .cards:
                let r = try await AIClient.appleGenerate(prompt, as: CardsOut.self, system: system)
                return (r.fiches.compactMap { card($0.recto, $0.verso) }, [])
            case .quiz:
                let r = try await AIClient.appleGenerate(prompt, as: QuizOut.self, system: system)
                return ([], r.questions.compactMap { question($0.question, right: $0.bonneReponse, wrong: $0.mauvaisesReponses, why: $0.explication) })
            }
            #else
            throw AIError.unavailable
            #endif
        }
        let raw = try await AIClient.complete(provider, system: system, user: prompt + "\n\n" + format(kind), maxTokens: 8000)
        let parsed = parse(kind, raw)
        if parsed.0.isEmpty && parsed.1.isEmpty { throw AIError.badFormat }
        return parsed
    }

    // MARK: Lecture des réponses

    /// Lit la réponse d'une IA (JSON, éventuellement entouré de texte ou d'un bloc de code).
    static func parse(_ kind: StudyKind, _ raw: String) -> ([Flashcard], [QuizQuestion]) {
        guard let items = jsonArray(raw) else { return ([], []) }
        switch kind {
        case .cards:
            let cards = items.compactMap { d -> Flashcard? in
                card(str(d, ["recto", "question", "front", "q", "notion"]), str(d, ["verso", "reponse", "réponse", "answer", "back", "a", "definition"]))
            }
            return (cards, [])
        case .quiz:
            let qs = items.compactMap { d -> QuizQuestion? in
                let q = str(d, ["question", "q", "enonce", "énoncé"])
                let why = str(d, ["explication", "explanation", "justification"])
                if let right = d["bonne"] ?? d["bonne_reponse"] ?? d["bonneReponse"] ?? d["correct"],
                   let r = right as? String {
                    let wrong = (d["mauvaises"] ?? d["mauvaises_reponses"] ?? d["mauvaisesReponses"] ?? d["incorrect"]) as? [String] ?? []
                    return question(q, right: r, wrong: wrong, why: why)
                }
                // autre forme : choix + indice ou lettre de la bonne réponse
                guard let choices = (d["choix"] ?? d["choices"] ?? d["options"] ?? d["reponses"]) as? [String], choices.count >= 2 else { return nil }
                var idx: Int?
                let ans = d["reponse"] ?? d["réponse"] ?? d["answer"] ?? d["bonne_reponse_index"]
                if let i = ans as? Int { idx = i }
                else if let s = ans as? String {
                    let t = s.trimmingCharacters(in: .whitespaces)
                    if t.count == 1, let c = t.uppercased().unicodeScalars.first, c.value >= 65, c.value < 65 + UInt32(choices.count) { idx = Int(c.value) - 65 }
                    else if let i = Int(t) { idx = i }
                    else { idx = choices.firstIndex { Words.norm($0) == Words.norm(t) } }
                }
                guard let i = idx, choices.indices.contains(i) else { return nil }
                var wrong = choices
                let right = wrong.remove(at: i)
                return question(q, right: right, wrong: wrong, why: why)
            }
            return ([], qs)
        }
    }

    private static func jsonArray(_ raw: String) -> [[String: Any]]? {
        var s = raw
        if let r = s.range(of: "```") {
            s = String(s[r.upperBound...])
            if let nl = s.firstIndex(of: "\n") { s = String(s[s.index(after: nl)...]) }
            if let end = s.range(of: "```") { s = String(s[..<end.lowerBound]) }
        }
        if let a = s.firstIndex(of: "["), let b = s.lastIndex(of: "]"), a < b,
           let data = String(s[a...b]).data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            return arr
        }
        // objet qui contient la liste ({"fiches": [...]} ou {"questions": [...]})
        if let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b,
           let data = String(s[a...b]).data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for v in obj.values { if let arr = v as? [[String: Any]] { return arr } }
        }
        return nil
    }

    private static func str(_ d: [String: Any], _ keys: [String]) -> String {
        for k in keys { if let v = d[k] as? String, !v.isEmpty { return v } }
        return ""
    }

    private static func card(_ front: String, _ back: String) -> Flashcard? {
        let f = front.trimmingCharacters(in: .whitespacesAndNewlines), b = back.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !f.isEmpty, !b.isEmpty else { return nil }
        return Flashcard(front: f, back: b)
    }

    /// Mélange les réponses (les IA mettent souvent la bonne en premier).
    private static func question(_ q: String, right: String, wrong: [String], why: String) -> QuizQuestion? {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines), right = right.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen: Set<String> = [Words.norm(right)]
        let bad = wrong.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(Words.norm($0)).inserted }
            .prefix(3)
        guard !q.isEmpty, !right.isEmpty, !bad.isEmpty else { return nil }
        var choices = Array(bad)
        let pos = Int.random(in: 0...choices.count)
        choices.insert(right, at: pos)
        return QuizQuestion(question: q, choices: choices, answer: pos, explanation: why.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func dedupe<T>(_ list: [T], key: KeyPath<T, String>) -> [T] {
        var seen = Set<String>()
        return list.filter { seen.insert(Words.norm($0[keyPath: key])).inserted }
    }
}
