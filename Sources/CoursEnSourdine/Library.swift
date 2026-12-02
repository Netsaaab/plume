import Foundation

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
    var folder: String = ""
    var created = Date()
    var source: SourceKind
    var sourceName: String = ""
    var speed: Double = 1
    var locale: String = "fr-FR"
    var duration: Double = 0
    var segments: [Segment] = []
    var audioFile: String?
    var status: Status = .done

    var wordCount: Int {
        segments.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    var plainText: String {
        segments.map { "[\(Fmt.stamp($0))] \($0.text)" }.joined(separator: "\n\n")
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
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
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

/// Bibliothèque : un fichier JSON par transcription + l'audio, dans
/// ~/Library/Application Support/Cours en sourdine
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    let root: URL
    private var pendingSave: [UUID: DispatchWorkItem] = [:]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cours en sourdine", isDirectory: true)
        root = base
        for sub in ["sessions", "audio"] {
            try? FileManager.default.createDirectory(at: base.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        load()
    }

    var folders: [String] {
        Array(Set(sessions.map(\.folder).filter { !$0.isEmpty })).sorted { $0.localizedCompare($1) == .orderedAscending }
    }

    func audioURL(_ name: String) -> URL { root.appendingPathComponent("audio").appendingPathComponent(name) }

    private func fileURL(_ id: UUID) -> URL {
        root.appendingPathComponent("sessions").appendingPathComponent(id.uuidString + ".json")
    }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func load() {
        let dir = root.appendingPathComponent("sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var list: [Session] = []
        for f in files where f.pathExtension == "json" {
            if let data = try? Data(contentsOf: f), var s = try? decoder.decode(Session.self, from: data) {
                if s.status == .running { s.status = .done } // l'app s'est fermée pendant une transcription
                list.append(s)
            }
        }
        sessions = list.sorted { $0.created > $1.created }
    }

    func session(_ id: UUID) -> Session? { sessions.first { $0.id == id } }

    /// Met à jour la liste tout de suite et écrit sur le disque (regroupé si `soon`).
    func save(_ s: Session, soon: Bool = false) {
        if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s } else { sessions.insert(s, at: 0) }
        pendingSave[s.id]?.cancel()
        let write = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let data = try? self.encoder.encode(s) { try? data.write(to: self.fileURL(s.id), options: .atomic) }
        }
        pendingSave[s.id] = write
        DispatchQueue.main.asyncAfter(deadline: .now() + (soon ? 2 : 0), execute: write)
    }

    func delete(_ s: Session) {
        sessions.removeAll { $0.id == s.id }
        try? FileManager.default.removeItem(at: fileURL(s.id))
        if let a = s.audioFile { try? FileManager.default.removeItem(at: audioURL(a)) }
    }
}
