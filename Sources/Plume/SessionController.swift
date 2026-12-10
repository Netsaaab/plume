import AVFoundation
import SwiftUI

/// Réglages communs d'une transcription.
struct CaptureOptions {
    var title: String
    var subjectID: UUID?
    var eventID: String?
    /// Heure réelle du cours, si on la connaît (cours en direct, fichier daté, créneau choisi).
    var recordedAt: Date?
    var localeID: String
    var record: Bool
    var mute: Bool
}

/// Pilote une transcription en cours : capture → normalisation → enregistrement + reconnaissance.
@MainActor
final class SessionController: ObservableObject {
    enum Phase: Equatable { case idle, preparing(String), running, finishing, done }

    @Published var phase: Phase = .idle
    @Published var session: Session?
    @Published var volatileText = ""
    @Published var progress: Double?
    @Published var detail = ""
    @Published var warning: String?
    @Published var micGain: Double = 1     // amplification actuelle du micro
    @Published var effectiveSpeed: Double = 1
    /// Son de l'application (ou de la vidéo) coupé pendant la capture ; on peut le rétablir à tout moment.
    @Published var muted = false
    /// Vrai quand la source peut être rendue muette ou audible (application, navigateur intégré).
    var canMute: Bool { tap != nil && isActive }
    /// Transcription mise en pause (pause du cours) : le son reçu n'est ni enregistré ni transcrit.
    @Published private(set) var paused = false
    /// Pause possible pour ce qui se passe en direct (micro, application) ; une vidéo se met en pause elle-même.
    var canPause: Bool { phase == .running && (mic != nil || (tap != nil && browser == nil)) }
    /// Appelé quand une transcription se termine (pour l'analyse et le rangement).
    var onFinished: ((Session) -> Void)?

    private let library: LibraryStore
    private nonisolated(unsafe) var transcriber: Transcriber?
    private var tap: ProcessTapCapture?
    private var mic: MicCapture?
    private weak var browser: BrowserModel?
    private var requestedSpeed: Double = 1
    private var task: Task<Void, Never>?

    // Accès depuis la file audio uniquement
    private let audioQueue = DispatchQueue(label: "cours.pipeline", qos: .userInitiated)
    private nonisolated(unsafe) var normalizer = Normalizer()
    private nonisolated(unsafe) var recorder: Recorder?
    private nonisolated(unsafe) var fedSeconds: Double = 0
    private nonisolated(unsafe) var speedForAudio: Double = 1
    private nonisolated(unsafe) var silentSeconds: Double = 0
    private nonisolated(unsafe) var heardSomething = false
    private nonisolated(unsafe) var framesSinceMark: Double = 0
    private nonisolated(unsafe) var tapRate: Double = 48000
    private nonisolated(unsafe) var pausedAudio = false

    // Correspondance « temps de l'enregistrement » → position vidéo / heure réelle
    private var anchors: [(rec: Double, media: Double?, clock: Date)] = []
    private var lastMark: (pos: Double, at: Date)?

    init(library: LibraryStore) { self.library = library }

    var isActive: Bool {
        switch phase {
        case .preparing, .running, .finishing: return true
        default: return false
        }
    }

    // MARK: - Démarrer

    func startApp(_ target: TapTarget, options: CaptureOptions) {
        begin(source: .app, name: target.label, options: options, speed: 1) { [weak self] in
            guard let self else { return }
            let tap = ProcessTapCapture(target: target, mute: options.mute)
            self.muted = options.mute
            tap.onBuffer = { [weak self] b in self?.ingest(b) }
            tap.onState = { [weak self] s in
                Task { @MainActor in self?.detail = s == "waiting" ? "En attente du son de \(target.label)…" : "Capture du son de \(target.label)" }
            }
            try tap.start()
            self.tap = tap
        }
    }

    func startMic(options: CaptureOptions) {
        begin(source: .mic, name: "Micro", options: options, speed: 1) { [weak self] in
            let mic = MicCapture()
            mic.onBuffer = { [weak self] b in self?.ingest(b) }
            mic.onGain = { [weak self] g in Task { @MainActor in self?.micGain = g } }
            try mic.start()
            self?.mic = mic
        }
    }

    /// Cours dans le navigateur intégré, éventuellement accéléré (×2 à ×4) et à partir d'un moment choisi.
    func startBrowser(_ browser: BrowserModel, speed: Double, startAt: Double?, options: CaptureOptions) {
        self.browser = browser
        begin(source: .browser, name: browser.pageTitle, options: options, speed: speed) { [weak self] in
            guard let self else { return }
            browser.onMedia = { [weak self] m in self?.mediaUpdate(m) }
            browser.onEnded = { [weak self] in self?.stop(reason: "La vidéo est terminée.") }
            let tap = ProcessTapCapture(target: .ownWebViews, mute: true)
            self.muted = true
            tap.onBuffer = { [weak self] b in self?.ingest(b) }
            try tap.start()
            self.tap = tap
            var cmd: [String: Any] = ["speed": speed, "play": true]
            if let s = startAt { cmd["startAt"] = s }
            browser.command(cmd)
        }
    }

    private func begin(source: SourceKind, name: String, options: CaptureOptions, speed: Double,
                       capture: @escaping () throws -> Void) {
        guard !isActive else { return }
        reset()
        requestedSpeed = speed
        effectiveSpeed = speed
        audioQueue.sync { self.speedForAudio = speed }
        var s = Session(title: options.title.isEmpty ? (name.isEmpty ? "Cours" : name) : options.title,
                        source: source, sourceName: name, speed: speed, locale: options.localeID, status: .running)
        s.subjectID = options.subjectID
        s.eventID = options.eventID
        // en direct (application, micro, vidéo à vitesse normale) : l'heure du cours est maintenant
        s.recordedAt = options.recordedAt ?? (speed == 1 ? Date() : nil)
        if options.record {
            let fileName = s.id.uuidString + ".m4a"
            if let r = try? Recorder(url: library.audioURL(fileName)) {
                audioQueue.sync { self.recorder = r }
                s.audioFile = fileName
            }
        }
        session = s
        library.save(s)
        phase = .preparing("Préparation de la reconnaissance vocale…")
        let t = Transcriber()
        t.onPiece = { [weak self] p in Task { @MainActor in self?.piece(p) } }
        transcriber = t
        task = Task {
            do {
                try await t.start(localeID: options.localeID, volatile: true) { [weak self] f in
                    Task { @MainActor in self?.phase = .preparing("Téléchargement de la langue : \(Int(f * 100)) %") }
                }
                try capture()
                phase = .running
                anchors = [(0, nil, Date())]
                watchdog()
            } catch {
                fail(error)
            }
        }
    }

    // MARK: - Fichier

    func startFile(_ url: URL, startAt: Double, options: CaptureOptions) {
        guard !isActive else { return }
        reset()
        var s = Session(title: options.title.isEmpty ? url.deletingPathExtension().lastPathComponent : options.title,
                        source: .file, sourceName: url.lastPathComponent, locale: options.localeID, status: .running)
        s.subjectID = options.subjectID
        s.eventID = options.eventID
        s.recordedAt = options.recordedAt
        session = s
        library.save(s)
        phase = .preparing("Extraction du son…")
        progress = 0
        let dest = library.audioURL(s.id.uuidString + ".m4a")
        task = Task {
            do {
                try await AudioExtractor.extract(from: url, to: dest)
                try await transcribeLocal(dest, startAt: startAt, localeID: options.localeID, started: Date())
            } catch {
                fail(error)
            }
        }
    }

    /// Cours en différé du navigateur intégré : on télécharge le son au lieu de lire la vidéo.
    /// Si c'est impossible (vidéo protégée…), `fallback` relance en lecture accélérée.
    func startFetch(_ source: MediaSource, fetcher: Fetcher, startAt: Double, options: CaptureOptions,
                    fallback: @escaping (String) -> Void) {
        guard !isActive else { return }
        reset()
        var s = Session(title: options.title.isEmpty ? "Cours" : options.title,
                        source: .browser, sourceName: "téléchargement (\(source.label))", speed: 0,
                        locale: options.localeID, status: .running)
        s.subjectID = options.subjectID
        s.eventID = options.eventID
        s.recordedAt = options.recordedAt
        session = s
        library.save(s)
        phase = .preparing("Recherche du son de la vidéo…")
        progress = 0
        let dest = library.audioURL(s.id.uuidString + ".m4a")
        let started = Date()
        task = Task {
            do {
                try await fetcher.fetchAudio(source, to: dest) { [weak self] f, label in
                    Task { @MainActor in
                        guard let self, case .preparing = self.phase else { return }
                        self.phase = .preparing("\(label) : \(Int(f * 100)) %")
                        self.progress = f
                    }
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    fail(error)
                    return
                }
                library.delete(s)
                session = nil
                phase = .idle
                progress = nil
                fallback(error.localizedDescription)
                return
            }
            do {
                try await transcribeLocal(dest, startAt: startAt, localeID: options.localeID, started: started)
            } catch {
                fail(error)
            }
        }
    }

    /// Transcrit un fichier .m4a déjà rangé dans la bibliothèque (bien plus vite que le temps réel).
    private func transcribeLocal(_ dest: URL, startAt: Double, localeID: String, started: Date) async throws {
        guard let s = session else { return }
        session?.audioFile = dest.lastPathComponent
        let duration = (try? await AVURLAsset(url: dest).load(.duration).seconds) ?? 0
        session?.duration = duration
        library.save(session ?? s)
        anchors = [(0, 0, Date())]
        phase = .running
        progress = 0
        detail = "Transcription"
        let tStart = Date()
        final class Name: @unchecked Sendable { var value = "" }
        let engine = Name()
        let parts = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        try await Transcriber.transcribeFileParallel(
            dest, localeID: localeID, startAt: startAt, parts: parts,
            onPiece: { [weak self] p in Task { @MainActor in self?.piece(p) } },
            progress: { [weak self] f in
                Task { @MainActor in
                    guard let self else { return }
                    self.progress = f
                    let el = Date().timeIntervalSince(tStart)
                    if f > 0.02 {
                        let left = el / f - el
                        self.detail = "Transcription\(engine.value.isEmpty ? "" : " (moteur \(engine.value))") · fin dans " + (left < 90 ? "moins de 2 min" : "~\(Int(left / 60)) min")
                    }
                }
            },
            engine: { engine.value = $0 })
        let total = Date().timeIntervalSince(started)
        let covered = max(0, duration - startAt)
        let ratio = total > 0 ? covered / total : 0
        finishSession(reason: covered > 60
            ? "\(Fmt.long(covered)) de cours en \(Fmt.long(total)) (×\(Int(ratio.rounded())))."
            : "")
    }

    func togglePause() {
        guard canPause || paused else { return }
        paused.toggle()
        let p = paused
        if !p {
            // reprise : l'heure réelle des passages suivants repart de maintenant
            let rec = audioQueue.sync { self.fedSeconds }
            anchors.append((rec, nil, Date()))
        }
        audioQueue.async { self.pausedAudio = p }
        detail = p ? "En pause : rien n'est enregistré ni transcrit." : ""
    }

    func toggleMute() {
        guard let tap else { return }
        muted.toggle()
        tap.setMuted(muted)
    }

    // MARK: - Arrêter

    func stop(reason: String = "Arrêté.") {
        guard phase == .running || isPreparing else { return }
        // Fichier ou téléchargement : on interrompt la tâche en cours
        if tap == nil && mic == nil, let s = session, s.source == .file || s.speed == 0 {
            phaseBeforeStop = reason
            task?.cancel()
            phase = .finishing
            detail = "Arrêt…"
            return
        }
        phase = .finishing
        detail = "Transcription des derniers passages…"
        tap?.stop()
        mic?.stop()
        if let b = browser {
            b.command(["speed": 1, "pause": true])
            b.onMedia = nil
            b.onEnded = nil
        }
        let t = transcriber
        Task {
            await t?.finish()
            finishSession(reason: reason)
        }
    }

    private var phaseBeforeStop: String?

    private var isPreparing: Bool { if case .preparing = phase { return true } else { return false } }

    private func finishSession(reason: String) {
        guard phase != .done else { return }
        audioQueue.sync {
            self.recorder?.close()
            self.recorder = nil
        }
        if var s = session {
            s.status = .done
            s.duration = max(s.duration, audioQueue.sync { self.fedSeconds })
            session = s
            library.save(s)
        }
        volatileText = ""
        progress = nil
        detail = reason
        phase = .done
        if let s = session { onFinished?(s) }
    }

    private func fail(_ error: Error) {
        tap?.stop()
        mic?.stop()
        if error is CancellationError || Task.isCancelled || phaseBeforeStop != nil {
            finishSession(reason: phaseBeforeStop ?? "Arrêté.")
            return
        }
        warning = error.localizedDescription
        finishSession(reason: "Interrompu.")
    }

    private func reset() {
        paused = false
        audioQueue.sync { self.pausedAudio = false }
        phaseBeforeStop = nil
        session = nil
        volatileText = ""
        progress = nil
        detail = ""
        warning = nil
        anchors = []
        lastMark = nil
        tap = nil
        mic = nil
        micGain = 1
        audioQueue.sync {
            self.normalizer = Normalizer()
            self.recorder = nil
            self.fedSeconds = 0
            self.silentSeconds = 0
            self.heardSomething = false
            self.framesSinceMark = 0
        }
    }

    // MARK: - Son (file audio)

    nonisolated private func ingest(_ buffer: AVAudioPCMBuffer) {
        audioQueue.async { [self] in
            if pausedAudio { return }
            let secs = Double(buffer.frameLength) / buffer.format.sampleRate
            tapRate = buffer.format.sampleRate
            // silence numérique = rien ne joue (pause, chargement) : on ne l'enregistre pas
            if peakLevel(buffer) < 1e-6 {
                silentSeconds += secs
                return
            }
            heardSomething = true
            silentSeconds = 0
            framesSinceMark += Double(buffer.frameLength)
            guard let n = normalizer.convert(buffer, speed: speedForAudio) else { return }
            recorder?.write(n)
            transcriber?.feed(n)
            fedSeconds += Double(n.frameLength) / 16000
        }
    }

    // MARK: - Position de la vidéo (navigateur) et vitesse réelle du son

    private func mediaUpdate(_ m: MediaState) {
        guard phase == .running else { return }
        let rec = audioQueue.sync { self.fedSeconds }
        anchors.append((rec, m.pos, Date()))
        if anchors.count > 20000 { anchors.removeFirst(5000) }
        if m.dur > 0 { progress = m.pos / m.dur }
        // Mesure de la vitesse réelle : échantillons reçus pendant que la vidéo avance
        if m.paused {
            lastMark = nil
            audioQueue.async { self.framesSinceMark = 0 }
            return
        }
        guard let mark = lastMark else {
            lastMark = (m.pos, Date())
            audioQueue.async { self.framesSinceMark = 0 }
            return
        }
        let dPos = m.pos - mark.pos
        if dPos < 0 || dPos > 600 {
            lastMark = (m.pos, Date())
            audioQueue.async { self.framesSinceMark = 0 }
            return
        }
        guard dPos >= 3 else { return }
        let (frames, rate) = audioQueue.sync { (self.framesSinceMark, self.tapRate) }
        lastMark = (m.pos, Date())
        audioQueue.async { self.framesSinceMark = 0 }
        guard frames > rate * 0.3 else { return }
        let measured = dPos * rate / frames
        // on se cale sur la vitesse demandée ou sur ×1 si la mesure en est proche
        var k = measured
        for c in [requestedSpeed, 1.0] where abs(log(measured / c)) < log(1.2) { k = c; break }
        k = (k * 4).rounded() / 4
        k = min(max(k, 1), 8)
        if abs(k - effectiveSpeed) > 0.01 {
            effectiveSpeed = k
            audioQueue.async { self.speedForAudio = k }
        }
        let remaining = max(0, m.dur - m.pos)
        if m.dur > 0 { detail = "Lecture ×\(String(format: "%g", k)) en silence · fin dans " + (remaining / k < 90 ? "moins de 2 min" : "~\(Int(remaining / k / 60)) min") }
    }

    private func mediaTime(atRecording t: Double) -> Double? {
        guard let a = anchors.last(where: { $0.rec <= t }) ?? anchors.first, let m = a.media else { return nil }
        return m + (t - a.rec)
    }

    private func clock(atRecording t: Double) -> Date {
        guard let a = anchors.last(where: { $0.rec <= t }) ?? anchors.first else { return Date() }
        return a.clock.addingTimeInterval(t - a.rec)
    }

    // MARK: - Résultats

    private func piece(_ p: TranscriptPiece) {
        guard var s = session else { return }
        if !p.isFinal {
            volatileText = p.text
            return
        }
        volatileText = ""
        guard !p.text.isEmpty else { return }
        var seg = Segment(start: p.start, end: p.end, text: p.text)
        switch s.source {
        case .file: seg.mediaTime = p.start
        case .browser: seg.mediaTime = mediaTime(atRecording: p.start)
        case .app, .mic: seg.clock = clock(atRecording: p.start)
        }
        if let last = s.segments.last, last.start > seg.start {
            let i = s.segments.firstIndex { $0.start > seg.start } ?? s.segments.count
            s.segments.insert(seg, at: i)
        } else {
            s.segments.append(seg)
        }
        s.duration = max(s.duration, p.end)
        session = s
        library.save(s, soon: true)
    }

    /// Prévient si rien n'arrive (autorisation refusée, mauvaise application…)
    private func watchdog() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, self.phase == .running else { return }
            let heard = self.audioQueue.sync { self.heardSomething }
            if !heard, self.session?.source != .file {
                self.warning = "Aucun son reçu pour l'instant. Vérifie que le cours joue, et que « Plume » est autorisée dans Réglages Système › Confidentialité et sécurité › Enregistrement de l'écran et de l'audio système (ou Micro)."
            }
        }
    }
}
