import CryptoKit
import Foundation
import Testing
@testable import Arestia

struct TurnOffProtocolTests {
    private struct Vector: Decodable {
        let flatdSpkiDerB64: String
        let flatdSpkiSha256Hex: String
        let phoneSpkiDerB64: String
        let keyIdHex: String
        let sinceIso: String
        let sinceEpochUs: UInt64
        let expiresEpochUs: UInt64
        let challengeB64url: String
        let challengeHex: String
        let challengeSignedBytesHex: String
        let challengeSignatureHex: String
        let responseSignedBytesHex: String
        let responseSignatureHex: String
        let responseB64url: String
        let responseHex: String
        let responseLength: Int

        private enum CodingKeys: String, CodingKey {
            case flatdSpkiDerB64 = "flatd_spki_der_b64"
            case flatdSpkiSha256Hex = "flatd_spki_sha256_hex"
            case phoneSpkiDerB64 = "phone_spki_der_b64"
            case keyIdHex = "key_id_hex"
            case sinceIso = "since_iso"
            case sinceEpochUs = "since_epoch_us"
            case expiresEpochUs = "expires_epoch_us"
            case challengeB64url = "challenge_b64url"
            case challengeHex = "challenge_hex"
            case challengeSignedBytesHex = "challenge_signed_bytes_hex"
            case challengeSignatureHex = "challenge_signature_hex"
            case responseSignedBytesHex = "response_signed_bytes_hex"
            case responseSignatureHex = "response_signature_hex"
            case responseB64url = "response_b64url"
            case responseHex = "response_hex"
            case responseLength = "response_length"
        }

        init() throws {
            let bundle = Bundle(for: BundleAnchor.self)
            let file = try #require(bundle.url(forResource: "turn-off-vector", withExtension: "json"))
            self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        }
    }

    private final class BundleAnchor {}

    private func hex(_ bytes: Data) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    @Test func verifiesPinnedChallengeAndBuildsExactResponseBytes() throws {
        let vector = try Vector()
        let pin = try #require(FlatdPin(vector.flatdSpkiSha256Hex))
        let spki = try #require(Data(base64Encoded: vector.flatdSpkiDerB64))
        let phoneSPKI = try #require(Data(base64Encoded: vector.phoneSpkiDerB64))
        let keyID = TurnOffKeyID(spki: phoneSPKI)
        let bytes = try #require(TurnOffChallenge.decodeBase64URL(vector.challengeB64url))
        #expect(hex(bytes) == vector.challengeHex)
        #expect(keyID.hex == vector.keyIdHex)
        #expect(pin.matches(spki: spki))
        #expect(!pin.matches(spki: phoneSPKI))
        #expect(hex(TurnOffChallenge.challengeSignedBytes(bytes)) == vector.challengeSignedBytesHex)

        let challenge = try TurnOffChallenge(bytes: bytes, spki: spki, homePin: pin)
        #expect(challenge.state == .entry)
        #expect(challenge.sinceMicroseconds == vector.sinceEpochUs)
        #expect(challenge.expiresMicroseconds == vector.expiresEpochUs)
        #expect(FlatdDate.epochMicroseconds(vector.sinceIso) == vector.sinceEpochUs)
        #expect(FlatdDate.epochMicroseconds("2026-12-11T07:00:45.654460+01:00") == vector.sinceEpochUs)
        let signedBytes = challenge.responseSignedBytes(keyID: keyID)
        #expect(hex(signedBytes) == vector.responseSignedBytesHex)

        let expected = try #require(TurnOffChallenge.decodeBase64URL(vector.responseB64url))
        let rawSignature = Data(expected.suffix(64))
        #expect(hex(rawSignature) == vector.responseSignatureHex)
        let phone = try P256.Signing.PublicKey(derRepresentation: phoneSPKI)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: rawSignature)
        #expect(phone.isValidSignature(signature, for: signedBytes))
        let response = try challenge.response(keyID: keyID, rawSignature: rawSignature)
        #expect(response.count == 82 && response.count == vector.responseLength)
        #expect(hex(response) == vector.responseHex)
        #expect(TurnOffChallenge.base64URL(response) == vector.responseB64url)
    }

    @Test func keepsBothSignatureIntegersAt32Bytes() throws {
        let vector = try Vector()
        let bytes = try #require(TurnOffChallenge.decodeBase64URL(vector.challengeB64url))
        let raw = Data(bytes.suffix(64))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: raw)
        #expect(hex(try TurnOffChallenge.rawSignature(der: signature.derRepresentation)) == vector.challengeSignatureHex)
        // The DER encoding trims the leading zero from r and adds a sign byte to s.
        let padded = Data([0, 0x7f]) + Data(repeating: 1, count: 30)
            + Data([0x80]) + Data(repeating: 2, count: 31)
        let der = try P256.Signing.ECDSASignature(rawRepresentation: padded).derRepresentation
        #expect(try TurnOffChallenge.rawSignature(der: der) == padded)
    }

    @Test func refusesWrongPinAndTamperedChallengeBeforeSigning() throws {
        let vector = try Vector()
        let pin = try #require(FlatdPin(vector.flatdSpkiSha256Hex))
        let wrongPin = try #require(FlatdPin(String(repeating: "0", count: 64)))
        let spki = try #require(Data(base64Encoded: vector.flatdSpkiDerB64))
        var bytes = try #require(TurnOffChallenge.decodeBase64URL(vector.challengeB64url))
        #expect(throws: FlatdError.invalidAnswer) {
            try TurnOffChallenge(bytes: bytes, spki: spki, homePin: wrongPin)
        }
        bytes[41] ^= 1
        #expect(throws: FlatdError.invalidAnswer) {
            try TurnOffChallenge(bytes: bytes, spki: spki, homePin: pin)
        }
    }

    @Test func consentDistinguishesAlarmTransitionsWithinTheSameMillisecond() throws {
        let vector = try Vector()
        let homePin = try #require(FlatdPin(vector.flatdSpkiSha256Hex))
        let spki = try #require(Data(base64Encoded: vector.flatdSpkiDerB64))
        let bytes = try #require(TurnOffChallenge.decodeBase64URL(vector.challengeB64url))
        let challenge = try TurnOffChallenge(bytes: bytes, spki: spki, homePin: homePin)
        func alarm(since: String) throws -> FlatAlarm {
            let json = try JSONEncoder().encode(["state": "entry", "since": since])
            return try JSONDecoder().decode(FlatAlarm.self, from: json)
        }
        let asked = try alarm(since: vector.sinceIso)
        let changed = try alarm(since: "2026-12-11T06:00:45.654461Z")
        #expect(asked.since == changed.since)
        #expect(AlarmDisarmHold.check(challenge: challenge, asked: asked, now: asked, live: true) == nil)
        #expect(AlarmDisarmHold.check(challenge: challenge, asked: asked, now: changed, live: true) == .changed)
        #expect(AlarmDisarmHold.check(challenge: challenge, asked: asked, now: asked, live: false) == .noConnection)
    }
}
