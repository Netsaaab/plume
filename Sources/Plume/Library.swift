import CryptoKit
import Foundation

/// Bibliothèque, rangée comme les matières : un dossier par cours, dans sa matière et son type,
/// avec l'enregistrement et la transcription au même endroit :
///
///     Plume/
///       Contrats spéciaux/CM/2026-12-03 — Séance 2 · Révocation du mandat/
///         cours.json            (tout le cours, pour Plume ; .enc s'il est chiffré)
///         enregistrement.m4a
///         transcription.txt     (lisible dans n'importe quelle app ; pas en mode chiffré)
///         mise en page.md
///       À ranger/…
///       Archives/2025-2026/…    (années archivées)
///       matieres.json
///
/// Sur le Mac par défaut, ou dans iCloud Drive / un autre dossier synchronisé (chiffré si demandé).
/// Avec le cloud, une copie de travail de l'audio reste aussi sur le Mac.
@MainActor
final class LibraryStore: ObservableObject {
    enum Location: String, CaseIterable, Identifiable {
        case local, icloud, custom
        var id: String { rawValue }
    }

    /// Cours de l'année en cours.
    @Published private(set) var sessions: [Session] = []
    /// Matières et dossiers de l'année en cours.
    @Published private(set) var subjects: [Subject] = []
    /// Années archivées.
    @Published private(set) var archivedSessions: [Session] = []
    @Published private(set) var archivedSubjects: [Subject] = []
    @Published var status = ""
    @Published private(set) var moving = false
    /// Fichiers chiffrés qu'on ne peut pas lire faute de code sur ce Mac.
    @Published private(set) var unreadable = 0

    let localRoot: URL
    private(set) var root: URL
    private(set) var location: Location
    private var key: SymmetricKey?
    private let io = DispatchQueue(label: "plume.bibliotheque", qos: .utility)
    private var pendingSave: [UUID: DispatchWorkItem] = [:]
    /// Dossier de chaque cours (sous `root`, ou sous `localRoot` en attendant le code).
    private var folders: [UUID: URL] = [:]
    /// Enregistrement rangé dans le dossier du cours, par nom de fichier audio.
    private var audioIndex: [String: URL] = [:]
    private var docWork: DispatchWorkItem?

    static let folderName = "Plume"
    static let oldFolderName = "Cours en sourdine"
    static let unfiledName = "À ranger"
    static let archivesName = "Archives"

    static var localRootURL: URL {
        if ProcessInfo.processInfo.environment["COURS_DEMO"] != nil {
            return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("plume-demo", isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static func iCloudDrive() -> URL? {
        let u = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func resolve(_ loc: Location, customPath: String?) -> URL? {
        switch loc {
        case .local: return localRootURL
        case .icloud: return iCloudDrive()?.appendingPathComponent(folderName, isDirectory: true)
        case .custom:
            guard let p = customPath, !p.isEmpty else { return nil }
            return URL(fileURLWithPath: p, isDirectory: true).appendingPathComponent(folderName, isDirectory: true)
        }
    }

    /// Anciennes versions : le dossier s'appelait « Cours en sourdine ».
    private static func renameOldFolder(_ new: URL?) {
        guard let new else { return }
        let fm = FileManager.default
        let old = new.deletingLastPathComponent().appendingPathComponent(oldFolderName, isDirectory: true)
        if fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: new.path) {
            try? fm.moveItem(at: old, to: new)
        }
    }

    init() {
        let d = UserDefaults.standard
        if ProcessInfo.processInfo.environment["COURS_DEMO"] == nil {
            Self.renameOldFolder(Self.localRootURL)
            if let s = d.string(forKey: Pref.storage), let loc = Location(rawValue: s), loc != .local {
                Self.renameOldFolder(Self.resolve(loc, customPath: d.string(forKey: Pref.storagePath)))
            }
        }
        localRoot = Self.localRootURL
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
        try? FileManager.default.createDirectory(at: workAudioDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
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

    /// Audio en cours d'enregistrement ou de transcription, et copie de travail quand les cours sont dans le cloud.
    private var workAudioDir: URL { localRoot.appendingPathComponent("audio", isDirectory: true) }
    private func subjectsURL(_ base: URL, enc: Bool) -> URL { base.appendingPathComponent(enc ? "matieres.json.enc" : "matieres.json") }

    /// Audio lisible sur ce Mac : dans le dossier du cours si la bibliothèque est sur le Mac, sinon la copie de travail.
    func audioURL(_ name: String) -> URL {
        if root == localRoot, let u = audioIndex[name], FileManager.default.fileExists(atPath: u.path) { return u }
        return workAudioDir.appendingPathComponent(name)
    }

    /// Dossier du cours dans le Finder (ou le cloud).
    func folderURL(of id: UUID) -> URL? { folders[id] }

    /// Nom de dossier sans caractères gênants.
    nonisolated static func clean(_ name: String, max: Int = 70) -> String {
        var t = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasPrefix(".") { t.removeFirst() }
        if t.count > max { t = String(t.prefix(max)).trimmingCharacters(in: .whitespaces) + "…" }
        return t.isEmpty ? "Sans titre" : t
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Matière › sous-dossiers, comme dans l'app.
    private func subjectComponents(_ id: UUID?) -> [String]? {
        guard var cur = subject(id) else { return nil }
        var names = [Self.clean(cur.name)]
        var guardCount = 0
        while let p = cur.parentID, let parent = subject(p), guardCount < 50 {
            names.insert(Self.clean(parent.name), at: 0)
            cur = parent
            guardCount += 1
        }
        return names
    }

    private func yearBase(_ base: URL, archive: String?) -> URL {
        guard let a = archive else { return base }
        return base.appendingPathComponent(Self.archivesName, isDirectory: true).appendingPathComponent(Self.clean(a), isDirectory: true)
    }

    /// Dossier où doit se trouver ce cours.
    private func targetFolder(_ s: Session, base: URL) -> URL {
        var dir = yearBase(base, archive: s.archive)
        for c in subjectComponents(s.subjectID) ?? [Self.unfiledName] { dir.appendPathComponent(c, isDirectory: true) }
        let name = "\(Self.dayFormat.string(from: s.when)) — \(Self.clean(s.title))"
        var candidate = dir.appendingPathComponent(name, isDirectory: true)
        var n = 2
        while folders.contains(where: { $0.key != s.id && $0.value.standardizedFileURL == candidate.standardizedFileURL }) {
            candidate = dir.appendingPathComponent("\(name) (\(n))", isDirectory: true)
            n += 1
        }
        return candidate
    }

    /// Dossiers des matières de l'année en cours et des années archivées.
    private func subjectFolders(_ base: URL) -> [URL] {
        (subjects + archivedSubjects).compactMap { subj in
            guard let comps = subjectComponents(subj.id) else { return nil }
            var u = yearBase(base, archive: subj.archive)
            for c in comps { u.appendPathComponent(c, isDirectory: true) }
            return u
        }
    }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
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
        var where_: [UUID: URL] = [:]
        var audio: [String: URL] = [:]
        var legacy: [Session] = []
        var locked = 0
        var waiting = false
        let fm = FileManager.default
        let bases = root == localRoot ? [root] : [root, localRoot]
        for base in bases {
            // ancien format : un dossier « sessions » à plat
            let old = base.appendingPathComponent("sessions", isDirectory: true)
            for f in (try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? [] {
                guard let data = readFile(f) else {
                    if f.pathExtension == "enc" { locked += 1 }
                    continue
                }
                if var s = try? decoder.decode(Session.self, from: data) {
                    if s.status == .running { s.status = .done }
                    s.analyzing = false
                    if let o = list[s.id], o.segments.count > s.segments.count { continue }
                    list[s.id] = s
                    legacy.append(s)
                }
            }
            // nouveau format : un dossier par cours
            guard let walker = fm.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let f as URL in walker {
                let name = f.lastPathComponent
                if name == "audio" || name == "sessions" || name == "calendriers" || name == "sauvegarde-ancien-format" {
                    walker.skipDescendants()
                    continue
                }
                if name == ".cours.json.icloud" || name == ".cours.json.enc.icloud" {
                    let real = f.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(7)))
                    try? fm.startDownloadingUbiquitousItem(at: real)
                    waiting = true
                    continue
                }
                guard name == "cours.json" || name == "cours.json.enc" else { continue }
                guard let data = readFile(f) else {
                    if name.hasSuffix(".enc") { locked += 1 }
                    continue
                }
                guard var s = try? decoder.decode(Session.self, from: data) else { continue }
                if s.status == .running { s.status = .done } // l'app s'est fermée pendant une transcription
                s.analyzing = false
                if let o = list[s.id], o.segments.count > s.segments.count, legacy.contains(where: { $0.id == s.id }) == false { continue }
                list[s.id] = s
                legacy.removeAll { $0.id == s.id }
                let dir = f.deletingLastPathComponent()
                if base == root || where_[s.id] == nil { where_[s.id] = dir }
                if let a = s.audioFile {
                    let ext = (a as NSString).pathExtension.isEmpty ? "m4a" : (a as NSString).pathExtension
                    for cand in ["enregistrement.\(ext)", "enregistrement.\(ext).enc"] {
                        let u = dir.appendingPathComponent(cand)
                        if fm.fileExists(atPath: u.path) || fm.fileExists(atPath: dir.appendingPathComponent("." + cand + ".icloud").path) {
                            if base == root { audio[a] = u }
                            break
                        }
                    }
                }
            }
        }
        let all = list.values.sorted { $0.when > $1.when }
        let subs = loadSubjects()
        subjects = subs.filter { $0.archive == nil }
        archivedSubjects = subs.filter { $0.archive != nil }
        sessions = all.filter { $0.archive == nil }
        archivedSessions = all.filter { $0.archive != nil }
        folders = where_
        audioIndex = audio
        unreadable = locked
        migrateFolders()
        mergeDuplicateFolders()
        if !legacy.isEmpty { migrateLegacy(legacy) }
        scheduleDocuments()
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

    /// Ancien format (un fichier par cours dans « sessions », l'audio dans « audio ») : chaque cours rejoint
    /// son dossier, avec son enregistrement. Une copie des anciens fichiers est gardée par précaution.
    private func migrateLegacy(_ list: [Session]) {
        let fm = FileManager.default
        let backup = localRoot.appendingPathComponent("sauvegarde-ancien-format", isDirectory: true)
        for base in Set([root, localRoot]) {
            let old = base.appendingPathComponent("sessions", isDirectory: true)
            guard fm.fileExists(atPath: old.path) else { continue }
            let dest = backup.appendingPathComponent(base == localRoot ? "sur ce Mac" : "cloud", isDirectory: true)
            try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for f in (try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? [] {
                let to = dest.appendingPathComponent(f.lastPathComponent)
                if !fm.fileExists(atPath: to.path) { try? fm.copyItem(at: f, to: to) }
            }
        }
        for s in list {
            write(s, now: true)
            if let a = s.audioFile { placeAudio(a, of: s.id, removeOld: true) }
        }
        let roots = Set([root, localRoot])
        let done = Set(list.map { $0.id.uuidString })
        io.async {
            for base in roots {
                let old = base.appendingPathComponent("sessions", isDirectory: true)
                // seuls les cours bien rangés quittent l'ancien dossier (les fichiers illisibles restent)
                for f in (try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? [] {
                    let id = f.lastPathComponent.components(separatedBy: ".").first ?? ""
                    if done.contains(id) { try? fm.removeItem(at: f) }
                }
                if ((try? fm.contentsOfDirectory(atPath: old.path)) ?? []).filter({ $0 != ".DS_Store" }).isEmpty {
                    try? fm.removeItem(at: old)
                }
            }
        }
        status = "Tes cours sont maintenant rangés dans des dossiers, par matière et par type."
    }

    func reloadIfShared() {
        if root != localRoot { load() }
    }

    // MARK: - Écriture

    func session(_ id: UUID) -> Session? {
        sessions.first { $0.id == id } ?? archivedSessions.first { $0.id == id }
    }

    /// Met à jour la liste tout de suite et écrit sur le disque (regroupé si `soon`).
    func save(_ s: Session, soon: Bool = false) {
        if s.archive == nil {
            archivedSessions.removeAll { $0.id == s.id }
            if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s } else { sessions.insert(s, at: 0) }
        } else {
            sessions.removeAll { $0.id == s.id }
            if let i = archivedSessions.firstIndex(where: { $0.id == s.id }) { archivedSessions[i] = s } else { archivedSessions.insert(s, at: 0) }
        }
        pendingSave[s.id]?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.write(s) }
        pendingSave[s.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (soon ? 2 : 0), execute: work)
    }

    /// Écrit le cours dans son dossier ; le déplace d'abord si sa matière, son type, son titre ou sa date ont changé.
    private func write(_ s: Session, now: Bool = false) {
        guard let data = try? encoder.encode(s) else { return }
        let base = writeRoot
        let k = base == localRoot ? nil : key
        let target = targetFolder(s, base: base)
        let current = folders[s.id]
        folders[s.id] = target
        if let a = s.audioFile, let old = audioIndex[a], let current, old.deletingLastPathComponent().standardizedFileURL == current.standardizedFileURL {
            audioIndex[a] = target.appendingPathComponent(old.lastPathComponent)
        }
        if !s.rewrites.isEmpty || current?.standardizedFileURL != target.standardizedFileURL { scheduleDocuments() }
        let text = k == nil ? Self.plainText(s, path: path(of: s.subjectID)) : nil
        let layout = k == nil ? s.rewrites.last.map { "# \(s.title)\n\n" + $0.text } : nil
        let keep = Set(subjectFolders(base).map(\.standardizedFileURL.path) + [base.standardizedFileURL.path])
        io.async {
            let fm = FileManager.default
            if let current, current.standardizedFileURL != target.standardizedFileURL, fm.fileExists(atPath: current.path) {
                try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: target.path) {
                    // le dossier existe déjà : on y déplace les fichiers un par un
                    for f in (try? fm.contentsOfDirectory(at: current, includingPropertiesForKeys: nil)) ?? [] {
                        let to = target.appendingPathComponent(f.lastPathComponent)
                        try? fm.removeItem(at: to)
                        try? fm.moveItem(at: f, to: to)
                    }
                    try? fm.removeItem(at: current)
                } else {
                    try? fm.moveItem(at: current, to: target)
                }
                Self.prune(current.deletingLastPathComponent(), keep: keep)
            }
            try? fm.createDirectory(at: target, withIntermediateDirectories: true)
            Self.writeVariant(data, dir: target, name: "cours.json", key: k)
            let txt = target.appendingPathComponent("transcription.txt")
            if let text { try? text.data(using: .utf8)?.write(to: txt, options: .atomic) } else { try? fm.removeItem(at: txt) }
            let md = target.appendingPathComponent("mise en page.md")
            if let layout { try? layout.data(using: .utf8)?.write(to: md, options: .atomic) } else { try? fm.removeItem(at: md) }
        }
    }

    /// Transcription lisible hors de Plume.
    nonisolated static func plainText(_ s: Session, path: String?) -> String {
        var out = "\(s.title)\n"
        out += [path ?? "À ranger", s.kind ?? "", DateFormatter.localizedString(from: s.when, dateStyle: .long, timeStyle: .short)]
            .filter { !$0.isEmpty }.joined(separator: " · ") + "\n\n"
        var lastBlock = -1
        for seg in s.segments {
            let block = Int(seg.start / 300)
            if block != lastBlock {
                let m = block * 5
                out += "\n[\(m / 60 > 0 ? "\(m / 60) h \(String(format: "%02d", m % 60))" : "\(m) min")]\n"
                lastBlock = block
            }
            out += seg.text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        }
        return out
    }

    /// Retire les dossiers vides laissés derrière (jamais ceux des matières, ni la racine).
    nonisolated private static func prune(_ dir: URL, keep: Set<String>) {
        let fm = FileManager.default
        var cur = dir
        for _ in 0..<12 {
            let p = cur.standardizedFileURL.path
            if keep.contains(p) { return }
            let items = ((try? fm.contentsOfDirectory(atPath: cur.path)) ?? []).filter { $0 != ".DS_Store" }
            guard items.isEmpty, fm.fileExists(atPath: cur.path) else { return }
            try? fm.removeItem(at: cur)
            cur = cur.deletingLastPathComponent()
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

    /// Replace tous les cours après un changement de matière (nom, dossier parent…).
    private func relocateAll() {
        for s in sessions + archivedSessions {
            let base = writeRoot
            if let cur = folders[s.id], cur.standardizedFileURL != targetFolder(s, base: base).standardizedFileURL {
                write(s)
            }
        }
    }

    func delete(_ s: Session) {
        if !s.rewrites.isEmpty { scheduleDocuments() }   // différé : le cours est déjà retiré quand le document est réécrit
        sessions.removeAll { $0.id == s.id }
        archivedSessions.removeAll { $0.id == s.id }
        pendingSave[s.id]?.cancel()
        let folder = folders.removeValue(forKey: s.id)
        let audio = s.audioFile
        if let a = audio { audioIndex.removeValue(forKey: a) }
        let work = workAudioDir
        let keep = Set(subjectFolders(writeRoot).map(\.standardizedFileURL.path) + [root.standardizedFileURL.path])
        io.async {
            let fm = FileManager.default
            if let folder {
                for n in ["cours.json", "cours.json.enc", "transcription.txt", "mise en page.md"] {
                    try? fm.removeItem(at: folder.appendingPathComponent(n))
                }
                for f in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                    where f.lastPathComponent.hasPrefix("enregistrement.") {
                    try? fm.removeItem(at: f)
                }
                Self.prune(folder, keep: keep)
            }
            if let a = audio { try? fm.removeItem(at: work.appendingPathComponent(a)) }
        }
    }

    /// Cours écrits sur le Mac en attendant le code : on les range dans le cloud.
    private func flushLocal() {
        guard root != localRoot, !needsCode else { return }
        let pending = folders.filter { $0.value.path.hasPrefix(localRoot.path + "/") }
        for (id, dir) in pending {
            guard let s = session(id) else { continue }
            folders.removeValue(forKey: id)
            write(s)
            if let a = s.audioFile { storeAudio(a) }
            let d = dir
            io.async { try? FileManager.default.removeItem(at: d) }
        }
        saveSubjects()
    }

    // MARK: - Audio

    /// Range l'enregistrement terminé dans le dossier du cours (chiffré dans le cloud si demandé).
    func storeAudio(_ name: String) {
        guard let s = (sessions + archivedSessions).first(where: { $0.audioFile == name }) else { return }
        placeAudio(name, of: s.id, removeOld: false)
    }

    private func placeAudio(_ name: String, of id: UUID, removeOld: Bool) {
        guard let s = session(id) else { return }
        let base = writeRoot
        let folder = folders[id] ?? targetFolder(s, base: base)
        folders[id] = folder
        let ext = (name as NSString).pathExtension.isEmpty ? "m4a" : (name as NSString).pathExtension
        let file = "enregistrement.\(ext)"
        let work = workAudioDir.appendingPathComponent(name)
        let k = base == localRoot ? nil : key
        let local = root == localRoot
        // en attente du code de chiffrement : l'audio reste dans le dossier de travail jusqu'au rangement
        if !local && base == localRoot { return }
        let oldCloud = [root.appendingPathComponent("audio/\(name)"), root.appendingPathComponent("audio/\(name).enc")]
        audioIndex[name] = folder.appendingPathComponent(k == nil ? file : file + ".enc")
        let cleanup = removeOld && !local
        io.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if local {
                // bibliothèque sur le Mac : l'enregistrement quitte le dossier de travail pour celui du cours
                let to = folder.appendingPathComponent(file)
                if fm.fileExists(atPath: work.path) {
                    try? fm.removeItem(at: to)
                    try? fm.moveItem(at: work, to: to)
                }
            } else if fm.fileExists(atPath: work.path) {
                if let data = try? Data(contentsOf: work) { Self.writeVariant(data, dir: folder, name: file, key: k) }
            } else if cleanup {
                // migration dans le cloud : l'ancienne copie rejoint le dossier du cours
                for (i, src) in oldCloud.enumerated() where fm.fileExists(atPath: src.path) {
                    let to = folder.appendingPathComponent(i == 0 ? file : file + ".enc")
                    try? fm.removeItem(at: to)
                    try? fm.moveItem(at: src, to: to)
                }
            }
            if cleanup { for src in oldCloud { try? fm.removeItem(at: src) } }
        }
    }

    /// Audio lisible sur ce Mac : récupéré depuis le cloud (et déchiffré) si besoin.
    func localAudio(_ name: String) async -> URL? {
        let here = audioURL(name)
        if FileManager.default.fileExists(atPath: here.path) { return here }
        guard root != localRoot else { return nil }
        let local = workAudioDir.appendingPathComponent(name)
        var candidates: [URL] = []
        if let u = audioIndex[name] {
            let plain = u.pathExtension == "enc" ? u.deletingPathExtension() : u
            candidates = [plain.appendingPathExtension("enc"), plain]
        }
        candidates += [root.appendingPathComponent("audio/\(name).enc"), root.appendingPathComponent("audio/\(name)")]
        let k = key
        let list = candidates
        return await Task.detached { () -> URL? in
            let fm = FileManager.default
            for candidate in list {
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

    // MARK: - Document de chaque dossier (les cours mis en page, l'un à la suite de l'autre)

    var keepsDocuments: Bool { UserDefaults.standard.object(forKey: Pref.courseDocument) as? Bool ?? true }

    /// Dossier d'une matière ou d'un sous-dossier, sur le disque.
    func folderDirectory(_ id: UUID) -> URL? {
        guard let subj = subject(id), let comps = subjectComponents(id) else { return nil }
        var u = yearBase(writeRoot, archive: subj.archive)
        for c in comps { u.appendPathComponent(c, isDirectory: true) }
        return u
    }

    func documentURL(for folderID: UUID?) -> URL? {
        guard let id = folderID else { return nil }
        return folderDirectory(id)?.appendingPathComponent(documentName(for: id))
    }

    private var docListURL: URL { localRoot.appendingPathComponent("documents.json") }

    func scheduleDocuments() {
        docWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.writeDocuments() }
        docWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    /// Réécrit le document de chaque dossier qui a des cours mis en page ; retire ceux qui n'ont plus lieu d'être.
    /// Jamais en clair dans un cloud chiffré.
    private func writeDocuments() {
        var jobs: [(URL, Data)] = []
        var now: [String] = []
        if keepsDocuments && key == nil {
            let ids = Set((sessions + archivedSessions).filter { !$0.rewrites.isEmpty }.compactMap(\.subjectID))
            for id in ids {
                guard let url = documentURL(for: id) else { continue }
                let doc = Self.buildDocument(title: path(of: id) ?? "Cours", courses: laidOutCourses(in: id))
                guard let data = RichText.docx(doc) else { continue }
                jobs.append((url, data))
                now.append(url.standardizedFileURL.path)
            }
        }
        let before = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: docListURL))) ?? []
        let stale = Set(before).subtracting(now)
        let keep = Set(subjectFolders(writeRoot).map(\.standardizedFileURL.path) + [root.standardizedFileURL.path])
        let list = docListURL
        io.async {
            let fm = FileManager.default
            for p in stale {
                try? fm.removeItem(atPath: p)
                Self.prune(URL(fileURLWithPath: p).deletingLastPathComponent(), keep: keep)
            }
            for (u, d) in jobs {
                try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: u, options: .atomic)
            }
            try? JSONEncoder().encode(now).write(to: list, options: .atomic)
        }
    }

    // MARK: - Archiver l'année

    /// Libellé proposé pour l'année qui se termine (« 2025-2026 »).
    static func currentYearLabel(_ d: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        let y = c.year ?? 2026
        return (c.month ?? 1) >= 8 ? "\(y)-\(y + 1)" : "\(y - 1)-\(y)"
    }

    var archiveLabels: [String] {
        Array(Set(archivedSessions.compactMap(\.archive) + archivedSubjects.compactMap(\.archive))).sorted(by: >)
    }

    /// Range toute l'année en cours dans « Archives/<année> » ; l'app repart de zéro.
    /// `keepSubjects` : on garde les mêmes matières (et sous-dossiers), vides, pour la nouvelle année.
    func archiveYear(_ label: String, keepSubjects: Bool) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return }
        let old = subjects
        var fresh: [Subject] = []
        if keepSubjects {
            var map: [UUID: UUID] = [:]
            for s in old { map[s.id] = UUID() }
            for s in old {
                var n = s
                n.id = map[s.id]!
                n.parentID = s.parentID.flatMap { map[$0] }
                n.archive = nil
                fresh.append(n)
            }
        }
        archivedSubjects += old.map { var s = $0; s.archive = label; return s }
        subjects = fresh
        saveSubjects()
        for var s in sessions {
            s.archive = label
            save(s)
        }
        status = "L'année \(label) est archivée : retrouve-la dans Mes cours › Années archivées."
    }

    /// Remet une année archivée dans l'année en cours (les matières de même nom sont réunies).
    func restoreYear(_ label: String) {
        for i in archivedSubjects.indices where archivedSubjects[i].archive == label { archivedSubjects[i].archive = nil }
        subjects += archivedSubjects.filter { $0.archive == nil }
        archivedSubjects.removeAll { $0.archive == nil }
        for var s in archivedSessions where s.archive == label {
            s.archive = nil
            save(s)
        }
        mergeDuplicateFolders()
        saveSubjects()
    }

    /// Matières d'une année archivée.
    func archivedRoots(_ label: String) -> [Subject] {
        archivedSubjects.filter { $0.archive == label && ($0.parentID == nil || subject($0.parentID) == nil) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Matières

    func subject(_ id: UUID?) -> Subject? {
        guard let id else { return nil }
        return subjects.first { $0.id == id } ?? archivedSubjects.first { $0.id == id }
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
        let list = subjects.contains { $0.id == id } ? subjects : archivedSubjects
        return list.filter { $0.parentID == id }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
        guard let data = try? encoder.encode(subjects + archivedSubjects) else { return }
        let base = writeRoot
        let k = base == localRoot ? nil : key
        let dirs = subjectFolders(base)
        io.async {
            Self.writeVariant(data, dir: base, name: "matieres.json", key: k)
            // un dossier par matière et sous-dossier, même vide, comme dans l'app
            for d in dirs { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        }
        relocateAll()
        scheduleDocuments()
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
        var audioFiles: [String: URL] = [:]
        for s in sessions + archivedSessions {
            if let a = s.audioFile, let u = await localAudio(a) { audioFiles[a] = u }
        }
        let oldRoot = root
        let oldFolders = folders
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
        let all = sessions + archivedSessions
        status = "Rangement de \(all.count) cours…"
        folders = [:]
        audioIndex = [:]
        var jobs: [(URL, Data, String?, String?, URL?, String)] = []
        for s in all {
            guard let data = try? encoder.encode(s) else { continue }
            let target = targetFolder(s, base: newRoot)
            folders[s.id] = target
            let ext = (s.audioFile.map { ($0 as NSString).pathExtension }).flatMap { $0.isEmpty ? nil : $0 } ?? "m4a"
            let audioName = "enregistrement.\(ext)"
            if let a = s.audioFile, audioFiles[a] != nil { audioIndex[a] = target.appendingPathComponent(k == nil ? audioName : audioName + ".enc") }
            jobs.append((target, data, k == nil ? Self.plainText(s, path: path(of: s.subjectID)) : nil,
                         k == nil ? s.rewrites.last.map { "# \(s.title)\n\n" + $0.text } : nil,
                         s.audioFile.flatMap { audioFiles[$0] }, audioName))
        }
        let subjectsData = try? encoder.encode(subjects + archivedSubjects)
        let dirs = subjectFolders(newRoot)
        let local = localRoot
        let work = workAudioDir
        let names = Dictionary(uniqueKeysWithValues: all.compactMap { s in s.audioFile.map { (s.id, $0) } })
        try await Task.detached {
            let fm = FileManager.default
            try fm.createDirectory(at: newRoot, withIntermediateDirectories: true)
            for dir in dirs { try? fm.createDirectory(at: dir, withIntermediateDirectories: true) }
            for (target, data, text, layout, audio, audioName) in jobs {
                try? fm.createDirectory(at: target, withIntermediateDirectories: true)
                Self.writeVariant(data, dir: target, name: "cours.json", key: k)
                if let text { try? text.data(using: .utf8)?.write(to: target.appendingPathComponent("transcription.txt"), options: .atomic) }
                if let layout { try? layout.data(using: .utf8)?.write(to: target.appendingPathComponent("mise en page.md"), options: .atomic) }
                if let audio, audio.standardizedFileURL != target.appendingPathComponent(audioName).standardizedFileURL,
                   let bytes = try? Data(contentsOf: audio) {
                    Self.writeVariant(bytes, dir: target, name: audioName, key: k)
                }
            }
            if let subjectsData { Self.writeVariant(subjectsData, dir: newRoot, name: "matieres.json", key: k) }
            guard oldRoot != newRoot else { return }
            // ancienne copie : les dossiers des cours, les matières et les fichiers de Plume
            for (id, dir) in oldFolders {
                if oldRoot == local, newRoot != local, let a = names[id] {
                    // on garde une copie de travail de l'audio sur le Mac
                    let rec = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.first { $0.lastPathComponent.hasPrefix("enregistrement.") && $0.pathExtension != "enc" }
                    if let rec, !fm.fileExists(atPath: work.appendingPathComponent(a).path) {
                        try? fm.moveItem(at: rec, to: work.appendingPathComponent(a))
                    }
                }
                for n in ["cours.json", "cours.json.enc", "transcription.txt", "mise en page.md"] { try? fm.removeItem(at: dir.appendingPathComponent(n)) }
                for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("enregistrement.") {
                    try? fm.removeItem(at: f)
                }
                Self.prune(dir, keep: [oldRoot.standardizedFileURL.path])
            }
            for n in ["matieres.json", "matieres.json.enc"] { try? fm.removeItem(at: oldRoot.appendingPathComponent(n)) }
            if oldRoot != local { try? fm.removeItem(at: oldRoot.appendingPathComponent("coffre.json")) }
            // dossiers de matières restés vides
            if let walker = fm.enumerator(at: oldRoot, includingPropertiesForKeys: nil) {
                var dirsToCheck: [URL] = []
                for case let f as URL in walker where (try? f.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    if ["audio", "calendriers", "sauvegarde-ancien-format"].contains(f.lastPathComponent) { walker.skipDescendants(); continue }
                    dirsToCheck.append(f)
                }
                for dir in dirsToCheck.sorted(by: { $0.path.count > $1.path.count }) {
                    let items = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0 != ".DS_Store" }
                    if items.isEmpty { try? fm.removeItem(at: dir) }
                }
            }
        }.value
        status = loc == .local ? "Tes cours sont rangés sur ce Mac uniquement."
            : "Tes cours sont rangés dans « \(newRoot.deletingLastPathComponent().lastPathComponent) »\(key != nil ? ", chiffrés" : "")."
        load()
    }
}
