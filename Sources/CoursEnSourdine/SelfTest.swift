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
