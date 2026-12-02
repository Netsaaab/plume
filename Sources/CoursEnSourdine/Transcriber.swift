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
    private var module: SpeechTranscriber?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInput: AVAudioFormat?
    private var resultsTask: Task<Void, Never>?
    private var analyzeTask: Task<CMTime?, Error>?
    var onPiece: (@Sendable (TranscriptPiece) -> Void)?

    static func supportedLocales() async -> [Locale] {
        await SpeechTranscriber.supportedLocales.sorted { $0.identifier < $1.identifier }
    }

    /// Prépare le module (et télécharge la langue si besoin, avec progression 0…1).
    static func makeModule(localeID: String, volatile: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> SpeechTranscriber {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            throw TranscriptionError.unsupportedLocale(localeID)
        }
        let module = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: volatile ? [.volatileResults] : [],
            attributeOptions: [.audioTimeRange]
        )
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

    private func listen(_ module: SpeechTranscriber, offset: Double = 0) {
        resultsTask = Task { [weak self] in
            do {
                for try await r in module.results {
                    let text = String(r.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let piece = TranscriptPiece(start: r.range.start.seconds + offset,
                                                end: r.range.end.seconds + offset,
                                                text: text, isFinal: r.isFinal)
                    self?.onPiece?(piece)
                }
            } catch {}
        }
    }

    // MARK: Flux en direct (capture d'application, navigateur, micro)

    func start(localeID: String, volatile: Bool, progress: @escaping @Sendable (Double) -> Void) async throws {
        let module = try await Self.makeModule(localeID: localeID, volatile: volatile, progress: progress)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw TranscriptionError.noFormat
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.module = module
        self.analyzer = analyzer
        self.analyzerFormat = format
        self.continuation = cont
        listen(module)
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
        let module = try await Self.makeModule(localeID: localeID, volatile: false, progress: { _ in })
        let analyzer = SpeechAnalyzer(modules: [module])
        self.module = module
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
        listen(module)
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        await resultsTask?.value
        progress(1)
    }
}
