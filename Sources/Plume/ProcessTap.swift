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
    private(set) var mute: Bool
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

    /// Couper ou rétablir le son de l'application pendant la capture (la capture continue).
    func setMuted(_ m: Bool) {
        controlQueue.async { [weak self] in
            guard let self, self.mute != m else { return }
            self.mute = m
            try? self.refresh(force: true)
        }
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
    private let booster = MicBoost()
    private var denoiser: Denoiser?
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onGain: ((Double) -> Void)?
    /// Réduction du bruit réellement appliquée (l'isolement d'Apple peut être refusé par le micro).
    private(set) var mode: NoiseMode = .off

    func start(mode wanted: NoiseMode = NoiseMode.current) throws {
        let input = engine.inputNode
        mode = wanted
        if wanted == .apple {
            do {
                try input.setVoiceProcessingEnabled(true)
                // ne pas baisser le son des autres apps pendant l'enregistrement
                input.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                _ = engine.mainMixerNode          // le traitement d'Apple a besoin d'une sortie branchée
                engine.mainMixerNode.outputVolume = 0
            } catch {
                NSLog("Plume: isolement de la voix indisponible (\(error.localizedDescription)), filtre Plume à la place")
                mode = .plume
            }
        }
        let fmt = input.outputFormat(forBus: 0)
        if mode == .plume { denoiser = Denoiser(sampleRate: fmt.sampleRate) }
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, _ in
            guard let self, let c = copyPCMBuffer(buf) else { return }
            self.denoiser?.process(c)
            if let g = self.booster.process(c) { self.onGain?(g) }
            self.onBuffer?(c)
        }
        do {
            try engine.start()
        } catch where mode == .apple {
            // repli : micro sans traitement d'Apple, avec le filtre Plume
            input.removeTap(onBus: 0)
            try? input.setVoiceProcessingEnabled(false)
            mode = .plume
            let f = input.outputFormat(forBus: 0)
            denoiser = Denoiser(sampleRate: f.sampleRate)
            input.installTap(onBus: 0, bufferSize: 4096, format: f) { [weak self] buf, _ in
                guard let self, let c = copyPCMBuffer(buf) else { return }
                self.denoiser?.process(c)
                if let g = self.booster.process(c) { self.onGain?(g) }
                self.onBuffer?(c)
            }
            try engine.start()
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if mode == .apple { try? engine.inputNode.setVoiceProcessingEnabled(false) }
    }
}
