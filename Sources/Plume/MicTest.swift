import AVFoundation
import SwiftUI

/// Test du micro dans les réglages : le niveau de la voix en direct, avec l'amplification choisie.
@MainActor
final class MicTester: ObservableObject {
    @Published var level: Double = 0         // 0…1
    @Published var running = false
    private var engine: AVAudioEngine?

    func start() {
        guard !running else { return }
        let e = AVAudioEngine()
        let input = e.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.channelCount > 0 else { return }
        let booster = MicBoost(mode: UserDefaults.standard.string(forKey: Pref.micBoost) ?? "auto")
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in
            guard let copy = copyPCMBuffer(buf) else { return }
            _ = booster.process(copy)
            guard let d = copy.floatChannelData else { return }
            let n = Int(copy.frameLength)
            var sum: Float = 0
            for i in 0..<n { sum += d[0][i] * d[0][i] }
            let rms = n > 0 ? (sum / Float(n)).squareRoot() : 0
            // échelle en décibels : -60 dB → 0, 0 dB → 1
            let db = 20 * log10(max(rms, 0.000_01))
            let v = Double(min(1, max(0, (db + 60) / 60)))
            Task { @MainActor in self?.level = self.map { $0.level * 0.6 + v * 0.4 } ?? v }
        }
        do {
            try e.start()
            engine = e
            running = true
        } catch {
            input.removeTap(onBus: 0)
        }
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        running = false
        level = 0
    }
}

struct MicTestRow: View {
    @StateObject private var tester = MicTester()

    var body: some View {
        HStack(spacing: 10) {
            Button(tester.running ? "Arrêter le test" : "Tester le micro") {
                if tester.running { tester.stop() } else { tester.start() }
            }
            .buttonStyle(OutlineButton(compact: true))
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<18, id: \.self) { i in
                    let on = tester.running && Double(i) / 18 < tester.level
                    RoundedRectangle(cornerRadius: 2)
                        .fill(on ? (i > 14 ? Color.orange : Color.green) : Color.primary.opacity(0.1))
                        .frame(width: 5, height: 6 + CGFloat(i) * 1.1)
                }
            }
            .animation(.easeOut(duration: 0.08), value: tester.level)
            if tester.running {
                Text("Parle : avec l'amplification choisie").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .onDisappear { tester.stop() }
    }
}
