import AVFoundation
import Accelerate

/// Réduction du bruit du micro, au choix dans les réglages.
enum NoiseMode: String, CaseIterable, Identifiable {
    case off, plume, apple
    var id: String { rawValue }
    static let key = "audio.noise"
    static var current: NoiseMode { NoiseMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .plume }
    var label: String {
        switch self {
        case .off: return "Désactivée"
        case .plume: return "Filtre Plume"
        case .apple: return "Isolement de la voix (Apple)"
        }
    }
    var detail: String {
        switch self {
        case .off: return "Le son du micro tel quel."
        case .plume: return "Retire le bruit de fond continu (ventilation, clim, projecteur) en douceur, sans abîmer une voix lointaine."
        case .apple: return "Le traitement de FaceTime : très efficace sur les bruits proches et les bavardages, mais il peut atténuer un prof éloigné."
        }
    }
}

/// Filtre Plume : soustraction spectrale douce (filtre de Wiener « décision dirigée »).
///
/// Le son est découpé en tranches d'environ 40 ms qui se chevauchent de moitié. Pour chaque fréquence,
/// le bruit de fond est estimé par le minimum du niveau sur les ~2 dernières secondes (la voix s'arrête
/// toujours un instant entre deux syllabes, le bruit continu jamais). Chaque fréquence est ensuite atténuée
/// selon son rapport voix/bruit, jamais de plus de 15 dB, pour ne pas créer de « bruit musical » ni
/// avaler les consonnes d'une voix faible. Les très graves (< 80 Hz) sont coupés franchement.
/// Le son ressort avec un décalage fixe d'une tranche (≈ 40 ms).
final class Denoiser {
    private let n: Int, hop: Int, bins: Int
    private let log2n: vDSP_Length
    private let fft: FFTSetup
    private let window: [Float]
    private let rate: Double
    private var inFifo: [Float] = []
    private var outFifo: [Float]
    private var overlap: [Float]
    // estimations par fréquence
    private var smooth: [Float]
    private var noise: [Float]
    private var subMin: [Float]
    private var mins: [[Float]] = []
    private var subCount = 0
    private var prevGain: [Float]
    private var prevPost: [Float]
    private var frames = 0
    private let floorGain: Float = 0.18          // -15 dB au plus
    private let lowCut: Int

    init(sampleRate: Double) {
        rate = sampleRate
        var size = 256
        while Double(size) < sampleRate * 0.04 { size *= 2 }
        n = size; hop = size / 2; bins = size / 2 + 1
        log2n = vDSP_Length(log2(Double(size)))
        fft = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        // fenêtre racine de Hann : analyse × synthèse = Hann, dont les moitiés se recouvrent exactement
        window = (0..<size).map { i in Float(sin(Double.pi * (Double(i) + 0.5) / Double(size))) }
        outFifo = [Float](repeating: 0, count: size)   // décalage initial
        overlap = [Float](repeating: 0, count: size)
        smooth = [Float](repeating: 0, count: size / 2 + 1)
        noise = [Float](repeating: 0, count: size / 2 + 1)
        subMin = [Float](repeating: .greatestFiniteMagnitude, count: size / 2 + 1)
        prevGain = [Float](repeating: 1, count: size / 2 + 1)
        prevPost = [Float](repeating: 1, count: size / 2 + 1)
        lowCut = max(1, Int(80 * Double(size) / sampleRate))
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    /// Filtre un tampon sur place (tous les canaux reçoivent le même son, réduit à un canal).
    func process(_ buf: AVAudioPCMBuffer) {
        guard let data = buf.floatChannelData, abs(buf.format.sampleRate - rate) < 1 else { return }
        let count = Int(buf.frameLength), chans = Int(buf.format.channelCount)
        guard count > 0, chans > 0 else { return }
        for i in 0..<count {
            var v: Float = 0
            for c in 0..<chans { v += data[c][i] }
            inFifo.append(v / Float(chans))
        }
        while inFifo.count >= n {
            frame(Array(inFifo[0..<n]))
            inFifo.removeFirst(hop)
        }
        let take = min(count, outFifo.count)
        for c in 0..<chans {
            let p = data[c]
            for i in 0..<take { p[i] = outFifo[i] }
            for i in take..<count { p[i] = 0 }
        }
        outFifo.removeFirst(take)
    }

    private func frame(_ x: [Float]) {
        var input = [Float](repeating: 0, count: n)
        vDSP_vmul(x, 1, window, 1, &input, 1, vDSP_Length(n))
        var re = [Float](repeating: 0, count: n / 2), im = [Float](repeating: 0, count: n / 2)
        var gains = [Float](repeating: 1, count: bins)
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                input.withUnsafeBufferPointer { inp in
                    inp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                // puissance par fréquence (le compartiment 0 contient le continu en re et Nyquist en im)
                var power = [Float](repeating: 0, count: bins)
                power[0] = rp[0] * rp[0]
                power[bins - 1] = ip[0] * ip[0]
                for k in 1..<(n / 2) { power[k] = rp[k] * rp[k] + ip[k] * ip[k] }
                gains = estimate(power)
                rp[0] *= gains[0]; ip[0] *= gains[bins - 1]
                for k in 1..<(n / 2) { rp[k] *= gains[k]; ip[k] *= gains[k] }
                vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                input.withUnsafeMutableBufferPointer { outp in
                    outp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(n / 2))
                    }
                }
            }
        }
        // retour en temps : échelle de vDSP (×2 à l'aller, ×n au retour) puis fenêtre de synthèse
        let scale = 1 / Float(2 * n)
        for i in 0..<n { overlap[i] += input[i] * window[i] * scale }
        outFifo.append(contentsOf: overlap[0..<hop])
        overlap.removeFirst(hop)
        overlap.append(contentsOf: [Float](repeating: 0, count: hop))
    }

    private func estimate(_ power: [Float]) -> [Float] {
        frames += 1
        let sub = max(4, Int(0.25 * rate / Double(hop)))     // sous-fenêtres de 0,25 s, 8 conservées (≈ 2 s)
        var g = [Float](repeating: 1, count: bins)
        for k in 0..<bins {
            smooth[k] = frames == 1 ? power[k] : 0.75 * smooth[k] + 0.25 * power[k]
            subMin[k] = min(subMin[k], smooth[k])
        }
        subCount += 1
        if subCount >= sub {
            mins.append(subMin)
            if mins.count > 8 { mins.removeFirst() }
            subMin = [Float](repeating: .greatestFiniteMagnitude, count: bins)
            subCount = 0
        }
        // tant qu'on n'a pas une sous-fenêtre complète, on prend le minimum en cours
        for k in 0..<bins {
            var m = subMin[k]
            for w in mins { m = min(m, w[k]) }
            noise[k] = 1.6 * m                                 // le minimum sous-estime la moyenne du bruit
        }
        for k in 0..<bins {
            if k < lowCut { g[k] = 0.05; continue }
            let nk = max(noise[k], 1e-12)
            let post = power[k] / nk
            let prio = 0.96 * prevGain[k] * prevGain[k] * prevPost[k] + 0.04 * max(post - 1, 0)
            g[k] = max(floorGain, prio / (1 + prio))
            prevGain[k] = g[k]; prevPost[k] = post
        }
        // lissage léger d'une fréquence à ses voisines (moins d'artefacts)
        var out = g
        for k in 1..<(bins - 1) where k >= lowCut { out[k] = 0.25 * g[k - 1] + 0.5 * g[k] + 0.25 * g[k + 1] }
        return out
    }
}
