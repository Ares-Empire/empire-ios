#if DEBUG && targetEnvironment(simulator)
import CryptoKit
import Foundation

nonisolated struct FakePresenceKey: PresenceKey {
    let tag: String

    private var storage: FlatdKeychain {
        FlatdKeychain(service: "de.ares-empire.arestia.fake-presence", account: tag, accessGroup: nil)
    }

    private func load() throws -> P256.Signing.PrivateKey? {
        guard let value = try storage.read(), let data = Data(base64Encoded: value) else { return nil }
        return try P256.Signing.PrivateKey(rawRepresentation: data)
    }

    func publicKey() throws -> Data? { try load()?.publicKey.derRepresentation }

    func create() throws -> Data {
        let key = P256.Signing.PrivateKey()
        try storage.save(key.rawRepresentation.base64EncodedString(), label: tag)
        return key.publicKey.derRepresentation
    }

    func sign(_ message: Data) throws -> Data {
        guard let key = try load() else { throw TurnOffKeyError.unavailable }
        return try key.signature(for: message).rawRepresentation
    }

    func delete() throws { try storage.delete() }
}

struct FakePresence {
    let state: String
    var row: PresenceRow {
        switch state {
        case "remote": .homeRequired
        case "empty", "error", "setup": .notSetUp
        case "pair": .pair
        case "missing": .missing
        default: .on
        }
    }

    var line: PresenceLine? {
        let time = Calendar.current.date(bySettingHour: 18, minute: 2, second: 0, of: .now) ?? .now
        switch state {
        case "here", "on": return .here(time)
        case "away": return .away(time)
        case "unknown": return .unknown("no board")
        case "missing": return .missing
        case "verified": return .verified(time)
        case "connecting": return .connecting
        case "off": return .off
        case "stopped": return .stopped(.failures)
        case "locked": return .stopped(.locked)
        case "unauthorized": return .stopped(.unauthorized)
        case "unknownKey": return .stopped(.unknownKey)
        case "badSignature": return .stopped(.badSignature)
        default: return nil
        }
    }
}
#endif
