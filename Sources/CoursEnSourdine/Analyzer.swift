import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Propose un nom et un rangement pour un cours transcrit.
/// Tout se fait sur le Mac : le modèle de langue d'Apple intégré à macOS (s'il est disponible),
/// l'emploi du temps et les mots-clés des matières. Rien n'est envoyé sur internet.
enum Analyzer {
    struct Guess: Sendable {
        var topic: String
        var subject: String
        var kind: String
        var themes: [String]
    }

    static var modelAvailable: Bool {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    static var modelStatus: String {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available: return "Analyse par le modèle d'Apple sur ce Mac"
        case .unavailable(let reason):
            switch reason {
            case .appleIntelligenceNotEnabled: return "Apple Intelligence est désactivée : analyse simple (emploi du temps et mots-clés)"
            case .deviceNotEligible: return "Ce Mac n'a pas Apple Intelligence : analyse simple (emploi du temps et mots-clés)"
            case .modelNotReady: return "Le modèle d'Apple se prépare : analyse simple en attendant"
            @unknown default: return "Analyse simple (emploi du temps et mots-clés)"
            }
        @unknown default:
            return "Analyse simple (emploi du temps et mots-clés)"
        }
        #else
        return "Analyse simple (emploi du temps et mots-clés)"
        #endif
    }

    /// `others` : les autres cours de la bibliothèque (pour le numéro de séance).
    static func suggest(for s: Session, subjects: [Subject], others: [Session], event: CourseEvent?) async -> Suggestion {
        let text = s.fullText
        let normText = Words.norm(text)
        var reasons: [Suggestion.Reason] = []

        // 1. Emploi du temps
        var subject: Subject?
        var newSubjectName: String?
        var kind = event?.kind
        if let e = event {
            subject = matchSubject(e.title, subjects)
            let when = "\(Fmt.dayLong.string(from: e.start)), \(Fmt.hourText(e.start)) – \(Fmt.hourText(e.end))"
            reasons.append(.init(icon: "calendar", text: "Enregistré pendant le créneau « \(e.title) » de ton emploi du temps (\(when))"))
            if subject == nil { newSubjectName = e.subjectGuess }
        }

        // 2. Mots-clés des matières dans le texte
        if subject == nil {
            var best: (Subject, String, Int)?
            for subj in subjects {
                for term in subj.matchTerms {
                    let n = Words.countWord(normText, term)
                    if n > (best?.2 ?? 0) { best = (subj, term, n) }
                }
            }
            if let b = best, b.2 >= 3 {
                subject = b.0
                newSubjectName = nil
                reasons.append(.init(icon: "text.magnifyingglass", text: "Le cours parle de « \(b.1) » (\(b.2) fois)"))
            }
        }

        // 3. Ressemblance avec les cours déjà rangés
        if subject == nil {
            let mine = Set(significantWords(text, limit: 40))
            var scores: [(Subject, [String])] = []
            for subj in subjects {
                let past = others.filter { $0.subjectID == subj.id && $0.id != s.id }.suffix(6)
                guard !past.isEmpty else { continue }
                var bag = Set<String>()
                for p in past {
                    bag.formUnion(significantWords(p.title + " " + p.themes.joined(separator: " ") + " " + String(p.fullText.prefix(8000)), limit: 60))
                }
                scores.append((subj, mine.intersection(bag).sorted()))
            }
            scores.sort { $0.1.count > $1.1.count }
            if let best = scores.first, best.1.count >= 2, best.1.count >= (scores.dropFirst().first?.1.count ?? 0) + 2 {
                subject = best.0
                newSubjectName = nil
                reasons.append(.init(icon: "square.stack", text: "Ressemble à tes cours de « \(best.0.name) » (\(best.1.prefix(3).joined(separator: ", ")))"))
            }
        }

        // 4. Modèle d'Apple, sur le Mac
        let guess = await modelGuess(text: text, subjects: subjects.map(\.name))
        if let g = guess {
            if subject == nil, newSubjectName == nil {
                if let m = subjects.first(where: { Words.norm($0.name) == Words.norm(g.subject) }) {
                    subject = m
                    reasons.append(.init(icon: "sparkles", text: "D'après le contenu du cours, analysé sur ce Mac"))
                } else if !g.subject.isEmpty {
                    newSubjectName = g.subject
                    reasons.append(.init(icon: "sparkles", text: "Nouvelle matière proposée d'après le contenu du cours"))
                }
            }
            if kind == nil { kind = ["CM", "TD"].contains(g.kind.uppercased()) ? g.kind.uppercased() : nil }
        }
        let finalKind = kind ?? "CM"

        // 5. Sujet et thèmes
        var themes = guess?.themes.filter { !$0.isEmpty } ?? []
        if themes.isEmpty { themes = keywordThemes(text) }
        themes = Array(themes.prefix(5))
        var topic = guess?.topic.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if topic.isEmpty, let first = themes.first { topic = Words.capitalizedFirst(first) }
        topic = topic.trimmingCharacters(in: CharacterSet(charactersIn: ".«»\" "))
        if !themes.isEmpty {
            reasons.append(.init(icon: "list.bullet", text: "Thèmes abordés : " + themes.joined(separator: ", ")))
        }

        // 6. Numéro de séance
        var title = topic.isEmpty ? "Cours du \(Fmt.dayShort.string(from: s.when))" : topic
        if let subj = subject {
            let previous = others
                .filter { $0.id != s.id && $0.subjectID == subj.id && ($0.kind ?? "CM") == finalKind && $0.when < s.when }
                .sorted { $0.when < $1.when }
            let n = previous.count + 1
            if let last = previous.last {
                reasons.append(.init(icon: "arrow.turn.down.right", text: "Fait suite à « \(last.title) » (\(Fmt.dayShort.string(from: last.when)))"))
            }
            let prefix = finalKind == "TD" ? "TD \(n)" : "Séance \(n)"
            title = topic.isEmpty ? prefix : "\(prefix) · \(topic)"
        } else if newSubjectName != nil {
            let prefix = finalKind == "TD" ? "TD 1" : "Séance 1"
            title = topic.isEmpty ? prefix : "\(prefix) · \(topic)"
        }

        return Suggestion(title: title, subjectID: subject?.id, newSubjectName: subject == nil ? newSubjectName : nil,
                          kind: finalKind, reasons: reasons, themes: themes, eventID: event?.id, byModel: guess != nil)
    }

    static func matchSubject(_ text: String, _ subjects: [Subject]) -> Subject? {
        let t = Words.norm(text)
        var best: (Subject, Int)?
        for s in subjects {
            for term in s.matchTerms where Words.containsWord(t, term) {
                if term.count > (best?.1 ?? 0) { best = (s, term.count) }
            }
        }
        return best?.0
    }

    // MARK: - Modèle d'Apple

    /// Extrait du cours qui tient dans le contexte du modèle : début, milieu, fin.
    static func excerpt(_ text: String, limit: Int = 3600) -> String {
        guard text.count > limit else { return text }
        let part = limit / 3
        let start = text.prefix(part)
        let midStart = text.index(text.startIndex, offsetBy: text.count / 2 - part / 2)
        let mid = text[midStart...].prefix(part)
        let end = text.suffix(part)
        return "\(start) […] \(mid) […] \(end)"
    }

    static func modelGuess(text: String, subjects: [String]) async -> Guess? {
        #if canImport(FoundationModels)
        guard modelAvailable, text.split(separator: " ").count >= 40 else { return nil }
        let instructions = """
        Tu aides un étudiant à ranger ses cours. On te donne un extrait de la transcription automatique d'un cours \
        universitaire (le texte peut contenir des erreurs de reconnaissance vocale). Réponds en français.
        """
        let list = subjects.isEmpty ? "aucune pour l'instant" : subjects.joined(separator: " ; ")
        let prompt = """
        Matières de l'étudiant : \(list).

        Extrait du cours :
        \(excerpt(text))
        """
        do {
            let session = LanguageModelSession(instructions: instructions)
            let r = try await session.respond(to: prompt, generating: CourseGuessModel.self)
            let g = r.content
            return Guess(topic: g.sujet, subject: g.matiere, kind: g.type, themes: g.themes)
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }

    // MARK: - Sans modèle : expressions les plus fréquentes

    static let stopwords: Set<String> = Set("""
    a afin ai aie aient aies ait alors as au aucun aucune aupres auquel aura aurai auraient aurais aurait auras aurez auriez \
    aurions aurons auront autre autres aux auxquelles auxquels avaient avais avait avant avec avez aviez avions avoir avons \
    ayant bah ben bien bon bref c ca car ce ceci cela celle celles celui cependant certain certaine certaines certains ces cet \
    cette ceux chaque chez ci comme comment d dans de des deja depuis donc dont du elle elles en encore enfin entre est et etaient \
    etais etait etant ete etes etre eu eux faire fait faut fois font hein ici il ils j je jusqu jusque l la laquelle le lequel les \
    lesquelles lesquels leur leurs lui m ma mais me meme memes mes moi moins mon n ne ni non nos notre nous on ont ou oui par parce \
    pas peu peut peuvent peux plus plusieurs pour pourquoi qu quand que quel quelle quelles quels qui quoi s sa sans se sera seront \
    ses si sien son sont sous soit sur t ta te tes toi ton tous tout toute toutes tres tu un une unes uns va vais vas voila vont vos \
    votre vous vu y donc voila alors ensuite justement effectivement simplement egalement exemple chose choses fait faites dire dit \
    disons voir vois voit voyez allez aller cours aujourd hui maintenant premier premiere deuxieme troisieme point partie question \
    cas sorte facon niveau rapport ok d'accord euh bon bah alors quoi seance seances
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    /// Mots du texte (minuscules), avec leur forme « cœur » sans l'élision (l', d', qu'…) ni accents.
    private static func tokens(_ text: String) -> [(word: String, core: String)] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && $0 != "-" && $0 != "'" && $0 != "’" })
            .map { raw in
                let w = String(raw).replacingOccurrences(of: "’", with: "'")
                var core = w
                if let i = w.firstIndex(of: "'"), w.distance(from: w.startIndex, to: i) <= 3 { core = String(w[w.index(after: i)...]) }
                return (w, Words.norm(core))
            }
    }

    private static func significant(_ core: String, min: Int = 4) -> Bool {
        core.count >= min && !stopwords.contains(core)
    }

    /// Mots les plus fréquents et significatifs (forme normalisée), pour comparer des cours.
    static func significantWords(_ text: String, limit: Int) -> [String] {
        var freq: [String: Int] = [:]
        for t in tokens(text) where significant(t.core, min: 5) { freq[t.core, default: 0] += 1 }
        return freq.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(limit).map(\.key)
    }

    static func keywordThemes(_ text: String) -> [String] {
        let words = tokens(text)
        var bigrams: [String: Int] = [:]
        var trigrams: [String: Int] = [:]
        var unigrams: [String: Int] = [:]
        let links: Set<String> = ["de", "du", "des", "d", "en", "à", "au", "aux"]
        for i in words.indices {
            let a = words[i]
            if significant(a.core, min: 6) { unigrams[a.word, default: 0] += 1 }
            guard i + 1 < words.count else { continue }
            let b = words[i + 1]
            if significant(a.core), significant(b.core) { bigrams["\(a.word) \(b.word)", default: 0] += 1 }
            if i + 2 < words.count, significant(a.core), links.contains(b.word), significant(words[i + 2].core) {
                trigrams["\(a.word) \(b.word) \(words[i + 2].word)", default: 0] += 1
            }
        }
        var phrases = bigrams.merging(trigrams) { x, y in x + y }.filter { $0.value >= 3 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
        var out: [String] = []
        for p in phrases where !out.contains(where: { $0.contains(p) || p.contains($0) }) {
            out.append(p)
            if out.count == 4 { break }
        }
        if out.count < 4 {
            phrases = unigrams.filter { $0.value >= 4 }.sorted { $0.value > $1.value }.map(\.key)
            for w in phrases where !out.contains(where: { $0.contains(w) }) {
                out.append(w)
                if out.count == 4 { break }
            }
        }
        return out
    }
}

#if canImport(FoundationModels)
@Generable(description: "Ce qu'on peut dire d'un cours à partir de sa transcription")
struct CourseGuessModel {
    @Guide(description: "Sujet précis de ce cours en 3 à 8 mots, comme un titre de chapitre, sans numéro de séance ni date")
    var sujet: String
    @Guide(description: "Nom de la matière : reprends exactement un nom de la liste de l'étudiant s'il convient, sinon un nom de matière universitaire court (2 à 4 mots)")
    var matiere: String
    @Guide(description: "CM pour un cours magistral, TD pour des travaux dirigés ou un exercice corrigé")
    var type: String
    @Guide(description: "Trois à cinq thèmes abordés, chacun en 1 à 4 mots, en minuscules")
    var themes: [String]
}
#endif
