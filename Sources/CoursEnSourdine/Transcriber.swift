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
}
