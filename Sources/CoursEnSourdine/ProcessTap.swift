import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio

// MARK: - Petits outils Core Audio

private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}

enum CA {
    static func processObjects() -> [AudioObjectID] {
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func pid(_ obj: AudioObjectID) -> pid_t {
        var addr = address(kAudioProcessPropertyPID)
        var value: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        _ = AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value)
        return value
    }

    static func bundleID(_ obj: AudioObjectID) -> String {
        var addr = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let err = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, $0) }
        guard err == noErr, let v = value else { return "" }
        return v.takeRetainedValue() as String
    }

    static func isPlaying(_ obj: AudioObjectID) -> Bool {
        var addr = address(kAudioProcessPropertyIsRunningOutput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value)
        return value != 0
    }

    static func defaultOutputUID() -> String? {
        var addr = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr else { return nil }
        var uidAddr = address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let err = withUnsafeMutablePointer(to: &uid) { AudioObjectGetPropertyData(device, &uidAddr, 0, nil, &uidSize, $0) }
        guard err == noErr, let u = uid else { return nil }
        return u.takeRetainedValue() as String
    }

    /// Processus « responsable » (l'app qui a lancé un processus d'aide : WebKit, Chrome Helper…).
    private static let responsibleFn: (@convention(c) (pid_t) -> pid_t)? = {
        guard let handle = dlopen(nil, RTLD_NOW), let sym = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) (pid_t) -> pid_t).self)
    }()
    static func responsible(_ pid: pid_t) -> pid_t { responsibleFn?(pid) ?? pid }
}

// MARK: - Applications qu'on peut écouter

struct AudioApp: Identifiable, Hashable {
    let pid: pid_t
    let bundleID: String
    let name: String
    var playing: Bool
    var id: pid_t { pid }
}

enum AppCatalog {
    /// Applications ouvertes (avec une fenêtre), celles qui jouent du son en premier.
    static func list() -> [AudioApp] {
        let me = getpid()
        var playingPIDs = Set<pid_t>()
        for obj in CA.processObjects() where CA.isPlaying(obj) {
            let p = CA.pid(obj)
            playingPIDs.insert(p)
            playingPIDs.insert(CA.responsible(p))
        }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != me && $0.bundleIdentifier != nil
        }
        return apps.map {
            AudioApp(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier ?? "",
                     name: $0.localizedName ?? $0.bundleIdentifier ?? "?",
                     playing: playingPIDs.contains($0.processIdentifier))
        }
        .sorted { ($0.playing ? 0 : 1, $0.name.lowercased()) < ($1.playing ? 0 : 1, $1.name.lowercased()) }
    }
}

enum TapTarget: Equatable {
    case app(AudioApp)
    case ownWebViews   // le navigateur intégré de cette application
    case everything    // tout le son du Mac, sauf cette application

    var label: String {
        switch self {
        case .app(let a): return a.name
        case .ownWebViews: return "Navigateur intégré"
        case .everything: return "Tout le son du Mac"
        }
    }
}

enum CaptureError: LocalizedError {
    case coreAudio(String, OSStatus)
    var errorDescription: String? {
        switch self {
        case .coreAudio(let step, let s): return "Capture du son impossible (\(step), code \(s))."
        }
    }
}

// MARK: - Capture silencieuse du son d'une application (macOS 14.4+)

/// Capte le son d'une ou plusieurs applications avec une « process tap » Core Audio.
/// Avec `mute`, l'application devient muette pour l'utilisateur pendant la capture.
final class ProcessTapCapture: @unchecked Sendable {
    let target: TapTarget
    let mute: Bool
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onState: ((String) -> Void)?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var format: AVAudioFormat?
    private var current: [AudioObjectID] = []
    private var timer: DispatchSourceTimer?
    private let ioQueue = DispatchQueue(label: "cours.tap.io", qos: .userInitiated)
    private let controlQueue = DispatchQueue(label: "cours.tap.control")

    init(target: TapTarget, mute: Bool) {
        self.target = target
        self.mute = mute
    }

    private func matching() -> [AudioObjectID] {
        let me = getpid()
        var out: [AudioObjectID] = []
        for obj in CA.processObjects() {
            let p = CA.pid(obj)
            let resp = CA.responsible(p)
            switch target {
            case .app(let app):
                let bid = CA.bundleID(obj)
                if p == app.pid || resp == app.pid || (!app.bundleID.isEmpty && bid.hasPrefix(app.bundleID)) { out.append(obj) }
            case .ownWebViews:
                if p != me && resp == me { out.append(obj) }
            case .everything:
                break
            }
        }
        return out.sorted()
    }

    private func ownProcesses() -> [AudioObjectID] {
        let me = getpid()
        return CA.processObjects().filter { let p = CA.pid($0); return p == me || CA.responsible(p) == me }.sorted()
    }

    func start() throws {
        try controlQueue.sync { try refresh(force: true) }
        let t = DispatchSource.makeTimerSource(queue: controlQueue)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in try? self?.refresh(force: false) }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        controlQueue.sync { teardown() }
    }

    /// Les applications créent leurs processus audio à la demande : on suit les changements.
    private func refresh(force: Bool) throws {
        let procs = target == .everything ? ownProcesses() : matching()
        if !force && procs == current && (tapID != kAudioObjectUnknown || procs.isEmpty) { return }
        teardown()
        current = procs
        if target != .everything && procs.isEmpty {
            onState?("waiting")
            return
        }
        try build(procs)
        onState?("capturing")
    }

    private func build(_ procs: [AudioObjectID]) throws {
        let desc: CATapDescription
        if target == .everything {
            desc = CATapDescription(stereoGlobalTapButExcludeProcesses: procs)
        } else {
            desc = CATapDescription(stereoMixdownOfProcesses: procs)
        }
        desc.uuid = UUID()
        desc.name = "Plume"
        desc.muteBehavior = mute ? .muted : .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(desc, &tap)
        guard err == noErr else { throw CaptureError.coreAudio("tap", err) }
        tapID = tap

        var addr = address(kAudioTapPropertyFormat)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        err = AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &asbd)
        guard err == noErr, let fmt = AVAudioFormat(streamDescription: &asbd) else {
            teardown()
            throw CaptureError.coreAudio("format", err)
        }
        format = fmt

        guard let outUID = CA.defaultOutputUID() else {
            teardown()
            throw CaptureError.coreAudio("sortie audio", -1)
        }
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Plume",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(description as CFDictionary, &agg)
        guard err == noErr else {
            teardown()
            throw CaptureError.coreAudio("périphérique", err)
        }
        aggregateID = agg

        var proc: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, ioQueue) { [weak self] _, inInputData, _, _, _ in
            guard let self, let fmt = self.format,
                  let view = AVAudioPCMBuffer(pcmFormat: fmt, bufferListNoCopy: inInputData, deallocator: nil),
                  view.frameLength > 0,
                  let copy = copyPCMBuffer(view) else { return }
            self.onBuffer?(copy)
        }
        guard err == noErr, let proc else {
            teardown()
            throw CaptureError.coreAudio("lecture", err)
        }
        procID = proc
        err = AudioDeviceStart(agg, proc)
        guard err == noErr else {
            teardown()
            throw CaptureError.coreAudio("démarrage", err)
        }
    }

    private func teardown() {
        if aggregateID != kAudioObjectUnknown {
            if let p = procID {
                AudioDeviceStop(aggregateID, p)
                AudioDeviceDestroyIOProcID(aggregateID, p)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }
}

// MARK: - Micro (cours en présentiel)

final class MicCapture {
    private let engine = AVAudioEngine()
    private let booster = MicBoost(mode: UserDefaults.standard.string(forKey: Pref.micBoost) ?? "auto")
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onGain: ((Double) -> Void)?

    func start() throws {
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, _ in
            guard let self, let c = copyPCMBuffer(buf) else { return }
            if let g = self.booster.process(c) { self.onGain?(g) }
            self.onBuffer?(c)
        }
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}


/// Amplification automatique du micro : mesure le niveau de la voix sur les dernières secondes,
/// et monte le son seulement s'il est faible (jamais de baisse). Un limiteur doux évite la saturation.
final class MicBoost {
    static let choices: [(String, String)] = [("off", "Non"), ("auto", "Auto"), ("strong", "Fort")]
    private let maxGain: Float
    private let target: Float = 0.12        // niveau visé pour la voix (≈ -18 dBFS)
    private var levels: [Float] = []        // niveau de chaque bloc (≈ 85 ms) sur ~4 s
    private var gain: Float = 1
    private var lastReported: Float = 1

    init(mode: String) {
        switch mode {
        case "off": maxGain = 1
        case "strong": maxGain = 12
        default: maxGain = 5
        }
    }

    /// Modifie le tampon sur place ; renvoie le nouveau gain quand il a sensiblement changé.
    func process(_ buf: AVAudioPCMBuffer) -> Double? {
        guard maxGain > 1, let data = buf.floatChannelData else { return nil }
        let n = Int(buf.frameLength), chans = Int(buf.format.channelCount)
        guard n > 0 else { return nil }
        var sum: Float = 0
        for c in 0..<chans { let p = data[c]; for i in 0..<n { sum += p[i] * p[i] } }
        let rms = (sum / Float(n * chans)).squareRoot()
        levels.append(rms)
        if levels.count > 48 { levels.removeFirst(levels.count - 48) }
        // la voix = les passages les plus forts de la fenêtre (90e centile), pas le bruit de fond
        let sorted = levels.sorted()
        let voice = sorted[min(sorted.count - 1, Int(Float(sorted.count) * 0.9))]
        var wanted = gain
        if voice > 0.0015 {                 // en dessous : silence, on garde le réglage actuel
            wanted = min(maxGain, max(1, target / voice))
        }
        // descend vite (voix qui se rapproche), monte doucement (pas de bruit pompé)
        let next = wanted < gain ? max(wanted, gain * 0.6) : min(wanted, gain * 1.08)
        let start = gain
        gain = next
        if start > 1.001 || next > 1.001 {
            for c in 0..<chans {
                let p = data[c]
                for i in 0..<n {
                    let g = start + (next - start) * Float(i) / Float(n)
                    var y = p[i] * g
                    let a = abs(y)
                    if a > 0.8 { y = (y < 0 ? -1 : 1) * (0.8 + 0.2 * tanhf((a - 0.8) / 0.2)) }
                    p[i] = y
                }
            }
        }
        if abs(next - lastReported) > 0.15 * max(1, lastReported) || (next <= 1.01 && lastReported > 1.01) {
            lastReported = next
            return Double(next)
        }
        return nil
    }
}
