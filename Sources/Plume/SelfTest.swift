import AppKit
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
        if args.contains("--selftest-study") { planTest(); exit(0) }
        if args.contains("--selftest-documents") { MainActor.assumeIsolated { documentsTest() }; exit(0) }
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

    /// Amplification du micro, sur des voix simulées (syllabes, pauses, bruit de salle) :
    /// une voix lointaine est ramenée au bon niveau, une voix proche laissée telle quelle, le gain ne bouge pas
    /// pendant les pauses, un cri ne sature pas, un grondement grave ne trompe pas la mesure.
    static func boostTest() {
        let rate = 48000.0
        let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        var seed: UInt32 = 12345
        func rnd() -> Float { seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / Float(1 << 24) * 2 - 1 }
        // voix : harmoniques de 150 Hz, syllabes de 0,17 s toutes les 0,25 s, pause de 0,6 s toutes les 3 s
        func env(_ t: Double) -> Bool { let inBlock = t.truncatingRemainder(dividingBy: 3); return inBlock < 2.4 && inBlock.truncatingRemainder(dividingBy: 0.25) < 0.17 }
        func voice(_ t: Double) -> Float {
            var v: Float = 0
            for h in 1...15 { v += sinf(Float(2 * Double.pi * 150 * Double(h) * t)) / Float(h) }
            return v / 1.257   // RMS ≈ 0,707, comme une sinusoïde d'amplitude 1
        }
        struct Run { var outVoiceRMS: Float; var peak: Float; var gain: Float; var gains: [Float] }
        // segments : (durée, amplitude de la voix (0 = silence), bruit, grondement à 40 Hz)
        func run(_ b: MicBoost, _ segs: [(Double, Float, Float, Float)], measureLast: Double = 2) -> Run {
            var t = 0.0
            let total = segs.reduce(0) { $0 + $1.0 }
            var s2: Float = 0, cnt = 0, peak: Float = 0
            var gains: [Float] = []
            for (dur, amp, noise, rumble) in segs {
                let end = t + dur
                while t < end - 1e-9 {
                    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096)!
                    buf.frameLength = 4096
                    let p = buf.floatChannelData![0]
                    var on = [Bool](repeating: false, count: 4096)
                    for i in 0..<4096 {
                        let ti = t + Double(i) / rate
                        on[i] = amp > 0 && env(ti)
                        p[i] = (on[i] ? amp * voice(ti) : 0) + noise * rnd() + rumble * sinf(Float(2 * Double.pi * 40 * ti))
                    }
                    b.process(buf)
                    for i in 0..<4096 {
                        peak = max(peak, abs(p[i]))
                        if on[i] && t + Double(i) / rate > total - measureLast { s2 += p[i] * p[i]; cnt += 1 }
                    }
                    gains.append(b.gain)
                    t += 4096 / rate
                }
            }
            return Run(outVoiceRMS: cnt > 0 ? (s2 / Float(cnt)).squareRoot() : 0, peak: peak, gain: b.gain, gains: gains)
        }
        var fails: [String] = []
        func db(_ x: Float) -> String { String(format: "%.1f dB", 20 * log10(max(x, 1e-6))) }

        // 1. voix lointaine (fond d'amphi) avec ventilation
        let far = run(MicBoost(), [(12, 0.01, 0.0015, 0)])
        print("voix lointaine → voix en sortie \(db(far.outVoiceRMS)), gain ×\(far.gain)")
        if far.outVoiceRMS < 0.06 || far.outVoiceRMS > 0.18 { fails.append("voix lointaine mal ramenée") }
        // les premières secondes : déjà bien montée au bout de 3 s
        let at3 = far.gains[Int(3 * rate / 4096)]
        print("  gain après 3 s : ×\(at3)")
        if at3 < 5 { fails.append("montée trop lente au début (×\(at3))") }

        // 2. voix proche et forte : rien ne change
        let near = run(MicBoost(), [(8, 0.3, 0.002, 0)])
        print("voix proche → gain ×\(near.gain), crête \(near.peak)")
        if near.gain > 1.05 { fails.append("voix proche amplifiée") }

        // 3. voix très lointaine : gain au plafond
        let tiny = run(MicBoost(), [(15, 0.002, 0.0003, 0)])
        print("voix très lointaine → gain ×\(tiny.gain), voix en sortie \(db(tiny.outVoiceRMS))")
        if tiny.gain < 20 { fails.append("voix très lointaine pas assez amplifiée") }

        // 4. pause de 6 s (bruit de salle seul) : le gain ne doit pas bouger
        let b4 = MicBoost()
        let before = run(b4, [(10, 0.01, 0.0015, 0)]).gain
        let pause = run(b4, [(6, 0, 0.0015, 0)])
        let drift = pause.gains.map { abs($0 - before) / before }.max() ?? 0
        print("pause de 6 s → gain ×\(before) puis ×\(pause.gain) (écart max \(Int(drift * 100)) %)")
        if drift > 0.1 { fails.append("le gain bouge pendant la pause") }

        // 5. le prof se rapproche du micro ou parle fort d'un coup : pas de saturation, gain vite redescendu
        let b5 = MicBoost()
        _ = run(b5, [(10, 0.01, 0.0015, 0)])
        let shout = run(b5, [(3, 0.3, 0.0015, 0)], measureLast: 2)
        let after1s = shout.gains[Int(1 * rate / 4096)]
        print("voix soudain forte → crête \(shout.peak), gain après 1 s ×\(after1s), voix en sortie \(db(shout.outVoiceRMS))")
        if shout.peak > 1.0 { fails.append("saturation") }
        if after1s > 1.5 { fails.append("gain trop lent à redescendre") }

        // 6. grondement grave (ventilation, vidéoprojecteur) très fort : la voix est quand même ramenée
        let rumble = run(MicBoost(), [(12, 0.01, 0.0015, 0.2)])
        print("grondement + voix lointaine → voix en sortie \(db(rumble.outVoiceRMS)), gain ×\(rumble.gain), crête \(rumble.peak)")
        if rumble.outVoiceRMS < 0.05 || rumble.peak > 1.0 { fails.append("grondement : voix pas ramenée ou saturation") }

        // 7. bruit de salle seul, sans voix : pas d'amplification
        let noiseOnly = run(MicBoost(), [(10, 0, 0.01, 0)])
        print("bruit seul → gain ×\(noiseOnly.gain)")
        if noiseOnly.gain > 1.1 { fails.append("bruit amplifié sans voix") }

        // 8. signal saturé : jamais au-delà de 1
        let hot = run(MicBoost(), [(3, 1.3, 0, 0)])
        if hot.peak > 1.0 { fails.append("crête > 1 sur signal saturé") }

        // 9. filtre Plume : bruit de fond retiré, voix (son de 1 kHz par bouffées) conservée
        do {
            let r = 48000.0
            let d = Denoiser(sampleRate: r)
            let fmt = AVAudioFormat(standardFormatWithSampleRate: r, channels: 1)!
            var t = 0.0
            var noiseIn: Float = 0, noiseOut: Float = 0, toneOut: Float = 0, cnt1 = 0, cnt2 = 0
            while t < 8 {
                let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096)!
                b.frameLength = 4096
                let p = b.floatChannelData![0]
                var src = [Float](repeating: 0, count: 4096)
                for i in 0..<4096 {
                    let tt = t + Double(i) / r
                    let tone: Float = tt >= 5 && tt.truncatingRemainder(dividingBy: 0.5) < 0.35 ? 0.05 * Float(sin(2 * Double.pi * 1000 * tt)) : 0
                    src[i] = 0.01 * rnd() + tone
                    p[i] = src[i]
                }
                d.process(b)
                for i in 0..<4096 {
                    let tt = t + Double(i) / r - 0.05   // décalage du filtre
                    if tt > 3.5 && tt < 4.8 { noiseIn += src[i] * src[i]; noiseOut += p[i] * p[i]; cnt1 += 1 }
                    if tt > 5.5 && tt < 7.5 && tt.truncatingRemainder(dividingBy: 0.5) > 0.05 && tt.truncatingRemainder(dividingBy: 0.5) < 0.3 { toneOut += p[i] * p[i]; cnt2 += 1 }
                }
                t += 4096 / r
            }
            let nIn = (noiseIn / Float(max(cnt1, 1))).squareRoot(), nOut = (noiseOut / Float(max(cnt1, 1))).squareRoot()
            let tOut = (toneOut / Float(max(cnt2, 1))).squareRoot()
            let clean = Float(0.05 / 2.0.squareRoot())
            print("filtre Plume → bruit \(db(nIn)) → \(db(nOut)) ; voix \(db(clean)) → \(db(tOut))")
            if nOut > nIn * 0.4 { fails.append("filtre : bruit pas assez réduit") }
            if tOut < clean * 0.7 || tOut > clean * 1.3 { fails.append("filtre : voix abîmée") }
        }

        print(fails.isEmpty ? "AMPLIFICATION OK" : "AMPLIFICATION ÉCHEC : \(fails.joined(separator: " ; "))")
    }

    /// Lecture des réponses des IA : fiches, quiz, notes, plan, nettoyage des parties.
    static func planTest() {
        var fails: [String] = []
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

        print(fails.isEmpty ? "PLAN OK" : "PLAN ÉCHEC\n" + fails.joined(separator: "\n"))
    }

    /// Lecture des documents importés : titres et paragraphes, pour chaque format courant.
    static func documentsTest() {
        var fails: [String] = []
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plume-doc-test", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = NSMutableAttributedString()
        func add(_ t: String, _ size: CGFloat, bold: Bool) {
            let f = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
            a.append(NSAttributedString(string: t + "\n", attributes: [.font: f]))
        }
        add("I. La vente", 18, bold: true)
        add("A. La formation du contrat", 14, bold: true)
        add("La vente est parfaite entre les parties dès qu'il y a accord sur la chose et sur le prix, même si la chose n'a pas encore été livrée ni le prix payé. Le transfert de propriété a lieu au même moment, sauf clause contraire.", 11, bold: false)
        add("B. Les obligations du vendeur", 14, bold: true)
        add("Le vendeur doit délivrer la chose et en garantir la possession paisible ainsi que les défauts cachés.", 11, bold: false)
        func check(_ name: String, _ r: DocReader.Result) {
            let heads = r.blocks.filter { $0.level > 0 }
            let paras = r.blocks.filter { $0.level == 0 }
            print("  \(name) :", r.blocks.map { "[\($0.level)] \($0.text.prefix(40))" }.joined(separator: " | "))
            if heads.first?.text != "I. La vente" || heads.first?.level != 1 { fails.append("\(name) : premier titre \(heads.first.map { "\($0)" } ?? "absent")") }
            if !heads.contains(where: { $0.text.hasPrefix("A. La formation") && $0.level == 2 }) { fails.append("\(name) : titre A") }
            if paras.count != 2 { fails.append("\(name) : \(paras.count) paragraphes au lieu de 2") }
        }
        let rng = NSRange(location: 0, length: a.length)
        let files: [(String, Data?)] = [
            ("cours.rtf", try? a.data(from: rng, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])),
            ("cours.docx", try? a.data(from: rng, documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])),
            ("cours.odt", try? a.data(from: rng, documentAttributes: [.documentType: NSAttributedString.DocumentType.openDocument])),
            ("cours.html", try? a.data(from: rng, documentAttributes: [.documentType: NSAttributedString.DocumentType.html])),
            ("cours.md", "# I. La vente\n\n## A. La formation du contrat\n\nLa vente est parfaite\nentre les parties.\n\n## B. Les obligations du vendeur\n\nLe vendeur doit délivrer la chose.\n".data(using: .utf8)),
            ("cours.txt", "I. La vente\n\nA. La formation du contrat\nLa vente est parfaite entre les parties dès qu'il y a accord sur la chose et le prix.\n\nB. Les obligations du vendeur\nLe vendeur doit délivrer la chose et la garantir.\n".data(using: .utf8)),
        ]
        for (name, data) in files {
            guard let data else { fails.append("\(name) : non écrit"); continue }
            let u = dir.appendingPathComponent(name)
            try? data.write(to: u)
            do { check(name, try DocReader.readNow(u)) } catch { fails.append("\(name) : \(error.localizedDescription)") }
        }
        // PDF : le texte dessiné par une vue de texte (vraies polices, vraies tailles)
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 700))
        tv.textStorage?.setAttributedString(a)
        let pdfURL = dir.appendingPathComponent("cours.pdf")
        try? tv.dataWithPDF(inside: tv.bounds).write(to: pdfURL)
        do {
            let r = try DocReader.readNow(pdfURL)
            check("cours.pdf", r)
            if r.pages != 1 { fails.append("pdf : \(r.pages) pages") }
        } catch { fails.append("pdf : \(error.localizedDescription)") }
        // image : le texte reconnu par le Mac
        let img = NSImage(size: NSSize(width: 900, height: 300))
        img.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 900, height: 300).fill()
        NSAttributedString(string: "La vente est parfaite entre les parties", attributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black])
            .draw(at: NSPoint(x: 30, y: 130))
        img.unlockFocus()
        let pngURL = dir.appendingPathComponent("photo.png")
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: pngURL)
            do {
                let r = try DocReader.readNow(pngURL)
                let t = r.blocks.map(\.text).joined(separator: " ")
                print("  photo.png :", t)
                if !Words.norm(t).contains("vente est parfaite") { fails.append("image : « \(t) »") }
            } catch { fails.append("image : \(error.localizedDescription)") }
        }
        try? FileManager.default.removeItem(at: dir)
        print(fails.isEmpty ? "DOCUMENTS OK" : "DOCUMENTS ÉCHEC\n" + fails.joined(separator: "\n"))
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
        s.rewrites = [Rewrite(style: .structured, prompt: nil, provider: "Test", model: "",
                              text: "# Le mandat\n## I. La révocation\n- Elle est **libre** (*ad nutum*).\n1. Premier point")]
        try? fm.createDirectory(at: root.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("audio"), withIntermediateDirectories: true)
        try? enc.encode(s).write(to: root.appendingPathComponent("sessions/\(s.id.uuidString).json"))
        try? Data("audio".utf8).write(to: root.appendingPathComponent("audio/\(s.audioFile!)"))
        try? enc.encode([matiere, cm]).write(to: root.appendingPathComponent("matieres.json"))

        let lib = LibraryStore()
        wait(2.5)
        let rich = RichText.attributed("# Titre\n## I. Partie\n- Point **gras** et *italique*\nTexte.")
        if !rich.string.contains("•\tPoint gras et italique") || rich.string.contains("**") { fails.append("mise en forme : \(rich.string.debugDescription)") }
        // marques de la mise en forme : surligné, souligné, élément coloré ; aucune balise ne reste
        let marked = RichText.attributed("La <mark n=\"1\">révocation</mark> est <u>libre</u>, <e n=\"2\">par exemple</e> ici.")
        if marked.string.contains("<") { fails.append("balises restées : \(marked.string)") }
        var sawHL = false, sawU = false
        marked.enumerateAttributes(in: NSRange(location: 0, length: marked.length)) { a, _, _ in
            if a[.backgroundColor] != nil { sawHL = true }
            if a[.underlineStyle] != nil { sawU = true }
        }
        if !sawHL || !sawU { fails.append("surligné \(sawHL) / souligné \(sawU)") }
        var boxed = FormatPrefs.defaults
        boxed.rules = [.init(what: "les règles", box: "#1E3A8A"), .init(what: "les dates", highlight: "#BBF7D0", bold: true)]
        let framed = RichText.attributed("Avant.\n<box n=\"1\">Règle : la révocation est libre.</box>\nAprès <r n=\"2\">1804</r>.", format: boxed)
        let ps = framed.attribute(.paragraphStyle, at: (framed.string as NSString).range(of: "Règle").location, effectiveRange: nil) as? NSParagraphStyle
        if framed.string.contains("<box") || framed.string.contains("<r") || (ps?.textBlocks.isEmpty ?? true) { fails.append("encadrement : \(framed.string)") }
        if framed.attribute(.backgroundColor, at: (framed.string as NSString).range(of: "1804").location, effectiveRange: nil) == nil {
            fails.append("règle surlignée")
        }
        // un titre surligné et encadré
        boxed.levels[0].highlight = "#DBEAFE"; boxed.levels[0].box = "#1E3A8A"
        let titled = RichText.attributed("# I. Le principe\nTexte.", format: boxed)
        let tps = titled.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        if titled.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil || (tps?.textBlocks.isEmpty ?? true) { fails.append("titre surligné / encadré") }
        // « 1\. Titre » (numérotation échappée par le site) : un titre du plan, sans antislash
        var plan3 = FormatPrefs.defaults
        plan3.levels[2].size = 13
        let esc = RichText.attributed("## A. La critique\n1\\. François Gény\nTexte avec \\* étoile.", format: plan3)
        if esc.string.contains("\\") { fails.append("antislash resté : \(esc.string)") }
        if let f = esc.attribute(.font, at: (esc.string as NSString).range(of: "François").location, effectiveRange: nil) as? NSFont, abs(f.pointSize - 13) > 0.1 {
            fails.append("« 1\\. » pas reconnu comme titre (\(f.pointSize) pt)")
        }
        // le RTF pour Word garde surlignage et cadre
        let rtf = RichText.rtf(RichText.forDocument(framed))
        // échantillon du RTF envoyé à Word, lisible dans le journal de fabrication
        let sample = RichText.forDocument(RichText.attributed("# I. Le mandat\n## A. La révocation\n### 1. Principe\nTexte <r n=\"1\">définition</r> et **gras**.\n- premier point\n- second point\n1. un\n2. deux\n<box n=\"1\">Règle encadrée.</box>\nFin.", format: boxed))
        let sampleRTF = RichText.rtf(sample)
        print("RTF-DEBUT\n" + sampleRTF + "\nRTF-FIN")
        if !sampleRTF.contains("\\pnlvlblt") || !sampleRTF.contains("\\pnlvlbody") || !sampleRTF.contains("\\s1\\outlinelevel0") {
            fails.append("RTF : listes ou titres Word absents")
        }
        if (try? NSAttributedString(data: Data(sampleRTF.utf8), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil))?.string.contains("premier point") != true {
            fails.append("RTF des listes illisible")
        }
        if !rtf.contains("\\chcbpat") || !rtf.contains("\\brdrt") || !rtf.contains("1804") { fails.append("RTF pour Word incomplet") }
        if (try? NSAttributedString(data: Data(rtf.utf8), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil))?.string.contains("Règle") != true {
            fails.append("RTF illisible")
        }
        // les styles se cumulent : un passage surligné dans un exemple en italique
        let nested = RichText.attributed("Ex. <r n=\"2\">un contrat <r n=\"1\">art. 1103</r> conclu</r>.", format: .defaults)
        let ns2 = nested.string as NSString
        func isItalic(_ i: Int) -> Bool {
            ((nested.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.italic) ?? false)
                || ((nested.attribute(.obliqueness, at: i, effectiveRange: nil) as? Double) ?? 0) > 0
        }
        let artAt = ns2.range(of: "1103").location, afterAt = ns2.range(of: "conclu").location
        if nested.attribute(.backgroundColor, at: artAt, effectiveRange: nil) == nil || !isItalic(artAt) || !isItalic(afterAt) {
            fails.append("styles non cumulés")
        }
        // quiz et flashcards : lecture de la réponse de l'IA (avec du texte et des ``` autour, comme copiée d'un site)
        let quizReply = """
        Voici le quiz :
        ```json
        {"questions":[
         {"type":"qcm","question":"Le mandant peut-il révoquer ?","options":["Oui","Non","Jamais"],"correct":[0],"explanation":"Art. 2004.","passage":"révocation ad nutum"},
         {"type":"vf","question":"La révocation exige un motif.","correct":[1],"explanation":"Non."},
         {"type":"trous","question":"Selon l'article ___ du Code civil…","blanks":["2004"]},
         {"type":"ouverte","question":"Sanction de l'abus ?","answer":"Des dommages-intérêts."},
         {"type":"cas","question":"Paul révoque Marie sans préavis…","answer":"Révocation valable, mais indemnisation possible."}
        ]}
        ```
        """
        let qs = StudyAI.parseQuiz(quizReply)
        if qs.count != 5 || qs[1].options != ["Vrai", "Faux"] || qs[1].correct != [1] || qs[2].blanks != ["2004"] {
            fails.append("lecture du quiz : \(qs.count) questions")
        }
        if !StudyAI.blankOK("2004", "2004") || !StudyAI.blankOK("Révocation", "revocation") || StudyAI.blankOK("", "2004") || StudyAI.blankOK("12", "2004") {
            fails.append("correction des textes à trous")
        }
        let cards = StudyAI.parseCards(#"{"cards":[{"type":"Arrêt → solution","front":"Cass. 1re civ. 2001","back":"Révocation libre"}]}"#, bothWays: true)
        if cards.count != 2 || cards[1].front != "Révocation libre" { fails.append("lecture des cartes : \(cards.count)") }
        var fc = Flashcard(front: "a", back: "b")
        fc.grade(2, StudyPrefs())
        if fc.isDue || fc.interval < 2.9 { fails.append("révision espacée (je savais)") }
        fc.grade(0, StudyPrefs())
        if fc.interval != 0 { fails.append("révision espacée (à revoir)") }
        // un cours avec quiz et cartes se relit
        var withStudy = Session(title: "Test", source: .file)
        withStudy.quizzes = [Quiz(questions: qs)]
        withStudy.decks = [Deck(cards: cards)]
        if let d = try? JSONEncoder().encode(withStudy), let back = try? JSONDecoder().decode(Session.self, from: d) {
            if back.quizzes.first?.questions.count != 5 || back.decks.first?.cards.count != 2 { fails.append("quiz non enregistrés") }
        } else { fails.append("cours avec quiz illisible") }
        // les anciennes rubriques deviennent des règles
        let old = ##"{"enabled":true,"highlights":[{"id":"8A0C5E2E-0000-0000-0000-000000000001","what":"les définitions","color":"#FDE68A"}],"underlines":["les mots importants"],"elements":[{"id":"8A0C5E2E-0000-0000-0000-000000000002","name":"Définitions","color":"#16181D","bold":true,"italic":false,"underline":false}],"levels":[],"bodyFont":"Helvetica Neue","bodySize":12}"##
        if let migrated = try? JSONDecoder().decode(FormatPrefs.self, from: Data(old.utf8)) {
            if migrated.rules.count != 2 || migrated.rules[0].highlight == nil || !migrated.rules[0].bold || !migrated.rules[1].underline {
                fails.append("reprise des anciennes rubriques : \(migrated.rules)")
            }
        } else { fails.append("ancienne mise en forme illisible") }
        if FormatPrefs.number("Titre 1 –", 2) != "Titre 2 –" || FormatPrefs.number("I.", 3) != "III." || FormatPrefs.number("a)", 2) != "b)" {
            fails.append("numérotation libre")
        }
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
        wait(2.5)
        if exists("Contrats spéciaux") { fails.append("ancien dossier de matière resté : \(list("Contrats spéciaux"))") }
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
