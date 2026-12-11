#if DEBUG && targetEnvironment(simulator)
import CryptoKit
import Foundation
import Security

/// The simulator has no Secure Enclave. Only an explicit fake launch uses this key, and only on loopback.
struct FakeAlarmTurnOffKey: AlarmTurnOffKey {
    let pairingID: UUID

    func publicKey() throws -> Data? { try load()?.publicKey.derRepresentation }

    func create() throws -> Data {
        let key = P256.Signing.PrivateKey()
        var item = query
        item[kSecValueData] = key.rawRepresentation
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        try TurnOffKeyError.check(SecItemAdd(item as CFDictionary, nil))
        return key.publicKey.derRepresentation
    }

    func sign(_ message: Data, reason: String) async throws -> Data {
        guard let key = try load() else { throw TurnOffKeyError.unavailable }
        return try key.signature(for: message).rawRepresentation
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try TurnOffKeyError.check(status) }
    }

    func allows(_ url: URL) -> Bool {
        url.scheme == "https" && url.host() == "127.0.0.1"
    }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "de.ares-empire.arestia.fake-turn-off",
         kSecAttrAccount: pairingID.uuidString]
    }

    private func load() throws -> P256.Signing.PrivateKey? {
        var query = query
        query[kSecReturnData] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try TurnOffKeyError.check(status)
        guard let data = item as? Data else { throw TurnOffKeyError.unavailable }
        return try P256.Signing.PrivateKey(rawRepresentation: data)
    }
}
#endif
