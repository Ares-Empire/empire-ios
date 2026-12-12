import Foundation
import os
import Security

nonisolated protocol PresenceKey: Sendable {
    func publicKey() throws -> Data?
    func create() throws -> Data
    func sign(_ message: Data) throws -> Data
    func delete() throws
}

nonisolated private struct EnclavePresenceKey: PresenceKey {
    let tag: Data

    private var query: [CFString: Any] {
        [kSecClass: kSecClassKey, kSecAttrKeyClass: kSecAttrKeyClassPrivate,
         kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
         kSecAttrApplicationTag: tag, kSecAttrAccessGroup: ArestiaGroup.keychainAccessGroup]
    }

    private func find() throws -> SecKey? {
        var query = query
        query[kSecReturnRef] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try TurnOffKeyError.check(status)
        guard let item, CFGetTypeID(item) == SecKeyGetTypeID() else { throw TurnOffKeyError.unavailable }
        return (item as! SecKey)
    }

    private func spki(_ key: SecKey) throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(key),
              let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              let der = FlatdPin.p256SPKI(point: point) else { throw TurnOffKeyError.unavailable }
        return der
    }

    func publicKey() throws -> Data? { try find().map(spki) }

    func create() throws -> Data {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                                           .privateKeyUsage, &error) else {
            throw TurnOffKeyError.failure(error)
        }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
            kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs: [kSecAttrIsPermanent: true, kSecAttrApplicationTag: tag,
                                  kSecAttrAccessGroup: ArestiaGroup.keychainAccessGroup,
                                  kSecAttrAccessControl: access],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw TurnOffKeyError.failure(error)
        }
        return try spki(key)
    }

    func sign(_ message: Data) throws -> Data {
        guard let key = try find() else { throw TurnOffKeyError.unavailable }
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) else {
            throw TurnOffKeyError.failure(error)
        }
        return try TurnOffChallenge.rawSignature(der: der as Data)
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try TurnOffKeyError.check(status) }
    }
}

/// One atomic Keychain record selects the working slot. A retry reopens the other slot, including
/// after a crash between a successful POST and the local commit.
nonisolated struct PresenceRecord: Codable, Equatable, Sendable {
    struct Active: Codable, Equatable {
        let slot: Bool
        let keyID: String
        let flatdSPKI: Data
        let enrolledAt: Date?
    }

    var revision: UUID
    var active: Active?
    var candidateID: String?
    var accessory: UUID?
    var requiresChoice = false
    var missing = false

    var candidateSlot: Bool { !(active?.slot ?? false) }
}

nonisolated struct PresenceVault: Sendable {
    let storage: any FlatdKeyStore
    let key: @Sendable (Bool) -> any PresenceKey

    static func live(_ pairing: UUID) -> Self {
        let service = "de.ares-empire.arestia.presence"
        let storage = FlatdKeychain(service: service, account: pairing.uuidString,
                                    accessGroup: ArestiaGroup.keychainAccessGroup)
        return Self(storage: storage) { slot in
            let tag = "\(service).\(pairing).\(slot)"
            #if DEBUG && targetEnvironment(simulator)
            if LaunchArguments.value("-fakePresenceLink") != nil { return FakePresenceKey(tag: tag) }
            #endif
            return EnclavePresenceKey(tag: Data(tag.utf8))
        }
    }

    func load(revision: UUID) throws -> PresenceRecord {
        guard let text = try storage.read() else { return PresenceRecord(revision: revision) }
        var record = try JSONDecoder().decode(PresenceRecord.self, from: Data(text.utf8))
        // Same immutable pairing ID. Address updates and reissuing the bearer change the revision.
        if record.revision != revision {
            record.revision = revision
            try save(record)
        }
        return record
    }

    func save(_ record: PresenceRecord) throws {
        try storage.save(String(decoding: JSONEncoder().encode(record), as: UTF8.self),
                         label: record.revision.uuidString)
    }

    func candidate(_ record: inout PresenceRecord) throws -> Data {
        let signer = key(record.candidateSlot)
        if let id = record.candidateID, let publicKey = try signer.publicKey(),
           FlatKeyID(spki: publicKey).hex == id { return publicKey }
        // An inactive, unreferenced slot can remain after an interrupted swap.
        try signer.delete()
        let spki = try signer.create()
        var pending = record
        pending.candidateID = FlatKeyID(spki: spki).hex
        try save(pending)
        record = pending
        return spki
    }

    func confirm(_ record: inout PresenceRecord, id: String, flatd: Data, pin: FlatdPin,
                 enrolledAt: Date? = nil) throws {
        _ = try PresenceProtocol(spki: flatd, pin: pin)
        let slot = record.candidateSlot
        guard id == record.candidateID, let spki = try key(slot).publicKey(),
              FlatKeyID(spki: spki).hex == id else { throw FlatdError.invalidAnswer }
        var confirmed = record
        confirmed.active = .init(slot: slot, keyID: id, flatdSPKI: flatd, enrolledAt: enrolledAt)
        confirmed.candidateID = nil
        confirmed.missing = false
        try save(confirmed)
        record = confirmed
        try? key(!slot).delete()
    }

    func delete() throws {
        try key(true).delete()
        try key(false).delete()
        try storage.delete()
    }
}

/// Forget runs this only after the pairing was actually deleted, within its admitted work.
/// If the Keychain is temporarily unavailable, retry by the retired pairing's ID on next launch.
nonisolated struct PresenceRemoval: Sendable {
    let pairing: UUID
    let vault: PresenceVault
    let boards: Set<UUID>

    func finish() {
        if !boards.isEmpty { ForgottenBoards.ids.formUnion(boards) }
        let defaults = UserDefaults.standard
        let key = "Presence.cleanup.\(pairing)"
        defaults.set(true, forKey: key)
        defaults.removeObject(forKey: "Presence.\(pairing).verified")
        defaults.removeObject(forKey: "Presence.\(pairing).failures")
        defaults.removeObject(forKey: "Presence.\(pairing).stop")
        do {
            try vault.delete()
            defaults.removeObject(forKey: key)
        } catch { presenceLog.error("presence key cleanup deferred") }
    }

    static func retry() {
        let prefix = "Presence.cleanup."
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            if let id = UUID(uuidString: String(key.dropFirst(prefix.count))) {
                PresenceRemoval(pairing: id, vault: .live(id), boards: []).finish()
            }
        }
    }
}
