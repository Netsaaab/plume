import AVFoundation

/// Copie un tampon dont les données ne sont valables que pendant un rappel audio.
func copyPCMBuffer(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    guard let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: max(1, b.frameLength)) else { return nil }
    c.frameLength = b.frameLength
    let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: b.audioBufferList))
    let dst = UnsafeMutableAudioBufferListPointer(c.mutableAudioBufferList)
    for i in 0..<min(src.count, dst.count) {
        guard let s = src[i].mData, let d = dst[i].mData else { continue }
        memcpy(d, s, Int(min(src[i].mDataByteSize, dst[i].mDataByteSize)))
    }
    return c
}

/// Plus grand échantillon (en valeur absolue) d'un tampon float.
func peakLevel(_ b: AVAudioPCMBuffer) -> Float {
    guard let data = b.floatChannelData else { return 1 }
    var peak: Float = 0
    let n = Int(b.frameLength)
    let channels = b.format.isInterleaved ? 1 : Int(b.format.channelCount)
    let count = b.format.isInterleaved ? n * Int(b.format.channelCount) : n
    for c in 0..<channels {
        let p = data[c]
        var i = 0
        while i < count {
            peak = max(peak, abs(p[i]))
            i += 4
        }
    }
    return peak
}

/// Convertit n'importe quel son en 16 kHz mono.
/// `speed` : le son a été lu k fois plus vite (sans correction de hauteur) ; on le relit
/// comme s'il avait été échantillonné k fois moins vite pour retrouver l'original.
final class Normalizer {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var inFormat: AVAudioFormat?

    func convert(_ buffer: AVAudioPCMBuffer, speed: Double = 1) -> AVAudioPCMBuffer? {
        var src = buffer
        if abs(speed - 1) > 0.01 {
            let f = buffer.format
            guard let g = AVAudioFormat(commonFormat: f.commonFormat, sampleRate: f.sampleRate / speed,
                                        channels: f.channelCount, interleaved: f.isInterleaved),
                  let copy = AVAudioPCMBuffer(pcmFormat: g, frameCapacity: max(1, buffer.frameLength)) else { return nil }
            copy.frameLength = buffer.frameLength
            let s = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
            let d = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for i in 0..<min(s.count, d.count) {
                guard let sp = s[i].mData, let dp = d[i].mData else { continue }
                memcpy(dp, sp, Int(min(s[i].mDataByteSize, d[i].mDataByteSize)))
            }
            src = copy
        }
        if inFormat == nil || !(inFormat!.isEqual(src.format)) {
            converter = AVAudioConverter(from: src.format, to: Self.format)
            converter?.downmix = true
            inFormat = src.format
        }
        guard let converter else { return nil }
        let ratio = Self.format.sampleRate / src.format.sampleRate
        let capacity = AVAudioFrameCount(Double(src.frameLength) * ratio + 2048)
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return src
        }
        if status == .error { return nil }
        return out.frameLength > 0 ? out : nil
    }
}

/// Enregistre le son (16 kHz mono) en AAC dans un fichier .m4a.
final class Recorder {
    private var file: AVAudioFile?
    private(set) var seconds: Double = 0

    init(url: URL) throws {
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000,
        ]
        do {
            file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            settings.removeValue(forKey: AVEncoderBitRateKey)
            file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        }
    }

    func write(_ b: AVAudioPCMBuffer) {
        do {
            try file?.write(from: b)
            seconds += Double(b.frameLength) / b.format.sampleRate
        } catch {}
    }

    func close() {
        file?.close()
        file = nil
    }
}

/// Extrait la piste son d'un fichier audio ou vidéo vers un .m4a (pour la réécoute et la transcription).
enum AudioExtractor {
    static func extract(from source: URL, to dest: URL) async throws {
        try? FileManager.default.removeItem(at: dest)
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw TranscriptionError.unreadableFile("aucune piste son") }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw TranscriptionError.unreadableFile("format non pris en charge")
        }
        do {
            try await export.export(to: dest, as: .m4a)
        } catch {
            throw TranscriptionError.unreadableFile(error.localizedDescription)
        }
    }
}
