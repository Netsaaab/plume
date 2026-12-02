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
        let stream = args.contains("--selftest-stream")
        guard let i = args.firstIndex(where: { $0.hasPrefix("--selftest") }), i + 1 < args.count else {
            print("usage: --selftest <fichier> [langue] | --selftest-stream <fichier> [langue] [vitesse]")
            exit(2)
        }
        let url = URL(fileURLWithPath: args[i + 1])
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
