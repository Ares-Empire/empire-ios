import CryptoKit
import Foundation

/// A radio response can only be made from a challenge verified against this pairing.
nonisolated struct PresenceProtocol: Sendable {
    static let service = "7240D4E5-53E4-493C-865B-036B161DE421"
    private let flatd: P256.Signing.PublicKey
    private let digest: Data

    init(spki: Data, pin: FlatdPin) throws {
        guard pin.matches(spki: spki) else { throw FlatdError.invalidAnswer }
        flatd = try .init(derRepresentation: spki)
        digest = Data(SHA256.hash(data: spki))
    }

    static func enrolment(pin: FlatdPin, id: FlatKeyID, code: String) -> Data {
        Data("flat-presence-enrol-v1".utf8) + FlatKeyID.decodeHex(pin.hex) + id.bytes + Data(code.utf8)
    }

    static func challengeSignedBytes(_ frame: Data) -> Data {
        Data("flat-presence-challenge-v1".utf8) + frame.dropFirst().prefix(32)
    }

    func response(to challenge: Data, id: FlatKeyID, sign: (Data) throws -> Data) throws -> Data {
        guard challenge.count == 97, challenge.first == 1 else { throw FlatdError.invalidAnswer }
        let nonce = challenge.dropFirst().prefix(32)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: challenge.suffix(64))
        guard flatd.isValidSignature(signature, for: Self.challengeSignedBytes(challenge)) else {
            throw FlatdError.invalidAnswer
        }
        let raw = try sign(Data("flat-presence-v1".utf8) + digest + nonce)
        guard raw.count == 64 else { throw FlatdError.invalidAnswer }
        return Data([1]) + id.bytes + raw
    }
}
