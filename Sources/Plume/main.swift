import Foundation

// « --selftest fichier [langue] » : vérification sans interface (utilisée lors de la fabrication).
if CommandLine.arguments.contains(where: { $0.hasPrefix("--selftest") }) {
    SelfTest.run()
} else {
    PlumeApp.main()
}
