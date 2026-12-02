import Foundation

// « --selftest fichier [langue] » : vérification sans interface (utilisée lors de la fabrication).
if CommandLine.arguments.contains("--selftest") || CommandLine.arguments.contains("--selftest-stream") {
    SelfTest.run()
} else {
    CoursApp.main()
}
