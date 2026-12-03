import CryptoKit
import Foundation

/// Bibliothèque : un fichier par transcription + les matières, rangés là où l'utilisateur l'a choisi
/// (sur le Mac par défaut, ou dans iCloud Drive / un autre dossier synchronisé, chiffrés si demandé).
/// L'audio de travail reste toujours sur le Mac ; une copie part dans le cloud si on l'a choisi.
@MainActor
final class LibraryStore: ObservableObject {
    enum Location: String, CaseIterable, Identifiable {
        case local, icloud, custom
        var id: String { rawValue }
    }

    @Published private(set) var sessions: [Session] = []
    @Published private(set) var subjects: [Subject] = []
    @Published var status = ""
    @Published private(set) var moving = false
    /// Fichiers chiffrés qu'on ne peut pas lire faute de code sur ce Mac.
    @Published private(set) var unreadable = 0

    let localRoot: URL
    private(set) var root: URL
    private(set) var location: Location
    private var key: SymmetricKey?
    private let io = DispatchQueue(label: "cours.bibliotheque", qos: .utility)
    private var pendingSave: [UUID: DispatchWorkItem] = [:]

    static var localRootURL: URL {
        if ProcessInfo.processInfo.environment["COURS_DEMO"] != nil {
            return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cours-en-sourdine-demo", isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cours en sourdine", isDirectory: true) // nom historique : gardé pour retrouver les cours
    }

    static func iCloudDrive() -> URL? {
        let u = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func resolve(_ loc: Location, customPath: String?) -> URL? {
        switch loc {
        case .local: return localRootURL
        case .icloud: return iCloudDrive()?.appendingPathComponent("Cours en sourdine", isDirectory: true)
        case .custom:
            guard let p = customPath, !p.isEmpty else { return nil }
            return URL(fileURLWithPath: p, isDirectory: true).appendingPathComponent("Cours en sourdine", isDirectory: true)
        }
    }

    init() {
        localRoot = Self.localRootURL
        let d = UserDefaults.standard
        var loc = Location(rawValue: d.string(forKey: Pref.storage) ?? "local") ?? .local
        var r = Self.resolve(loc, customPath: d.string(forKey: Pref.storagePath))
        var message = ""
        if r == nil || (loc != .local && !FileManager.default.fileExists(atPath: r!.deletingLastPathComponent().path)) {
            message = "Le dossier de stockage choisi est introuvable : les cours sont rangés sur ce Mac en attendant."
            loc = .local
            r = Self.localRootURL
        }
        location = loc
        root = r!
        status = message
        for sub in ["sessions", "audio"] {
            try? FileManager.default.createDirectory(at: localRoot.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        if root != localRoot {
            try? FileManager.default.createDirectory(at: root.appendingPathComponent("sessions"), withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: root.appendingPathComponent("audio"), withIntermediateDirectories: true)
        }
        configureKey()
        load()
    }

    // MARK: - Chiffrement

    /// Chiffrement voulu (cloud + réglage activé).
    var wantsEncryption: Bool { location != .local && UserDefaults.standard.bool(forKey: Pref.encrypt) }
    var encrypted: Bool { key != nil }
    /// Le chiffrement est voulu mais le code n'a pas été saisi sur ce Mac.
    var needsCode: Bool { wantsEncryption && key == nil }

    private func configureKey() {
        key = nil
        guard wantsEncryption else { return }
        if Vault.keyMatches(root: root) { key = Vault.key }
    }

    /// Saisie du code sur ce Mac (ou création du coffre), puis rangement des cours en attente.
    func unlock(code: String) throws {
        try Vault.unlock(code: code, root: root)
        configureKey()
        flushLocal()
        load()
    }

    /// Les cours s'écrivent dans le cloud, sauf s'il faut un code qu'on n'a pas encore : ils attendent sur le Mac.
    private var writeRoot: URL { needsCode ? localRoot : root }

    // MARK: - Chemins

    private func sessionsDir(_ base: URL) -> URL { base.appendingPathComponent("sessions", isDirectory: true) }
    private func audioDir(_ base: URL) -> URL { base.appendingPathComponent("audio", isDirectory: true) }
    private func subjectsURL(_ base: URL, enc: Bool) -> URL { base.appendingPathComponent(enc ? "matieres.json.enc" : "matieres.json") }

    /// Audio de travail, toujours sur le Mac.
    func audioURL(_ name: String) -> URL { audioDir(localRoot).appendingPathComponent(name) }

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

    // MARK: - Lecture

    func load() {
        var list: [UUID: Session] = [:]
        var locked = 0
        var waiting = false
        var dirs = [sessionsDir(root)]
        if root != localRoot { dirs.append(sessionsDir(localRoot)) }
        for dir in dirs {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for f in files {
                let name = f.lastPathComponent
                if name.hasPrefix("."), name.hasSuffix(".icloud") {
                    // fichier iCloud pas encore téléchargé sur ce Mac
                    let real = f.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(7)))
                    try? FileManager.default.startDownloadingUbiquitousItem(at: real)
                    waiting = true
                    continue
                }
                guard let data = readFile(f) else {
                    if name.hasSuffix(".enc") { locked += 1 }
                    continue
                }
                guard var s = try? decoder.decode(Session.self, from: data) else { continue }
                if s.status == .running { s.status = .done } // l'app s'est fermée pendant une transcription
                s.analyzing = false
                if let old = list[s.id], old.segments.count > s.segments.count { continue }
                list[s.id] = s
            }
        }
        subjects = loadSubjects()
        sessions = list.values.sorted { $0.when > $1.when }
        unreadable = locked
        migrateFolders()
        mergeDuplicateFolders()
        if waiting {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.load() }
        }
    }

    private func readFile(_ url: URL) -> Data? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        if url.pathExtension == "enc" {
            guard let k = key else { return nil }
            return try? Vault.open(raw, key: k)
        }
        return raw
    }

    private func loadSubjects() -> [Subject] {
        for base in [root, localRoot] {
            for enc in [true, false] {
                let u = subjectsURL(base, enc: enc)
                if let d = readFile(u), let list = try? decoder.decode([Subject].self, from: d) { return list }
            }
            if base == localRoot { break }
        }
        return []
    }

    /// Anciennes versions : les « dossiers » deviennent des matières.
    private func migrateFolders() {
        let old = sessions.filter { !$0.folder.isEmpty && $0.subjectID == nil }
        guard !old.isEmpty else { return }
        for var s in old {
            let subj = subjects.first { Words.norm($0.name) == Words.norm(s.folder) } ?? addSubject(name: s.folder)
            s.subjectID = subj.id
            s.folder = ""
            save(s)
        }
    }

    func reloadIfShared() {
        if root != localRoot { load() }
    }

    // MARK: - Écriture

    func session(_ id: UUID) -> Session? { sessions.first { $0.id == id } }

    /// Met à jour la liste tout de suite et écrit sur le disque (regroupé si `soon`).
    func save(_ s: Session, soon: Bool = false) {
        if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s } else { sessions.insert(s, at: 0) }
        pendingSave[s.id]?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.write(s) }
        pendingSave[s.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (soon ? 2 : 0), execute: work)
    }

    private func write(_ s: Session) {
        guard let data = try? encoder.encode(s) else { return }
        let base = writeRoot
        let k = base == localRoot ? nil : key
        let dir = sessionsDir(base)
        let id = s.id.uuidString
        io.async {
            Self.writeVariant(data, dir: dir, name: id + ".json", key: k)
        }
    }

    /// Écrit `name` (en clair) ou `name.enc` (chiffré) et retire l'autre variante.
    nonisolated private static func writeVariant(_ data: Data, dir: URL, name: String, key: SymmetricKey?) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let plain = dir.appendingPathComponent(name)
        let enc = dir.appendingPathComponent(name + ".enc")
        if let k = key, let sealed = try? Vault.seal(data, key: k) {
            if (try? sealed.write(to: enc, options: .atomic)) != nil { try? FileManager.default.removeItem(at: plain) }
        } else {
            if (try? data.write(to: plain, options: .atomic)) != nil { try? FileManager.default.removeItem(at: enc) }
        }
    }

    func delete(_ s: Session) {
        sessions.removeAll { $0.id == s.id }
        pendingSave[s.id]?.cancel()
        for base in Set([root, localRoot]) {
            for n in [s.id.uuidString + ".json", s.id.uuidString + ".json.enc"] {
                try? FileManager.default.removeItem(at: sessionsDir(base).appendingPathComponent(n))
            }
            if let a = s.audioFile {
                try? FileManager.default.removeItem(at: audioDir(base).appendingPathComponent(a))
                try? FileManager.default.removeItem(at: audioDir(base).appendingPathComponent(a + ".enc"))
            }
        }
    }

    /// Cours écrits sur le Mac en attendant le code : on les range dans le cloud.
    private func flushLocal() {
        guard root != localRoot, !needsCode else { return }
        let dir = sessionsDir(localRoot)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "json" {
            if let d = try? Data(contentsOf: f), let s = try? decoder.decode(Session.self, from: d) {
                write(s)
                if let a = s.audioFile { storeAudio(a) }
                try? FileManager.default.removeItem(at: f)
            }
        }
        saveSubjects()
    }

    // MARK: - Audio

    /// Copie l'audio terminé dans le cloud (chiffré si demandé).
    func storeAudio(_ name: String) {
        let base = writeRoot
        guard base != localRoot else { return }
        let src = audioURL(name)
        let dir = audioDir(base)
        let k = key
        io.async {
            guard let data = try? Data(contentsOf: src) else { return }
            Self.writeVariant(data, dir: dir, name: name, key: k)
        }
    }

    /// Audio lisible sur ce Mac : récupéré depuis le cloud (et déchiffré) si besoin.
    func localAudio(_ name: String) async -> URL? {
        let local = audioURL(name)
        if FileManager.default.fileExists(atPath: local.path) { return local }
        guard root != localRoot else { return nil }
        let plain = audioDir(root).appendingPathComponent(name)
        let enc = audioDir(root).appendingPathComponent(name + ".enc")
        let k = key
        return await Task.detached { () -> URL? in
            let fm = FileManager.default
            for candidate in [enc, plain] {
                let placeholder = candidate.deletingLastPathComponent().appendingPathComponent("." + candidate.lastPathComponent + ".icloud")
                if fm.fileExists(atPath: placeholder.path) {
                    try? fm.startDownloadingUbiquitousItem(at: candidate)
                    for _ in 0..<120 where !fm.fileExists(atPath: candidate.path) {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                    }
                }
                guard fm.fileExists(atPath: candidate.path), let raw = try? Data(contentsOf: candidate) else { continue }
                let data: Data?
                if candidate.pathExtension == "enc" {
                    guard let k else { continue }
                    data = try? Vault.open(raw, key: k)
                } else {
                    data = raw
                }
                if let data, (try? data.write(to: local, options: .atomic)) != nil { return local }
            }
            return nil
        }.value
    }

    // MARK: - Matières

    func subject(_ id: UUID?) -> Subject? {
        guard let id else { return nil }
        return subjects.first { $0.id == id }
    }

    @discardableResult
    func addSubject(name: String, semester: String? = nil) -> Subject {
        if let same = roots.first(where: { SubjectDetector.key($0.name) == SubjectDetector.key(name) }) { return same }
        let used = Set(roots.map(\.colorHex))
        let color = Subject.palette.first { !used.contains($0) } ?? Subject.palette[subjects.count % Subject.palette.count]
        var s = Subject(name: name.trimmingCharacters(in: .whitespacesAndNewlines), colorHex: color)
        if let semester { s.semester = semester } else if let last = subjects.last { s.semester = last.semester }
        subjects.append(s)
        saveSubjects()
        return s
    }

    func saveSubject(_ s: Subject) {
        if let i = subjects.firstIndex(where: { $0.id == s.id }) { subjects[i] = s } else { subjects.append(s) }
        saveSubjects()
    }

    /// Supprime un dossier et ses sous-dossiers. Leurs cours remontent dans le dossier parent
    /// (ou passent dans « À ranger » si c'était une matière).
    func deleteSubject(_ s: Subject) {
        let gone = Set([s.id] + descendants(of: s.id).map(\.id))
        subjects.removeAll { gone.contains($0.id) }
        saveSubjects()
        for var x in sessions where x.subjectID.map(gone.contains) == true {
            x.subjectID = s.parentID
            x.needsFiling = s.parentID == nil
            save(x)
        }
    }

    // MARK: - Arborescence

    var roots: [Subject] {
        subjects.filter { $0.parentID == nil || subject($0.parentID) == nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func children(of id: UUID) -> [Subject] {
        subjects.filter { $0.parentID == id }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func descendants(of id: UUID) -> [Subject] {
        var out: [Subject] = []
        var stack = children(of: id)
        while let c = stack.popLast() {
            out.append(c)
            stack += children(of: c.id)
        }
        return out
    }

    /// Matière (dossier racine) qui contient ce dossier.
    func root(of id: UUID?) -> Subject? {
        guard var cur = subject(id) else { return nil }
        var guardCount = 0
        while let p = cur.parentID, let parent = subject(p), guardCount < 50 {
            cur = parent
            guardCount += 1
        }
        return cur
    }

    /// Chemin affiché : « Contrats spéciaux › TD ».
    func path(of id: UUID?) -> String? {
        guard var cur = subject(id) else { return nil }
        var names = [cur.name]
        var guardCount = 0
        while let p = cur.parentID, let parent = subject(p), guardCount < 50 {
            names.insert(parent.name, at: 0)
            cur = parent
            guardCount += 1
        }
        return names.joined(separator: " › ")
    }

    /// Profondeur (0 = matière).
    func depth(of id: UUID) -> Int {
        var d = 0
        var cur = subject(id)
        while let p = cur?.parentID, d < 50 {
            cur = subject(p)
            d += 1
        }
        return d
    }

    /// Couleur d'un dossier : celle de sa matière.
    func color(of id: UUID?) -> String? { root(of: id)?.colorHex }

    /// Dossier où ranger un cours de ce type dans cette matière : le sous-dossier du type s'il existe.
    func defaultFolder(root: UUID, kind: String?) -> UUID {
        guard let kind else { return root }
        return children(of: root).first { Kinds.matches(folder: $0.name, kind: kind) }?.id ?? root
    }

    @discardableResult
    /// Un sous-dossier par type dans chaque matière choisie (s'il n'y est pas déjà).
    /// Les cours de ce type rangés directement dans la matière y sont déplacés. Renvoie le nombre de dossiers créés.
    @discardableResult
    func addKindFolders(_ kinds: [String], in roots: Set<UUID>) -> Int {
        var n = 0
        for id in roots where subject(id) != nil {
            for k in kinds {
                let folder: UUID
                if let f = children(of: id).first(where: { Kinds.matches(folder: $0.name, kind: k) }) {
                    folder = f.id
                } else {
                    folder = addFolder(name: k, parent: id).id
                    n += 1
                }
                for var s in sessions where s.subjectID == id && !s.needsFiling
                    && Kinds.matches(folder: k, kind: s.kind ?? "") {
                    s.subjectID = folder
                    save(s)
                }
            }
        }
        return n
    }

    @discardableResult
    func addFolder(name: String, parent: UUID) -> Subject {
        let p = subject(parent)
        var s = Subject(name: name.trimmingCharacters(in: .whitespacesAndNewlines), colorHex: color(of: parent) ?? p?.colorHex ?? "#3b82f6",
                        icon: "folder", semester: root(of: parent)?.semester ?? "S1")
        s.parentID = parent
        subjects.append(s)
        saveSubjects()
        return s
    }

    /// Range un dossier dans un autre (ou en matière si `parent` est nil), sans créer de boucle.
    func moveFolder(_ id: UUID, to parent: UUID?) {
        guard id != parent, var s = subject(id) else { return }
        if let parent, descendants(of: id).contains(where: { $0.id == parent }) { return }
        s.parentID = parent
        if let parent, let c = color(of: parent) { s.colorHex = c }
        saveSubject(s)
    }

    /// Deux matières de même nom (ou deux sous-dossiers de même nom au même endroit) : on n'en garde qu'une.
    private func mergeDuplicateFolders() {
        var changed = false
        var kept: [String: UUID] = [:]
        for s in subjects.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            let k = "\(s.parentID?.uuidString ?? "-")|\(SubjectDetector.key(s.name))"
            if let keep = kept[k], keep != s.id {
                for c in subjects.indices where subjects[c].parentID == s.id { subjects[c].parentID = keep }
                if let i = subjects.firstIndex(where: { $0.id == keep }) {
                    for kw in s.keywords where !subjects[i].keywords.contains(kw) { subjects[i].keywords.append(kw) }
                }
                for var x in sessions where x.subjectID == s.id {
                    x.subjectID = keep
                    save(x)
                }
                subjects.removeAll { $0.id == s.id }
                changed = true
            } else {
                kept[k] = s.id
            }
        }
        if changed {
            saveSubjects()
            mergeDuplicateFolders()
        }
    }

    private func saveSubjects() {
        guard let data = try? encoder.encode(subjects) else { return }
        let base = writeRoot
        let k = base == localRoot ? nil : key
        io.async {
            Self.writeVariant(data, dir: base, name: "matieres.json", key: k)
        }
    }

    /// Matière dont le nom ou un mot-clé apparaît dans `text` (le plus long gagne).
    func subjectMatching(_ text: String) -> Subject? {
        let t = Words.norm(text)
        var best: (Subject, Int)?
        for s in roots {
            for term in s.matchTerms where Words.containsWord(t, term) {
                if term.count > (best?.1 ?? 0) { best = (s, term.count) }
            }
        }
        return best?.0
    }

    // MARK: - Déplacer la bibliothèque

    enum MoveError: LocalizedError {
        case unavailable(String)
        var errorDescription: String? {
            switch self { case .unavailable(let s): return s }
        }
    }

    /// Range tous les cours au nouvel emplacement (et chiffre/déchiffre), puis retire l'ancienne copie.
    func relocate(to loc: Location, customPath: String?, encrypt: Bool) async throws {
        guard let newRoot = Self.resolve(loc, customPath: customPath) else {
            throw MoveError.unavailable(loc == .icloud
                ? "iCloud Drive n'est pas activé sur ce Mac (Réglages Système › ton nom › iCloud › iCloud Drive)."
                : "Choisis d'abord un dossier.")
        }
        moving = true
        defer { moving = false }
        status = "Préparation…"
        // tout l'audio doit être sur le Mac avant de bouger
        for s in sessions {
            if let a = s.audioFile { _ = await localAudio(a) }
        }
        let oldRoot = root
        let d = UserDefaults.standard
        location = loc
        root = newRoot
        d.set(loc.rawValue, forKey: Pref.storage)
        if let customPath { d.set(customPath, forKey: Pref.storagePath) }
        d.set(encrypt, forKey: Pref.encrypt)
        configureKey()
        if needsCode {
            status = "Saisis le code de chiffrement pour terminer."
            return
        }
        let k = newRoot == localRoot ? nil : key
        let all = sessions
        let subjectsData = try? encoder.encode(subjects)
        let encoded = all.compactMap { s in (try? encoder.encode(s)).map { (s, $0) } }
        let local = localRoot
        status = "Rangement de \(all.count) cours…"
        try await Task.detached {
            let fm = FileManager.default
            try fm.createDirectory(at: newRoot.appendingPathComponent("sessions"), withIntermediateDirectories: true)
            try fm.createDirectory(at: newRoot.appendingPathComponent("audio"), withIntermediateDirectories: true)
            for (s, data) in encoded {
                Self.writeVariant(data, dir: newRoot.appendingPathComponent("sessions"), name: s.id.uuidString + ".json", key: k)
                if newRoot != local, let a = s.audioFile,
                   let audio = try? Data(contentsOf: local.appendingPathComponent("audio").appendingPathComponent(a)) {
                    Self.writeVariant(audio, dir: newRoot.appendingPathComponent("audio"), name: a, key: k)
                }
            }
            if let subjectsData { Self.writeVariant(subjectsData, dir: newRoot, name: "matieres.json", key: k) }
            // ancienne copie
            if oldRoot != newRoot {
                if oldRoot == local {
                    try? fm.removeItem(at: local.appendingPathComponent("sessions"))
                    try? fm.createDirectory(at: local.appendingPathComponent("sessions"), withIntermediateDirectories: true)
                    try? fm.removeItem(at: local.appendingPathComponent("matieres.json"))
                } else {
                    for n in ["sessions", "audio", "matieres.json", "matieres.json.enc", "coffre.json"] {
                        try? fm.removeItem(at: oldRoot.appendingPathComponent(n))
                    }
                }
            }
            if newRoot != local { try? fm.removeItem(at: local.appendingPathComponent("matieres.json")) }
        }.value
        status = loc == .local ? "Tes cours sont rangés sur ce Mac uniquement."
            : "Tes cours sont rangés dans « \(newRoot.deletingLastPathComponent().lastPathComponent) »\(key != nil ? ", chiffrés" : "")."
        load()
    }
}
