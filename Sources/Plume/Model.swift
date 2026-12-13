import Foundation

/// Clés des réglages (UserDefaults / @AppStorage).
enum Pref {
    static let theme = "theme"                 // system, light, dark
    static let showStamps = "showStamps"     // heure de chaque passage dans la lecture
    static let textSize = "textSize"           // 0 petite, 1 moyenne, 2 grande
    static let locale = "locale"               // langue des cours
    static let browserSpeed = "browserSpeed"   // 0 = le plus rapide (téléchargement)
    static let naming = "naming"               // propose, auto, off
    static let useCalendar = "useCalendar"     // ranger d'après l'emploi du temps
    static let record = "record"               // garder l'audio
    static let mute = "mute"                   // couper le son de l'application écoutée
    static let lock = "lockTouchID"
    static let macCalendars = "macCalendars"
    static let storage = "storage"             // local, icloud, custom
    static let storagePath = "storagePath"
    static let encrypt = "encryptCloud"
    static let homeSource = "homeSource"
    static let semester = "semesterFilter"
    static let sort = "coursesSort"
    static let kinds = "kinds"
    static let autoUpdate = "autoUpdate"     // mises à jour automatiques (oui par défaut)
    static let uiScale = "uiScale"            // auto, 1, 1.15, 1.3

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            theme: "system", textSize: 1, locale: "fr-FR", browserSpeed: 0.0, naming: "propose",
            useCalendar: true, record: true, mute: true, lock: false, macCalendars: false,
            storage: "local", encrypt: true, homeSource: "mic", semester: "Tout", sort: "recent",
            kinds: ["CM", "TD"],
        ])
    }
}

/// Un dossier de rangement. Sans parent, c'est une matière (nom, couleur, icône, semestre, mots-clés) ;
/// avec un parent, c'est un sous-dossier (CM, TD, Fiches…) qui peut lui-même en contenir d'autres.
struct Subject: Codable, Identifiable, Hashable {
    enum Layout: String, Codable, CaseIterable, Identifiable {
        case list, cards, bySession
        var id: String { rawValue }
        var label: String {
            switch self {
            case .list: return "Liste"
            case .cards: return "Cartes"
            case .bySession: return "Par séance"
            }
        }
    }

    var id = UUID()
    var name: String
    var colorHex: String
    var icon = "book.closed"
    var semester = "S1"
    var keywords: [String] = []
    var layout: Layout = .list
    var parentID: UUID?
    var archive: String?         // année archivée (« 2025-2026 »), nil = année en cours
    /// Place de la matière dans Mes cours (glisser pour la changer) ; nil = par ordre alphabétique, après les autres.
    var order: Int?

    var isRoot: Bool { parentID == nil }

    init(name: String, colorHex: String, icon: String = "book.closed", semester: String = "S1") {
        self.name = name
        self.colorHex = colorHex
        self.icon = icon
        self.semester = semester
    }

    enum CodingKeys: String, CodingKey { case id, name, colorHex, icon, semester, keywords, layout, parentID, archive, order }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Matière"
        order = try? c.decodeIfPresent(Int.self, forKey: .order)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#3b82f6"
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "book.closed"
        semester = try c.decodeIfPresent(String.self, forKey: .semester) ?? "S1"
        keywords = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
        layout = try c.decodeIfPresent(Layout.self, forKey: .layout) ?? .list
        archive = try c.decodeIfPresent(String.self, forKey: .archive)
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
    }

    /// Mots qui désignent cette matière (nom + mots-clés), normalisés.
    var matchTerms: [String] {
        ([name] + keywords).map { Words.norm($0) }.filter { $0.count >= 2 }
    }

    /// Dans l'ordre d'attribution aux nouvelles matières : des teintes bien distinctes d'abord.
    static let palette = ["#3b82f6", "#f97316", "#22c55e", "#a855f7", "#ec4899", "#14b8a6",
                          "#eab308", "#ef4444", "#6366f1", "#06b6d4", "#78716c"]
    static let icons = ["building.columns", "book.closed", "globe.europe.africa", "building.2",
                        "eurosign.circle", "pencil.and.outline", "text.bubble", "star"]
    static let semesters = ["S1", "S2", "S3", "S4", "S5", "S6", "Année"]

    static func semesterLabel(_ s: String) -> String {
        if s.hasPrefix("S"), let n = Int(s.dropFirst()) { return "Semestre \(n)" }
        return s
    }
}

/// Ce que l'app propose à la fin d'une transcription.
struct Suggestion: Codable, Hashable {
    struct Reason: Codable, Hashable {
        var icon: String
        var text: String
    }
    var title: String
    var subjectID: UUID?
    var newSubjectName: String?
    var kind: String
    var reasons: [Reason] = []
    var themes: [String] = []
    var eventID: String?
    var byModel = false
    /// Pourquoi l'IA n'a pas servi (désactivée, indisponible, erreur), pour l'afficher.
    var note: String?
}

/// Un passage transcrit.
struct Segment: Codable, Hashable, Identifiable {
    var id = UUID()
    /// Début et fin, en secondes, dans l'audio enregistré (ou le fichier importé).
    var start: Double
    var end: Double
    var text: String
    /// Position dans la vidéo du cours (mode navigateur ou fichier), sinon nil.
    var mediaTime: Double?
    /// Heure réelle (cours en direct).
    var clock: Date?
}

enum SourceKind: String, Codable, CaseIterable, Identifiable {
    case browser, app, mic, file
    var id: String { rawValue }
    var label: String {
        switch self {
        case .browser: return "Navigateur intégré"
        case .app: return "Application"
        case .mic: return "Micro"
        case .file: return "Fichier"
        }
    }
}

struct Session: Codable, Identifiable, Hashable {
    enum Status: String, Codable { case running, done }

    var id = UUID()
    var title: String
    /// Ancien rangement par dossier (versions précédentes) : converti en matière au chargement.
    var folder = ""
    var created = Date()
    var source: SourceKind
    var sourceName = ""
    var speed: Double = 1
    var locale = "fr-FR"
    var duration: Double = 0
    var segments: [Segment] = []
    var audioFile: String?
    var status: Status = .done
    // Rangement
    var subjectID: UUID?
    var kind: String?            // CM, TD
    var recordedAt: Date?        // heure réelle du cours, si connue
    var eventID: String?         // créneau de l'emploi du temps
    var needsFiling = false
    var suggestion: Suggestion?
    var analyzing = false
    var themes: [String] = []
    var lastPosition: Double = 0
    /// Mises en page par une IA (fiche condensée, cours structuré…)
    var rewrites: [Rewrite] = []
    /// Quiz et flashcards faits par l'IA (onglet Réviser).
    var quizzes: [Quiz] = []
    var decks: [Deck] = []
    var archive: String?                // année archivée, nil = année en cours
    /// Cours importé d'un document (PDF, Word…) : le fichier suivi et la forme du texte.
    var document: ImportedDoc?

    init(title: String, source: SourceKind, sourceName: String = "", speed: Double = 1,
         locale: String = "fr-FR", status: Status = .done) {
        self.title = title
        self.source = source
        self.sourceName = sourceName
        self.speed = speed
        self.locale = locale
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case id, title, folder, created, source, sourceName, speed, locale, duration, segments, audioFile, status
        case subjectID, kind, recordedAt, eventID, needsFiling, suggestion, analyzing, themes, lastPosition, rewrites, archive
        case quizzes, decks, document
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Cours"
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        source = try c.decodeIfPresent(SourceKind.self, forKey: .source) ?? .file
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName) ?? ""
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        locale = try c.decodeIfPresent(String.self, forKey: .locale) ?? "fr-FR"
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        segments = try c.decodeIfPresent([Segment].self, forKey: .segments) ?? []
        audioFile = try c.decodeIfPresent(String.self, forKey: .audioFile)
        status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .done
        subjectID = try c.decodeIfPresent(UUID.self, forKey: .subjectID)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        recordedAt = try c.decodeIfPresent(Date.self, forKey: .recordedAt)
        eventID = try c.decodeIfPresent(String.self, forKey: .eventID)
        needsFiling = try c.decodeIfPresent(Bool.self, forKey: .needsFiling) ?? false
        suggestion = try c.decodeIfPresent(Suggestion.self, forKey: .suggestion)
        analyzing = try c.decodeIfPresent(Bool.self, forKey: .analyzing) ?? false
        themes = try c.decodeIfPresent([String].self, forKey: .themes) ?? []
        lastPosition = try c.decodeIfPresent(Double.self, forKey: .lastPosition) ?? 0
        rewrites = (try? c.decodeIfPresent([Rewrite].self, forKey: .rewrites)) ?? []
        archive = try? c.decodeIfPresent(String.self, forKey: .archive)
        quizzes = (try? c.decodeIfPresent([Quiz].self, forKey: .quizzes)) ?? []
        decks = (try? c.decodeIfPresent([Deck].self, forKey: .decks)) ?? []
        document = try? c.decodeIfPresent(ImportedDoc.self, forKey: .document)
    }

    /// Moment du cours : l'heure réelle si on la connaît, sinon la date de transcription.
    var when: Date { recordedAt ?? created }

    var wordCount: Int {
        segments.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    var plainText: String {
        if document != nil { return documentMarkdown }
        return segments.map { "[\(Fmt.stamp($0))] \($0.text)" }.joined(separator: "\n\n")
    }

    var fullText: String { segments.map(\.text).joined(separator: " ") }

    /// Lu jusqu'au bout (ou presque).
    var isRead: Bool { duration > 0 && lastPosition >= duration * 0.9 }
}

enum Words {
    /// Minuscules, sans accents : pour comparer des mots.
    static func norm(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `haystack` contient `needle` comme mot ou groupe de mots entier.
    static func containsWord(_ haystack: String, _ needle: String) -> Bool {
        guard !needle.isEmpty else { return false }
        let escaped = NSRegularExpression.escapedPattern(for: needle)
        return haystack.range(of: "(^|[^\\p{L}\\p{N}])" + escaped + "($|[^\\p{L}\\p{N}])", options: .regularExpression) != nil
    }

    static func countWord(_ haystack: String, _ needle: String) -> Int {
        guard !needle.isEmpty,
              let re = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: needle) + "(?![\\p{L}\\p{N}])")
        else { return 0 }
        return re.numberOfMatches(in: haystack, range: NSRange(haystack.startIndex..., in: haystack))
    }

    static func capitalizedFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.uppercased() + s.dropFirst()
    }
}

enum Fmt {
    static func time(_ s: Double) -> String {
        let t = max(0, Int(s.rounded(.down)))
        let h = t / 3600, m = (t % 3600) / 60, x = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
    }
    static func long(_ s: Double) -> String {
        let t = Int(s.rounded())
        if t < 60 { return "\(t) s" }
        let h = t / 3600, m = (t % 3600 + 30) / 60
        return h > 0 ? String(format: "%d h %02d", h, m) : "\(m) min"
    }
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = format
        return f
    }
    static let clock = formatter("HH:mm:ss")
    static let hour = formatter("H'h'mm")
    static let dayShort = formatter("d MMM")
    static let dayLong = formatter("EEEE d MMMM")
    static let weekdayShort = formatter("EEE d")
    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    /// « 9 h », « 13 h 30 »
    static func hourText(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        let h = c.hour ?? 0, m = c.minute ?? 0
        return m == 0 ? "\(h) h" : String(format: "%d h %02d", h, m)
    }

    /// « aujourd'hui », « hier », « 2 déc. »
    static func relativeDay(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "aujourd'hui" }
        if cal.isDateInYesterday(d) { return "hier" }
        if cal.isDateInTomorrow(d) { return "demain" }
        return dayShort.string(from: d)
    }

    static func stamp(_ seg: Segment) -> String {
        if let m = seg.mediaTime { return time(m) }
        if let c = seg.clock { return clock.string(from: c) }
        return time(seg.start)
    }
    static func srtTime(_ s: Double) -> String {
        let ms = Int((s * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }
}


/// Types de séances (CM, TD, TP, Conférence…), modifiables dans les réglages.
enum Kinds {
    static var all: [String] {
        let list = UserDefaults.standard.stringArray(forKey: Pref.kinds) ?? ["CM", "TD"]
        return list.isEmpty ? ["CM"] : list
    }

    static func set(_ list: [String]) {
        var seen = Set<String>()
        let clean = list.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert(Words.norm($0)).inserted }
        UserDefaults.standard.set(clean, forKey: Pref.kinds)
    }

    /// Ajoute un type s'il n'existe pas ; renvoie son nom tel qu'il est enregistré.
    @discardableResult static func add(_ k: String) -> String {
        let k = k.trimmingCharacters(in: .whitespacesAndNewlines)
        if let same = all.first(where: { Words.norm($0) == Words.norm(k) }) { return same }
        set(all + [k])
        return k
    }

    /// Autres façons d'écrire chaque type (normalisées).
    static let synonyms: [String: [String]] = [
        "CM": ["cm", "cours magistral", "cours magistraux", "amphi", "amphitheatre"],
        "TD": ["td", "tds", "travaux diriges", "travail dirige"],
        "TP": ["tp", "tps", "travaux pratiques"],
        "Conférence": ["conference", "conferences", "conference de methode"],
        "Séminaire": ["seminaire"],
        "Colle": ["colle", "kholle", "khôlle"],
        "Exposé": ["expose", "exposes"],
        "Partiel": ["partiel", "examen", "exam", "controle continu"],
    ]

    static func terms(_ kind: String) -> [String] {
        let n = Words.norm(kind)
        var t = [n]
        for (k, syn) in synonyms where Words.norm(k) == n { t += syn.map { Words.norm($0) } }
        return t
    }

    /// Type d'une séance d'après un intitulé (créneau, nom de fichier…).
    static func detect(_ text: String) -> String? {
        let t = Words.norm(text)
        // les types de l'utilisateur d'abord, puis les types connus
        for k in all where terms(k).contains(where: { Words.containsWord(t, $0) }) { return k }
        for (k, syn) in synonyms where syn.contains(where: { Words.containsWord(t, Words.norm($0)) }) { return k }
        return nil
    }

    /// Un nom de dossier correspond à ce type (« TD », « Travaux dirigés »…).
    static func matches(folder name: String, kind: String) -> Bool {
        terms(kind).contains(Words.norm(name))
    }
}
