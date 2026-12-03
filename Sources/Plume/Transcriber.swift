import AVFoundation
import CoreMedia
import Speech

struct TranscriptPiece: Sendable {
    let start: Double
    let end: Double
    let text: String
    let isFinal: Bool
}

enum TranscriptionError: LocalizedError {
    case unsupportedLocale(String)
    case noFormat
    case unreadableFile(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let l): return "La langue « \(l) » n'est pas disponible pour la reconnaissance vocale de macOS."
        case .noFormat: return "Le moteur de reconnaissance vocale n'a pas pu démarrer."
        case .unreadableFile(let why): return "Ce fichier ne peut pas être lu : \(why)"
        }
    }
}

/// Reconnaissance vocale intégrée à macOS 26 (SpeechAnalyzer + SpeechTranscriber), sur l'appareil.
final class Transcriber: @unchecked Sendable {
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInput: AVAudioFormat?
    private var resultsTask: Task<Void, Never>?
    private var analyzeTask: Task<CMTime?, Error>?
    var onPiece: (@Sendable (TranscriptPiece) -> Void)?

    static func supportedLocales() async -> [Locale] {
        var list = await SpeechTranscriber.supportedLocales
        if list.isEmpty { list = await DictationTranscriber.supportedLocales }
        return list.sorted { $0.identifier < $1.identifier }
    }

    /// Moteur réellement utilisé (pour l'affichage) : « avancé » (SpeechTranscriber) ou « dictée ».
    private(set) var engineName = ""

    /// Prépare le module de reconnaissance (et télécharge la langue si besoin, avec progression 0…1).
    /// SpeechTranscriber (le plus précis) si le Mac le permet, sinon DictationTranscriber.
    private func makeModule(localeID: String, live: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> any SpeechModule {
        let wanted = Locale(identifier: localeID)
        var module: (any SpeechModule)?
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            _ = try? await AssetInventory.reserve(locale: locale)
            let t = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                      reportingOptions: live ? [.volatileResults] : [],
                                      attributeOptions: [.audioTimeRange])
            module = t
            engineName = "avancé"
            results = AsyncThrowingStream { cont in
                let task = Task {
                    do {
                        for try await r in t.results {
                            cont.yield(TranscriptPiece(start: r.range.start.seconds, end: r.range.end.seconds,
                                                       text: String(r.text.characters), isFinal: r.isFinal))
                        }
                        cont.finish()
                    } catch { cont.finish(throwing: error) }
                }
                cont.onTermination = { _ in task.cancel() }
            }
        } else if let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) {
            _ = try? await AssetInventory.reserve(locale: locale)
            let d = DictationTranscriber(locale: locale, preset: live ? .progressiveLongDictation : .longDictation)
            module = d
            engineName = "dictée"
            results = AsyncThrowingStream { cont in
                let task = Task {
                    do {
                        for try await r in d.results {
                            cont.yield(TranscriptPiece(start: r.range.start.seconds, end: r.range.end.seconds,
                                                       text: String(r.text.characters), isFinal: r.isFinal))
                        }
                        cont.finish()
                    } catch { cont.finish(throwing: error) }
                }
                cont.onTermination = { _ in task.cancel() }
            }
        }
        guard let module else { throw TranscriptionError.unsupportedLocale(localeID) }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            let p = request.progress
            let watcher = Task {
                while !Task.isCancelled {
                    progress(p.fractionCompleted)
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            defer { watcher.cancel() }
            try await request.downloadAndInstall()
        }
        return module
    }

    private var results: AsyncThrowingStream<TranscriptPiece, Error>?

    private func listen() {
        guard let stream = results else { return }
        resultsTask = Task { [weak self] in
            do {
                for try await piece in stream {
                    let text = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    self?.onPiece?(TranscriptPiece(start: piece.start, end: piece.end, text: text, isFinal: piece.isFinal))
                }
            } catch {}
        }
    }

    // MARK: Flux en direct (capture d'application, navigateur, micro)

    func start(localeID: String, volatile: Bool, progress: @escaping @Sendable (Double) -> Void) async throws {
        let module = try await makeModule(localeID: localeID, live: volatile, progress: progress)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw TranscriptionError.noFormat
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.analyzer = analyzer
        self.analyzerFormat = format
        self.continuation = cont
        listen()
        analyzeTask = Task { try await analyzer.analyzeSequence(stream) }
    }

    /// Ajoute du son (n'importe quel format PCM). À appeler depuis une seule file.
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let cont = continuation, let target = analyzerFormat else { return }
        if buffer.format.isEqual(target) {
            cont.yield(AnalyzerInput(buffer: buffer))
            return
        }
        if converter == nil || !(converterInput?.isEqual(buffer.format) ?? false) {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converterInput = buffer.format
        }
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 2048)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, s in
            if fed {
                s.pointee = .noDataNow
                return nil
            }
            fed = true
            s.pointee = .haveData
            return buffer
        }
        if status != .error, out.frameLength > 0 { cont.yield(AnalyzerInput(buffer: out)) }
    }

    /// Termine : le son déjà reçu est entièrement transcrit avant de rendre la main.
    func finish() async {
        continuation?.finish()
        continuation = nil
        do {
            if let last = try await analyzeTask?.value {
                try await analyzer?.finalizeAndFinish(through: last)
            } else {
                await analyzer?.cancelAndFinishNow()
            }
        } catch {
            await analyzer?.cancelAndFinishNow()
        }
        await resultsTask?.value
    }

    func cancel() async {
        continuation?.finish()
        await analyzer?.cancelAndFinishNow()
        resultsTask?.cancel()
    }

    // MARK: Fichier (bien plus rapide que le temps réel)

    func transcribeFile(_ url: URL, localeID: String, startAt: Double,
                        progress: @escaping @Sendable (Double) -> Void) async throws {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw TranscriptionError.unreadableFile(error.localizedDescription) }
        let module = try await makeModule(localeID: localeID, live: false, progress: { _ in })
        let analyzer = SpeechAnalyzer(modules: [module])
        self.analyzer = analyzer
        let rate = file.processingFormat.sampleRate
        let duration = Double(file.length) / rate
        if startAt > 0 { file.framePosition = AVAudioFramePosition(min(startAt, max(0, duration - 1)) * rate) }
        // Les horodatages peuvent partir de 0 au point de départ choisi : on corrige au besoin.
        let offset = startAt
        final class Flag: @unchecked Sendable { var shift: Bool? }
        let flag = Flag()
        let user = onPiece
        onPiece = { piece in
            if flag.shift == nil { flag.shift = offset > 1 && piece.start < offset - 1 }
            let p = flag.shift == true ? TranscriptPiece(start: piece.start + offset, end: piece.end + offset, text: piece.text, isFinal: piece.isFinal) : piece
            if duration > 0 { progress(min(1, p.end / duration)) }
            user?(p)
        }
        listen()
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        await resultsTask?.value
        progress(1)
    }

    // MARK: Fichier en parallèle : plusieurs moteurs sur des morceaux coupés dans les silences

    /// Transcrit une portion [from, to] d'un fichier ; les horodatages restent ceux du fichier.
    func transcribeSlice(_ url: URL, from: Double, to: Double, localeID: String,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        let module = try await makeModule(localeID: localeID, live: false, progress: { _ in })
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw TranscriptionError.noFormat
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        self.analyzer = analyzer
        listen()
        let slice = FileSlice(url: url, start: from, end: to, target: format, progress: progress)
        if let last = try await analyzer.analyzeSequence(slice) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        await resultsTask?.value
    }

    /// Découpe le fichier en `parts` morceaux (coupés dans des silences) transcrits en même temps.
    static func transcribeFileParallel(_ url: URL, localeID: String, startAt: Double, parts wanted: Int,
                                       onPiece: @escaping @Sendable (TranscriptPiece) -> Void,
                                       progress: @escaping @Sendable (Double) -> Void,
                                       engine: @escaping @Sendable (String) -> Void) async throws {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw TranscriptionError.unreadableFile(error.localizedDescription) }
        let rate = file.processingFormat.sampleRate
        let duration = Double(file.length) / rate
        let start = min(max(0, startAt), max(0, duration - 1))
        let length = duration - start
        let parts = length < 360 ? 1 : min(wanted, max(1, Int(length / 180)))
        var cuts = [start]
        for k in 1..<max(parts, 1) {
            cuts.append(quietPoint(file, near: start + length * Double(k) / Double(parts)))
        }
        cuts.append(duration)
        final class Progress: @unchecked Sendable {
            var done: [Double]
            let lock = NSLock()
            init(_ n: Int) { done = Array(repeating: 0, count: n) }
            func set(_ i: Int, _ v: Double) -> Double { lock.lock(); defer { lock.unlock() }; done[i] = v; return done.reduce(0, +) }
        }
        let prog = Progress(parts)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<parts {
                let a = cuts[i], b = cuts[i + 1]
                let weight = (b - a) / max(length, 1)
                group.addTask {
                    let t = Transcriber()
                    t.onPiece = onPiece
                    try await t.transcribeSlice(url, from: a, to: b, localeID: localeID) { f in
                        progress(min(1, prog.set(i, f * weight)))
                    }
                    if i == 0 { engine(t.engineName) }
                }
            }
            try await group.waitForAll()
        }
        progress(1)
    }

    /// Moment le plus calme dans ±15 s autour de `t` (pour ne pas couper un mot).
    private static func quietPoint(_ file: AVAudioFile, near t: Double) -> Double {
        let rate = file.processingFormat.sampleRate
        let from = max(0, t - 15)
        let frames = AVAudioFrameCount(min(30 * rate, Double(file.length) - from * rate))
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return t }
        file.framePosition = AVAudioFramePosition(from * rate)
        guard (try? file.read(into: buf, frameCount: frames)) != nil, let ch = buf.floatChannelData?[0] else { return t }
        let win = Int(rate * 0.2)
        var best = t, bestEnergy = Float.greatestFiniteMagnitude
        var i = 0
        while i + win <= Int(buf.frameLength) {
            var e: Float = 0
            var j = i
            while j < i + win { e += ch[j] * ch[j]; j += 4 }
            if e < bestEnergy { bestEnergy = e; best = from + Double(i + win / 2) / rate }
            i += win / 2
        }
        return best
    }
}

/// Lit une portion d'un fichier, convertie au format du moteur, au rythme où le moteur la consomme.
struct FileSlice: AsyncSequence, @unchecked Sendable {
    typealias Element = AnalyzerInput
    let url: URL
    let start: Double
    let end: Double
    let target: AVAudioFormat
    let progress: @Sendable (Double) -> Void

    struct Iterator: AsyncIteratorProtocol {
        let file: AVAudioFile?
        let endFrame: AVAudioFramePosition
        let startFrame: AVAudioFramePosition
        let converter: AVAudioConverter?
        let target: AVAudioFormat
        let startTime: Double
        let progress: @Sendable (Double) -> Void
        var first = true

        mutating func next() async throws -> AnalyzerInput? {
            guard let file, let converter, file.framePosition < endFrame else { return nil }
            let src = file.processingFormat
            let n = AVAudioFrameCount(Swift.min(AVAudioFramePosition(src.sampleRate * 4), endFrame - file.framePosition))
            guard let buf = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: n) else { return nil }
            try file.read(into: buf, frameCount: n)
            guard buf.frameLength > 0 else { return nil }
            let cap = AVAudioFrameCount(Double(buf.frameLength) * target.sampleRate / src.sampleRate + 1024)
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return nil }
            var fed = false
            var error: NSError?
            _ = converter.convert(to: out, error: &error) { _, s in
                if fed { s.pointee = .noDataNow; return nil }
                fed = true
                s.pointee = .haveData
                return buf
            }
            progress(Double(file.framePosition - startFrame) / Double(Swift.max(1, endFrame - startFrame)))
            defer { first = false }
            return first
                ? AnalyzerInput(buffer: out, bufferStartTime: CMTime(seconds: startTime, preferredTimescale: 1000))
                : AnalyzerInput(buffer: out)
        }
    }

    func makeAsyncIterator() -> Iterator {
        let file = try? AVAudioFile(forReading: url)
        let rate = file?.processingFormat.sampleRate ?? 16000
        let s = AVAudioFramePosition(start * rate)
        let e = Swift.min(AVAudioFramePosition(end * rate), file?.length ?? 0)
        file?.framePosition = s
        let conv = file.flatMap { AVAudioConverter(from: $0.processingFormat, to: target) }
        return Iterator(file: file, endFrame: e, startFrame: s, converter: conv, target: target,
                        startTime: start, progress: progress)
    }
}
