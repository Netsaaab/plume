import AppKit
import CryptoKit
import Foundation

/// Mises à jour automatiques : Plume regarde sur GitHub s'il existe une version plus récente,
/// la télécharge, la vérifie, puis la met à la place de l'ancienne (au redémarrage, ou en quittant l'app).
/// Seul GitHub est contacté ; aucun cours ni réglage n'est envoyé.
@MainActor
final class Updater: ObservableObject {
    static let repo = "Netsaaab/plume"

    struct Release: Equatable {
        let build: Int
        let zip: URL
        let digest: String?      // « sha256:… » donné par GitHub
        let page: URL
    }

    enum Phase: Equatable {
        case idle, checking, upToDate, downloading, ready, failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var release: Release?
    @Published private(set) var lastCheck: Date?
    private var preparedApp: URL?
    /// Le numéro de la version téléchargée et prête.
    private var preparedBuild = 0
    private var timer: Timer?

    var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    var enabled: Bool { UserDefaults.standard.object(forKey: Pref.autoUpdate) as? Bool ?? true }

    /// L'app tourne depuis un endroit où elle peut être remplacée.
    var canReplace: Bool {
        let app = Bundle.main.bundleURL
        if app.path.contains("/AppTranslocation/") { return false }
        return FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    func start() {
        guard !Demo.isOn, currentBuild > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            Task { await self?.check(manual: false) }
        }
        // toutes les heures, et quand on revient sur l'app : une version prête est remplacée par une plus récente
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(manual: false) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, (self.lastCheck.map { Date().timeIntervalSince($0) > 1800 } ?? true) else { return }
                Task { await self.check(manual: false) }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.installOnQuit() }
        }
    }

    // MARK: Recherche

    func check(manual: Bool) async {
        if !manual && !enabled { return }
        if phase == .downloading || phase == .checking { return }
        let wasReady = phase == .ready
        phase = .checking
        do {
            // les dernières versions publiées : on prend le plus grand numéro (« latest » de GitHub
            // peut désigner une version plus ancienne quand deux sont publiées à la même seconde)
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases?per_page=10")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("Plume/\(currentBuild)", forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 30
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw UpdateError.message("GitHub ne répond pas pour l'instant.")
            }
            lastCheck = Date()
            let newest = list
                .filter { ($0["draft"] as? Bool) != true && ($0["prerelease"] as? Bool) != true }
                .compactMap(Self.parse)
                .max { $0.build < $1.build }
            guard let r = newest, r.build > currentBuild else {
                release = nil
                phase = .upToDate
                return
            }
            // déjà prête : rien à refaire
            if wasReady, preparedApp != nil, r.build <= preparedBuild {
                phase = .ready
                return
            }
            release = r
            if enabled || manual || wasReady {
                await download(r)
            } else {
                phase = .idle
            }
        } catch {
            phase = wasReady && preparedApp != nil ? .ready : (manual ? .failed(Self.describe(error)) : .idle)
        }
    }

    nonisolated static func parse(_ json: [String: Any]) -> Release? {
        guard let tag = json["tag_name"] as? String, tag.hasPrefix("build-"),
              let build = Int(tag.dropFirst(6)),
              let assets = json["assets"] as? [[String: Any]],
              let zip = assets.first(where: { ($0["name"] as? String) == "Plume.zip" }),
              let urlString = zip["browser_download_url"] as? String,
              let url = URL(string: urlString), url.scheme == "https",
              url.host == "github.com" || url.host?.hasSuffix(".githubusercontent.com") == true
        else { return nil }
        let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? URL(string: "https://github.com/\(repo)/releases")!
        return Release(build: build, zip: url, digest: zip["digest"] as? String, page: page)
    }

    // MARK: Téléchargement et vérification

    private func download(_ r: Release) async {
        phase = .downloading
        do {
            let (tmp, resp) = try await URLSession.shared.download(from: r.zip)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.message("Téléchargement refusé par GitHub.") }
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("plume-maj-\(r.build)", isDirectory: true)
            try? FileManager.default.removeItem(at: work)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = work.appendingPathComponent("Plume.zip")
            try FileManager.default.moveItem(at: tmp, to: zip)

            // 1. empreinte annoncée par GitHub
            if let d = r.digest, d.hasPrefix("sha256:") {
                let sum = SHA256.hash(data: try Data(contentsOf: zip, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
                guard sum == d.dropFirst(7).lowercased() else { throw UpdateError.message("Le fichier téléchargé est abîmé.") }
            }
            // 2. décompression
            guard Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]) == 0 else { throw UpdateError.message("Décompression impossible.") }
            let app = work.appendingPathComponent("Plume.app")
            // 3. c'est bien Plume, dans la version annoncée
            guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
                  info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
                  Int(info["CFBundleVersion"] as? String ?? "") == r.build else {
                throw UpdateError.message("Le fichier téléchargé n'est pas la bonne application.")
            }
            // 4. signature intacte, et même signataire que l'app actuelle quand elle en a un
            guard Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
                throw UpdateError.message("La signature de la nouvelle version n'est pas valide.")
            }
            if let req = Self.designatedRequirement(Bundle.main.bundleURL), !req.contains("cdhash") {
                guard Self.run("/usr/bin/codesign", ["--verify", "-R=\(req)", app.path]) == 0 else {
                    throw UpdateError.message("La nouvelle version n'est pas signée comme l'actuelle.")
                }
            }
            _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
            // une version plus ancienne déjà prête est remplacée
            if let old = preparedApp, old != app { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
            preparedApp = app
            preparedBuild = r.build
            phase = .ready
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    // MARK: Installation

    /// « Redémarrer » : on vérifie d'abord qu'il n'y a pas plus récent (on passe alors directement à la dernière version).
    func installLatest(relaunch: Bool) {
        Task {
            await check(manual: true)
            if phase == .ready { install(relaunch: relaunch) }
        }
    }

    /// Remplace l'app par la nouvelle version ; `relaunch` : la rouvrir ensuite.
    func install(relaunch: Bool) {
        guard let app = preparedApp, canReplace else { return }
        let dest = Bundle.main.bundleURL
        let script = """
        #!/bin/bash
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.3; done
        DEST="$1"; NEW="$2"; BAK="$1.ancienne"
        rm -rf "$BAK"
        if mv "$DEST" "$BAK" && /usr/bin/ditto "$NEW" "$DEST"; then
          rm -rf "$BAK"
        else
          rm -rf "$DEST"; mv "$BAK" "$DEST"
        fi
        rm -rf "$(dirname "$NEW")"
        \(relaunch ? "/usr/bin/open \"$DEST\"" : "")
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plume-installe.sh")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [url.path, dest.path, app.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            preparedApp = nil
            if relaunch { NSApp.terminate(nil) }
        } catch {
            phase = .failed("Installation impossible : \(error.localizedDescription)")
        }
    }

    /// En quittant l'app : la mise à jour prête est installée, sans rouvrir l'app.
    func installOnQuit() {
        if phase == .ready, enabled, preparedApp != nil, canReplace { install(relaunch: false) }
    }

    // MARK: Outils

    private enum UpdateError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    private static func describe(_ e: Error) -> String {
        if let u = e as? URLError, u.code == .notConnectedToInternet { return "Pas de connexion internet." }
        return e.localizedDescription
    }

    @discardableResult
    nonisolated static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Exigence de signature de l'app (vide ou « cdhash » si elle n'est signée qu'en local).
    nonisolated static func designatedRequirement(_ app: URL) -> String? {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-d", "-r-", app.path]
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        guard let line = out.split(separator: "\n").first(where: { $0.hasPrefix("designated => ") }) else { return nil }
        return String(line.dropFirst("designated => ".count))
    }
}
