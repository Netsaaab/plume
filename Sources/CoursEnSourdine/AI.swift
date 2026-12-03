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

    func instruction(custom: String) -> String {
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
    case apple, local, openai, anthropic, gemini, mistral, custom
    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple: return "IA d'Apple (sur ce Mac)"
        case .local: return "IA locale (Ollama, LM Studio)"
        case .openai: return "ChatGPT (OpenAI)"
        case .anthropic: return "Claude (Anthropic)"
        case .gemini: return "Gemini (Google)"
        case .mistral: return "Mistral"
        case .custom: return "Autre service compatible OpenAI"
        }
    }

    var short: String {
        switch self {
        case .apple: return "IA d'Apple"
        case .local: return "IA locale"
        case .openai: return "ChatGPT"
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .mistral: return "Mistral"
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
        case .gemini: return "Crée une clé sur aistudio.google.com › Get API key."
        case .mistral: return "Crée une clé sur console.mistral.ai › API Keys."
        case .custom: return "OpenRouter, Groq, DeepSeek, Perplexity… : l'adresse de l'API et ta clé."
        case .local: return "Installe Ollama (ollama.com) ou LM Studio, télécharge un modèle, puis laisse l'application ouverte."
        case .apple: return "Active Apple Intelligence dans Réglages Système."
        }
    }

    var defaultModel: String {
        switch self {
        case .openai: return "gpt-5-mini"
        case .anthropic: return "claude-sonnet-5-5"
        case .gemini: return "gemini-2.5-flash"
        case .mistral: return "mistral-large-latest"
        default: return ""
        }
    }

    var defaultURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        case .local: return "http://localhost:11434/v1"
        default: return ""
        }
    }

    /// Taille des morceaux envoyés en une fois (caractères).
    var chunkSize: Int {
        switch self {
        case .apple: return 2600
        case .local: return 9000
        default: return 60000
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
        case .custom: return enabled && !baseURL.isEmpty && !(key ?? "").isEmpty && !model.isEmpty
        default: return !(key ?? "").isEmpty
        }
    }

    static var ready: [AIProvider] { allCases.filter(\.isReady) }

    static var preferred: AIProvider? {
        if let raw = UserDefaults.standard.string(forKey: "ai.provider"), let p = AIProvider(rawValue: raw), p.isReady { return p }
        return ready.first
    }
}

/// Clés des IA en ligne, gardées dans le trousseau du Mac.
enum AIKeys {
    private static let service = "fr.coursensourdine.ia"

    static func get(_ p: AIProvider) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: p.rawValue, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ p: AIProvider, _ key: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: p.rawValue]
        SecItemDelete(base as CFDictionary)
        guard let key, !key.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrLabel as String] = "Cours en sourdine — clé \(p.short)"
        SecItemAdd(add as CFDictionary, nil)
    }
}

enum AIError: LocalizedError {
    case notConfigured(String), http(Int, String), empty, unavailable
    var errorDescription: String? {
        switch self {
        case .notConfigured(let s): return "\(s) n'est pas configurée (Réglages › Intelligence artificielle)."
        case .http(let code, let msg): return "Le service a répondu \(code)\(msg.isEmpty ? "" : " : \(msg)")"
        case .empty: return "L'IA n'a rien répondu."
        case .unavailable: return "L'IA d'Apple n'est pas disponible sur ce Mac."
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
            let model = p.model.hasPrefix("models/") ? String(p.model.dropFirst(7)) : p.model
            var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
            comps.queryItems = [URLQueryItem(name: "key", value: key)]
            var req = URLRequest(url: comps.url!)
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
        case .openai, .mistral, .local, .custom:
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
            var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models")!
            comps.queryItems = [URLQueryItem(name: "key", value: key), URLQueryItem(name: "pageSize", value: "200")]
            let json = try await send(URLRequest(url: comps.url!))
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
        let (data, resp) = try await URLSession.shared.data(for: r)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            let msg = ((json["error"] as? [String: Any])?["message"] as? String) ?? (json["error"] as? String) ?? ""
            throw AIError.http(h.statusCode, msg)
        }
        return json
    }
}

/// Met en page un cours entier, en morceaux si l'IA ne peut pas tout lire d'un coup.
enum Rewriter {
    static func run(text: String, title: String, style: AIStyle, custom: String, provider: AIProvider,
                    progress: @escaping @Sendable (String) -> Void) async throws -> String {
        let instruction = style.instruction(custom: custom)
        let parts = Analyzer.chunks(text, size: provider.chunkSize, maxCount: 10_000)
        if parts.count == 1 {
            progress("rédaction")
            return try await AIClient.complete(provider, user: "\(instruction)\n\nTitre du cours : \(title)\n\nTranscription :\n\(text)")
        }
        if style == .condensed {
            // 1. l'essentiel de chaque morceau, 2. une seule fiche
            var notes: [String] = []
            for (i, p) in parts.enumerated() {
                progress("lecture \(i + 1)/\(parts.count)")
                notes.append(try await AIClient.complete(provider, user: """
                Voici la partie \(i + 1) sur \(parts.count) de la transcription d'un cours. Relève en liste brève les notions, \
                définitions et références enseignées dans cette partie, sans phrases inutiles.

                \(p)
                """, maxTokens: 2000))
            }
            var joined = notes.joined(separator: "\n\n")
            if joined.count > provider.chunkSize * 2 { joined = String(joined.prefix(provider.chunkSize * 2)) }
            progress("fiche finale")
            return try await AIClient.complete(provider, user: "\(instruction)\n\nTitre du cours : \(title)\n\nNotes prises au fil du cours :\n\(joined)")
        }
        // cours structuré, détaillé ou consigne libre : chaque morceau à la suite
        var out: [String] = []
        for (i, p) in parts.enumerated() {
            progress("partie \(i + 1)/\(parts.count)")
            out.append(try await AIClient.complete(provider, user: """
            \(instruction)

            Titre du cours : \(title)
            Ceci est la partie \(i + 1) sur \(parts.count) du cours. \(i == 0 ? "Commence par le titre du cours." : "Continue la mise en forme dans la suite logique de la partie précédente, sans répéter le titre du cours.")

            Transcription (partie \(i + 1)/\(parts.count)) :
            \(p)
            """))
        }
        return out.joined(separator: "\n\n")
    }
}
