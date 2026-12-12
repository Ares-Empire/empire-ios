import CryptoKit
import Foundation
import Testing
@testable import Arestia

struct PresenceProtocolTests {
    private final class Anchor {}
    private struct Vector: Decodable {
        let test_private_scalars_hex: [String: String]
        let flatd_spki_der_b64: Data
        let flatd_spki_sha256_hex: String
        let phone_spki_der_b64: Data
        let phone_key_id_hex: String
        let challenge_hex: String
        let challenge_signed_bytes_hex: String
        let response_signed_bytes_hex: String
        let response_hex: String
        let enrol_code: String
        let enrol_signed_bytes_hex: String
        let enrol_proof_hex: String
        let invalid_challenges: [String: String]
    }

    @Test func sharedVector() throws {
        let url = try #require(Bundle(for: Anchor.self).url(forResource: "presence-vector", withExtension: "json"))
        let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: url))
        let pin = try #require(FlatdPin(vector.flatd_spki_sha256_hex))
        let wire = try PresenceProtocol(spki: vector.flatd_spki_der_b64, pin: pin)
        #expect(throws: FlatdError.invalidAnswer) { try PresenceProtocol(spki: vector.phone_spki_der_b64, pin: pin) }
        let scalar = try #require(vector.test_private_scalars_hex["phone"])
        let phone = try P256.Signing.PrivateKey(rawRepresentation: FlatKeyID.decodeHex(scalar))
        #expect(phone.publicKey.derRepresentation == vector.phone_spki_der_b64)
        let key = FlatKeyID(spki: vector.phone_spki_der_b64)
        #expect(key.hex == vector.phone_key_id_hex)
        let challenge = FlatKeyID.decodeHex(vector.challenge_hex)
        #expect(PresenceProtocol.challengeSignedBytes(challenge) == FlatKeyID.decodeHex(vector.challenge_signed_bytes_hex))
        let expected = FlatKeyID.decodeHex(vector.response_signed_bytes_hex)
        let signed = try wire.response(to: challenge, id: key) { message in
            #expect(message == expected)
            return try TurnOffChallenge.rawSignature(der: phone.signature(for: message).derRepresentation)
        }
        let reference = FlatKeyID.decodeHex(vector.response_hex)
        #expect(signed.count == 73 && signed.prefix(9) == reference.prefix(9))
        for frame in [signed, reference] {
            let signature = try P256.Signing.ECDSASignature(rawRepresentation: frame.suffix(64))
            #expect(phone.publicKey.isValidSignature(signature, for: expected))
            #expect(try TurnOffChallenge.rawSignature(der: signature.derRepresentation) == frame.suffix(64))
        }
        let proof = PresenceProtocol.enrolment(pin: pin, id: key, code: vector.enrol_code)
        #expect(proof == FlatKeyID.decodeHex(vector.enrol_signed_bytes_hex))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: FlatKeyID.decodeHex(vector.enrol_proof_hex))
        #expect(phone.publicKey.isValidSignature(signature, for: proof))
        for (name, value) in vector.invalid_challenges {
            #expect(throws: (any Error).self) {
                try wire.response(to: FlatKeyID.decodeHex(value), id: key) { _ in
                    Issue.record("Signed invalid challenge \(name)")
                    return Data()
                }
            }
        }
    }

    @Test func appDeclaresTheAdvertisedService() {
        let info = Bundle.main.infoDictionary
        #expect(info?["NSAccessorySetupKitSupports"] as? [String] == ["Bluetooth"])
        #expect(info?["NSAccessorySetupBluetoothServices"] as? [String] == [PresenceProtocol.service])
        #expect((info?["UIBackgroundModes"] as? [String])?.contains("bluetooth-central") == true)
    }
}
