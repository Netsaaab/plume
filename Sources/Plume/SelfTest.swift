import AVFoundation
import Speech

/// Vérifications automatiques de la reconnaissance vocale (sans interface).
enum SelfTest {
    final class Box: @unchecked Sendable {
        var code: Int32 = 0
        var texts: [String] = []
        let lock = NSLock()
        func add(_ t: String) { lock.lock(); texts.append(t); lock.unlock() }
    }

    static func run() {
        let args = CommandLine.arguments
        if args.contains("--selftest-ics") { icsTest(); exit(0) }
        if args.contains("--selftest-suggest") { suggestTest(); exit(0) }
        if args.contains("--selftest-vault") { vaultTest(); exit(0) }
        if args.contains("--selftest-detect") { detectTest(); exit(0) }
        if args.contains("--selftest-boost") { boostTest(); exit(0) }
        if args.contains("--selftest-study") { studyTest(); exit(0) }
        if args.contains("--selftest-library") { MainActor.assumeIsolated { libraryTest() }; exit(0) }
        let stream = args.contains("--selftest-stream")
        let fetch = args.contains("--selftest-fetch") || args.contains("--selftest-fetch-only")
        let fetchOnly = args.contains("--selftest-fetch-only")
        guard let i = args.firstIndex(where: { $0.hasPrefix("--selftest") }), i + 1 < args.count else {
            print("usage: --selftest <fichier> [langue] | --selftest-stream <fichier> [langue] [vitesse]")
            exit(2)
        }
        let arg = args[i + 1]
        let url = arg.hasPrefix("http") ? URL(string: arg)! : URL(fileURLWithPath: arg)
        let locale = i + 2 < args.count ? args[i + 2] : "fr-FR"
        let speed = i + 3 < args.count ? Double(args[i + 3]) ?? 1 : 1
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            let start = Date()
            do {
                print("Reconnaissance avancée disponible :", SpeechTranscriber.isAvailable)
                print("Langues (avancée) :", await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted().joined(separator: ", "))
                print("Langues (dictée) :", await DictationTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted().joined(separator: ", "))
                let t = Transcriber()
                t.onPiece = { p in
                    guard p.isFinal, !p.text.isEmpty else { return }
                    box.add(p.text)
                    print(String(format: "[%6.1f – %6.1f] ", p.start, p.end) + p.text)
                }
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-\(UUID().uuidString).m4a")
                if fetch {
                    let f = Fetcher(cookies: [], userAgent: "Mozilla/5.0 (Macintosh)", referer: nil)
                    let source: MediaSource = url.path.lowercased().hasSuffix(".m3u8") ? .hls(url) : .file(url)
                    let t0 = Date()
                    final class Last: @unchecked Sendable { var p = -1 }
                    let last = Last()
                    try await f.fetchAudio(source, to: tmp) { p, label in
                        let pc = Int(p * 10)
                        if pc != last.p { last.p = pc; print("  \(label) \(pc * 10) %") }
                    }
                    let dur = try await AVURLAsset(url: tmp).load(.duration).seconds
                    let size = (try? FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? Int) ?? 0
                    print(String(format: "Téléchargé : %.0f s d'audio (%.1f Mo) en %.1f s", dur, Double(size) / 1e6, Date().timeIntervalSince(t0)))
                    if fetchOnly {
                        print(dur > 5 ? "SELFTEST OK" : "ÉCHEC : audio trop court")
                        box.code = dur > 5 ? 0 : 1
                        sem.signal()
                        return
                    }
                    let t1 = Date()
                    try await t.transcribeFile(tmp, localeID: locale, startAt: 0) { _ in }
                    let el = Date().timeIntervalSince(t1)
                    print(String(format: "Transcription (1 moteur) : %.0f s d'audio en %.1f s (×%.0f)", dur, el, dur / max(el, 0.01)))
                    for parts in [2, 4] {
                        let par = Box()
                        let t2 = Date()
                        try await Transcriber.transcribeFileParallel(tmp, localeID: locale, startAt: 0, parts: parts,
                                                                     onPiece: { p in if p.isFinal { par.add(p.text) } },
                                                                     progress: { _ in }, engine: { _ in })
                        let el2 = Date().timeIntervalSince(t2)
                        let words = par.texts.joined(separator: " ").split(separator: " ").count
                        print(String(format: "Transcription (%d moteurs) : %.0f s d'audio en %.1f s (×%.0f), %d mots", parts, dur, el2, dur / max(el2, 0.01), words))
                    }
                } else {
                try await AudioExtractor.extract(from: url, to: tmp)
                if !stream {
                    try await t.transcribeFile(tmp, localeID: locale, startAt: 0) { _ in }
                } else {
                    // Simule la capture en direct : son lu ×speed sans correction de hauteur,
                    // puis remis à la bonne vitesse par Normalizer.
                    try await t.start(localeID: locale, volatile: true) { _ in }
                    let file = try AVAudioFile(forReading: tmp)
                    let fmt = file.processingFormat
                    let sped = AVAudioFormat(commonFormat: fmt.commonFormat, sampleRate: fmt.sampleRate * speed,
                                             channels: fmt.channelCount, interleaved: fmt.isInterleaved)!
                    let n = Normalizer()
                    while file.framePosition < file.length {
                        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096) else { break }
                        try file.read(into: buf, frameCount: 4096)
                        guard buf.frameLength > 0, let s = AVAudioPCMBuffer(pcmFormat: sped, frameCapacity: buf.frameLength) else { break }
                        s.frameLength = buf.frameLength
                        for c in 0..<Int(fmt.channelCount) {
                            memcpy(s.floatChannelData![c], buf.floatChannelData![c], Int(buf.frameLength) * 4)
                        }
                        if let out = n.convert(s, speed: speed) { t.feed(out) }
                    }
                    await t.finish()
                }
                }
                print("Moteur utilisé :", t.engineName)
                print(String(format: "Durée du test : %.1f s ; %d passages", Date().timeIntervalSince(start), box.texts.count))
                if box.texts.isEmpty {
                    print("ÉCHEC : aucun texte")
                    box.code = 1
                } else {
                    print("SELFTEST OK")
                }
            } catch {
                print("ÉCHEC :", error.localizedDescription, error)
                box.code = 1
            }
            sem.signal()
        }
        sem.wait()
        exit(box.code)
    }
}


// MARK: - Emploi du temps, analyse, chiffrement

extension SelfTest {
    static let sampleICS = """
    BEGIN:VCALENDAR\r
    VERSION:2.0\r
    BEGIN:VTIMEZONE\r
    TZID:Europe/Paris\r
    END:VTIMEZONE\r
    BEGIN:VEVENT\r
    UID:cm-societes@test\r
    DTSTART;TZID=Europe/Paris:20261104T090000\r
    DTEND;TZID=Europe/Paris:20261104T120000\r
    RRULE:FREQ=WEEKLY;UNTIL=20261231T000000Z;BYDAY=WE\r
    EXDATE;TZID=Europe/Paris:20261111T090000\r
    SUMMARY:CM Droit des sociétés - Amphi B\r
    LOCATION:Amphi B\r
    BEGIN:VALARM\r
    TRIGGER:-PT10M\r
    END:VALARM\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:cm-societes@test\r
    RECURRENCE-ID;TZID=Europe/Paris:20261118T090000\r
    DTSTART;TZID=Europe/Paris:20261118T100000\r
    DTEND;TZID=Europe/Paris:20261118T130000\r
    SUMMARY:CM Droit des sociétés (déplacé)\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:td-histoire@test\r
    DTSTART:20261203T120000Z\r
    DURATION:PT1H30M\r
    SUMMARY:TD Histoire du droit gr. 3\r
    LOCATION:Salle 12\\, bâtiment\r
     C\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:ferie@test\r
    DTSTART;VALUE=DATE:20261225\r
    SUMMARY:Noël\r
    END:VEVENT\r
    END:VCALENDAR\r
    """

    static func icsTest() {
        let events = ICSParser.parse(sampleICS.replacingOccurrences(of: "\\r", with: "\r"))
        print("VEVENT lus :", events.count)
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.timeZone = TimeZone(identifier: "Europe/Paris")
        f.dateFormat = "EEE d MMM HH:mm"
        let from = f.date(from: "lun. 2 nov. 00:00") ?? Date(timeIntervalSince1970: 1_793_000_000)
        let a = ISO8601DateFormatter().date(from: "2026-11-01T00:00:00Z")!
        let b = ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!
        _ = from
        var all: [(Date, String)] = []
        for e in events {
            for o in e.occurrences(from: a, to: b) {
                all.append((o.start, "\(f.string(from: o.start)) → \(f.string(from: o.end))  \(e.summary)  [\(e.location)]"))
            }
        }
        for line in all.sorted(by: { $0.0 < $1.0 }) { print(line.1) }
        let cm = all.filter { $0.1.contains("CM Droit des sociétés") }.count
        let ok = cm == 8 && all.contains { $0.1.contains("déplacé") } && all.contains { $0.1.contains("TD Histoire") } && !all.contains { $0.1.contains("Noël") }
        print("Occurrences du CM :", cm, "(attendu 8 : 9 mercredis − 1 exception, dont 1 déplacé)")
        let ev = CourseEvent(id: "x", title: "TD Histoire du droit gr. 3", start: a, end: b)
        print("Type :", ev.kind ?? "?", "· matière devinée :", ev.subjectGuess)
        print(ok ? "ICS OK" : "ICS ÉCHEC")
    }

    static func suggestTest() {
        print("Modèle :", Analyzer.modelStatus)
        let text = """
        Bonjour à tous. Aujourd'hui nous étudions les conventions réglementées. Les conventions réglementées sont \
        celles conclues entre la société et l'un de ses dirigeants. Le conseil d'administration doit autoriser les \
        conventions réglementées au préalable. L'intéressé ne prend pas part au vote. Sans autorisation, la convention \
        peut être annulée si elle a eu des conséquences dommageables pour la société. L'action en nullité se prescrit \
        par trois ans. Les conventions libres, elles, portent sur des opérations courantes conclues à des conditions \
        normales. Le commissaire aux comptes présente un rapport spécial sur les conventions réglementées à l'assemblée \
        générale. Le conseil d'administration doit motiver son autorisation. Retenez bien la différence entre conventions \
        réglementées et conventions libres, et le rôle du conseil d'administration.
        """
        var s = Session(title: "enregistrement-02-12", source: .file)
        s.segments = [Segment(start: 0, end: 60, text: text)]
        s.duration = 3 * 3600
        s.recordedAt = ISO8601DateFormatter().date(from: "2026-12-02T08:05:00Z")
        var subj = Subject(name: "Droit des sociétés", colorHex: "#3b82f6")
        subj.keywords = ["DSoc"]
        let hist = Subject(name: "Histoire du droit", colorHex: "#f97316")
        var prev = Session(title: "Séance 6 · le conseil d'administration", source: .file)
        prev.subjectID = subj.id
        prev.kind = "CM"
        prev.recordedAt = ISO8601DateFormatter().date(from: "2026-11-25T08:00:00Z")
        let event = CourseEvent(id: "ics|cm|1", title: "CM Droit des sociétés - Amphi B",
                                start: ISO8601DateFormatter().date(from: "2026-12-02T08:00:00Z")!,
                                end: ISO8601DateFormatter().date(from: "2026-12-02T11:00:00Z")!)
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        let course = s, societes = subj, previous = prev
        Task.detached {
            let cases: [(String, CourseEvent?)] = [("avec emploi du temps", event), ("sans emploi du temps", nil)]
            for (label, ev) in cases {
                let sug = await Analyzer.suggest(for: course, subjects: [societes, hist], others: [previous], event: ev)
                print("— \(label) —")
                print("Nom :", sug.title)
                print("Matière :", sug.subjectID == societes.id ? societes.name : sug.subjectID == hist.id ? hist.name : (sug.newSubjectName ?? "aucune"))
                print("Type :", sug.kind, "· modèle :", sug.byModel)
                for r in sug.reasons { print("  ·", r.text) }
                if sug.subjectID == societes.id && sug.title.hasPrefix("Séance 2") { box.add("ok") }
            }
            let nouveau = await Analyzer.suggest(for: course, subjects: [], others: [], event: event)
            print("— sans matières —\nNom :", nouveau.title, "· nouvelle matière :", nouveau.newSubjectName ?? "aucune")
            if nouveau.newSubjectName == "Droit des sociétés" { box.add("ok") }
            sem.signal()
        }
        sem.wait()
        print(box.texts.count == 3 ? "ANALYSE OK" : "ANALYSE ÉCHEC (\(box.texts.count)/3)")
    }

    static func vaultTest() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coffre-\(UUID().uuidString)")
        do {
            try Vault.unlock(code: "un code de test", root: dir)
            guard let k = Vault.key else { print("COFFRE ÉCHEC (clé absente du trousseau)"); return }
            let sealed = try Vault.seal(Data("Bonjour".utf8), key: k)
            let back = try Vault.open(sealed, key: k)
            var wrong = false
            do { try Vault.unlock(code: "mauvais code", root: dir) } catch { wrong = true }
            print("Déchiffré :", String(data: back, encoding: .utf8) ?? "?", "· mauvais code refusé :", wrong)
            Vault.clearKey()
            print(String(data: back, encoding: .utf8) == "Bonjour" && wrong ? "COFFRE OK" : "COFFRE ÉCHEC")
        } catch {
            print("COFFRE ÉCHEC :", error.localizedDescription)
        }
    }
}


extension SelfTest {
    static func detectTest() {
        let titles: [(String, Int)] = [
            ("CM - DROIT DES SOCIETES - L3 Droit - Amphi B", 3), ("TD Droit des sociétés gr. 3", 2),
            ("L3 DROIT - Droit civil - TD gr. 2", 2), ("Histoire du droit (CM) - M. Durand", 3),
            ("Dentiste", 1), ("Anglais juridique - Salle 4", 2), ("UE5 DROIT FISCAL", 2), ("Cours de Droit administratif", 2),
        ]
        var events: [CourseEvent] = []
        var d = Date()
        for (t, n) in titles {
            for i in 0..<n {
                d = d.addingTimeInterval(86400)
                events.append(CourseEvent(id: "\(t)\(i)", title: t, start: d, end: d.addingTimeInterval(5400)))
            }
        }
        for (t, _) in titles { print(t, "→", CourseEvent.subjectName(from: t)) }
        let found = SubjectDetector.detect(events, existing: [Subject(name: "Anglais juridique", colorHex: "#3b82f6")])
        print("— matières trouvées —")
        for f in found { print(f.selected ? "[x]" : "[ ]", f.name, "·", f.detail) }
        let keys = Set(found.map { Words.norm($0.name) })
        let ok = keys == ["droit des societes", "droit civil", "histoire du droit", "droit fiscal", "droit administratif"]
        print(ok ? "DÉTECTION OK" : "DÉTECTION ÉCHEC")
    }

    /// Amplification du micro : une voix faible est montée, une voix forte laissée telle quelle, jamais de saturation.
    static func boostTest() {
        func run(_ amp: Float, _ mode: String) -> (Float, Float) {
            let b = MicBoost(mode: mode)
            let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
            var outRMS: Float = 0, peak: Float = 0
            for k in 0..<80 {
                let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096)!
                buf.frameLength = 4096
                let p = buf.floatChannelData![0]
                for i in 0..<4096 { p[i] = amp * sinf(Float(k * 4096 + i) * 2 * .pi * 220 / 48000) }
                _ = b.process(buf)
                if k == 79 {
                    var s: Float = 0
                    for i in 0..<4096 { s += p[i] * p[i]; peak = max(peak, abs(p[i])) }
                    outRMS = (s / 4096).squareRoot()
                }
            }
            return (outRMS / (amp / Float(2).squareRoot()), peak)
        }
        let quiet = run(0.01, "auto"), loud = run(0.3, "auto"), off = run(0.01, "off"), strong = run(0.006, "strong"), hot = run(0.95, "strong")
        print("faible auto ×\(quiet.0)  fort ×\(loud.0)  désactivé ×\(off.0)  très faible fort ×\(strong.0)  crête signal saturé \(hot.1)")
        let ok = quiet.0 > 4 && quiet.0 < 5.2 && abs(loud.0 - 1) < 0.02 && abs(off.0 - 1) < 0.02 && strong.0 > 10 && hot.1 <= 1.0
        print(ok ? "AMPLIFICATION OK" : "AMPLIFICATION ÉCHEC")
    }

    /// Lecture des réponses des IA : fiches, quiz, notes, plan, nettoyage des parties.
    static func studyTest() {
        var fails: [String] = []
        let cardsJSON = """
        Voici tes fiches :
        ```json
        [{"recto": "Qu'est-ce qu'une SA ?", "verso": "Une société anonyme."}, {"question": "Délai ?", "reponse": "Trois ans."},
         {"recto": "Qu'est-ce qu'une SA ?", "verso": "doublon"}]
        ```
        """
        let c = StudyMaker.parse(.cards, cardsJSON).0
        if c.count != 3 { fails.append("fiches lues : \(c.count)") }
        let quizJSON = """
        [{"question": "Qui autorise ?", "bonne": "Le conseil", "mauvaises": ["L'assemblée", "Le juge", "Le conseil"], "explication": "Art. L. 225-38"},
         {"question": "Combien ?", "choix": ["un", "deux", "trois"], "reponse": "C", "explication": ""},
         {"question": "Index ?", "options": ["a", "b"], "answer": 1}]
        """
        let q = StudyMaker.parse(.quiz, quizJSON).1
        if q.count != 3 { fails.append("questions lues : \(q.count)") }
        if let f = q.first {
            if f.choices.count != 3 || f.choices[f.answer] != "Le conseil" { fails.append("question 1 : \(f.choices) \(f.answer)") }
        }
        if q.count > 1, q[1].choices[q[1].answer] != "trois" { fails.append("question 2 : \(q[1].choices) \(q[1].answer)") }
        if q.count > 2, q[2].choices[q[2].answer] != "b" { fails.append("question 3") }
        let wrapped = StudyMaker.parse(.cards, "{\"fiches\": [{\"recto\": \"A\", \"verso\": \"B\"}]}").0
        if wrapped.count != 1 { fails.append("objet englobant") }

        let n = Digest.parseNote("THÈME : Les conventions libres\n- point un\n* point deux\n\nautre point")
        if n.topic != "Les conventions libres" || n.text.components(separatedBy: "\n").count != 3 { fails.append("note : \(n)") }
        let (t, firsts) = Digest.parseOutline("TITRE : Les conventions réglementées\n1 | Notion\n4 | Procédure\n**9** | Sanctions", fallbackTitle: "x")
        if t != "Les conventions réglementées" || firsts.map(\.0) != [1, 4, 9] { fails.append("plan lu : \(t) \(firsts)") }
        let notes = (0..<12).map { Digest.Note(topic: "thème \($0)", text: "- p") }
        let o = Digest.makeOutline(firsts, count: 12, title: t, notes: notes)
        if o.sections.map(\.range) != [0..<3, 3..<8, 8..<12] { fails.append("sections : \(o.sections.map(\.range))") }
        let o2 = Digest.makeOutline([(3, "Seule")], count: 12, title: t, notes: notes)
        if o2.sections.count < 2 || o2.sections.first?.range.lowerBound != 0 || o2.sections.last?.range.upperBound != 12 { fails.append("plan de secours") }
        let o3 = Digest.makeOutline([(5, "B"), (1, "A"), (5, "doublon"), (40, "C")], count: 12, title: t, notes: notes)
        if o3.sections.map(\.range) != [0..<4, 4..<11, 11..<12] { fails.append("plan désordonné : \(o3.sections.map(\.range))") }
        let cleaned = Digest.cleanSection("## Procédure\nTexte.\n# Titre\n## Sous-partie\nSuite.", sectionTitle: "Procédure")
        if cleaned != "Texte.\n### Sous-partie\nSuite." { fails.append("nettoyage : \(cleaned.debugDescription)") }
        // mises à jour : lecture de la fiche de version GitHub
        let rel: [String: Any] = ["tag_name": "build-42", "html_url": "https://github.com/x/y/releases/tag/build-42",
                                  "assets": [["name": "autre.zip", "browser_download_url": "https://github.com/a"],
                                             ["name": "Plume.zip", "browser_download_url": "https://github.com/Netsaaab/plume/releases/download/build-42/Plume.zip",
                                              "digest": "sha256:abc"]]]
        if let r = Updater.parse(rel) {
            if r.build != 42 || r.digest != "sha256:abc" || !r.zip.path.hasSuffix("Plume.zip") { fails.append("version lue : \(r)") }
        } else { fails.append("version non lue") }
        if Updater.parse(["tag_name": "v1", "assets": []]) != nil { fails.append("étiquette inconnue acceptée") }
        let evil: [String: Any] = ["tag_name": "build-43", "assets": [["name": "Plume.zip", "browser_download_url": "https://exemple.com/Plume.zip"]]]
        if Updater.parse(evil) != nil { fails.append("adresse hors GitHub acceptée") }
        let b = Digest.batches(["aaaa", "bbbb", "cccc"], limit: 9)
        if b != ["aaaa\nbbbb", "cccc"] { fails.append("paquets : \(b)") }

        print(fails.isEmpty ? "RÉVISION OK" : "RÉVISION ÉCHEC\n" + fails.joined(separator: "\n"))
    }

    /// Rangement des fichiers : migration de l'ancien format, dossiers matière › type › cours,
    /// renommage, archivage de l'année, suppression.
    @MainActor static func libraryTest() {
        setenv("COURS_DEMO", "library", 1)
        let fm = FileManager.default
        let root = LibraryStore.localRootURL
        try? fm.removeItem(at: root)
        var fails: [String] = []
        func wait(_ t: Double = 1.5) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
        func exists(_ rel: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(rel).path) }
        func list(_ rel: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(rel).path)) ?? []).sorted() }

        // 1. ancien format
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        var matiere = Subject(name: "Contrats spéciaux", colorHex: "#22c55e")
        var cm = Subject(name: "CM", colorHex: "#22c55e", icon: "folder")
        cm.parentID = matiere.id
        var s = Session(title: "Séance 2 · Révocation du mandat", source: .mic)
        let day = ISO8601DateFormatter().date(from: "2026-12-03T10:00:00Z")!
        s.created = day
        s.recordedAt = day
        s.subjectID = cm.id
        s.kind = "CM"
        s.audioFile = s.id.uuidString + ".m4a"
        s.segments = [Segment(start: 0, end: 30, text: "Le mandat est un contrat."), Segment(start: 320, end: 340, text: "Révocation ad nutum.")]
        try? fm.createDirectory(at: root.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("audio"), withIntermediateDirectories: true)
        try? enc.encode(s).write(to: root.appendingPathComponent("sessions/\(s.id.uuidString).json"))
        try? Data("audio".utf8).write(to: root.appendingPathComponent("audio/\(s.audioFile!)"))
        try? enc.encode([matiere, cm]).write(to: root.appendingPathComponent("matieres.json"))

        let lib = LibraryStore()
        wait()
        let course = "Contrats spéciaux/CM/2026-12-03 — Séance 2 · Révocation du mandat"
        for f in ["cours.json", "enregistrement.m4a", "transcription.txt"] where !exists("\(course)/\(f)") {
            fails.append("migration : \(f) absent (\(list("Contrats spéciaux/CM")))")
        }
        if exists("sessions") { fails.append("ancien dossier sessions encore là") }
        if !exists("sauvegarde-ancien-format") { fails.append("pas de sauvegarde de l'ancien format") }
        if lib.audioURL(s.audioFile!).path != root.appendingPathComponent("\(course)/enregistrement.m4a").path {
            fails.append("audio introuvable : \(lib.audioURL(s.audioFile!).path)")
        }
        if let t = try? String(contentsOf: root.appendingPathComponent("\(course)/transcription.txt"), encoding: .utf8), !t.contains("Révocation ad nutum") {
            fails.append("transcription.txt incomplète")
        }

        // 2. renommer la matière : le dossier suit
        matiere.name = "Droit des contrats spéciaux"
        lib.saveSubject(matiere)
        wait()
        if !exists("Droit des contrats spéciaux/CM/2026-12-03 — Séance 2 · Révocation du mandat/enregistrement.m4a") {
            fails.append("renommage de la matière : \(list(""))")
        }
        if exists("Contrats spéciaux/CM/2026-12-03 — Séance 2 · Révocation du mandat") { fails.append("ancien dossier resté") }

        // 3. renommer le cours
        if var cur = lib.session(s.id) {
            cur.title = "Séance 2 · La révocation"
            lib.save(cur)
        }
        wait()
        if !exists("Droit des contrats spéciaux/CM/2026-12-03 — Séance 2 · La révocation/cours.json") {
            fails.append("renommage du cours : \(list("Droit des contrats spéciaux/CM"))")
        }

        // 4. archiver l'année, en gardant les matières
        lib.archiveYear("2025-2026", keepSubjects: true)
        wait()
        if !lib.sessions.isEmpty || lib.archivedSessions.count != 1 { fails.append("archivage : \(lib.sessions.count) cours restés") }
        if lib.roots.map(\.name) != ["Droit des contrats spéciaux"] { fails.append("matières gardées : \(lib.roots.map(\.name))") }
        if !exists("Archives/2025-2026/Droit des contrats spéciaux/CM/2026-12-03 — Séance 2 · La révocation/enregistrement.m4a") {
            fails.append("archive : \(list("Archives/2025-2026"))")
        }
        if !exists("Droit des contrats spéciaux/CM") { fails.append("dossiers de la nouvelle année absents") }
        if lib.archiveLabels != ["2025-2026"] { fails.append("années : \(lib.archiveLabels)") }

        // 5. rouvrir l'archive et relancer : tout est relu
        let again = LibraryStore()
        wait(0.5)
        if again.archivedSessions.count != 1 || again.sessions.count != 0 { fails.append("relecture : \(again.sessions.count)/\(again.archivedSessions.count)") }

        // 6. remettre l'année
        lib.restoreYear("2025-2026")
        wait()
        if lib.sessions.count != 1 || lib.roots.count != 1 { fails.append("restauration : \(lib.sessions.count) cours, \(lib.roots.count) matières") }
        if !exists("Droit des contrats spéciaux/CM/2026-12-03 — Séance 2 · La révocation/cours.json") {
            fails.append("restauration du dossier : \(list("Droit des contrats spéciaux/CM"))")
        }

        // 7. supprimer
        if let cur = lib.session(s.id) { lib.delete(cur) }
        wait()
        if exists("Droit des contrats spéciaux/CM/2026-12-03 — Séance 2 · La révocation") { fails.append("suppression : dossier resté") }
        if !exists("Droit des contrats spéciaux/CM") { fails.append("suppression : dossier de matière retiré") }

        try? fm.removeItem(at: root)
        print(fails.isEmpty ? "RANGEMENT OK" : "RANGEMENT ÉCHEC\n" + fails.joined(separator: "\n"))
    }
}
