import Foundation
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Mise en page d'un cours par une IA : l'IA d'Apple ou une IA locale (rien ne quitte le Mac),
/// ou une IA en ligne avec la clé de l'utilisateur (le texte du cours est alors envoyé à ce service).

enum AIStyle: String, CaseIterable, Identifiable, Codable {
    case condensed, structured, detailed, custom
    var id: String { rawValue }

    /// Les consignes proposées (« structuré » reste lisible pour les anciennes mises en page).
    static let choices: [AIStyle] = [.condensed, .detailed, .custom]

    var title: String {
        switch self {
        case .condensed: return "Fiche condensée"
        case .structured: return "Cours structuré"
        case .detailed: return "Cours détaillé"
        case .custom: return "Consigne libre"
        }
    }

    var subtitle: String {
        switch self {
        case .condensed: return "L'essentiel pour réviser : plan, définitions, points clés. Une page environ."
        case .structured: return "Comme un polycopié : plan, paragraphes clairs, sans les hésitations ni les répétitions."
        case .detailed: return "Tout ce qui a été dit, rédigé proprement : explications, exemples, références."
        case .custom: return "Écris toi-même ce que l'IA doit faire."
        }
    }

    var icon: String {
        switch self {
        case .condensed: return "list.bullet.rectangle"
        case .structured: return "text.book.closed"
        case .detailed: return "doc.richtext"
        case .custom: return "pencil.and.outline"
        }
    }

    /// La consigne, avec la mise en forme choisie par l'utilisateur.
    func instruction(custom: String) -> String {
        baseInstruction(custom: custom) + FormatPrefs.current.prompt
    }

    private func baseInstruction(custom: String) -> String {
        switch self {
        case .condensed:
            return """
            Transforme ce cours en fiche de révision très condensée : un plan en titres courts, puis pour chaque partie \
            les points clés en listes brèves, les définitions en gras, les notions et références à retenir. \
            Pas de phrases inutiles. Une page au maximum.
            """
        case .structured:
            return """
            Remets ce cours en forme comme un polycopié : titres et sous-titres suivant le plan du cours (I, A, 1…), \
            paragraphes clairs, définitions en gras, exemples à leur place. Supprime les hésitations, répétitions, \
            digressions et consignes pratiques, sans perdre d'information utile.
            """
        case .detailed:
            return """
            Rédige le cours complet et détaillé, fidèle à tout ce qui a été dit : chaque notion, explication, exemple \
            et référence (articles, arrêts, auteurs, dates), dans un plan structuré avec titres et sous-titres. \
            Corrige les erreurs de transcription évidentes. Ne résume pas : garde le niveau de détail du cours.
            """
        case .custom:
            return custom
        }
    }
}

/// Une mise en page enregistrée avec le cours.
struct Rewrite: Codable, Identifiable, Hashable {
    var id = UUID()
    var style: AIStyle
    var prompt: String?
    var provider: String
    var model: String
    var created = Date()
    var text: String

    var label: String {
        "\(style == .custom ? "Consigne libre" : style.title) · \(provider) · \(Fmt.dayShort.string(from: created)) \(Fmt.hourText(created))"
    }
}

enum AIProvider: String, CaseIterable, Identifiable, Codable {
    case apple, local, gemini, mistral, openrouter, openai, anthropic, custom
    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple: return "IA d'Apple (sur ce Mac)"
        case .local: return "IA locale (Ollama, LM Studio)"
        case .openai: return "ChatGPT (OpenAI)"
        case .anthropic: return "Claude (Anthropic)"
        case .gemini: return "Gemini (Google)"
        case .mistral: return "Mistral"
        case .openrouter: return "OpenRouter (modèles gratuits)"
        case .custom: return "Autre service compatible OpenAI"
        }
    }

    /// Utilisable sans rien payer.
    var freeNote: String? {
        switch self {
        case .apple: return "Gratuite, sur ce Mac"
        case .local: return "Gratuite, sur ce Mac"
        case .gemini: return "Clé gratuite (Google AI Studio), sans carte bancaire"
        case .mistral: return "Offre gratuite « Experiment », sans carte bancaire"
        case .openrouter: return "Modèles gratuits, sans carte bancaire"
        default: return nil
        }
    }

    /// Offre gratuite d'un service en ligne : il peut se servir des textes envoyés pour améliorer ses modèles.
    var freeTierUsesData: Bool { self == .gemini || self == .mistral || self == .openrouter }

    var short: String {
        switch self {
        case .apple: return "IA d'Apple"
        case .local: return "IA locale"
        case .openai: return "ChatGPT"
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .mistral: return "Mistral"
        case .openrouter: return "OpenRouter"
        case .custom: return "IA en ligne"
        }
    }

    /// Le texte reste sur le Mac.
    var isPrivate: Bool { self == .apple || self == .local }
    var needsKey: Bool { !isPrivate }
    var hasURL: Bool { self == .local || self == .custom }

    var keyHelp: String {
        switch self {
        case .openai: return "Crée une clé sur platform.openai.com › API keys."
        case .anthropic: return "Crée une clé sur console.anthropic.com › API Keys."
        case .gemini: return "Gratuit : connecte-toi sur aistudio.google.com avec un compte Google, puis « Get API key » › « Create API key ». Pas de carte bancaire. Gemini lit un cours entier d'un coup."
        case .mistral: return "Gratuit : crée un compte sur console.mistral.ai, choisis l'offre « Experiment » (gratuite, ton numéro de téléphone est demandé), puis API Keys › Create new key."
        case .openrouter: return "Gratuit : crée un compte sur openrouter.ai, puis Keys › Create API Key. Le modèle « openrouter/free » choisit tout seul un modèle gratuit disponible."
        case .custom: return "Groq, DeepSeek, Perplexity… : l'adresse de l'API et ta clé."
        case .local: return "Installe Ollama (ollama.com) ou LM Studio, télécharge un modèle, puis laisse l'application ouverte."
        case .apple: return "Active Apple Intelligence dans Réglages Système."
        }
    }

    var defaultModel: String {
        switch self {
        case .openai: return "gpt-5-mini"
        case .anthropic: return "claude-sonnet-5-5"
        case .gemini: return "gemini-flash-latest"
        case .openrouter: return "openrouter/free"
        case .mistral: return "mistral-large-latest"
        default: return ""
        }
    }

    var defaultURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .local: return "http://localhost:11434/v1"
        default: return ""
        }
    }

    /// Taille des morceaux envoyés en une fois (caractères).
    var chunkSize: Int {
        switch self {
        case .apple: return 2600
        case .local: return 9000
        case .openrouter: return 40000     // les modèles gratuits n'ont pas tous une grande mémoire
        case .custom: return 60000
        case .mistral: return 200_000
        default: return 300_000            // Gemini, ChatGPT, Claude lisent un cours entier
        }
    }

    /// Quantité de notes qu'on peut lui donner pour rédiger une partie (caractères).
    var noteBudget: Int {
        switch self {
        case .apple: return 4500
        case .local: return 12000
        case .openrouter, .custom: return 30000
        default: return 100_000
        }
    }

    // Réglages enregistrés
    var model: String {
        get { UserDefaults.standard.string(forKey: "ai.\(rawValue).model").flatMap { $0.isEmpty ? nil : $0 } ?? defaultModel }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "ai.\(rawValue).model") }
    }
    var baseURL: String {
        get { UserDefaults.standard.string(forKey: "ai.\(rawValue).url").flatMap { $0.isEmpty ? nil : $0 } ?? defaultURL }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "ai.\(rawValue).url") }
    }
    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "ai.\(rawValue).enabled") }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "ai.\(rawValue).enabled") }
    }
    var key: String? { AIKeys.get(self) }

    var isReady: Bool {
        switch self {
        case .apple: return Analyzer.modelAvailable
        case .local: return enabled && !baseURL.isEmpty
        case .custom: return enabled && !baseURL.isEmpty && AIKeys.has(self) && !model.isEmpty
        default: return AIKeys.has(self)
        }
    }

    static var ready: [AIProvider] { allCases.filter(\.isReady) }

    static var preferred: AIProvider? {
        if let raw = UserDefaults.standard.string(forKey: "ai.provider"), let p = AIProvider(rawValue: raw), p.isReady { return p }
        return ready.first
    }
}

/// Clés des IA en ligne, gardées dans le trousseau du Mac.
/// Clés d'API, dans le trousseau du Mac.
///
/// L'app n'étant pas signée par Apple, chaque nouvelle version est vue par le trousseau comme une autre app :
/// une clé enregistrée par une version précédente peut demander une autorisation, ou refuser d'être modifiée.
/// D'où : jamais de lecture du trousseau pendant l'affichage (un simple indicateur suffit), une lecture au plus
/// par lancement (gardée en mémoire), et une écriture qui passe toujours (nouvelle entrée si l'ancienne est verrouillée).
enum AIKeys {
    private static let service = "fr.plume.ia"
    /// Ancien nom de l'app : les clés enregistrées avant le changement de nom sont reprises.
    private static let oldService = "fr.coursensourdine.ia"
    nonisolated(unsafe) private static var cache: [String: String?] = [:]
    private static let lock = NSLock()

    /// Une clé est enregistrée (sans lire le trousseau).
    static func has(_ p: AIProvider) -> Bool {
        let d = UserDefaults.standard
        if let v = d.object(forKey: "ai.\(p.rawValue).hasKey") as? Bool { return v }
        // première fois avec cette version : on regarde une fois
        let found = !(get(p) ?? "").isEmpty
        d.set(found, forKey: "ai.\(p.rawValue).hasKey")
        return found
    }

    /// Nom du compte dans le trousseau (change si une ancienne entrée est verrouillée).
    private static func account(_ p: AIProvider) -> String {
        UserDefaults.standard.string(forKey: "ai.\(p.rawValue).account") ?? p.rawValue
    }

    static func get(_ p: AIProvider) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[p.rawValue] { return c }
        var k = read(account(p), service)
        if k == nil, account(p) == p.rawValue { k = read(p.rawValue, oldService) }
        cache[p.rawValue] = .some(k)
        return k
    }

    private static func read(_ account: String, _ service: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Enregistre (ou retire, avec nil) la clé. Ne bloque jamais : si l'ancienne entrée refuse d'être modifiée,
    /// la clé est rangée dans une nouvelle entrée.
    static func set(_ p: AIProvider, _ key: String?) {
        let value = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lock.lock()
        cache[p.rawValue] = .some(value.isEmpty ? nil : value)
        lock.unlock()
        UserDefaults.standard.set(!value.isEmpty, forKey: "ai.\(p.rawValue).hasKey")
        var acc = account(p)
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: acc]
        let deleted = SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else {
            if deleted != errSecSuccess && deleted != errSecItemNotFound {
                // entrée verrouillée : on l'abandonne, la prochaine clé ira ailleurs
                UserDefaults.standard.set("\(p.rawValue)-\(Int(Date().timeIntervalSince1970))", forKey: "ai.\(p.rawValue).account")
            }
            return
        }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrLabel as String] = "Plume — clé \(p.short)"
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
        }
        if status != errSecSuccess {
            acc = "\(p.rawValue)-\(Int(Date().timeIntervalSince1970))"
            UserDefaults.standard.set(acc, forKey: "ai.\(p.rawValue).account")
            add[kSecAttrAccount as String] = acc
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

enum AIError: LocalizedError {
    case notConfigured(String), http(Int, String), empty, unavailable, badFormat
    var errorDescription: String? {
        switch self {
        case .notConfigured(let s): return "\(s) n'est pas configurée (Réglages › Intelligence artificielle)."
        case .http(let code, let msg): return "Le service a répondu \(code)\(msg.isEmpty ? "" : " : \(msg)")"
        case .empty: return "L'IA n'a rien répondu."
        case .unavailable: return "L'IA d'Apple n'est pas disponible sur ce Mac."
        case .badFormat: return "La réponse de l'IA n'a pas le format attendu. Réessaie, ou choisis une autre IA."
        }
    }
}

enum AIClient {
    static let system = """
    Tu mets en forme des cours universitaires à partir de leur transcription automatique (qui peut contenir des erreurs \
    de reconnaissance vocale). Tu réponds en français, en Markdown : titres (#, ##, ###), listes (-), **gras** pour les \
    définitions et notions clés. Tu n'inventes rien qui ne soit pas dans le cours.
    """

    static func complete(_ p: AIProvider, system: String = AIClient.system, user: String, maxTokens: Int = 16000) async throws -> String {
        switch p {
        case .apple:
            #if canImport(FoundationModels)
            guard Analyzer.modelAvailable else { throw AIError.unavailable }
            let session = LanguageModelSession(instructions: system)
            let r = try await session.respond(to: user, options: GenerationOptions(temperature: 0.3))
            return r.content
            #else
            throw AIError.unavailable
            #endif
        case .anthropic:
            guard let key = p.key, !key.isEmpty else { throw AIError.notConfigured(p.short) }
            var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            req.httpMethod = "POST"
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": p.model, "max_tokens": maxTokens, "system": system,
                "messages": [["role": "user", "content": user]],
            ])
            let json = try await send(req)
            let parts = (json["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? []
            return try nonEmpty(parts.joined())
        case .gemini:
            guard let key = p.key, !key.isEmpty else { throw AIError.notConfigured(p.short) }
            // un nom de modèle mal tapé (espaces, accents…) ne doit jamais faire planter l'app
            let raw = p.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
            guard !model.isEmpty, let safe = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(safe):generateContent")
            else { throw AIError.http(400, "nom de modèle invalide : « \(model) »") }
            comps.queryItems = [URLQueryItem(name: "key", value: key)]
            guard let url = comps.url else { throw AIError.http(400, "nom de modèle invalide : « \(model) »") }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "systemInstruction": ["parts": [["text": system]]],
                "contents": [["role": "user", "parts": [["text": user]]]],
            ])
            let json = try await send(req)
            let cands = json["candidates"] as? [[String: Any]]
            let parts = ((cands?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? []
            return try nonEmpty(parts.joined())
        case .openai, .mistral, .local, .custom, .openrouter:
            if p.needsKey, (p.key ?? "").isEmpty { throw AIError.notConfigured(p.short) }
            guard let url = URL(string: p.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/chat/completions") else {
                throw AIError.notConfigured(p.short)
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            if let key = p.key, !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            var model = p.model
            if model.isEmpty, p == .local { model = (try? await listModels(p).first) ?? "" }
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": model,
                "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            ])
            let json = try await send(req)
            let choices = json["choices"] as? [[String: Any]]
            let text = (choices?.first?["message"] as? [String: Any])?["content"] as? String ?? ""
            return try nonEmpty(text)
        }
    }

    #if canImport(FoundationModels)
    /// Réponse structurée de l'IA d'Apple.
    static func appleGenerate<T: Generable>(_ prompt: String, as type: T.Type, system: String) async throws -> T {
        guard Analyzer.modelAvailable else { throw AIError.unavailable }
        let session = LanguageModelSession(instructions: system)
        let r = try await session.respond(to: prompt, generating: type, options: GenerationOptions(temperature: 0.2))
        return r.content
    }
    #endif

    /// L'IA d'Apple a trouvé le texte trop long pour sa mémoire.
    static func isTooLong(_ error: Error) -> Bool {
        #if canImport(FoundationModels)
        if let e = error as? LanguageModelSession.GenerationError, case .exceededContextWindowSize = e { return true }
        #endif
        return false
    }

    /// Modèles proposés par le service.
    static func listModels(_ p: AIProvider) async throws -> [String] {
        switch p {
        case .apple: return ["Modèle d'Apple"]
        case .anthropic:
            guard let key = p.key else { throw AIError.notConfigured(p.short) }
            var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=100")!)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let json = try await send(req)
            return (json["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
        case .gemini:
            guard let key = p.key else { throw AIError.notConfigured(p.short) }
            var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models")
            comps?.queryItems = [URLQueryItem(name: "key", value: key), URLQueryItem(name: "pageSize", value: "200")]
            guard let url = comps?.url else { throw AIError.notConfigured(p.short) }
            let json = try await send(URLRequest(url: url))
            return (json["models"] as? [[String: Any]])?.compactMap { m in
                guard let name = m["name"] as? String,
                      (m["supportedGenerationMethods"] as? [String])?.contains("generateContent") ?? true else { return nil }
                return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
            } ?? []
        default:
            guard let url = URL(string: p.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/models") else { return [] }
            var req = URLRequest(url: url)
            if let key = p.key, !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            let json = try await send(req)
            return ((json["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []).sorted()
        }
    }

    private static func nonEmpty(_ s: String) throws -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { throw AIError.empty }
        return t
    }

    private static func send(_ req: URLRequest) async throws -> [String: Any] {
        var r = req
        r.timeoutInterval = 600
        var attempt = 0
        while true {
            let (data, resp) = try await URLSession.shared.data(for: r)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            // offres gratuites : trop de demandes d'un coup, on patiente puis on réessaie
            if let h = resp as? HTTPURLResponse, h.statusCode == 429 || h.statusCode == 503, attempt < 4 {
                attempt += 1
                let wait = Double(h.value(forHTTPHeaderField: "Retry-After") ?? "").map { min($0, 90) } ?? Double(15 * attempt)
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            return try check(json, resp)
        }
    }

    private static func check(_ json: [String: Any], _ resp: URLResponse) throws -> [String: Any] {
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            let msg = ((json["error"] as? [String: Any])?["message"] as? String) ?? (json["error"] as? String) ?? ""
            throw AIError.http(h.statusCode, msg)
        }
        return json
    }
}

/// Met en page un cours entier. Si l'IA ne peut pas tout lire d'un coup : notes sur chaque passage,
/// plan d'ensemble, puis rédaction partie par partie, pour un seul cours cohérent.
enum Rewriter {
    static func sectionInstruction(_ style: AIStyle, custom: String) -> String {
        switch style {
        case .condensed:
            return "Fais de cette partie une fiche de révision très condensée : points clés en listes brèves, définitions en **gras**, notions et références à retenir. Pas de phrases inutiles."
        case .structured:
            return "Rédige cette partie comme dans un polycopié : paragraphes clairs, définitions en **gras**, exemples à leur place, sans hésitations ni répétitions, sans perdre d'information utile."
        case .detailed:
            return "Rédige cette partie de façon complète et détaillée : chaque notion, explication, exemple et référence des notes, en paragraphes clairs. Ne résume pas."
        case .custom:
            return "Consigne de l'étudiant pour tout le cours : « \(custom) ». Applique-la à cette partie."
        }
    }

    /// Consigne pour reprendre la suite du plan du cours précédent.
    static func continuation(_ previousPlan: String?) -> String {
        guard let p = previousPlan?.nonEmpty else { return "" }
        return """
        Ce cours fait suite à un cours précédent, dont voici le plan :
        \(p)
        Si ce cours reprend là où le précédent s'est arrêté, continue ce plan (même numérotation, partie ou sous-partie suivante) \
        au lieu de recommencer à I ; sinon, fais un plan propre à ce cours.


        """
    }

    static func run(text: String, title: String, style: AIStyle, custom: String, provider: AIProvider,
                    previousPlan: String? = nil,
                    progress: @escaping @Sendable (String) -> Void) async throws -> String {
        let instruction = style.instruction(custom: custom)
        let follow = continuation(previousPlan)
        if text.count <= provider.chunkSize {
            progress("rédaction")
            return try await AIClient.complete(provider, user: "\(instruction)\n\n\(follow)Transcription :\n\(text)")
        }
        let detail: Digest.Detail = style == .condensed ? .low : style == .detailed ? .high : .medium
        let notes = try await Digest.notes(text: text, title: title, provider: provider, detail: detail, progress: progress)
        let plan = await Digest.outline(notes, title: title, provider: provider, previousPlan: previousPlan, progress: progress)
        var out = "# \(plan.title)\n"
        if plan.sections.count > 1 {
            out += "\n" + plan.sections.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n") + "\n"
        }
        for (i, sec) in plan.sections.enumerated() {
            let groups = Digest.batches(notes[sec.range].map(\.text), limit: provider.noteBudget)
            out += "\n## \(sec.title)\n"
            for (j, g) in groups.enumerated() {
                try Task.checkCancellation()
                progress("rédaction \(i + 1)/\(plan.sections.count)")
                let prompt = """
                \(sectionInstruction(style, custom: custom))

                \(follow)Plan du cours : \(plan.sections.map(\.title).joined(separator: " · ")).
                Tu rédiges la partie \(i + 1) : « \(sec.title) »\(groups.count > 1 ? " (morceau \(j + 1) sur \(groups.count), à la suite du précédent)" : "").
                N'écris pas le titre de la partie. Utilise des sous-titres ### si c'est utile.

                Notes prises pendant cette partie du cours :
                \(g)
                """
                var body: String
                do {
                    body = try await AIClient.complete(provider, user: prompt, maxTokens: 4000)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if case AIError.notConfigured = error { throw error }
                    if case AIError.unavailable = error { throw error }
                    body = g      // partie refusée ou trop longue : les notes, telles quelles
                }
                out += "\n" + Digest.cleanSection(body, sectionTitle: sec.title) + "\n"
            }
        }
        return out
    }
}

/// Comptes gratuits des IA en ligne, utilisés dans le navigateur : Plume prépare la consigne et le cours,
/// l'étudiant les colle dans la conversation, puis rapporte la réponse.
enum FreeChat: String, CaseIterable, Identifiable {
    case gemini, chatgpt, claude, lechat, perplexity, copilot, deepseek
    var id: String { rawValue }
    var name: String {
        switch self {
        case .gemini: return "Gemini"
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .lechat: return "Le Chat (Mistral)"
        case .perplexity: return "Perplexity"
        case .copilot: return "Copilot"
        case .deepseek: return "DeepSeek"
        }
    }
    var url: URL {
        switch self {
        case .gemini: return URL(string: "https://gemini.google.com/app")!
        case .chatgpt: return URL(string: "https://chatgpt.com/")!
        case .claude: return URL(string: "https://claude.ai/new")!
        case .lechat: return URL(string: "https://chat.mistral.ai/chat")!
        case .perplexity: return URL(string: "https://www.perplexity.ai/")!
        case .copilot: return URL(string: "https://copilot.microsoft.com/")!
        case .deepseek: return URL(string: "https://chat.deepseek.com/")!
        }
    }
    /// Longueur de message acceptée sans souci par la version gratuite (caractères, estimation prudente).
    var comfortable: Int {
        switch self {
        case .gemini: return 400_000
        case .claude: return 150_000
        case .chatgpt, .lechat, .perplexity, .copilot, .deepseek: return 60_000
        }
    }

    static func rewritePrompt(style: AIStyle, custom: String, text: String, title: String, previousPlan: String? = nil) -> String {
        """
        \(AIClient.system)

        \(style.instruction(custom: custom))

        \(Rewriter.continuation(previousPlan))Transcription :
        \(text)
        """
    }
}
