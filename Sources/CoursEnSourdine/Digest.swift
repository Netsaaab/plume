import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Lecture d'un long cours par une IA qui ne peut pas tout lire d'un coup (IA d'Apple, petite IA locale) :
/// 1. des notes sur chaque passage, 2. un plan d'ensemble, 3. la rédaction partie par partie.
/// On obtient ainsi un seul cours cohérent, et non une suite de petits cours.
enum Digest {
    struct Note: Hashable {
        var topic: String
        var text: String       // points, un par ligne commençant par « - »
    }

    struct Section: Hashable {
        var title: String
        var range: Range<Int>  // passages couverts
    }

    struct Outline {
        var title: String
        var sections: [Section]
    }

    enum Detail { case low, medium, high
        var ask: String {
            switch self {
            case .low: return "5 à 8 points brefs"
            case .medium: return "8 à 14 points"
            case .high: return "tous les points utiles, avec exemples et références (10 à 22 points)"
            }
        }
    }

    // MARK: 1. Notes

    static func notes(text: String, title: String, provider: AIProvider, detail: Detail,
                      progress: @escaping @Sendable (String) -> Void) async throws -> [Note] {
        let parts = Analyzer.chunks(text, size: provider.chunkSize, maxCount: 10_000)
        var out: [Note] = []
        for (i, p) in parts.enumerated() {
            try Task.checkCancellation()
            progress("lecture \(i + 1)/\(parts.count)")
            out += try await note(p, index: i, count: parts.count, title: title, provider: provider, detail: detail)
        }
        return out
    }

    /// Notes d'un passage. Si l'IA d'Apple trouve le passage trop long, on le coupe en deux ;
    /// si elle refuse un passage, on garde un court extrait pour ne pas perdre le fil.
    private static func note(_ part: String, index: Int, count: Int, title: String, provider: AIProvider,
                             detail: Detail, depth: Int = 0) async throws -> [Note] {
        let prompt = """
        Cours : « \(title) ». Passage \(index + 1) sur \(count) de la transcription automatique (elle peut contenir des erreurs \
        de reconnaissance vocale : corrige-les quand le sens est évident).
        Relève ce qui est enseigné dans ce passage : \(detail.ask). Une idée complète par point. Ignore les hésitations, \
        les consignes pratiques et les digressions. N'invente rien.

        Passage :
        \(part)
        """
        do {
            if provider == .apple {
                #if canImport(FoundationModels)
                let r = try await AIClient.appleGenerate(prompt, as: PassageNotes.self, system: notesSystem)
                let points = r.points.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                return [Note(topic: r.theme.trimmingCharacters(in: .whitespacesAndNewlines),
                             text: points.map { "- " + $0 }.joined(separator: "\n"))]
                #else
                throw AIError.unavailable
                #endif
            }
            let raw = try await AIClient.complete(provider, system: notesSystem, user: prompt + """


            Réponds exactement sous cette forme :
            THÈME : <titre court du thème du passage, 3 à 8 mots>
            - <point>
            - <point>
            """, maxTokens: 2500)
            return [parseNote(raw)]
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if provider == .apple, depth < 2, part.count > 900, AIClient.isTooLong(error) {
                let halves = Analyzer.chunks(part, size: part.count / 2 + 50, maxCount: 3)
                var out: [Note] = []
                for h in halves {
                    out += try await note(h, index: index, count: count, title: title, provider: provider, detail: detail, depth: depth + 1)
                }
                return out
            }
            if case AIError.notConfigured = error { throw error }
            if case AIError.unavailable = error { throw error }
            if case AIError.http(let code, _) = error, code == 401 || code == 403 { throw error }
            // passage refusé : un extrait brut, pour garder la suite du cours
            let excerpt = part.split(separator: " ").prefix(70).joined(separator: " ")
            return [Note(topic: "", text: "- " + excerpt + "…")]
        }
    }

    static let notesSystem = """
    Tu prends des notes de cours précises et fidèles pour un étudiant, en français. Tu ne gardes que ce qui est enseigné.
    """

    static func parseNote(_ raw: String) -> Note {
        var topic = ""
        var points: [String] = []
        for line in raw.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            let upper = l.uppercased()
            if topic.isEmpty, upper.hasPrefix("THÈME") || upper.hasPrefix("THEME") {
                topic = l.split(separator: ":", maxSplits: 1).dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                topic = topic.trimmingCharacters(in: CharacterSet(charactersIn: "*«» \""))
                continue
            }
            var p = l
            for prefix in ["- ", "* ", "• ", "– "] where p.hasPrefix(prefix) { p = String(p.dropFirst(prefix.count)) }
            if p.hasPrefix("#") { continue }
            points.append(p)
        }
        return Note(topic: topic, text: points.map { "- " + $0 }.joined(separator: "\n"))
    }

    // MARK: 2. Plan

    static func outline(_ notes: [Note], title: String, provider: AIProvider,
                        progress: @escaping @Sendable (String) -> Void) async -> Outline {
        let n = notes.count
        guard n > 2 else { return Outline(title: title, sections: [Section(title: notes.first?.topic.nonEmpty ?? title, range: 0..<n)]) }
        progress("plan du cours")
        let list = notes.enumerated().map { i, note in
            "\(i + 1). " + (note.topic.isEmpty ? String(note.text.prefix(90)).replacingOccurrences(of: "\n", with: " ") : note.topic)
        }.joined(separator: "\n")
        let wanted = n <= 6 ? "2 à 4" : n <= 14 ? "3 à 6" : "4 à 8"
        let prompt = """
        Voici, dans l'ordre, les thèmes des \(n) passages successifs d'un cours intitulé « \(title) » :
        \(list)

        Regroupe ces passages en \(wanted) grandes parties qui suivent l'ordre du cours, chaque partie couvrant des passages \
        consécutifs. Donne à chaque partie un titre clair, comme dans un plan de cours, et indique le numéro de son premier passage \
        (la première partie commence au passage 1). Donne aussi un titre précis au cours entier.
        """
        var firsts: [(Int, String)] = []
        var courseTitle = title
        do {
            if provider == .apple {
                #if canImport(FoundationModels)
                let r = try await AIClient.appleGenerate(prompt, as: CoursePlan.self, system: planSystem)
                courseTitle = r.titre
                firsts = r.parties.map { ($0.premierPassage, $0.titre) }
                #endif
            } else {
                let raw = try await AIClient.complete(provider, system: planSystem, user: prompt + """


                Réponds exactement sous cette forme :
                TITRE : <titre du cours>
                1 | <titre de la première partie>
                <numéro du premier passage> | <titre de la partie suivante>
                """, maxTokens: 1200)
                (courseTitle, firsts) = parseOutline(raw, fallbackTitle: title)
            }
        } catch {
            firsts = []
        }
        return makeOutline(firsts, count: n, title: courseTitle.nonEmpty ?? title, notes: notes)
    }

    static let planSystem = "Tu construis le plan d'un cours universitaire, en français, à partir de notes prises au fil du cours."

    static func parseOutline(_ raw: String, fallbackTitle: String) -> (String, [(Int, String)]) {
        var title = fallbackTitle
        var out: [(Int, String)] = []
        for line in raw.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if l.uppercased().hasPrefix("TITRE") {
                if let t = l.split(separator: ":", maxSplits: 1).dropFirst().first {
                    title = t.trimmingCharacters(in: CharacterSet(charactersIn: " «»\"*"))
                }
                continue
            }
            let parts = l.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let digits = parts[0].filter(\.isNumber)
            if let k = Int(digits), !parts[1].isEmpty { out.append((k, parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "*«» \"")))) }
        }
        return (title, out)
    }

    /// Transforme les débuts de parties en sections valides ; à défaut, découpe régulièrement.
    static func makeOutline(_ firsts: [(Int, String)], count n: Int, title: String, notes: [Note]) -> Outline {
        var seen = Set<Int>()
        var starts = firsts
            .map { (min(max($0.0, 1), n) - 1, $0.1.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.1.isEmpty }
            .sorted { $0.0 < $1.0 }
            .filter { seen.insert($0.0).inserted }
        if !starts.isEmpty { starts[0].0 = 0 }
        if starts.count < 2 && n >= 4 {
            // plan régulier, titres tirés des thèmes relevés
            let k = min(8, max(2, Int((Double(n) / 5).rounded())))
            starts = (0..<k).map { j in
                let i = j * n / k
                return (i, notes[i].topic.nonEmpty ?? "Partie \(j + 1)")
            }
        }
        if starts.isEmpty { starts = [(0, notes.first?.topic.nonEmpty ?? title)] }
        var sections: [Section] = []
        for (j, s) in starts.enumerated() {
            let end = j + 1 < starts.count ? starts[j + 1].0 : n
            if end > s.0 { sections.append(Section(title: s.1, range: s.0..<end)) }
        }
        return Outline(title: title, sections: sections)
    }

    // MARK: 3. Outils

    /// Regroupe des textes en paquets de `limit` caractères au plus.
    static func batches(_ texts: [String], limit: Int) -> [String] {
        var out: [String] = []
        var cur = ""
        for t in texts {
            if !cur.isEmpty, cur.count + t.count + 1 > limit {
                out.append(cur)
                cur = ""
            }
            cur += (cur.isEmpty ? "" : "\n") + t
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Nettoie une partie rédigée : pas de titre de niveau 1 ou 2 (le plan les donne), pas de bloc de code autour.
    static func cleanSection(_ s: String, sectionTitle: String) -> String {
        var lines = s.components(separatedBy: "\n")
        if let first = lines.first?.trimmingCharacters(in: .whitespaces), first.hasPrefix("```") { lines.removeFirst() }
        if let last = lines.last?.trimmingCharacters(in: .whitespaces), last.hasPrefix("```") { lines.removeLast() }
        let key = Words.norm(sectionTitle)
        var out: [String] = []
        for (i, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") {
                let level = t.prefix { $0 == "#" }.count
                let text = t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                // titre qui répète celui de la partie, en tête : retiré
                if i < 3, Words.norm(text) == key || level == 1 { continue }
                out.append("### " + text)
                continue
            }
            out.append(line)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

#if canImport(FoundationModels)
@Generable(description: "Notes de cours sur un passage")
struct PassageNotes {
    @Guide(description: "Titre court (3 à 8 mots) du thème enseigné dans ce passage")
    var theme: String
    @Guide(description: "Ce qui est enseigné dans le passage : notions, définitions, règles, exemples, références ; une idée complète par élément")
    var points: [String]
}

@Generable(description: "Plan d'un cours")
struct CoursePlan {
    @Guide(description: "Titre précis du cours entier, comme un titre de chapitre")
    var titre: String
    @Guide(description: "Les grandes parties du cours, dans l'ordre")
    var parties: [PlanPart]
}

@Generable(description: "Une grande partie du cours")
struct PlanPart {
    @Guide(description: "Titre de la partie, comme dans un plan de cours")
    var titre: String
    @Guide(description: "Numéro du premier passage de cette partie")
    var premierPassage: Int
}

@Generable(description: "Fiches de révision")
struct CardsOut {
    @Guide(description: "Fiches question-réponse sur les notions importantes")
    var fiches: [CardOut]
}

@Generable(description: "Une fiche de révision")
struct CardOut {
    @Guide(description: "Question ou notion au recto, courte et précise")
    var recto: String
    @Guide(description: "Réponse au verso : définition, règle ou explication, en une à trois phrases")
    var verso: String
}

@Generable(description: "Questions de quiz à choix multiples")
struct QuizOut {
    @Guide(description: "Questions sur les notions importantes du cours")
    var questions: [QuizOutItem]
}

@Generable(description: "Une question de quiz")
struct QuizOutItem {
    @Guide(description: "La question")
    var question: String
    @Guide(description: "La bonne réponse")
    var bonneReponse: String
    @Guide(description: "Trois mauvaises réponses plausibles, différentes de la bonne")
    var mauvaisesReponses: [String]
    @Guide(description: "Courte explication de la bonne réponse, une phrase")
    var explication: String
}
#endif
