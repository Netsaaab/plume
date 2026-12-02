import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Propose un nom et un rangement pour un cours transcrit.
/// Tout se fait sur le Mac : l'IA d'Apple intégrée à macOS (si Apple Intelligence est activée),
/// l'emploi du temps, et une analyse linguistique du texte comparé à tes autres cours.
/// Rien n'est envoyé sur internet.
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
        case .available: return "Analyse par l'IA d'Apple, sur ce Mac"
        case .unavailable(let reason):
            switch reason {
            case .appleIntelligenceNotEnabled: return "Apple Intelligence est désactivée (Réglages Système › Apple Intelligence et Siri) : analyse sans IA"
            case .deviceNotEligible: return "Ce Mac n'a pas Apple Intelligence : analyse sans IA"
            case .modelNotReady: return "L'IA d'Apple se télécharge : analyse sans IA en attendant"
            @unknown default: return "Analyse sans IA (emploi du temps, vocabulaire du cours)"
            }
        @unknown default:
            return "Analyse sans IA (emploi du temps, vocabulaire du cours)"
        }
        #else
        return "Analyse sans IA (emploi du temps, vocabulaire du cours)"
        #endif
    }

    /// `others` : les autres cours de la bibliothèque (vocabulaire de chaque matière, numéro de séance).
    static func suggest(for s: Session, subjects: [Subject], others: [Session], event: CourseEvent?) async -> Suggestion {
        let text = s.fullText
        let normText = Words.norm(text)
        var reasons: [Suggestion.Reason] = []
        var subject: Subject?
        var newSubjectName: String?
        var kind = event?.kind
        var note: String?

        // 1. Emploi du temps : le signal le plus sûr
        if let e = event {
            subject = matchSubject(e.title, subjects)
            let when = "\(Fmt.dayLong.string(from: e.start)), \(Fmt.hourText(e.start)) – \(Fmt.hourText(e.end))"
            reasons.append(.init(icon: "calendar", text: "Enregistré pendant le créneau « \(e.title) » de ton emploi du temps (\(when))"))
            if subject == nil { newSubjectName = e.subjectGuess }
        }

        // indices tirés du texte : sujet annoncé, expressions caractéristiques
        let others = others.filter { $0.id != s.id && $0.status == .done }
        let corpus = Corpus(others)
        let announced = announcedTopic(text)
        let phrases = distinctivePhrases(text, corpus: corpus)

        // 2. IA d'Apple, sur le Mac (avec ces indices)
        var guess: Guess?
        if modelAvailable, text.split(separator: " ").count >= 40 {
            do {
                guess = try await modelGuess(text: text, subjects: subjects.map(\.name), event: event?.title,
                                             announced: announced, phrases: phrases, kinds: Kinds.all)
            } catch {
                note = "L'IA d'Apple n'a pas pu analyser ce cours (\(error.localizedDescription)) : analyse sans IA."
            }
        } else if !modelAvailable {
            note = modelStatus
        }

        // 3. Matière
        if subject == nil, newSubjectName == nil, let g = guess, !g.subject.isEmpty {
            if let m = subjects.first(where: { Words.norm($0.name) == Words.norm(g.subject) }) ?? matchSubject(g.subject, subjects) {
                subject = m
                reasons.append(.init(icon: "sparkles", text: "D'après le contenu du cours (IA d'Apple, sur ce Mac)"))
            }
        }
        if subject == nil, newSubjectName == nil {
            var best: (Subject, String, Int)?
            for subj in subjects {
                for term in subj.matchTerms {
                    let n = Words.countWord(normText, term)
                    if n > (best?.2 ?? 0) { best = (subj, term, n) }
                }
            }
            if let b = best, b.2 >= 3 {
                subject = b.0
                reasons.append(.init(icon: "text.magnifyingglass", text: "Le cours parle de « \(b.1) » (\(b.2) fois)"))
            }
        }
        if subject == nil, newSubjectName == nil, let m = corpus.closestSubject(text: text, subjects: subjects, sessions: others) {
            subject = m.0
            reasons.append(.init(icon: "square.stack", text: "Vocabulaire proche de tes cours de « \(m.0.name) » (\(m.1.joined(separator: ", ")))"))
        }
        if subject == nil, newSubjectName == nil, let g = guess, !g.subject.isEmpty {
            newSubjectName = g.subject
            reasons.append(.init(icon: "sparkles", text: "Nouvelle matière proposée d'après le contenu du cours"))
        }

        // 4. Type
        if kind == nil, let g = guess, let k = Kinds.all.first(where: { Words.norm($0) == Words.norm(g.kind) }) ?? Kinds.detect(g.kind) {
            kind = k
        }
        let finalKind = kind ?? heuristicKind(normText)

        // 5. Sujet et thèmes
        var topic = ""
        var themes: [String] = []
        if let g = guess {
            topic = g.topic
            themes = g.themes
        }
        // un titre trop vague (« Mandat », « Droit », le nom de la matière…) est remplacé par un indice plus précis
        let subjectName = subject?.name ?? newSubjectName ?? ""
        func weak(_ t: String) -> Bool {
            let n = Words.norm(t)
            let generic: Set<String> = ["cours", "le cours", "introduction", "droit", "seance", "la seance", "td", "cm", "rappel", "rappels", "suite", "revision", "revisions"]
            return t.split(separator: " ").count < 2 || generic.contains(n) || (!subjectName.isEmpty && n == Words.norm(subjectName))
        }
        if topic.isEmpty || weak(topic), let a = announced {
            topic = a
            reasons.append(.init(icon: "quote.opening", text: "Annoncé au début du cours : « \(a) »"))
        }
        if themes.isEmpty { themes = phrases }
        if (topic.isEmpty || weak(topic)), let p = phrases.first(where: { !weak($0) }) { topic = p }
        themes = Array(themes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(5))
        if topic.isEmpty, let first = themes.first { topic = first }
        topic = Words.capitalizedFirst(topic.trimmingCharacters(in: CharacterSet(charactersIn: ".«»\"' ")))
        if !themes.isEmpty {
            reasons.append(.init(icon: "list.bullet", text: "Thèmes abordés : " + themes.joined(separator: ", ")))
        }

        // 6. Numéro de séance
        var title = topic.isEmpty ? "Cours du \(Fmt.dayShort.string(from: s.when))" : topic
        if let subj = subject {
            let previous = others
                .filter { $0.subjectID == subj.id && ($0.kind ?? "CM") == finalKind && $0.when < s.when }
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
                          kind: finalKind, reasons: reasons, themes: themes, eventID: event?.id, byModel: guess != nil, note: note)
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

    // MARK: - Type de séance

    static func heuristicKind(_ normText: String) -> String {
        let markers = ["exercice", "corrige", "correction", "cas pratique", "fiche d'arret", "commentaire d'arret",
                       "dissertation", "travaux diriges", "vos copies", "a rendre", "seance de td", "en td"]
        let n = markers.reduce(0) { $0 + Words.countWord(normText, $1) }
        return n >= 4 ? "TD" : "CM"
    }

    // MARK: - Sujet annoncé par l'enseignant

    /// « Aujourd'hui nous allons étudier les conventions réglementées. » → « Les conventions réglementées »
    static func announcedTopic(_ text: String) -> String? {
        let head = String(text.prefix(9000)).replacingOccurrences(of: "’", with: "'")
        let lower = head.lowercased()
        let end = #"(?=[.;:!?]|,\s|\s(?:et\s(?:on|nous|puis)|puis|ensuite|donc|alors|c'est-à-dire)\s|$)"#
        let verbs = #"(?:voir|étudier|aborder|traiter|parler|nous intéresser|s'intéresser|évoquer|commencer|continuer|poursuivre|terminer|finir|attaquer|présenter|analyser|découvrir|revoir|travailler)"#
        let patterns = [
            #"(?:le|notre|mon)\s+(?:thème|sujet|chapitre|titre|objet|programme)(?:\s+(?:du jour|d'aujourd'hui|de (?:ce|cette|la) (?:cours|séance|leçon)))?,?\s+(?:c'est|ce sera|sera|est|porte sur|portera sur|concerne)\s+(.{6,110}?)"# + end,
            #"(?:ce|cette|la)\s+(?:cours|séance|leçon)(?:\s+d'aujourd'hui)?\s+(?:porte|portera|est consacrée?|sera consacrée?|concerne|traite|traitera)\s+(?:sur|à|de)?\s*(.{6,110}?)"# + end,
            #"(?:aujourd'hui|ce matin|cet après-midi|cette semaine|dans cette séance|dans ce cours|dans ce chapitre),?\s+(?:nous|on|je)\s+(?:allons|va|vais|verrons|verra|étudie|étudions|étudierons|aborde|abordons|aborderons|traite|traitons|traiterons|s'intéresse|nous intéressons|parle|parlons|commence|commençons|continue|continuons|poursuit|poursuivons|termine|terminons|attaque|attaquons|voit|voyons)\s+(?:"# + verbs + #"\s+)?(?:(?:de|d'|sur|à|par|avec|ensemble)\s*)?(.{6,110}?)"# + end,
            #"(?:chapitre|partie|titre|section)\s+(?:\d+|[ivx]+|un|deux|trois|quatre|cinq|six|premier|première|deuxième|second|seconde|troisième)\s*[:,-]?\s+(.{6,100}?)"# + end,
            #"(?:nous|on)\s+(?:arrive|arrivons|passe|passons|en vient|en venons)\s+(?:maintenant\s+)?(?:à|aux|au)\s+(.{6,90}?)"# + end,
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { continue }
            let range = NSRange(lower.startIndex..., in: lower)
            for m in re.matches(in: lower, range: range) {
                guard m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: head) else { continue }
                if let t = cleanTopic(String(head[r])) { return t }
            }
        }
        return nil
    }

    static func cleanTopic(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["de ", "d'", "sur ", "à ", "la question de ", "la question des ", "la notion de ", "la notion d'",
                       "ce qu'on appelle ", "ce que l'on appelle ", "ce qu'est ", "ce que sont ", "un peu ", "rapidement "] {
            if t.lowercased().hasPrefix(prefix) { t = String(t.dropFirst(prefix.count)) }
        }
        var words = t.split(separator: " ").map(String.init)
        let fillers: Set<String> = ["aujourd'hui", "ensemble", "maintenant", "donc", "alors", "ici", "rapidement", "voila", "la", "euh", "bon"]
        while let last = words.last, fillers.contains(Words.norm(last)) { words.removeLast() }
        if words.count > 9 { words = Array(words.prefix(9)) }
        let joined = words.joined(separator: " ")
        let significantCount = words.filter { w in
            let c = Words.norm(w.split(separator: "'").last.map(String.init) ?? w)
            return c.count >= 4 && !stopwords.contains(c)
        }.count
        let bad = ["ca ", "quelque chose", "un peu", "des choses", "ce qu'on", "la suite", "le reste", "la pause", "la fin"]
        guard words.count >= 2, significantCount >= 1, !bad.contains(where: { Words.norm(joined).hasPrefix($0) }) else { return nil }
        return Words.capitalizedFirst(joined)
    }

    // MARK: - Vocabulaire : comparaison avec les autres cours (TF-IDF)

    struct Corpus {
        private(set) var df: [String: Int] = [:]
        private(set) var docs = 0

        init(_ sessions: [Session]) {
            for s in sessions {
                docs += 1
                for t in Set(Analyzer.coreTerms(String(s.fullText.prefix(40000)) + " " + s.title)) { df[t, default: 0] += 1 }
            }
        }

        func idf(_ t: String) -> Double { log(Double(docs + 1) / Double((df[t] ?? 0) + 1)) + 1 }

        func vector(_ text: String) -> [String: Double] {
            var tf: [String: Double] = [:]
            for t in Analyzer.coreTerms(text) { tf[t, default: 0] += 1 }
            var out: [String: Double] = [:]
            for (k, v) in tf { out[k] = (1 + log(v)) * idf(k) }
            return out
        }

        /// Matière dont les cours ont le vocabulaire le plus proche (cosinus), avec les mots en commun les plus parlants.
        func closestSubject(text: String, subjects: [Subject], sessions: [Session]) -> (Subject, [String])? {
            let v = vector(String(text.prefix(60000)))
            var scores: [(Subject, Double, [String])] = []
            for subj in subjects {
                let texts = sessions.filter { $0.subjectID == subj.id }.suffix(8)
                    .map { $0.title + " " + $0.themes.joined(separator: " ") + " " + String($0.fullText.prefix(30000)) }
                guard !texts.isEmpty else { continue }
                let w = vector(texts.joined(separator: " "))
                var dot = 0.0
                var shared: [(String, Double)] = []
                for (k, a) in v {
                    if let b = w[k] {
                        dot += a * b
                        shared.append((k, a * b))
                    }
                }
                let na = sqrt(v.values.reduce(0) { $0 + $1 * $1 })
                let nb = sqrt(w.values.reduce(0) { $0 + $1 * $1 })
                guard na > 0, nb > 0 else { continue }
                scores.append((subj, dot / (na * nb), shared.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)))
            }
            scores.sort { $0.1 > $1.1 }
            guard let best = scores.first, best.1 >= 0.12 else { return nil }
            if let second = scores.dropFirst().first, best.1 < second.1 * 1.25 { return nil }
            return (best.0, best.2)
        }
    }

    /// Mots significatifs (forme normalisée, sans élision ni accents).
    static func coreTerms(_ text: String) -> [String] {
        tokens(text).map(\.core).filter { significant($0, min: 4) }
    }

    private static func tokens(_ text: String) -> [(word: String, core: String)] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && $0 != "-" && $0 != "'" && $0 != "’" })
            .map { raw -> (word: String, core: String) in
                let w = String(raw).replacingOccurrences(of: "’", with: "'")
                var core = w
                if let i = w.firstIndex(of: "'"), w.distance(from: w.startIndex, to: i) <= 3 { core = String(w[w.index(after: i)...]) }
                return (word: w, core: Words.norm(core))
            }
    }

    private static func significant(_ core: String, min: Int = 4) -> Bool {
        core.count >= min && !stopwords.contains(core)
    }

    /// Mots les plus fréquents et significatifs (forme normalisée).
    static func significantWords(_ text: String, limit: Int) -> [String] {
        var freq: [String: Int] = [:]
        for t in tokens(text) where significant(t.core, min: 5) { freq[t.core, default: 0] += 1 }
        return freq.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(limit).map(\.key)
    }

    // MARK: - Groupes nominaux caractéristiques (« conseil d'administration », « conventions réglementées »)

    static func distinctivePhrases(_ text: String, corpus: Corpus) -> [String] {
        let sample = String(text.prefix(150_000))
        var counts = nounPhrases(sample)
        if counts.isEmpty { counts = ngramPhrases(sample) }
        func score(_ phrase: String, _ n: Int) -> Double {
            let content = coreTerms(phrase)
            guard !content.isEmpty else { return 0 }
            var sum: Double = 0
            for c in content { sum += corpus.idf(c) }
            let idf: Double = sum / Double(content.count)
            let lengthBonus: Double = content.count >= 3 ? 1.8 : (content.count == 2 ? 1.6 : 1.0)
            let total: Double = Double(n) * idf
            return total * lengthBonus
        }
        var ranked: [(String, Double)] = []
        for (phrase, n) in counts {
            // un groupe ne commence pas par « d' », « l' »… (morceau d'un groupe plus long)
            if let first = phrase.split(separator: " ").first, first.contains("'"), first.count <= 3 || first.hasPrefix("d'") || first.hasPrefix("l'") { continue }
            let minimum = coreTerms(phrase).count >= 2 ? 2 : 4
            if n >= minimum { ranked.append((phrase, score(phrase, n))) }
        }
        ranked.sort { a, b in
            if a.1 == b.1 { return a.0 < b.0 }
            return a.1 > b.1
        }
        var out: [String] = []
        for (p, _) in ranked {
            let np = Words.norm(p)
            if out.contains(where: { Words.norm($0).contains(np) || np.contains(Words.norm($0)) }) { continue }
            out.append(p)
            if out.count == 5 { break }
        }
        return out
    }

    /// Nom (+ adjectifs) et nom + de + nom, repérés par l'analyse grammaticale de macOS (NaturalLanguage).
    static func nounPhrases(_ text: String) -> [String: Int] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        tagger.setLanguage(.french, range: text.startIndex..<text.endIndex)
        var toks: [(word: String, tag: NLTag?)] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace]) { tag, r in
            toks.append((word: String(text[r]).lowercased().replacingOccurrences(of: "’", with: "'"), tag: tag))
            return true
        }
        guard toks.contains(where: { $0.tag == .noun }) else { return [:] }
        func core(_ w: String) -> String {
            var c = w
            if let i = w.firstIndex(of: "'"), w.distance(from: w.startIndex, to: i) <= 3 { c = String(w[w.index(after: i)...]) }
            return Words.norm(c)
        }
        let preps: Set<String> = ["de", "d'", "du", "des"]
        var counts: [String: Int] = [:]
        let n = toks.count
        for i in 0..<n {
            guard toks[i].tag == .noun, significant(core(toks[i].word)) else { continue }
            var words = [toks[i].word]
            var j = i + 1
            while j < n, toks[j].tag == .adjective, core(toks[j].word).count >= 3, words.count < 3 {
                words.append(toks[j].word)
                j += 1
            }
            counts[words.joined(separator: " "), default: 0] += 1
            // nom + de + (la/l') + nom (+ adjectif)
            if j < n, preps.contains(toks[j].word) {
                var k = j + 1
                if k < n, ["la", "l'", "le", "les"].contains(toks[k].word) { k += 1 }
                if k < n, toks[k].tag == .noun, significant(core(toks[k].word)) {
                    var parts = words + [toks[j].word]
                    if k > j + 1 { parts.append(toks[j + 1].word) }
                    parts.append(toks[k].word)
                    if k + 1 < n, toks[k + 1].tag == .adjective, core(toks[k + 1].word).count >= 3 { parts.append(toks[k + 1].word) }
                    let phrase = parts.joined(separator: " ").replacingOccurrences(of: "' ", with: "'")
                    counts[phrase, default: 0] += 1
                }
            }
        }
        return counts
    }

    /// Repli sans analyse grammaticale : groupes de mots fréquents.
    static func ngramPhrases(_ text: String) -> [String: Int] {
        let words = tokens(text)
        var counts: [String: Int] = [:]
        let links: Set<String> = ["de", "du", "des", "d", "en", "à", "au", "aux"]
        for i in words.indices {
            let a = words[i]
            if significant(a.core, min: 6) { counts[a.word, default: 0] += 1 }
            guard i + 1 < words.count else { continue }
            let b = words[i + 1]
            if significant(a.core), significant(b.core) { counts["\(a.word) \(b.word)", default: 0] += 1 }
            if i + 2 < words.count, significant(a.core), links.contains(b.word), significant(words[i + 2].core) {
                counts["\(a.word) \(b.word) \(words[i + 2].word)", default: 0] += 1
            }
        }
        return counts
    }

    static let stopwords: Set<String> = Set("""
    a afin ai aie aient aies ait alors as au aucun aucune aupres auquel aura aurai auraient aurais aurait auras aurez auriez \
    aurions aurons auront autre autres aux auxquelles auxquels avaient avais avait avant avec avez aviez avions avoir avons \
    ayant bah ben bien bon bref c ca car ce ceci cela celle celles celui cependant certain certaine certaines certains ces cet \
    cette ceux chaque chez ci comme comment d dans de des deja depuis donc dont du elle elles en encore enfin entre est et etaient \
    etais etait etant ete etes etre eu eux faire fait faut fois font hein ici il ils j je jusqu jusque l la laquelle le lequel les \
    lesquelles lesquels leur leurs lui m ma mais me meme memes mes moi moins mon n ne ni non nos notre nous on ont ou oui par parce \
    pas peu peut peuvent peux plus plusieurs pour pourquoi qu quand que quel quelle quelles quels qui quoi s sa sans se sera seront \
    ses si sien son sont sous soit sur t ta te tes toi ton tous tout toute toutes tres tu un une unes uns va vais vas voila vont vos \
    votre vous vu y ensuite justement effectivement simplement egalement exemple exemples chose choses faites dire dit \
    disons voir vois voit voyez allez aller cours aujourd hui maintenant premier premiere deuxieme troisieme point points partie \
    question questions cas sorte facon niveau rapport ok d'accord euh quoi seance seances fin debut suite moment moments \
    temps jour jours annee annees idee idees truc trucs gens monde personne personnes aussi \
    vraiment toujours jamais souvent parfois plutot assez beaucoup trop tant tellement surtout notamment ainsi \
    puis apres pendant vers contre selon dessus dessous dedans dehors partir \
    fais faisons pouvoir vouloir devoir falloir savoir mettre prendre donner venir passer regarder \
    madame monsieur messieurs mesdames bonjour merci revoir semaine slide slides diapo diapos page pages \
    ligne lignes minute minutes heure heures mot mots phrase phrases \
    doit doivent devait devrait peut pourra pourrait serait seraient avait avaient sont etait sera fera faisait dit disait
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    // MARK: - IA d'Apple

    /// Passages du cours répartis sur toute sa durée.
    static func chunks(_ text: String, size: Int = 2400, maxCount: Int = 8) -> [String] {
        guard text.count > size else { return [text] }
        var parts: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            var end = text.index(start, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex
            if end < text.endIndex, let dot = text[start..<end].lastIndex(where: { ".!?".contains($0) }),
               text.distance(from: start, to: dot) > size / 2 {
                end = text.index(after: dot)
            }
            parts.append(String(text[start..<end]))
            start = end
        }
        guard parts.count > maxCount else { return parts }
        return (0..<maxCount).map { parts[$0 * (parts.count - 1) / (maxCount - 1)] }
    }

    static func modelGuess(text: String, subjects: [String], event: String?, announced: String? = nil,
                           phrases: [String] = [], kinds: [String] = ["CM", "TD"]) async throws -> Guess {
        #if canImport(FoundationModels)
        // 1. ce qui est enseigné dans chaque passage
        var notes: [String] = []
        for part in chunks(text) {
            let session = LanguageModelSession(instructions: """
            Tu lis un passage de la transcription automatique d'un cours universitaire en français. \
            Le texte peut contenir des erreurs de reconnaissance vocale. Réponds en français, de façon factuelle et brève.
            """)
            do {
                let r = try await session.respond(to: "Passage :\n\(part)\n\nEn une phrase de 25 mots au plus : quelles notions sont enseignées dans ce passage ?",
                                                  options: GenerationOptions(temperature: 0.2))
                let line = r.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !line.isEmpty { notes.append(line) }
            } catch {
                continue // passage refusé ou trop long : on passe au suivant
            }
        }
        // 2. synthèse : sujet, matière, type, thèmes
        let session = LanguageModelSession(instructions: """
        Tu aides un étudiant à nommer et ranger ses cours. À partir du début d'un cours et des notions vues au fil du cours, \
        tu donnes un titre précis comme un titre de chapitre de manuel, la matière, le type de séance et les thèmes. Réponds en français.
        """)
        let list = subjects.isEmpty ? "aucune pour l'instant" : subjects.joined(separator: " ; ")
        let prompt = """
        Début du cours :
        \(String(text.prefix(1300)))

        Notions vues au fil du cours :
        \(notes.isEmpty ? "(non disponibles)" : notes.map { "- " + $0 }.joined(separator: "\n"))

        \(announced.map { "Sujet annoncé par l'enseignant : « \($0) »" } ?? "")
        \(phrases.isEmpty ? "" : "Expressions caractéristiques du cours : " + phrases.joined(separator: ", "))

        Matières de l'étudiant : \(list)
        Types de séances possibles : \(kinds.joined(separator: ", "))
        \(event.map { "Créneau de l'emploi du temps : \($0)" } ?? "")

        Le titre doit être précis (ce qu'on apprend dans ce cours), pas le nom de la matière.
        """
        let r = try await session.respond(to: prompt, generating: CourseGuessModel.self, options: GenerationOptions(temperature: 0.2))
        let g = r.content
        return Guess(topic: g.sujet, subject: g.matiere, kind: g.type, themes: g.themes)
        #else
        throw CancellationError()
        #endif
    }
}

#if canImport(FoundationModels)
@Generable(description: "Titre, matière, type et thèmes d'un cours, déduits de sa transcription")
struct CourseGuessModel {
    @Guide(description: "Titre précis du cours en 3 à 8 mots, comme un titre de chapitre (ex. « Les conventions réglementées »), sans numéro de séance ni date")
    var sujet: String
    @Guide(description: "Matière : reprends exactement un nom de la liste de l'étudiant s'il convient, sinon un nom de matière universitaire court (2 à 4 mots)")
    var matiere: String
    @Guide(description: "Type de séance, choisi dans la liste des types possibles (par exemple CM pour un cours magistral, TD pour des travaux dirigés)")
    var type: String
    @Guide(description: "Trois à cinq notions principales, chacune en 1 à 5 mots, en minuscules")
    var themes: [String]
}
#endif
