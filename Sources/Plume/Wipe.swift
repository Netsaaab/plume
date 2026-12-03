import AppKit
import Security
import WebKit

/// « Supprimer toutes les données » : remet Plume comme au premier lancement.
///  - les dossiers des cours (enregistrements, transcriptions, archives, matières) vont à la Corbeille ;
///  - les clés d'IA et la clé de chiffrement sont retirées du trousseau ;
///  - les connexions aux sites (IA avec ton compte, ENT) sont effacées ;
///  - tous les réglages sont effacés ;
///  puis Plume redémarre.
@MainActor
enum Wipe {
    /// Les dossiers qui partiront à la Corbeille (ceux qui existent).
    static func folders(_ library: LibraryStore) -> [URL] {
        let fm = FileManager.default
        var list = [library.root, library.localRoot]
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        list.append(support.appendingPathComponent(LibraryStore.oldFolderName, isDirectory: true))
        var seen = Set<String>()
        return list.filter { u in
            let p = u.standardizedFileURL.path
            guard !seen.contains(p), fm.fileExists(atPath: p) else { return false }
            seen.insert(p)
            return true
        }
    }

    static func everything(library: LibraryStore, controller: SessionController) async {
        if controller.isActive { controller.stop(reason: "Données supprimées.") }
        library.freeze()
        let fm = FileManager.default

        // 1. les cours, à la Corbeille (récupérables tant qu'elle n'est pas vidée)
        for u in folders(library) { try? fm.trashItem(at: u, resultingItemURL: nil) }

        // 2. le trousseau : clés d'IA, clé de chiffrement (anciens noms compris)
        for service in ["fr.plume.ia", "fr.plume.coffre", "fr.coursensourdine.ia", "fr.coursensourdine.coffre"] {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            while SecItemDelete(q as CFDictionary) == errSecSuccess {}
        }

        // 3. connexions et données des sites ouverts dans Plume
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                      modifiedSince: .distantPast)
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        URLCache.shared.removeAllCachedResponses()

        // 4. les réglages
        let d = UserDefaults.standard
        if let id = Bundle.main.bundleIdentifier { d.removePersistentDomain(forName: id) }
        d.removePersistentDomain(forName: "fr.coursensourdine.app")
        d.synchronize()

        // 5. redémarrage
        let path = Bundle.main.bundleURL.path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.3; done; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
