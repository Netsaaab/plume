import Foundation

// « --selftest fichier [langue] » : vérification sans interface (utilisée lors de la fabrication).
// Ancien identifiant de l'app (fr.coursensourdine.app) : on reprend une fois ses réglages.
do {
    let d = UserDefaults.standard
    if !d.bool(forKey: "reglagesRepris"), ProcessInfo.processInfo.environment["COURS_DEMO"] == nil,
       let old = d.persistentDomain(forName: "fr.coursensourdine.app") {
        for (k, v) in old where d.object(forKey: k) == nil { d.set(v, forKey: k) }
        d.set(true, forKey: "reglagesRepris")
    }
}

if CommandLine.arguments.contains(where: { $0.hasPrefix("--selftest") }) {
    SelfTest.run()
} else {
    UserFonts.registerAll()
    PlumeApp.main()
}
