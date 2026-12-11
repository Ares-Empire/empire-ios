import CryptoKit
import Foundation

/// B447 C4. Offsets include the leading version byte; the two signed messages use the wire bytes directly.
nonisolated struct TurnOffChallenge: Sendable {
    private static let version: UInt8 = 1
    private static let action: UInt8 = 1
    private let bytes: Data
    private let homeDigest: Data

    let state: FlatAlarm.State
    let sinceMicroseconds: UInt64
    let expiresMicroseconds: UInt64

    init(bytes: Data, spki: Data, homePin: FlatdPin) throws {
        guard bytes.count == 118, bytes.first == Self.version, homePin.matches(spki: spki) else {
            throw FlatdError.invalidAnswer
        }
        let bytes = Data(bytes)
        let publicKey = try P256.Signing.PublicKey(derRepresentation: spki)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: bytes[54..<118])
        guard publicKey.isValidSignature(signature, for: Self.challengeSignedBytes(bytes)) else {
            throw FlatdError.invalidAnswer
        }
        switch bytes[33] {
        case 1: state = .exiting
        case 2: state = .armed
        case 3: state = .entry
        case 4: state = .alarm
        default: throw FlatdError.invalidAnswer
        }
        self.bytes = bytes
        homeDigest = Data(SHA256.hash(data: spki))
        sinceMicroseconds = Self.integer(bytes[34..<42])
        expiresMicroseconds = Self.integer(bytes[46..<54])
    }

    private static func integer(_ bytes: Data) -> UInt64 {
        bytes.reduce(0) { ($0 << 8) | UInt64($1) }
    }

    func matches(_ alarm: FlatAlarm) -> Bool {
        state == alarm.state && sinceMicroseconds == alarm.sinceMicroseconds
    }

    func isFresh(at now: Date) -> Bool {
        now.timeIntervalSince1970 * 1_000_000 < Double(expiresMicroseconds)
    }

    static func challengeSignedBytes(_ bytes: Data) -> Data {
        Data("flat-turn-off-challenge-v1".utf8) + bytes[1..<54]
    }

    func responseSignedBytes(keyID: TurnOffKeyID) -> Data {
        Data("flat-turn-off-v1".utf8) + Data([Self.action]) + homeDigest + keyID.bytes
            + bytes[42..<46] + bytes[1..<42]
    }

    func response(keyID: TurnOffKeyID, rawSignature: Data) throws -> Data {
        guard rawSignature.count == 64 else { throw FlatdError.invalidAnswer }
        return Data([Self.version, Self.action]) + keyID.bytes + bytes[1..<9] + rawSignature
    }

    static func rawSignature(der: Data) throws -> Data {
        try P256.Signing.ECDSASignature(derRepresentation: der).rawRepresentation
    }

    static func enrolmentSignedBytes(homePin: FlatdPin, keyID: TurnOffKeyID, code: String) -> Data {
        Data("flat-turn-off-enrol-v1".utf8) + TurnOffKeyID.decodeHex(homePin.hex) + keyID.bytes + Data(code.utf8)
    }

    static func decodeBase64URL(_ text: String) -> Data? {
        guard text.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        let base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padding = (4 - base64.utf8.count % 4) % 4
        return Data(base64Encoded: base64 + String(repeating: "=", count: padding))
    }

    static func base64URL(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

nonisolated struct TurnOffKeyID: Equatable, Sendable {
    let bytes: Data

    init(spki: Data) {
        bytes = Data(SHA256.hash(data: spki).prefix(8))
    }

    init?(hex: String) {
        guard hex.utf8.count == 16 else { return nil }
        let bytes = Self.decodeHex(hex)
        guard bytes.count == 8 else { return nil }
        self.bytes = bytes
    }

    var hex: String { bytes.map { String(format: "%02x", $0) }.joined() }
    var fingerprint: String { String(hex.prefix(8)) }

    fileprivate static func decodeHex(_ hex: String) -> Data {
        let digits = Array(hex.utf8)
        guard digits.count.isMultiple(of: 2), digits.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return Data() }
        return Data(stride(from: 0, to: digits.count, by: 2).compactMap {
            UInt8(String(decoding: digits[$0..<($0 + 2)], as: UTF8.self), radix: 16)
        })
    }
}
