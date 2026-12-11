import Foundation
import LocalAuthentication
import Security

@MainActor
protocol AlarmTurnOffKey {
    func publicKey() throws -> Data?
    func create() throws -> Data
    func sign(_ message: Data, reason: String) async throws -> Data
    func delete() throws
    func allows(_ url: URL) -> Bool
}

nonisolated enum TurnOffKeyError: Error {
    case unavailable
    case cancelled
    case security(OSStatus)

    static func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecUserCanceled, errSecAuthFailed: throw Self.cancelled
        default: throw Self.security(status)
        }
    }

    static func failure(_ error: Unmanaged<CFError>?) -> Self {
        guard let error = error?.takeRetainedValue() else { return .unavailable }
        return CFErrorGetCode(error) == Int(errSecUserCanceled) || CFErrorGetCode(error) == Int(errSecAuthFailed)
            ? .cancelled : .unavailable
    }
}

struct SecureEnclaveTurnOffKey: AlarmTurnOffKey {
    let tag: Data

    init(pairingID: UUID) {
        tag = Data("de.ares-empire.arestia.turn-off.\(pairingID.uuidString)".utf8)
    }

    func publicKey() throws -> Data? {
        let context = LAContext()
        context.interactionNotAllowed = true
        defer { context.invalidate() }
        return try Self.find(tag: tag, context: context).map(Self.spki)
    }

    func create() throws -> Data {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           [.privateKeyUsage, .userPresence], &error) else {
            throw TurnOffKeyError.failure(error)
        }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrApplicationTag: tag,
                kSecAttrAccessControl: access,
            ],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw TurnOffKeyError.failure(error)
        }
        return try Self.spki(key)
    }

    func sign(_ message: Data, reason: String) async throws -> Data {
        SystemPrompt.begin()
        defer { SystemPrompt.end() }
        let worker = Task.detached { [tag] in
            try Self.signOnce(message, tag: tag, reason: reason)
        }
        let signature = try await worker.value
        try Task.checkCancellation()
        return signature
    }

    private nonisolated static func signOnce(_ message: Data, tag: Data, reason: String) throws -> Data {
        let context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 0
        context.localizedReason = reason
        defer { context.invalidate() }

        guard let key = try find(tag: tag, context: context) else { throw TurnOffKeyError.unavailable }
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) else {
            throw TurnOffKeyError.failure(error)
        }
        return try TurnOffChallenge.rawSignature(der: der as Data)
    }

    func delete() throws {
        let status = SecItemDelete(Self.query(tag) as CFDictionary)
        if status != errSecItemNotFound { try TurnOffKeyError.check(status) }
    }

    func allows(_ url: URL) -> Bool { true }

    private nonisolated static func query(_ tag: Data) -> [CFString: Any] {
        [
            kSecClass: kSecClassKey,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecAttrApplicationTag: tag,
        ]
    }

    private nonisolated static func find(tag: Data, context: LAContext) throws -> SecKey? {
        var query = query(tag)
        query[kSecReturnRef] = true
        query[kSecUseAuthenticationContext] = context
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try TurnOffKeyError.check(status)
        guard let item, CFGetTypeID(item) == SecKeyGetTypeID() else { throw TurnOffKeyError.unavailable }
        return (item as! SecKey)
    }

    private nonisolated static func spki(_ key: SecKey) throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(key),
              let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              let spki = FlatdPin.p256SPKI(point: point) else { throw TurnOffKeyError.unavailable }
        return spki
    }
}
