import AVFoundation

/// Amplification automatique du micro, toujours active.
///
/// Pensée pour un amphi : la voix du prof arrive de loin, parfois très faible, avec du bruit de salle
/// (ventilation, chaises, bavardages). Le principe :
///  1. un filtre coupe les graves sous ~100 Hz (grondements, chocs sur la table) qui saturent sans rien
///     apporter à la voix ; la mesure du niveau, elle, ne regarde que la bande de la voix (au-dessus de 150 Hz) ;
///  2. le bruit de fond est suivi en continu ; un passage nettement au-dessus (≈ +10 dB) est de la voix ;
///  3. le niveau de la voix est estimé sur ses dernières secondes de parole seulement, jamais sur les silences ;
///  4. le gain vise un niveau de voix constant (≈ -20 dBFS), jamais en dessous de ×1, jusqu'à ×30 (+30 dB) ;
///  5. il monte doucement, et seulement pendant que quelqu'un parle : pendant une pause il ne bouge pas,
///     donc le bruit de fond n'est pas « pompé » ; il monte plus vite les premières secondes du cours ;
///  6. il baisse vite si la voix se rapproche ou crie, et un limiteur doux empêche toute saturation.
final class MicBoost {
    static let target: Float = 0.1            // niveau de voix visé (RMS ≈ -20 dBFS)
    static let maxGain: Float = 30            // +30 dB au plus
    private let frameSeconds = 0.02           // analyse par tranches de 20 ms

    private(set) var gain: Float = 1
    private var recentLevels: [Float] = []    // niveaux des ~3 dernières secondes (voix et silences)
    private var voiceFrames: [Float] = []     // niveaux des dernières tranches de voix (~4 s de parole)
    private var speechSeen = 0                // tranches de voix entendues depuis le début
    private var lastReported: Float = 1
    // filtre passe-haut du son (un par canal) et filtres de la mesure (bande de la voix)
    private var hp: [Biquad] = []
    private var detect: [Biquad] = []
    private var hpRate: Double = 0
    private var mono: [Float] = []

    init() {}

    /// Modifie le tampon sur place ; renvoie le nouveau gain quand il a sensiblement changé.
    @discardableResult
    func process(_ buf: AVAudioPCMBuffer) -> Double? {
        guard let data = buf.floatChannelData else { return nil }
        let n = Int(buf.frameLength), chans = Int(buf.format.channelCount)
        guard n > 0, chans > 0 else { return nil }
        let rate = buf.format.sampleRate
        if hp.count != chans || hpRate != rate {
            hp = (0..<chans).map { _ in Biquad.highPass(cutoff: 100, sampleRate: rate) }
            detect = [Biquad.highPass(cutoff: 150, sampleRate: rate), Biquad.highPass(cutoff: 150, sampleRate: rate)]
            hpRate = rate
        }
        for c in 0..<chans { hp[c].run(data[c], count: n) }
        // copie mono pour la mesure, réduite à la bande de la voix
        if mono.count < n { mono = [Float](repeating: 0, count: n) }
        for i in 0..<n {
            var v: Float = 0
            for c in 0..<chans { v += data[c][i] }
            mono[i] = v / Float(chans)
        }
        mono.withUnsafeMutableBufferPointer { m in
            detect[0].run(m.baseAddress!, count: n)
            detect[1].run(m.baseAddress!, count: n)
        }

        let frame = max(64, Int(rate * frameSeconds))
        var start = 0
        while start < n {
            let end = min(n, start + frame)
            let len = end - start
            // niveau de la voix (RMS dans sa bande) et crête du son, avant amplification
            var sum: Float = 0, peak: Float = 0
            for i in start..<end { sum += mono[i] * mono[i] }
            for c in 0..<chans {
                let p = data[c]
                for i in start..<end { peak = max(peak, abs(p[i])) }
            }
            let level = (sum / Float(len)).squareRoot()
            let from = gain
            let sudden = update(level: level, peak: peak, partial: len < frame / 2)
            // baisse brutale : appliquée dès le début de la tranche, pas en fondu
            apply(data, chans: chans, range: start..<end, from: sudden ? gain : from, to: gain)
            start = end
        }

        if abs(gain - lastReported) > 0.15 * max(1, lastReported) || (gain <= 1.01 && lastReported > 1.01) {
            lastReported = gain
            return Double(gain)
        }
        return nil
    }

    /// Fait évoluer le gain d'après une tranche de 20 ms ; vrai si le gain a dû chuter d'un coup.
    private func update(level: Float, peak: Float, partial: Bool) -> Bool {
        // bruit de fond : les passages les plus calmes des 3 dernières secondes (15e centile) ;
        // entre deux syllabes, la voix se tait toujours un instant, et c'est ce niveau-là qu'on retient
        recentLevels.append(level)
        if recentLevels.count > 150 { recentLevels.removeFirst(recentLevels.count - 150) }
        let calm = recentLevels.sorted()
        let noise = calm[Int(Float(calm.count - 1) * 0.15)]

        let isVoice = !partial && level > max(noise * 3.2, 0.000_4)
        if isVoice {
            voiceFrames.append(level)
            if voiceFrames.count > 200 { voiceFrames.removeFirst(voiceFrames.count - 200) }
            speechSeen += 1
        }

        // un son fort qui arrive d'un coup : on baisse tout de suite, sans attendre
        var sudden = false
        if peak * gain > 1.4 {
            gain = max(1, min(gain, 1.1 / max(peak, 0.000_1)))
            sudden = true
        }

        guard isVoice, voiceFrames.count >= 6 else { return sudden }   // pause : le gain ne bouge pas

        // niveau de la voix : les syllabes les plus nettes (70e centile) des dernières secondes de parole
        var sorted = voiceFrames.sorted()
        var voice = sorted[min(sorted.count - 1, Int(Float(sorted.count) * 0.7))]
        // la voix devient nettement plus forte (prof qui se rapproche) : on oublie l'ancien niveau
        let recent = voiceFrames.suffix(10).sorted()[5]
        if recent > voice * 2 {
            voiceFrames = Array(voiceFrames.suffix(10))
            sorted = voiceFrames.sorted()
            voice = sorted[min(sorted.count - 1, Int(Float(sorted.count) * 0.7))]
        }
        let wanted = min(Self.maxGain, max(1, Self.target / max(voice, 0.000_01)))

        if wanted < gain {
            gain = max(wanted, gain * 0.92)                  // baisse rapide (≈ -36 dB/s)
        } else {
            let warmup = speechSeen < 150                    // les 3 premières secondes de parole
            gain = min(wanted, gain * (warmup ? 1.045 : 1.008)) // ≈ +19 dB/s puis ≈ +3,5 dB/s
        }
        return sudden
    }

    /// Applique le gain (fondu d'une tranche à l'autre) et un limiteur doux.
    private func apply(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, chans: Int, range: Range<Int>, from: Float, to: Float) {
        let len = Float(range.count)
        let knee: Float = 0.7
        for c in 0..<chans {
            let p = data[c]
            for (k, i) in range.enumerated() {
                let g = from + (to - from) * Float(k) / len
                var y = p[i] * g
                let a = abs(y)
                if a > knee { y = (y < 0 ? -1 : 1) * (knee + (1 - knee) * tanhf((a - knee) / (1 - knee))) }
                p[i] = y
            }
        }
    }
}

/// Filtre biquad (forme directe II transposée).
struct Biquad {
    var b0: Float, b1: Float, b2: Float, a1: Float, a2: Float
    var z1: Float = 0, z2: Float = 0

    static func highPass(cutoff: Double, sampleRate: Double, q: Double = 0.7071) -> Biquad {
        let w = 2 * Double.pi * cutoff / sampleRate
        let alpha = sin(w) / (2 * q)
        let cw = cos(w)
        let a0 = 1 + alpha
        return Biquad(b0: Float((1 + cw) / 2 / a0), b1: Float(-(1 + cw) / a0), b2: Float((1 + cw) / 2 / a0),
                      a1: Float(-2 * cw / a0), a2: Float((1 - alpha) / a0))
    }

    mutating func run(_ p: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let x = p[i]
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            p[i] = y
        }
    }
}
