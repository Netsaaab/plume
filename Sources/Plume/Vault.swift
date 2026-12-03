import CommonCrypto
import CryptoKit
import Foundation
import Security

/// Chiffrement des cours rangés dans le cloud.
/// La clé vient d'un code choisi par l'utilisateur (PBKDF2-SHA256) et reste dans le trousseau du Mac.
/// Le fichier `coffre.json`, rangé avec les cours, ne contient que le sel et un témoin chiffré :
/// le même code donne la même clé sur un autre Mac.
enum Vault {
    private static let service = "fr.plume.coffre"
    /// Ancien nom de l'app : la clé enregistrée avant le changement de nom est reprise.
    private static let oldService = "fr.coursensourdine.coffre"
    private static let account = "cle"
    private static let rounds: UInt32 = 210_000
    /// Témoin chiffré dans coffre.json : le garder tel quel, sinon les cours déjà chiffrés deviendraient illisibles.
    private static let witness = "Cours en sourdine"

    struct Header: Codable {
        var salt: String
        var check: String
    }

    enum VaultError: LocalizedError {
        case wrongCode, noKey
        var errorDescription: String? {
            switch self {
            case .wrongCode: return "Ce code ne correspond pas à celui utilisé pour chiffrer ces cours."
            case .noKey: return "Le code de chiffrement n'a pas encore été saisi sur ce Mac."
            }
        }
    }

    // MARK: Clé

    static func derive(_ code: String, salt: Data) -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let pw = Array(code.utf8).map { Int8(bitPattern: $0) }
        let saltBytes = [UInt8](salt)
        _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw, pw.count, saltBytes, saltBytes.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
        return SymmetricKey(data: out)
    }

    static var key: SymmetricKey? {
        if let k = readKey(service) { return k }
        guard let old = readKey(oldService) else { return nil }
        storeKey(old)
        return old
    }

    private static func readKey(_ service: String) -> SymmetricKey? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return SymmetricKey(data: d)
    }

    static func storeKey(_ k: SymmetricKey) {
        clearKey()
        let data = k.withUnsafeBytes { Data($0) }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecAttrLabel as String: "Plume — clé de chiffrement",
                                kSecValueData as String: data]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func clearKey() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }

    // MARK: Coffre (dans le dossier des cours)

    static func headerURL(in root: URL) -> URL { root.appendingPathComponent("coffre.json") }

    static func header(in root: URL) -> Header? {
        guard let d = try? Data(contentsOf: headerURL(in: root)) else { return nil }
        return try? JSONDecoder().decode(Header.self, from: d)
    }

    /// Crée le coffre (premier Mac) ou vérifie le code (Mac suivant), puis garde la clé.
    static func unlock(code: String, root: URL) throws {
        if let h = header(in: root), let salt = Data(base64Encoded: h.salt), let check = Data(base64Encoded: h.check) {
            let k = derive(code, salt: salt)
            guard let plain = try? open(check, key: k), String(data: plain, encoding: .utf8) == witness else {
                throw VaultError.wrongCode
            }
            storeKey(k)
            return
        }
        var salt = Data(count: 16)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let k = derive(code, salt: salt)
        let check = try seal(Data(witness.utf8), key: k)
        let h = Header(salt: salt.base64EncodedString(), check: check.base64EncodedString())
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(h).write(to: headerURL(in: root), options: .atomic)
        storeKey(k)
    }

    /// La clé du trousseau ouvre bien le coffre de ce dossier.
    static func keyMatches(root: URL) -> Bool {
        guard let k = key, let h = header(in: root), let check = Data(base64Encoded: h.check),
              let plain = try? open(check, key: k) else { return false }
        return String(data: plain, encoding: .utf8) == witness
    }

    // MARK: Chiffrer / déchiffrer

    static func seal(_ data: Data, key: SymmetricKey) throws -> Data {
        guard let c = try AES.GCM.seal(data, using: key).combined else { throw VaultError.noKey }
        return c
    }

    static func open(_ data: Data, key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }
}
